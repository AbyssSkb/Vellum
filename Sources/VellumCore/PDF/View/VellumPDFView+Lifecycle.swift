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
        removeFromSuperview()
        self.document = nil
        releaseTextLayoutCaches()
    }

    func displayDocument(_ newDocument: PDFDocument, restoring snapshot: ReaderSnapshot?) {
        guard document !== newDocument else { return }
        let returning = parkedDocument.flatMap { $0.document === newDocument ? $0 : nil }
        if returning == nil, document != nil || parkedDocument != nil {
            clearPDFReferences()
            cancelWordJump()
            endAIInteraction()
            clearSuppressedHoverExplanation()
            cancelPageOverview()
            searchController?.clear()
            searchController = nil
            clearSelection()
            textSelectionNavigationState = nil
            jumpBackStack.removeAll()
            jumpForwardStack.removeAll()
            stopViewportMovement()
        }

        parkedDocument = nil
        document = newDocument
        PDFAnnotationPersistence.state(for: newDocument)?.onPrepareToClose = { [weak self, weak newDocument] in
            guard let self, let newDocument, self.document === newDocument else { return }
            self.prepareForDocumentClose()
        }
        restore(returning?.snapshot ?? snapshot, previousLayout: returning?.layout)
        if let returning {
            if let selection = returning.selection {
                setCurrentSelection(selection, animate: false)
                textSelectionNavigationState = returning.navigation
            }
            savedTextSelection = returning.previousSelection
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
        stopViewportMovement()
        readerStateSaveWorkItem?.cancel()
    }

    private func prepareForDocumentClose() {
        clearPDFReferences()
        endAIInteraction()
        dismissDictionaryPopover(restoreFocus: false)
    }

    func prepareForDismantle() {
        cancelWordJump()
        saveBeforeDismantle?()
        prepareForDocumentClose()
        cancelPageOverview()
        stopViewportMovement()
        readerStateSaveWorkItem?.cancel()
    }
}
