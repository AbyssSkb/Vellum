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
        persistAnnotationsIfPossible(on: Set(annotations.lazy.compactMap(\.page)))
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

        var changedPages = Set<PDFPage>()
        for pageSelection in highlightSelectionBoundsByPage(for: selection) {
            if removeHighlightAnnotations(on: pageSelection.page, intersecting: pageSelection.bounds) {
                changedPages.insert(pageSelection.page)
            }
        }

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
        persistAnnotationsIfPossible(on: changedPages)
        return true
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
            for annotation in annotations { AIExplanationAnnotation.save(explanation, in: annotation) }
        }

        needsDisplay = true
        persistAnnotationsIfPossible(on: Set(annotations.lazy.compactMap(\.page)))
        dismissAIInteractionAndReturnToReader()
    }
}
