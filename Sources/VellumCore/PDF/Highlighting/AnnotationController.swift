@preconcurrency import AppKit
import PDFKit

@MainActor
final class AnnotationController {
    var navigationAnchor: (annotation: PDFAnnotation, generation: Int)?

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

    func removeHighlights(for selection: PDFSelection) -> Set<PDFPage> {
        var changedPages = Set<PDFPage>()
        for pageSelection in highlightSelectionBoundsByPage(for: selection) {
            if removeHighlightAnnotations(on: pageSelection.page, intersecting: pageSelection.bounds) {
                changedPages.insert(pageSelection.page)
            }
        }
        return changedPages
    }

    func persist(_ pages: Set<PDFPage>, in reader: VellumPDFView) {
        guard let document = reader.document, let persistence = PDFAnnotationPersistence.state(for: document) else { return }
        var changedPages = IndexSet()
        for page in pages where page.document === document {
            changedPages.insert(document.index(for: page))
        }
        guard !changedPages.isEmpty else { return }
        persistence.save(document, changedPages: changedPages) { [weak appState = reader.appState, weak document] in
            guard let document else { return }
            appState?.resolveAnnotationFailure(for: document)
        }
    }

    @discardableResult
    func removeHighlightAnnotations(on page: PDFPage, intersecting selectionBounds: [NSRect]) -> Bool {
        let highlights = highlightAnnotationsToRemove(on: page, intersecting: selectionBounds)

        for annotation in highlights {
            if let popup = annotation.popup { page.removeAnnotation(popup) }
            page.removeAnnotation(annotation)
        }

        return !highlights.isEmpty
    }

    private func highlightAnnotationsToRemove(on page: PDFPage, intersecting selectionBounds: [NSRect]) -> [PDFAnnotation] {
        // Proximity, color and equal explanations are display hints, not ownership.
        let hits = highlightAnnotations(on: page, intersecting: selectionBounds)
        let groups = Set(hits.compactMap { HighlightAnnotationMetadata.groupID(for: $0)?.nilIfEmpty })
        guard !groups.isEmpty else { return hits }
        let hitIDs = Set(hits.map(ObjectIdentifier.init))
        return page.annotations.filter { annotation in
            guard annotation.type == "Highlight" else { return false }
            if hitIDs.contains(ObjectIdentifier(annotation)) { return true }
            guard let group = HighlightAnnotationMetadata.groupID(for: annotation) else { return false }
            return groups.contains(group)
        }
    }

    func highlightGroupAnnotations(for seed: PDFAnnotation, on page: PDFPage) -> [PDFAnnotation] {
        if let groupID = HighlightAnnotationMetadata.groupID(for: seed) {
            return page.annotations.filter { annotation in
                annotation.type == "Highlight"
                    && HighlightAnnotationMetadata.groupID(for: annotation) == groupID
            }
        }

        if let explanation = AIExplanationAnnotation.answer(in: seed) {
            return explanationAnnotations(matching: explanation, on: page)
        }

        return legacyConnectedHighlightGroup(for: seed, on: page)
    }

    private func legacyConnectedHighlightGroup(for seed: PDFAnnotation, on page: PDFPage) -> [PDFAnnotation] {
        let candidates = page.annotations.filter { annotation in
            annotation.type == "Highlight"
                && HighlightAnnotationMetadata.groupID(for: annotation) == nil
                && AIExplanationAnnotation.answer(in: annotation) == nil
                && HighlightGeometry.colorsMatch(annotation.color, seed.color)
        }
        var result: [PDFAnnotation] = []
        var queue: [PDFAnnotation] = [seed]
        var seen = Set<ObjectIdentifier>()

        while let annotation = queue.popLast() {
            let identifier = ObjectIdentifier(annotation)
            guard seen.insert(identifier).inserted else { continue }
            result.append(annotation)

            for candidate in candidates where !seen.contains(ObjectIdentifier(candidate)) {
                if HighlightGeometry.annotationsAreConnected(annotation, candidate) {
                    queue.append(candidate)
                }
            }
        }

        return result
    }

    func highlightedAnnotations(intersecting selection: PDFSelection) -> [PDFAnnotation] {
        let selectionsByPage = highlightSelectionBoundsByPage(for: selection)
        var seen = Set<ObjectIdentifier>()
        var annotations: [PDFAnnotation] = []

        for pageSelection in selectionsByPage {
            for annotation in highlightAnnotations(on: pageSelection.page, intersecting: pageSelection.bounds) {
                let identifier = ObjectIdentifier(annotation)
                guard seen.insert(identifier).inserted else { continue }
                annotations.append(annotation)
            }
        }

        return annotations
    }

    private func highlightAnnotations(on page: PDFPage, intersecting selectionBounds: [NSRect]) -> [PDFAnnotation] {
        guard !selectionBounds.isEmpty else { return [] }

        return page.annotations.filter { annotation in
            annotation.type == "Highlight"
                && HighlightGeometry.regions(for: annotation).contains { highlightBounds in
                    selectionBounds.contains { selectedBounds in
                        HighlightGeometry.matches(annotationBounds: highlightBounds, selectionBounds: selectedBounds)
                    }
                }
        }
    }

    private struct PageSelectionBounds {
        var page: PDFPage
        var bounds: [NSRect]
    }

    private func highlightSelectionBoundsByPage(for selection: PDFSelection) -> [PageSelectionBounds] {
        let lineSelections = selection.selectionsByLine()
        let selections = lineSelections.isEmpty ? [selection] : lineSelections
        var result: [PageSelectionBounds] = []

        for lineSelection in selections {
            for page in lineSelection.pages {
                guard let bounds = HighlightGeometry.tightBounds(for: lineSelection, on: page) else { continue }

                if let index = result.firstIndex(where: { $0.page === page }) {
                    result[index].bounds.append(bounds)
                } else {
                    result.append(PageSelectionBounds(page: page, bounds: [bounds]))
                }
            }
        }

        return result
    }
}
