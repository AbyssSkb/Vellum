import PDFKit

// The tab still owns the original PDFDocument, including edits and its unlock state.
// Only the native rendering attachment goes away.
struct ParkedReaderDocument {
    weak var document: PDFDocument?
    let snapshot: ReaderSnapshot?
    let layout: VellumPDFView.ViewportLayout?
    let selection: PDFSelection?
    let navigation: VimTextSelectionNavigationState?
    let previousSelection: SavedTextSelection?
}

extension VellumPDFView {
    func parkRenderingIfPossible() {
        guard let document, !document.isLocked, !isPageOverviewActive,
              !isAIInteractionActive, aiInteraction.requestTask == nil,
              searchController?.needsAttachedDocument != true else { return }

        let position = snapshot()
        let layout = position.flatMap { document.page(at: $0.pageIndex) }.flatMap { viewportLayout(for: $0) }
        parkedDocument = ParkedReaderDocument(
            document: document, snapshot: position, layout: layout,
            selection: currentSelection, navigation: textSelectionNavigationState,
            previousSelection: savedTextSelection
        )
        searchController?.park()
        removeFromSuperview()
        self.document = nil
    }

    func displayDocument(_ newDocument: PDFDocument, restoring snapshot: ReaderSnapshot?) {
        guard document !== newDocument else { return }
        let returning = parkedDocument.flatMap { $0.document === newDocument ? $0 : nil }
        if returning == nil, document != nil || parkedDocument != nil {
            clearDocumentState()
        }

        parkedDocument = nil
        document = newDocument
        PDFAnnotationPersistence.state(for: newDocument)?.onPrepareToClose = { [weak self, weak newDocument] in
            guard let self, let newDocument,
                  (self.document ?? self.parkedDocument?.document) === newDocument else { return }
            self.prepareForDocumentClose()
        }
        restore(returning?.snapshot ?? snapshot, previousLayout: returning?.layout)
        if let returning {
            if let selection = returning.selection {
                setCurrentSelection(selection, animate: false)
                textSelectionNavigationState = returning.navigation
            }
            savedTextSelection = returning.previousSelection
            searchController?.resume()
        }
    }

    func restoreFocusOnActivation() {
        if isAIInteractionActive {
            restoreAIFloatingOverlayPresentation()
        } else {
            focus()
        }
    }

    func suspendInactiveTab() {
        dismissDictionaryPopover(restoreFocus: false)
        cancelLinkPreview()
        cancelWordJump()
        searchController?.markReaderNavigated()
        searchController?.releaseInactiveCaches()
        releaseTextLayoutCaches()
        stopViewportMovement()
        readerStateSaveWorkItem?.cancel()
    }

    private func clearDocumentState() {
        stopViewportMovement()
        clearPDFReferences()
        dismissDictionaryPopover(restoreFocus: false)
        endAIInteraction()
        clearSuppressedHoverExplanation()
        cancelWordJump()
        cancelPageOverview()
        searchController?.clear()
        searchController = nil
        clearSelection()
        textSelectionNavigationState = nil
        savedTextSelection = nil
        highlightNavigationAnchor = nil
        jumpBackStack.removeAll()
        jumpForwardStack.removeAll()
        parkedDocument = nil
        releaseTextLayoutCaches()
    }

    private func prepareForDocumentClose() {
        guard document != nil || parkedDocument != nil else { return }
        clearDocumentState()
        // Closing is already committed and the tab's snapshot has been saved.
        // PDFKit can retain a view during asynchronous page analysis; remove its
        // document attachment now instead of waiting for view deallocation.
        if document != nil { document = nil }
        readerStateSaveWorkItem?.cancel()
        readingPositionReportWorkItem?.cancel()
    }

    func prepareForDismantle() {
        saveBeforeDismantle?()
        saveBeforeDismantle = nil
        prepareForDocumentClose()
    }
}
