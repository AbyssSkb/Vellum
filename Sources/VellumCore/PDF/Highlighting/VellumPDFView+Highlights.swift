@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func vimHighlightSelection(color: NSColor) {
        let usedSearchSelection = currentSelection == nil
        guard let selection = currentSelection ?? searchController?.activeSearchSelection else {
            showNotification(AppUILanguage.saved().text(.noTextToHighlight), kind: .warning)
            return
        }

        let annotations = addHighlightAnnotations(for: selection, color: color)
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
        textSelectionNavigationState = nil
        needsDisplay = true
        persistAnnotationsIfPossible()
    }

    @discardableResult
    func addHighlightAnnotations(for selection: PDFSelection, color: NSColor) -> [PDFAnnotation] {
        let lineSelections = selection.selectionsByLine()
        let selections = lineSelections.isEmpty ? [selection] : lineSelections
        var annotations: [PDFAnnotation] = []
        var seen = Set<ObjectIdentifier>()
        let groupID = UUID().uuidString

        for lineSelection in selections {
            for page in lineSelection.pages {
                guard let bounds = HighlightGeometry.tightBounds(for: lineSelection, on: page) else { continue }

                let existing = highlightAnnotations(on: page, intersecting: [bounds])
                for annotation in existing {
                    annotation.color = color
                    if seen.insert(ObjectIdentifier(annotation)).inserted {
                        annotations.append(annotation)
                    }
                }

                // Keep existing annotation objects and their notes, authors, and custom metadata.
                let uncovered = HighlightGeometry.uncoveredRegions(
                    in: bounds,
                    coveredBy: existing.flatMap(HighlightGeometry.regions)
                )
                for region in uncovered {
                    let annotation = PDFAnnotation(bounds: region, forType: .highlight, withProperties: nil)
                    annotation.color = color
                    annotation.quadrilateralPoints = HighlightGeometry.quadrilateralPoints(for: region)
                    HighlightAnnotationMetadata.setGroupID(groupID, for: annotation)
                    annotation.shouldDisplay = true
                    annotation.shouldPrint = true
                    page.addAnnotation(annotation)
                    annotations.append(annotation)
                }
            }
        }

        return annotations
    }

    func vimDeleteHighlightsForSelection() -> Bool {
        let usedSearchSelection = currentSelection == nil
        guard let selection = currentSelection ?? searchController?.activeSearchSelection else { return false }

        let selectionsByPage = highlightSelectionBoundsByPage(for: selection)
        var didRemoveHighlight = false

        for pageSelection in selectionsByPage {
            didRemoveHighlight = removeHighlightAnnotations(
                on: pageSelection.page,
                intersecting: pageSelection.bounds
            ) || didRemoveHighlight
        }

        guard didRemoveHighlight else {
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
        persistAnnotationsIfPossible()
        return true
    }

    func saveExplanation(_ explanation: String, to annotations: [PDFAnnotation], in document: PDFDocument?) {
        let attached = annotations.filter { annotation in
            annotation.page?.document === document
                && annotation.page?.annotations.contains(where: { $0 === annotation }) == true
        }
        guard !attached.isEmpty else { return }
        writeExplanation(explanation, to: attached)
        needsDisplay = true
        persistAnnotationsIfPossible()
    }

    private func writeExplanation(_ explanation: String, to annotations: [PDFAnnotation]) {
        for annotation in annotations {
            annotation.contents = AIExplanationAnnotation.encode(explanation)
            annotation.userName = "Vellum AI"
            annotation.modificationDate = Date()
        }
    }

    func highlightActiveAISelection() {
        guard let selection = aiInteraction.activeSelection ?? currentSelection else {
            dismissAIInteractionAndReturnToReader()
            return
        }

        aiInteraction.cancelRequest()
        let color = appState?.selectedHighlightColor.annotationColor ?? HighlightColor.yellow.annotationColor
        let annotations = addHighlightAnnotations(for: selection, color: color)
        let model = aiInteraction.activeExplanationModel
        let successfulText = model?.requestStatus == .failed ? nil : model?.text
        let explanation = successfulText?.trimmingCharacters(in: .whitespacesAndNewlines)
            .nilIfEmpty

        if let explanation {
            writeExplanation(explanation, to: annotations)
        }

        needsDisplay = true
        persistAnnotationsIfPossible()
        dismissAIInteractionAndReturnToReader()
    }
}
