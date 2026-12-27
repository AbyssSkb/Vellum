@preconcurrency import AppKit
import PDFKit

struct HighlightListItem: Identifiable {
    struct Member {
        let id: UUID
        let bounds: CGRect
    }

    struct Location {
        let pageIndex: Int
        let members: [Member]
    }

    let id: UUID
    let text: String
    let pageNumbers: [Int]
    let note: String
    let explanation: String
    let colors: Set<HighlightColor>
    let bounds: CGRect
    let searchableText: String
    let locations: [Location]

    @MainActor
    func resolve(in document: PDFDocument) -> [PDFAnnotation]? {
        var resolved: [PDFAnnotation] = []
        for location in locations {
            guard location.pageIndex < document.pageCount, let page = document.page(at: location.pageIndex) else { return nil }
            if location.members.count == 1 {
                let member = location.members[0]
                guard let annotation = page.annotations.first(where: {
                    $0.type == "Highlight" && $0.shouldDisplay && $0.bounds == member.bounds
                        && $0.page === page && AnnotationIdentity.id(of: $0) == member.id
                }) else { return nil }
                resolved.append(annotation)
                continue
            }
            var highlights: [UUID: PDFAnnotation] = [:]
            for annotation in page.annotations where annotation.type == "Highlight" && annotation.shouldDisplay {
                highlights[AnnotationIdentity.id(of: annotation)] = annotation
            }
            for member in location.members {
                guard let annotation = highlights[member.id], annotation.page === page,
                      annotation.bounds == member.bounds else { return nil }
                resolved.append(annotation)
            }
        }
        return resolved
    }
}

extension AnnotationController {
    func noteTarget(for currentSelection: PDFSelection, in document: PDFDocument, displayBox: PDFDisplayBox) -> PDFAnnotation? {
        let hits = highlightedAnnotations(intersecting: currentSelection).filter(\.shouldDisplay)
        guard let first = hits.first, first.page?.document === document else { return nil }
        if hits.count == 1 { return first }

        // A selection may span several lines of one Vellum highlight. Never infer
        // ownership from proximity, color or a shared AI answer.
        guard let group = HighlightAnnotationMetadata.groupID(for: first), !group.isEmpty,
              hits.allSatisfy({ $0.page?.document === document && HighlightAnnotationMetadata.groupID(for: $0) == group })
        else { return nil }
        return hits.min { highlightPrecedes($0, $1, in: document, displayBox: displayBox) }
    }

    func selectionForHighlights(_ annotations: [PDFAnnotation]) -> PDFSelection? {
        let selections = annotations.flatMap { annotation -> [PDFSelection] in
            guard let page = annotation.page else { return [] }
            return HighlightGeometry.regions(for: annotation).compactMap { bounds in
                guard let selection = page.selection(for: bounds),
                      selection.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else { return nil }
                return selection
            }
        }
        guard let selection = selections.first?.copy() as? PDFSelection else { return nil }
        for remaining in selections.dropFirst() { selection.add(remaining) }
        return selection
    }

    private func highlightPrecedes(_ lhs: PDFAnnotation, _ rhs: PDFAnnotation, in document: PDFDocument, displayBox: PDFDisplayBox) -> Bool {
        guard let lhsPage = lhs.page, let rhsPage = rhs.page else { return false }
        let lhsIndex = document.index(for: lhsPage)
        let rhsIndex = document.index(for: rhsPage)
        if lhsIndex != rhsIndex { return lhsIndex < rhsIndex }
        let geometry = PDFPageDisplayGeometry(page: lhsPage, box: displayBox)
        let lhsBounds = geometry.rect(forPageRect: HighlightGeometry.regions(for: lhs).first ?? lhs.bounds)
        let rhsBounds = geometry.rect(forPageRect: HighlightGeometry.regions(for: rhs).first ?? rhs.bounds)
        if lhsBounds.maxY != rhsBounds.maxY { return lhsBounds.maxY > rhsBounds.maxY }
        if lhsBounds.minX != rhsBounds.minX { return lhsBounds.minX < rhsBounds.minX }
        return (lhsPage.annotations.firstIndex { $0 === lhs } ?? 0)
            < (rhsPage.annotations.firstIndex { $0 === rhs } ?? 0)
    }
}
