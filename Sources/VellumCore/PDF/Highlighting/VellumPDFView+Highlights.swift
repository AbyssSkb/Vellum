@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func vimHighlightSelection(color: NSColor) {
        let usedSearchSelection = currentSelection == nil
        guard let selection = currentSelection ?? searchController?.activeSearchSelection else {
            showNotification(AppUILanguage.saved().text(.noTextToHighlight), kind: .warning)
            return
        }

        let annotations = self.annotations.addHighlightAnnotations(for: selection, color: color, in: self)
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
    }

    func vimDeleteHighlightsForSelection() -> Bool {
        let usedSearchSelection = currentSelection == nil
        guard let selection = currentSelection ?? searchController?.activeSearchSelection else { return false }

        guard annotations.removeHighlights(for: selection, in: self) else {
            showNotification(AppUILanguage.saved().text(.noHighlightsInSelection), kind: .warning)
            return true
        }

        if currentSelection != nil {
            clearSelection()
        }
        if usedSearchSelection {
            searchController?.hideMatchesAfterTextAction()
        }
        return true
    }

    func highlightActiveAISelection() {
        guard let selection = overlays.aiInteraction.activeSelection ?? currentSelection else {
            dismissAIInteractionAndReturnToReader()
            return
        }

        overlays.aiInteraction.cancelRequest()
        let color = appState?.selectedHighlightColor.annotationColor ?? HighlightColor.yellow.annotationColor
        let model = overlays.aiInteraction.activeExplanationModel
        let successfulText = model?.requestStatus == .failed ? nil : model?.text
        let explanation = successfulText?.trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty

        annotations.addHighlightAnnotations(for: selection, color: color, explanation: explanation, in: self)
        clearSelection()
        selectionController.navigation = nil
        dismissAIInteractionAndReturnToReader()
    }
}
