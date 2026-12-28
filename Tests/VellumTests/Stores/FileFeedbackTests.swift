import AppKit
import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("File operation feedback")
struct FileFeedbackTests {
    @Test(arguments: [false, true], [false, true])
    func failedOpenExplainsReasonAndPreservesCurrentDocument(missing: Bool, newTabs: Bool) throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let originalURL = fixture.url("original.pdf")
        try fixture.writePDF(to: originalURL)
        fixture.state.openPDFs([originalURL], mode: .currentTab)
        let original = try #require(fixture.state.selectedTab)
        let document = try #require(original.document)
        let persistence = PDFAnnotationPersistence.existing(for: document)
        #expect(fixture.toasts.isEmpty)
        let failedURL = fixture.url(missing ? "missing.pdf" : "invalid.pdf")
        if !missing { try Data("Not a PDF".utf8).write(to: failedURL) }

        fixture.state.openPDFs([failedURL], mode: newTabs ? .newTabs : .currentTab)

        #expect(fixture.state.tabs.count == 1)
        #expect(fixture.state.selectedTabID == original.id)
        #expect(fixture.state.selectedTab?.document === document)
        #expect(document.documentURL == originalURL)
        #expect(PDFAnnotationPersistence.existing(for: document) === persistence)
        let language = AppUILanguage.saved()
        let reason = language.text(missing ? .fileMissing : .fileUnparseable)
        #expect(fixture.toasts.count == 1)
        #expect(fixture.toasts.first?.message == language.text(.fileOpenFailed(
            name: failedURL.lastPathComponent, reason: reason
        )))
        #expect(fixture.toasts.first?.subviews.contains { $0 is NSButton } == false)
        #expect(!fixture.state.hasFileFailureDetails)
        #expect(fixture.window.attachedSheet == nil)
    }

    @Test(arguments: [false, true])
    func batchFailureIsAggregatedWithEveryReason(allFailed: Bool) throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let readable = fixture.url("readable.pdf")
        try fixture.writePDF(to: readable)
        let invalid = fixture.url("invalid.pdf")
        try Data("Not a PDF".utf8).write(to: invalid)
        let missing = fixture.url("missing.pdf")

        fixture.state.openPDFs((allFailed ? [] : [readable]) + [invalid, missing], mode: .newTabs)

        let opened = allFailed ? 0 : 1
        #expect(fixture.state.tabs.count == opened)
        #expect(fixture.toasts.count == 1)
        let message = try #require(fixture.toasts.first?.message)
        let language = AppUILanguage.saved()
        #expect(message == language.text(.fileBatchOpenFailed(opened: opened, failed: 2)))
        #expect(fixture.window.attachedSheet == nil)
        try fixture.clickViewDetails()
        let details = try fixture.failureDetails()
        #expect(details.contains(message))
        #expect(details.contains(language.text(.fileOpenFailed(
            name: invalid.lastPathComponent, reason: language.text(.fileUnparseable)
        ))))
        #expect(details.contains(language.text(.fileOpenFailed(
            name: missing.lastPathComponent, reason: language.text(.fileMissing)
        ))))
    }

    @Test
    func readFailureUsesConfirmedReasonRatherThanAssumingInvalidPDF() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let unreadable = fixture.url("unreadable.pdf")
        try fixture.writePDF(to: unreadable)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: unreadable.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: unreadable.path) }

        fixture.state.openPDFs([unreadable], mode: .currentTab)

        #expect(fixture.state.tabs.isEmpty)
        let language = AppUILanguage.saved()
        #expect(fixture.toasts.first?.message == language.text(.fileOpenFailed(
            name: unreadable.lastPathComponent, reason: language.text(.filePermissionDenied)
        )))
    }

    @Test
    func restoreDistinguishesEmptyHistoryAndFailedFileAndAllowsRetry() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let language = AppUILanguage.saved()
        fixture.state.handleVimCommand(.restoreClosedTab)
        #expect(fixture.toasts.first?.message == language.text(.noClosedTabs))
        let url = fixture.url("closed.pdf")
        try fixture.writePDF(to: url)
        fixture.state.openPDFs([url], mode: .currentTab)
        let snapshot = ReaderSnapshot(pageIndex: 0, pointOnPage: NSPoint(x: 25, y: 30),
                                      scrollOrigin: nil, scaleFactor: 1.4, autoScales: false)
        fixture.state.saveSnapshot(snapshot, for: try #require(fixture.state.selectedTabID))
        fixture.state.closeSelectedTab()
        try FileManager.default.removeItem(at: url)

        fixture.state.restoreClosedPDFTab()

        #expect(fixture.state.tabs.isEmpty)
        #expect(fixture.state.tabStore.nextClosedPDFTabURL == url)
        #expect(fixture.toasts.first?.message == language.text(.fileRestoreFailed(
            name: url.lastPathComponent, reason: language.text(.fileMissing)
        )))
        try fixture.writePDF(to: url)
        fixture.state.restoreClosedPDFTab()
        #expect(fixture.state.selectedTab?.url == url)
        #expect(fixture.state.selectedTab?.snapshot == snapshot)
        #expect(fixture.state.tabStore.nextClosedPDFTabURL == nil)
    }

    @Test(arguments: [false, true])
    func sessionRestoreAggregatesFailuresOnceAndKeepsUnresolvedEntries(allFailed: Bool) throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let readable = fixture.url("readable.pdf")
        try fixture.writePDF(to: readable)
        let missing = PersistedPDFTab(path: fixture.url("missing.pdf").path, snapshot: .initial)
        let unreadable = PersistedPDFTab(path: fixture.url("invalid.pdf").path, snapshot: .initial)
        try Data("Not a PDF".utf8).write(to: URL(fileURLWithPath: unreadable.path))
        let session = PersistedAppSession(tabs: (allFailed ? [] : [PersistedPDFTab(path: readable.path, snapshot: .initial)])
                                          + [missing, unreadable], selectedURLPath: missing.path)
        fixture.defaults.set(true, forKey: AppPreferenceKeys.restorePreviousTabs)
        fixture.defaults.set(try JSONEncoder().encode(session), forKey: "VellumPreviousSession")

        fixture.state.restorePreviousTabsIfNeeded()

        #expect(fixture.state.tabs.count == (allFailed ? 0 : 1))
        #expect(fixture.state.unresolvedSession?.tabs == [missing, unreadable])
        let toast = try #require(fixture.toasts.first)
        let language = AppUILanguage.saved()
        #expect(toast.message == language.text(.fileSessionRestoreFailed(restored: allFailed ? 0 : 1, failed: 2)))
        fixture.state.restorePreviousTabsIfNeeded()
        #expect(fixture.toasts.count == 1)
        #expect(fixture.toasts.first === toast)
        #expect(fixture.window.attachedSheet == nil)
        try fixture.clickViewDetails()
        let details = try fixture.failureDetails()
        #expect(details.contains(language.text(.fileRestoreFailed(
            name: "missing.pdf", reason: language.text(.fileMissing)
        ))))
        #expect(details.contains(language.text(.fileRestoreFailed(
            name: "invalid.pdf", reason: language.text(.fileUnparseable)
        ))))
        fixture.state.saveCurrentSession()
        #expect(AppSessionPersistence.load(defaults: fixture.defaults)?.tabs == session.tabs)
    }

    @Test
    func sessionFailureDetailsWaitForWindowAndSurviveOtherNotifications() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.state.readerWindow = nil
        let missing = PersistedPDFTab(path: fixture.url("missing.pdf").path, snapshot: .initial)
        let another = PersistedPDFTab(path: fixture.url("another.pdf").path, snapshot: .initial)
        let session = PersistedAppSession(tabs: [missing, another], selectedURLPath: missing.path)
        fixture.defaults.set(true, forKey: AppPreferenceKeys.restorePreviousTabs)
        fixture.defaults.set(try JSONEncoder().encode(session), forKey: "VellumPreviousSession")

        fixture.state.restorePreviousTabsIfNeeded()
        fixture.state.showNotification(ToastMessage("Another notification"))

        #expect(fixture.state.hasFileFailureDetails)
        fixture.state.readerWindow = fixture.window
        try await waitForTestCondition("The session failure summary reaches the reader") {
            fixture.toasts.first?.message == AppUILanguage.saved().text(.fileSessionRestoreFailed(restored: 0, failed: 2))
        }
        #expect(fixture.window.attachedSheet == nil)
        try fixture.clickViewDetails()
        let details = try fixture.failureDetails()
        #expect(details.contains("another.pdf"))
        #expect(details.contains("missing.pdf"))
        #expect(details.contains(AppUILanguage.saved().text(.fileMissing)))
    }

    @Test(arguments: [false, true])
    func singleSessionFileFailureUsesOnlyToast(duplicated: Bool) throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let missing = PersistedPDFTab(path: fixture.url("missing.pdf").path, snapshot: .initial)
        let session = PersistedAppSession(tabs: duplicated ? [missing, missing] : [missing],
                                          selectedURLPath: missing.path)
        fixture.defaults.set(true, forKey: AppPreferenceKeys.restorePreviousTabs)
        fixture.defaults.set(try JSONEncoder().encode(session), forKey: "VellumPreviousSession")

        fixture.state.restorePreviousTabsIfNeeded()

        let language = AppUILanguage.saved()
        #expect(fixture.toasts.first?.message == language.text(.fileRestoreFailed(
            name: "missing.pdf", reason: language.text(.fileMissing)
        )))
        #expect(fixture.window.attachedSheet == nil)
        #expect(fixture.toasts.first?.subviews.contains { $0 is NSButton } == false)
        #expect(!fixture.state.hasFileFailureDetails)
        #expect(fixture.state.unresolvedSession?.tabs == [missing])
    }

    @Test
    func batchFailureDetailsScrollToTheLastFile() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let urls = (0..<40).map { fixture.url("missing-\($0).pdf") }
        fixture.state.openPDFs(urls, mode: .newTabs)
        try fixture.clickViewDetails()

        let text = try fixture.failureDetailsView()
        let layout = try #require(text.layoutManager)
        let container = try #require(text.textContainer)
        layout.ensureLayout(for: container)
        text.scrollToEndOfDocument(nil)
        let glyphs = layout.glyphRange(
            forCharacterRange: NSRange(location: text.string.utf16.count - 1, length: 1),
            actualCharacterRange: nil
        )
        let lastGlyph = layout.boundingRect(forGlyphRange: glyphs, in: container)
            .offsetBy(dx: text.textContainerOrigin.x, dy: text.textContainerOrigin.y)
        #expect(text.string.contains("missing-39.pdf"))
        #expect(text.bounds.height > text.visibleRect.height)
        #expect(lastGlyph.maxY <= text.visibleRect.maxY + 1)
        #expect(lastGlyph.minY >= text.visibleRect.minY - 1)
    }

    @Test
    func fileMenuReviewsPendingBatchesAfterExpiryAndEscapeRestoresFocus() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let field = NSTextField(string: "reader focus")
        try #require(fixture.window.contentView).addSubview(field)
        #expect(fixture.window.makeFirstResponder(field))
        let originalFocus = fixture.window.firstResponder
        fixture.state.readerWindow = nil
        fixture.state.openPDFs([fixture.url("first-a.pdf"), fixture.url("first-b.pdf")], mode: .newTabs)
        fixture.state.openPDFs([fixture.url("second-a.pdf"), fixture.url("second-b.pdf")], mode: .newTabs)

        fixture.state.readerWindow = fixture.window
        try await waitForTestCondition("The queued failure summary appears") { !fixture.toasts.isEmpty }
        #expect(fixture.window.firstResponder === originalFocus)
        #expect(fixture.window.attachedSheet == nil)
        let toast = try #require(fixture.toasts.first)
        toast.scheduleDismiss(after: 0.01)
        try await waitForTestCondition("The summary expires") { fixture.toasts.isEmpty }

        #expect(fixture.state.hasFileFailureDetails)
        fixture.state.showFileFailureDetails()
        let details = try fixture.failureDetails()
        #expect(details.contains("first-a.pdf"))
        #expect(details.contains("first-b.pdf"))
        #expect(details.contains("second-a.pdf"))
        #expect(details.contains("second-b.pdf"))
        try await fixture.escapeDetails()
        #expect(fixture.window.firstResponder === originalFocus)
        #expect(!fixture.state.hasFileFailureDetails)
    }

    @Test
    func newBatchesDuringReviewNeedAnotherExplicitRequest() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.state.openPDFs([fixture.url("first-a.pdf"), fixture.url("first-b.pdf")], mode: .newTabs)
        try fixture.clickViewDetails()
        fixture.state.openPDFs([fixture.url("second-a.pdf"), fixture.url("second-b.pdf")], mode: .newTabs)
        let details = try fixture.failureDetails()
        #expect(details.contains("first-a.pdf"))
        #expect(!details.contains("second-a.pdf"))
        try await fixture.escapeDetails()

        #expect(fixture.state.hasFileFailureDetails)
        fixture.state.showFileFailureDetails()
        let remaining = try fixture.failureDetails()
        #expect(!remaining.contains("first-a.pdf"))
        #expect(remaining.contains("second-a.pdf"))
    }

    @Test
    func staleToastCannotOpenNewerUnrelatedFailures() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.state.openPDFs([fixture.url("old-a.pdf"), fixture.url("old-b.pdf")], mode: .newTabs)
        let oldToast = try #require(fixture.toasts.first)
        let oldButton = try fixture.detailsButton()
        fixture.state.showFileFailureDetails()
        #expect(fixture.toasts.isEmpty)
        try await fixture.escapeDetails()
        fixture.state.openPDFs([fixture.url("one.pdf"), fixture.url("two.pdf"), fixture.url("three.pdf")], mode: .newTabs)
        withExtendedLifetime(oldToast) { oldButton.performClick(nil) }
        #expect(fixture.window.attachedSheet == nil)
        try fixture.clickViewDetails()
        #expect(try fixture.failureDetails().contains("three.pdf"))
    }

    @Test
    func repeatedFailuresRetainTheMostRecentCompleteBatches() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.state.readerWindow = nil
        let limit = AppState.FileFailureReport.retentionLimit
        for i in 0...limit {
            fixture.state.openPDFs([fixture.url("a-\(i).pdf"), fixture.url("b-\(i).pdf")], mode: .newTabs)
        }
        fixture.state.readerWindow = fixture.window
        try await waitForTestCondition("The latest summary appears") { !fixture.toasts.isEmpty }
        try fixture.clickViewDetails()
        let details = try fixture.failureDetails()
        #expect(!details.contains("a-0.pdf"))
        for i in 1...limit {
            #expect(details.contains("a-\(i).pdf"))
            #expect(details.contains("b-\(i).pdf"))
        }
    }

    @Test(arguments: [false, true])
    func onlyRequestedFailureDetailsWaitForAnExistingSheet(requested: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let otherSheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                                  styleMask: .titled, backing: .buffered, defer: false)
        fixture.window.beginSheet(otherSheet, completionHandler: nil)
        fixture.state.openPDFs([fixture.url("first.pdf"), fixture.url("second.pdf")], mode: .newTabs)
        if requested { fixture.state.showFileFailureDetails() }
        #expect(fixture.window.attachedSheet === otherSheet)
        fixture.window.endSheet(otherSheet)
        if requested {
            try await waitForTestCondition("The requested report appears once the reader is free") {
                fixture.window.attachedSheet != nil && fixture.window.attachedSheet !== otherSheet
            }
        } else {
            try await waitForTestCondition("The existing sheet closes") { fixture.window.attachedSheet == nil }
            await Task.yield()
            #expect(fixture.window.attachedSheet == nil)
            try fixture.clickViewDetails()
        }
        #expect(try fixture.failureDetails().contains("first.pdf"))
    }

    @Test
    func replacingReaderCancelsQueuedPresentationButKeepsReport() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let oldSheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                                styleMask: .titled, backing: .buffered, defer: false)
        fixture.window.beginSheet(oldSheet, completionHandler: nil)
        fixture.state.openPDFs([fixture.url("first.pdf"), fixture.url("second.pdf")], mode: .newTabs)
        fixture.state.showFileFailureDetails()
        let replacement = Fixture.makeWindow()
        defer { Fixture.closeWindow(replacement) }
        fixture.state.readerWindow = replacement
        fixture.window.endSheet(oldSheet)
        fixture.window.close()
        await Task.yield()
        #expect(replacement.attachedSheet == nil)
        #expect(fixture.state.hasFileFailureDetails)
        fixture.state.showFileFailureDetails()
        #expect(try fixture.failureDetails(in: replacement).contains("second.pdf"))
    }

    @Test(arguments: [false, true])
    func interruptedReviewRemainsAvailableWithoutOpeningOnReplacement(closeReader: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.state.openPDFs([fixture.url("first.pdf"), fixture.url("second.pdf")], mode: .newTabs)
        try fixture.clickViewDetails()
        #expect(try fixture.failureDetails().contains("first.pdf"))
        if closeReader {
            fixture.window.close()
            try await waitForTestCondition("The closed reader releases its window") {
                fixture.state.readerWindow == nil
            }
        }
        let replacement = Fixture.makeWindow()
        defer { Fixture.closeWindow(replacement) }
        fixture.state.readerWindow = replacement
        try await waitForTestCondition("The old reader releases the report") { fixture.window.attachedSheet == nil }
        #expect(replacement.attachedSheet == nil)
        #expect(fixture.state.hasFileFailureDetails)
        fixture.state.showFileFailureDetails()
        #expect(try fixture.failureDetails(in: replacement).contains("first.pdf"))
    }

    @MainActor
    private struct Fixture {
        let directory: URL
        let window: NSWindow
        let state: AppState
        let defaults: UserDefaults
        let suiteName: String

        init() throws {
            _ = NSApplication.shared
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("vellum-feedback-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            window = Self.makeWindow()
            suiteName = "Vellum.FileFeedbackTests.\(UUID().uuidString)"
            defaults = try #require(UserDefaults(suiteName: suiteName))
            state = makeTestAppState(defaults: defaults)
            state.readerWindow = window
        }

        var toasts: [ToastView] {
            window.contentView?.superview?.subviews.compactMap { $0 as? ToastView } ?? []
        }

        static func makeWindow() -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                  styleMask: .titled, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            return window
        }

        func detailsButton() throws -> NSButton {
            let toast = try #require(toasts.first)
            #expect(toast.kind == .error)
            let button = try #require(toast.subviews.compactMap { $0 as? NSButton }.first)
            #expect(button.title == AppUILanguage.saved().text(.viewDetails))
            return button
        }

        func clickViewDetails() throws {
            try detailsButton().performClick(nil)
            #expect(toasts.isEmpty)
        }

        func escapeDetails() async throws {
            let sheet = try #require(window.attachedSheet)
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                      timestamp: 0, windowNumber: sheet.windowNumber, context: nil,
                                                      characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                      isARepeat: false, keyCode: 53))
            sheet.sendEvent(event)
            try await waitForTestCondition("Escape closes the report") {
                window.attachedSheet == nil && state.fileFailureDetailsSheet == nil
            }
        }

        func failureDetailsView(in reader: NSWindow? = nil) throws -> NSTextView {
            let sheet = try #require((reader ?? window).attachedSheet)
            sheet.contentView?.layoutSubtreeIfNeeded()
            func descendants(_ view: NSView) -> [NSView] {
                [view] + view.subviews.flatMap(descendants)
            }
            let views = descendants(try #require(sheet.contentView))
            let text = try #require(views.compactMap { $0 as? NSTextView }.first)
            #expect(text.enclosingScrollView?.hasVerticalScroller == true)
            #expect(!text.isEditable)
            #expect(text.isSelectable)
            return text
        }

        func failureDetails(in reader: NSWindow? = nil) throws -> String { try failureDetailsView(in: reader).string }

        func url(_ name: String) -> URL { directory.appendingPathComponent(name) }

        func writePDF(to url: URL) throws {
            let document = PDFDocument()
            let page = PDFPage()
            page.setBounds(NSRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
            document.insert(page, at: 0)
            try #require(document.dataRepresentation()).write(to: url, options: .atomic)
        }

        static func closeWindow(_ window: NSWindow) {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
        }

        func cleanUp() {
            Self.closeWindow(window)
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
