@preconcurrency import AppKit
import PDFKit

extension AppState {
    func setActiveReaderController(_ controller: ReaderController?, for tabID: PDFTab.ID) {
        guard tabID == selectedTabID, activeReaderController !== controller else { return }
        activeReaderController = controller
        (controller as? VellumPDFView)?.scheduleReadingPositionReport()
    }

    func snapshotForSelectedTab() -> ReaderSnapshot? {
        tabStore.snapshotForSelectedTab()
    }

    func saveSnapshot(_ snapshot: ReaderSnapshot, for tabID: PDFTab.ID) {
        tabStore.saveSnapshot(snapshot, for: tabID)
        saveCurrentSession()
    }

    public func saveActiveReaderState() {
        guard let activeReaderController,
              let selectedTabID,
              let snapshot = activeReaderController.snapshot() else { return }
        saveSnapshot(snapshot, for: selectedTabID)
    }

    func releaseReclaimableMemory() {
        if !isOutlineVisible { outlineCache.clear() }
        let reader = activeReaderController as? VellumPDFView
        reader?.releaseTextLayoutCaches()
        DictionaryPopoverView.reusable = nil
        if reader?.isDictionaryInteractionActive != true {
            Task { await DictionaryStore.shared.discardCachedArchives() }
        }
        if let previousReader, previousReader !== activeReaderController,
           previousReader.document !== selectedTab?.document {
            previousReader.parkRenderingIfPossible()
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
            previousReader = reader
            reader.dismissDictionaryPopover(restoreFocus: false)
        }
        activeReaderController = nil
        outlineCache.clear()
        outlineReadingDestination = nil
        outlineReadingItemID = nil
        keyboardController.cancelInput()
        if let list = presentedReaderList {
            if list == .tabs, keepingTabSwitcherOpen || tabBeforeSwitcher == selectedTabID { return }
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

    func focusActiveReaderSoon(restoring responder: NSResponder? = nil, from sourceTabID: PDFTab.ID? = nil) {
        let tabID = selectedTabID
        // Release the list's field editor before the next keyboard event is routed.
        if canFocusReaderContent, sourceTabID == tabID, let view = responder as? NSView,
           let window = readerWindow, view.window === window,
           !(view is PDFOutlineKeyView) || isOutlineVisible, window.makeFirstResponder(view) {
            return
        }
        let prefersOutline = isOutlineVisible && (responder ?? readerWindow?.firstResponder) is PDFOutlineKeyView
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
        let tabID = selectedTabID
        let documentID = selectedTab?.document.map(ObjectIdentifier.init)
        let generation = readingFocusGeneration
        let sourceReaderWindow = readerWindow
        let sourceWindow = window ?? sourceReaderWindow
        let initiatingResponder = sourceWindow?.firstResponder
        DispatchQueue.main.async { [weak self, weak sourceReaderWindow, weak sourceWindow, weak initiatingResponder] in
            guard let self, self.selectedTabID == tabID,
                  self.selectedTab?.document.map(ObjectIdentifier.init) == documentID,
                  self.readerWindow === sourceReaderWindow,
                  self.readingFocusGeneration == generation,
                  self.canFocusReaderContent || (allowsInactiveWindow && !self.hasBlockingReaderPresentation),
                  allowsInactiveWindow || sourceWindow?.isKeyWindow != false,
                  sourceWindow?.attachedSheet == nil else { return }
            if let current = sourceWindow?.firstResponder as? NSView,
               current !== initiatingResponder, current.window === sourceWindow {
                return
            }
            apply(self)
        }
    }
}
