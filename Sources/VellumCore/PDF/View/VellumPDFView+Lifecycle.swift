import PDFKit

extension VellumPDFView {
    func owns(_ candidate: PDFDocument) -> Bool {
        (document ?? parkedDocument) === candidate
    }

    func parkRenderingIfPossible() {
        guard let document, !document.isLocked, !overlays.needsAttachedDocument,
              searchController?.needsAttachedDocument != true,
              let selection = selectionController.checkpoint() else { return }

        let position = snapshot()
        let layout = position.flatMap { document.page(at: $0.pageIndex) }.flatMap { viewportLayout(for: $0) }
        session.checkpoint = .init(snapshot: position, layout: layout, selection: selection)
        parkedDocument = document
        searchController?.park()
        stopViewportMovement()
        viewport.persistence.cancel()
        removeFromSuperview()
        self.document = nil
    }

    func displayDocument(_ newDocument: PDFDocument, restoring snapshot: ReaderSnapshot?, session incoming: ReaderSession? = nil) {
        guard document !== newDocument else { return }
        if document != nil || (parkedDocument != nil && parkedDocument !== newDocument) {
            clearDocumentState()
        }
        if let incoming { session = incoming }
        session.renderer = self
        let returning = session.checkpoint
        session.checkpoint = nil
        parkedDocument = nil
        document = newDocument
        PDFAnnotationPersistence.state(for: newDocument)?.onPrepareToClose = { [weak self, weak newDocument] in
            guard let self, let newDocument, self.owns(newDocument) else { return }
            self.prepareForDocumentClose()
        }
        restore(returning?.snapshot ?? snapshot, previousLayout: returning?.layout)
        if let returning {
            selectionController.restore(returning.selection)
            if let search = returning.search {
                searchController = PDFSearchController(pdfView: self, session: search)
            }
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
        overlays.suspend(in: self)
        searchController?.markReaderNavigated()
        searchController?.releaseInactiveCaches()
        releaseTextLayoutCaches()
        stopViewportMovement()
        viewport.persistence.cancel()
    }

    private func clearDocumentState() {
        stopViewportMovement()
        overlays.close(in: self)
        searchController?.clear()
        searchController = nil
        clearSelection()
        selectionController.navigation = nil
        selectionController.saved = nil
        annotations.navigationAnchor = nil
        session.reset()
        parkedDocument = nil
        releaseTextLayoutCaches()
    }

    private func prepareForDocumentClose() {
        guard document != nil || parkedDocument != nil else { return }
        clearDocumentState()
        // PDFKit may keep the view alive for asynchronous page analysis.
        if document != nil { document = nil }
        viewport.persistence.cancel()
    }

    func prepareForDismantle() {
        saveBeforeDismantle?()
        saveBeforeDismantle = nil
        prepareForDocumentClose()
    }
}
