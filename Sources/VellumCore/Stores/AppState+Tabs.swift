import AppKit

extension AppState {
    func selectTab(_ id: PDFTab.ID, keepingTabSwitcherOpen: Bool = false) {
        guard selectedTabID != id, let tab = tabs.first(where: { $0.id == id }) else { return }
        var failures: [String] = []
        guard wake(tab, failures: &failures) else { showFileFailures(failures); return }
        captureActiveReaderSnapshot()
        guard tabStore.selectTab(id) else { return }
        saveCurrentSession()
        prepareForSelectedReaderChange(keepingTabSwitcherOpen: keepingTabSwitcherOpen)
    }

    var defaultOpenMode: PDFOpenMode { AppPreferences.defaultPDFOpenMode(in: sessionDefaults) }

    public func openPanel(mode: PDFOpenMode? = nil) {
        let mode = mode ?? defaultOpenMode
        PDFOpenPanelPresenter.present(mode: mode) { [weak self] urls in
            self?.openPDFs(urls, mode: mode)
        }
    }

    func openPDFs(_ urls: [URL], mode: PDFOpenMode) {
        guard !urls.isEmpty else { return }
        let requests = mode == .currentTab ? urls.prefix(1) : urls[...]
        let previousSelection = selectedTabID
        let snapshotChanged = captureActiveReaderSnapshot()
        var opened: [PDFTab.ID] = []
        var reloadedSelection = false
        var failures: [String] = []

        for (index, url) in requests.enumerated() {
            if let existing = tabStore.tabToOpen(for: url) {
                guard wake(existing, from: url, failures: &failures) else { continue }
                if reloadTabIfNeeded(existing, from: url, failures: &failures), existing.id == previousSelection {
                    reloadedSelection = true
                }
                _ = tabStore.selectTab(existing.id)
                opened.append(existing.id)
                continue
            }

            let background = index + 1 < requests.count
            guard var tab = background ? tabLoader.backgroundTab(for: url) : tabLoader.tab(for: url) else {
                failures.append(readerLanguage.text(.fileOpenFailed(
                    name: url.lastPathComponent, reason: fileFailureReason(for: url)
                )))
                continue
            }
            if mode == .currentTab, let selected = selectedTab {
                guard prepareToCloseTab(selected.id), selectedTabID == selected.id,
                      selectedTab?.document === selected.document else { break }
                finishClosingDocument(selected.document)
            }
            if let pending = unresolvedSession?.tabs.first(where: { $0.matches(tab) }) {
                tab.restoreSnapshot(pending.snapshot)
            }
            tabStore.open(tab, mode: mode)
            opened.append(tab.id)
        }

        // An unreadable tail can leave a background candidate as the final
        // selection. Never replace the current reader with a failed wake.
        while let tab = selectedTab, opened.last == tab.id, !wake(tab, failures: &failures) {
            opened.removeLast()
            _ = tabStore.closeTab(tab.id, remember: false)
            if let fallback = opened.last ?? previousSelection { _ = tabStore.selectTab(fallback) }
        }
        // Consume a retry only after the replacement survived both the close
        // guard and the final wake. Compare stored paths without probing disk.
        if !opened.isEmpty, unresolvedSession?.tabs.isEmpty == false {
            let live = tabs
            unresolvedSession?.tabs.removeAll { entry in live.contains(where: entry.matches) }
        }
        if !opened.isEmpty || snapshotChanged { saveCurrentSession() }
        if selectedTabID != previousSelection || reloadedSelection { prepareForSelectedReaderChange() }
        showFileFailures(failures, summary: requests.count > 1
                         ? .fileBatchOpenFailed(opened: requests.count - failures.count, failed: failures.count) : nil)
    }

    private func wake(_ tab: PDFTab, from url: URL? = nil, failures: inout [String]) -> Bool {
        guard tab.buffer.coldSource != nil, let url = url ?? tab.url else { return true }
        guard tabStore.wake(tab.id, from: url, using: tabLoader) else {
            failures.append(readerLanguage.text(.fileReloadFailed(
                name: url.lastPathComponent, reason: fileFailureReason(for: url)
            )))
            return false
        }
        return true
    }

    private func reloadTabIfNeeded(_ tab: PDFTab, from url: URL, failures: inout [String]) -> Bool {
        guard let document = tab.document,
              let persistence = PDFAnnotationPersistence.existing(for: document),
              persistence.hasFileChanged(at: url),
              prepareToCloseTab(tab.id) else { return false }
        guard let reloadedDocument = tabLoader.tab(for: url)?.document else {
            failures.append(readerLanguage.text(.fileReloadFailed(
                name: url.lastPathComponent, reason: fileFailureReason(for: url)
            )))
            return false
        }
        guard tabs.first(where: { $0.id == tab.id })?.document === document else { return false }
        finishClosingDocument(document)
        tabStore.replaceDocument(for: tab.id, with: reloadedDocument)
        return true
    }

    public func closeSelectedTab() {
        guard let selectedTabID else { return }
        closeTab(selectedTabID)
    }

    func closeTab(_ id: PDFTab.ID) {
        guard let tab = tabs.first(where: { $0.id == id }), prepareToCloseTab(id),
              tabs.first(where: { $0.id == id })?.document === tab.document else { return }
        let previousSelectedTabID = selectedTabID
        var next: PDFTab?
        if previousSelectedTabID == id, tabs.count > 1, let index = tabStore.selectedIndex {
            var failures: [String] = []
            func available(_ tab: PDFTab) -> Bool { wake(tab, failures: &failures) }
            next = tabs[(index + 1)...].first(where: available) ?? tabs[..<index].reversed().first(where: available)
            showFileFailures(failures)
            guard next != nil else { return }
        }
        captureActiveReaderSnapshot()
        finishClosingDocument(tab.document)
        guard tabStore.closeTab(id) else { return }
        if let next { _ = tabStore.selectTab(next.id) }
        saveCurrentSession()

        if !tabStore.hasOpenTabs {
            isOutlineVisible = false
        }

        if previousSelectedTabID == id || selectedTabID != previousSelectedTabID {
            prepareForSelectedReaderChange()
        }
    }

    func restoreClosedPDFTab() {
        guard let url = tabStore.nextClosedPDFTabURL else {
            showNotification(.noClosedTabs, kind: .warning)
            return
        }
        let previousSelectedTabID = selectedTabID
        captureActiveReaderSnapshot()

        var failures: [String] = []
        if let existing = tabStore.tab(for: url), !wake(existing, failures: &failures) {
            showFileFailures(failures)
            return
        }
        guard tabStore.restoreClosedPDFTab(loader: tabLoader.tab(for:)) else {
            showFileFailures([readerLanguage.text(.fileRestoreFailed(
                name: url.lastPathComponent, reason: fileFailureReason(for: url)
            ))])
            return
        }
        saveCurrentSession()
        if selectedTabID != previousSelectedTabID {
            prepareForSelectedReaderChange()
        }
    }

    public func selectNextTab() {
        if let tab = tabStore.adjacentTab(offset: 1) { selectTab(tab.id) }
    }

    public func selectPreviousTab() {
        if let tab = tabStore.adjacentTab(offset: -1) { selectTab(tab.id) }
    }

    func restorePreviousTabsIfNeeded() {
        guard !didRestorePreviousTabs,
              !hasOpenTabs,
              AppPreferences.restoresPreviousTabs(in: sessionDefaults),
              let session = AppSessionPersistence.load(defaults: sessionDefaults) else {
            didRestorePreviousTabs = true
            return
        }

        didRestorePreviousTabs = true
        var openedURLs = Set<URL>()
        var unreadableTabs: [PersistedPDFTab] = []
        var failures: [String] = []
        var restored = session.tabs.compactMap { persistedTab -> PDFTab? in
            let url = URL(fileURLWithPath: persistedTab.path, isDirectory: false)
            let target = url.standardizedFileURL.resolvingSymlinksInPath()
            guard openedURLs.insert(target).inserted else { return nil }
            guard var tab = tabLoader.backgroundTab(for: url) else {
                unreadableTabs.append(PersistedPDFTab(path: target.path, snapshot: persistedTab.snapshot))
                failures.append(readerLanguage.text(.fileRestoreFailed(
                    name: url.lastPathComponent, reason: fileFailureReason(for: url)
                )))
                return nil
            }
            tab.restoreSnapshot(persistedTab.snapshot)
            return tab
        }
        let preferred = session.selectedURLPath.map { URL(fileURLWithPath: $0).standardizedFileURL.resolvingSymlinksInPath() }
        var index = restored.firstIndex { $0.url == preferred } ?? 0
        while !restored.isEmpty, let url = restored[index].url {
            if restored[index].wake(from: url, using: tabLoader) { break }
            let failed = restored.remove(at: index)
            unreadableTabs.append(PersistedPDFTab(path: url.path, snapshot: failed.snapshot))
            failures.append(readerLanguage.text(.fileRestoreFailed(
                name: url.lastPathComponent, reason: fileFailureReason(for: url)
            )))
            index = 0
        }
        unresolvedSession = PersistedAppSession(tabs: unreadableTabs, selectedURLPath: session.selectedURLPath)

        if tabStore.restoreSessionTabs(restored, selectedURLPath: session.selectedURLPath) {
            prepareForSelectedReaderChange()
        }
        showFileFailures(failures, summary: openedURLs.count > 1
                         ? .fileSessionRestoreFailed(restored: restored.count, failed: failures.count) : nil)
    }

    private func fileFailureReason(for url: URL) -> String {
        readerLanguage.text(PDFDocumentLoader.failureReason(for: url))
    }

    struct FileFailureReport {
        static let retentionLimit = 10
        let id = UUID()
        let title: String
        let failures: [String]
    }

    public var hasFileFailureDetails: Bool { !pendingFileFailureDetails.isEmpty }

    private func showFileFailures(_ failures: [String], summary: AppText? = nil) {
        guard !failures.isEmpty else { return }
        guard let summary else {
            showNotification(ToastMessage(failures.joined(separator: "\n"), kind: .error))
            return
        }
        let language = readerLanguage
        let report = FileFailureReport(title: language.text(summary), failures: failures)
        if pendingFileFailureDetails.count == FileFailureReport.retentionLimit {
            pendingFileFailureDetails.removeFirst()
        }
        pendingFileFailureDetails.append(report)
        showNotification(ToastMessage(report.title, kind: .error, id: report.id, actionTitle: language.text(.viewDetails)) {
            [weak self, weak window = readerWindow, id = report.id] in
            guard let self, window == nil || self.readerWindow === window else { return }
            self.showFileFailureDetails(through: id)
        })
    }

    public func showFileFailureDetails() {
        guard let latest = pendingFileFailureDetails.last else { return }
        showFileFailureDetails(through: latest.id)
    }

    private func showFileFailureDetails(through id: UUID) {
        guard let window = readerWindow, fileFailureDetailsSheet == nil,
              let last = pendingFileFailureDetails.firstIndex(where: { $0.id == id }) else { return }
        guard window.attachedSheet == nil else {
            fileFailureRequestedThrough = id
            return
        }
        fileFailureRequestedThrough = nil
        if pendingNotification?.id == id { pendingNotification = nil }
        VellumToast.invalidate(id, in: window)
        let reports = pendingFileFailureDetails[...last]
        let sheet = FeedbackDetailsWindow(title: readerLanguage.text(.fileFailureReport)) { storage in
            for report in reports.reversed() {
                let separator = report.id == id ? "" : "\n\n"
                storage.append(NSAttributedString(string: separator + report.title + "\n\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: VellumColors.foreground
                ]))
                storage.append(NSAttributedString(string: report.failures.joined(separator: "\n\n"), attributes: [
                    .font: NSFont.systemFont(ofSize: 13), .foregroundColor: VellumColors.foreground
                ]))
            }
        }
        fileFailureDetailsSheet = sheet
        window.beginSheet(sheet) { [weak self, weak sheet] response in
            guard let self, let sheet, self.fileFailureDetailsSheet === sheet else { return }
            self.fileFailureDetailsSheet = nil
            // A batch arriving while this report was open wasn't part of the review.
            guard response == .OK,
                  let last = self.pendingFileFailureDetails.firstIndex(where: { $0.id == id }) else { return }
            self.pendingFileFailureDetails.removeSubrange(...last)
        }
    }

    func observeFileFailureWindowChange(from oldWindow: NSWindow?) {
        fileFailureRequestedThrough = nil
        fileFailureWindowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        fileFailureWindowObservers.removeAll()
        if let sheet = fileFailureDetailsSheet {
            fileFailureDetailsSheet = nil
            oldWindow?.endSheet(sheet, returnCode: .abort)
        }
        guard let window = readerWindow else { return }
        for name in [NSWindow.didEndSheetNotification, NSWindow.willCloseNotification] {
            let observer = NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) {
                [weak self, weak window] notification in
                let isClosing = notification.name == NSWindow.willCloseNotification
                Task { @MainActor in
                    guard let self, let window, self.readerWindow === window else { return }
                    if isClosing {
                        self.readerWindow = nil
                    } else if let id = self.fileFailureRequestedThrough {
                        self.fileFailureRequestedThrough = nil
                        self.showFileFailureDetails(through: id)
                    }
                }
            }
            fileFailureWindowObservers.append(observer)
        }
    }

    func saveCurrentSession() {
        AppSessionPersistence.save(
            tabs: tabs,
            selectedTabID: selectedTabID,
            unresolvedSession: unresolvedSession,
            defaults: sessionDefaults
        )
    }
}
