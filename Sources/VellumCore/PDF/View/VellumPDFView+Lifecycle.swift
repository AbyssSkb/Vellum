import PDFKit

extension VellumPDFView {
    func displayDocument(_ newDocument: PDFDocument, restoring snapshot: ReaderSnapshot?, isActive: Bool) {
        if document === newDocument {
            if isActive, let pendingActivationSnapshot {
                restore(pendingActivationSnapshot)
                self.pendingActivationSnapshot = nil
            }
            return
        }

        if document != nil {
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

        document = newDocument
        PDFAnnotationPersistence.state(for: newDocument)?.onPrepareToClose = { [weak self, weak newDocument] in
            guard let self, let newDocument, self.document === newDocument else { return }
            self.prepareForDocumentClose()
        }
        if isActive {
            restore(snapshot)
            pendingActivationSnapshot = nil
        } else {
            pendingActivationSnapshot = snapshot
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
