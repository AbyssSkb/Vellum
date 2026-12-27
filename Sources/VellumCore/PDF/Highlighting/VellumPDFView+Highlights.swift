@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func vimHighlightSelection(color: NSColor) {
        let usedSearchSelection = currentSelection == nil
        guard let selection = currentSelection ?? searchController?.activeSearchSelection else {
            showNotification(AppUILanguage.saved().text(.noTextToHighlight), kind: .warning)
            return
        }

        let annotations = self.annotations.addHighlightAnnotations(for: selection, color: color)
        guard !annotations.isEmpty else {
            showNotification(AppUILanguage.saved().text(.noHighlightableText), kind: .warning)
            return
        }

        if currentSelection != nil {
            clearSelection()
        }
        if usedSearchSelection {
            searchController?.hideMatchesAfterTextAction()
        }
        selectionController.navigation = nil
        needsDisplay = true
        self.annotations.persist(Set(annotations.lazy.compactMap(\.page)), in: self)
    }

    func vimDeleteHighlightsForSelection() -> Bool {
        let usedSearchSelection = currentSelection == nil
        guard let selection = currentSelection ?? searchController?.activeSearchSelection else { return false }

        let changedPages = annotations.removeHighlights(for: selection)

        guard !changedPages.isEmpty else {
            showNotification(AppUILanguage.saved().text(.noHighlightsInSelection), kind: .warning)
            return true
        }

        if currentSelection != nil {
            clearSelection()
        }
        if usedSearchSelection {
            searchController?.hideMatchesAfterTextAction()
        }
        needsDisplay = true
        annotations.persist(changedPages, in: self)
        return true
    }

    func highlightActiveAISelection() {
        guard let selection = overlays.aiInteraction.activeSelection ?? currentSelection else {
            dismissAIInteractionAndReturnToReader()
            return
        }

        overlays.aiInteraction.cancelRequest()
        let color = appState?.selectedHighlightColor.annotationColor ?? HighlightColor.yellow.annotationColor
        let annotations = self.annotations.addHighlightAnnotations(for: selection, color: color)
        let model = overlays.aiInteraction.activeExplanationModel
        let successfulText = model?.requestStatus == .failed ? nil : model?.text
        let explanation = successfulText?.trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty

        if let explanation {
            for annotation in annotations { AIExplanationAnnotation.save(explanation, in: annotation) }
        }

        needsDisplay = true
        self.annotations.persist(Set(annotations.lazy.compactMap(\.page)), in: self)
        clearSelection()
        selectionController.navigation = nil
        dismissAIInteractionAndReturnToReader()
    }
}
