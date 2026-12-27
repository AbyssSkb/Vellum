@preconcurrency import AppKit
import PDFKit

@MainActor
final class AnnotationController {
    struct Anchor {
        weak var annotation: PDFAnnotation?
        let generation: Int
    }

    var navigationAnchor: Anchor?
    var pendingNavigation: Task<Void, Never>?

    @discardableResult
    func addHighlightAnnotations(
        for selection: PDFSelection, color: NSColor, explanation: String? = nil, in reader: VellumPDFView? = nil
    ) -> [PDFAnnotation] {
        let pages = selection.pages
        guard let document = pages.first?.document, reader == nil || reader?.document === document else { return [] }
        var annotations: [PDFAnnotation] = []
        AnnotationEngine.shared(for: document, reader: reader).edit(on: pages) { edit in
            var seen = Set<ObjectIdentifier>()
            let groupID = UUID().uuidString
            for target in highlightSelectionBoundsByPage(for: selection) {
                for bounds in target.bounds {
                    let existing = highlightAnnotations(on: target.page, intersecting: [bounds])
                    for annotation in existing where seen.insert(ObjectIdentifier(annotation)).inserted {
                        edit.update(annotation) {
                            if annotation.color != color { annotation.color = color }
                            if let explanation { AIExplanationAnnotation.save(explanation, in: annotation) }
                        }
                        annotations.append(annotation)
                    }

                    // Reuse foreign marks and metadata, adding only uncovered portions.
                    let uncovered = HighlightGeometry.uncoveredRegions(
                        in: bounds, coveredBy: existing.flatMap(HighlightGeometry.regions)
                    )
                    for region in uncovered {
                        let annotation = PDFAnnotation(bounds: region, forType: .highlight, withProperties: nil)
                        annotation.color = color
                        annotation.quadrilateralPoints = HighlightGeometry.quadrilateralPoints(for: region)
                        HighlightAnnotationMetadata.setGroupID(groupID, for: annotation)
                        annotation.shouldDisplay = true
                        annotation.shouldPrint = true
                        if let explanation { AIExplanationAnnotation.save(explanation, in: annotation) }
                        edit.add(annotation, to: target.page)
                        seen.insert(ObjectIdentifier(annotation))
                        annotations.append(annotation)
                    }
                }
            }
        }
        return annotations
    }

    func removeHighlights(for selection: PDFSelection, in reader: VellumPDFView) -> Bool {
        guard let document = reader.document else { return false }
        var removed = false
        AnnotationEngine.shared(for: document, reader: reader).edit(on: selection.pages) { edit in
            for target in highlightSelectionBoundsByPage(for: selection) {
                for annotation in highlightAnnotationsToRemove(on: target.page, intersecting: target.bounds) {
                    edit.remove(annotation, from: target.page)
                    removed = true
                }
            }
        }
        return removed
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
