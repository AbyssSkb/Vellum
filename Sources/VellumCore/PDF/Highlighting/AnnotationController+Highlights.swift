@preconcurrency import AppKit
import PDFKit

@MainActor
struct HighlightListItem: Identifiable {
    let id = UUID()
    let annotations: [PDFAnnotation]
    let pageNumbers: [Int]
    let text: String

    var searchableText: String {
        ([text] + pageNumbers.map(String.init)).joined(separator: " ")
    }
}

extension AnnotationController {
    func highlights(in document: PDFDocument, displayBox: PDFDisplayBox) -> [HighlightListItem] {
        var groups: [[PDFAnnotation]] = []
        var groupIndexes: [String: Int] = [:]
        var seen = Set<ObjectIdentifier>()

        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }
            let highlights = page.annotations.filter { $0.type == "Highlight" && $0.shouldDisplay }
            var tagged: [String: [PDFAnnotation]] = [:]
            for annotation in highlights {
                if let id = HighlightAnnotationMetadata.groupID(for: annotation) {
                    tagged[id, default: []].append(annotation)
                }
            }
            for annotation in highlights {
                guard seen.insert(ObjectIdentifier(annotation)).inserted else { continue }
                if let groupID = HighlightAnnotationMetadata.groupID(for: annotation),
                   let group = tagged.removeValue(forKey: groupID) {
                    for member in group { seen.insert(ObjectIdentifier(member)) }
                    if let index = groupIndexes[groupID] {
                        groups[index].append(contentsOf: group)
                    } else {
                        groupIndexes[groupID] = groups.count
                        groups.append(group)
                    }
                } else {
                    let group = highlightGroupAnnotations(for: annotation, on: page).filter(\.shouldDisplay)
                    for member in group { seen.insert(ObjectIdentifier(member)) }
                    groups.append(group)
                }
            }
        }

        return groups.map { annotations in
            let ordered = annotations.sorted { highlightPrecedes($0, $1, in: document, displayBox: displayBox) }
            let pageNumbers = Set(ordered.compactMap { $0.page }.map { document.index(for: $0) + 1 }).sorted()
            let text = selectionForHighlights(ordered)?.string?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return HighlightListItem(annotations: ordered, pageNumbers: pageNumbers, text: text)
        }.sorted {
            guard let lhs = $0.annotations.first, let rhs = $1.annotations.first else { return false }
            return highlightPrecedes(lhs, rhs, in: document, displayBox: displayBox)
        }
    }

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
