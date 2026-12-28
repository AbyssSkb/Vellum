@preconcurrency import AppKit
import PDFKit

extension AppState {
    func setActiveReaderController(_ controller: ReaderController?, for tabID: PDFTab.ID) {
        guard tabID == selectedTabID, activeReaderController !== controller else { return }
        activeReaderController = controller
        (controller as? VellumPDFView)?.scheduleReadingPositionReport()
    }

    // Tab transactions persist once, after the new selection is known. Pickers
    // only need a current in-memory snapshot for their preview.
    @discardableResult
    func captureActiveReaderSnapshot() -> Bool {
        guard let tab = selectedTab, let snapshot = activeReaderController?.snapshot(),
              snapshot != tab.snapshot else { return false }
        tabStore.saveSnapshot(snapshot, for: tab.id)
        return true
    }

    func saveSnapshot(_ snapshot: ReaderSnapshot, for tabID: PDFTab.ID) {
        tabStore.saveSnapshot(snapshot, for: tabID)
        saveCurrentSession()
    }

    func saveActiveReaderState() {
        guard activeReaderController != nil else { return }
        captureActiveReaderSnapshot()
        saveCurrentSession()
    }

    func releaseReclaimableMemory() {
        if !isOutlineVisible { outlineCache.clear() }
        let reader = activeReaderController as? VellumPDFView
        reader?.releaseTextLayoutCaches()
        if !isLoadingAnnotations { reader?.releaseAnnotationIndex() }
        DictionaryPopoverView.reusable = nil
        if reader?.isDictionaryInteractionActive != true {
            Task { await DictionaryStore.shared.discardCachedArchives() }
        }
        documentPool.memoryPressure(in: self)
        for tab in tabs where tab.id != selectedTabID {
            if let document = tab.document { AnnotationEngine.existing(for: document)?.releaseIndex() }
        }
    }

    func prepareForSelectedReaderChange(keepingTabSwitcherOpen: Bool = false) {
        if let document = selectedTab?.document {
            let hasContents = (document.outlineRoot?.numberOfChildren ?? 0) > 0
            if isOutlineVisible && !hasContents {
                isOutlineVisible = false
                restoreOutlineWhenAvailable = true
            } else if hasContents && restoreOutlineWhenAvailable {
                isOutlineVisible = true
                restoreOutlineWhenAvailable = false
            }
        } else if !hasOpenTabs {
            restoreOutlineWhenAvailable = false
        }
        recordReadingFocusIntent(outline: isOutlineVisible && readerWindow?.firstResponder is PDFOutlineKeyView)
        if let reader = activeReaderController as? VellumPDFView {
            reader.dismissDictionaryPopover(restoreFocus: false)
        }
        activeReaderController = nil
        outlineCache.clear()
        outlineReadingDestination = nil
        outlineReadingItemID = nil
        keyboardController.cancelInput()
        documentPool.selectionChanged(in: self)
        if let list = presentedReaderList {
            if list == .tabs, keepingTabSwitcherOpen || readerListOrigin?.tabID == selectedTabID { return }
            dismissReaderList(list)
        } else {
            focusActiveReaderSoon()
        }
    }

    func updateOutlineReadingPosition(
        _ destination: PDFDestination, from reader: VellumPDFView,
        userNavigated: Bool = false, pinSection: Bool = false
    ) {
        guard reader === activeReaderController, !reader.isPageOverviewActive,
              let document = selectedTab?.document, destination.page?.document === document else { return }
        if userNavigated, outlineReadingItemID != nil { outlineReadingItemID = nil }
        if pinSection {
            outlineReadingItemID = OutlineReadingMatcher.item(
                for: destination, in: outlineCache.items(for: document)
            )?.id
        }
        if outlineReadingDestination?.page !== destination.page
            || outlineReadingDestination?.point != destination.point {
            outlineReadingDestination = destination
        }
        if let outline = activeOutlineView,
           let coordinator = outline.delegate as? PDFOutlineView.Coordinator {
            coordinator.syncReadingPosition(in: outline)
        }
    }

    var hasBlockingReaderPresentation: Bool {
        presentedReaderList != nil || NSApp?.modalWindow != nil || readerWindow?.attachedSheet != nil
    }

    var canFocusReaderContent: Bool {
        !hasBlockingReaderPresentation && readerWindow?.isKeyWindow != false
    }

    func focusActiveReaderSoon(restoring origin: ReaderFocusBookmark? = nil) {
        // Release the list's field editor before the next keyboard event is routed.
        if origin?.restore(in: readerWindow, state: self) == true { return }
        let prefersOutline = isOutlineVisible && (origin?.responder ?? readerWindow?.firstResponder) is PDFOutlineKeyView
        queueReaderFocus { state in
            if prefersOutline, state.isOutlineVisible {
                state.focusOutlineSidebar()
            } else {
                state.focusReaderContent()
            }
        }
    }

    func focusReaderSoon() {
        queueReaderFocus { state in
            state.activeReaderController?.focus()
        }
    }

    func focusActivatedReaderSoon(_ reader: VellumPDFView) {
        guard !isOutlineVisible else { return }
        queueReaderFocus(in: reader.window, allowsInactiveWindow: true) { [weak reader] state in
            guard let reader, state.activeReaderController === reader,
                  !state.isOutlineVisible else { return }
            reader.restoreFocusOnActivation()
        }
    }

    private func queueReaderFocus(
        in window: NSWindow? = nil, allowsInactiveWindow: Bool = false,
        _ apply: @escaping (AppState) -> Void
    ) {
        let sourceWindow = window ?? readerWindow
        let request = ReaderFocusRequest(
            state: self, window: sourceWindow, tabID: selectedTabID,
            documentID: selectedTab?.document.map(ObjectIdentifier.init), generation: readingFocusGeneration
        )
        DispatchQueue.main.async { [weak self, weak sourceWindow] in
            guard let self, request.applies(to: self, in: sourceWindow),
                  allowsInactiveWindow || (self.canFocusReaderContent && sourceWindow?.isKeyWindow != false) else { return }
            apply(self)
        }
    }
}
