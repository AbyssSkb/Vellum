import PDFKit

enum OutlineReadingMatcher {
    static func item(
        for destination: PDFDestination,
        in items: [PDFOutlineItem],
        preferredID: String? = nil
    ) -> PDFOutlineItem? {
        guard let page = destination.page, let document = page.document,
              let readingPosition = position(of: destination) else { return nil }
        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound else { return nil }
        var match: PDFOutlineItem?
        var best = (-1, CGFloat(-1), -1)
        func visit(_ nodes: [PDFOutlineItem], depth: Int) -> PDFOutlineItem? {
            for item in nodes {
                if let anchor = item.destination, let anchorPage = anchor.page, anchorPage.document === document {
                    if preferredID == item.id, anchorPage === page { return item }
                    let index = document.index(for: anchorPage)
                    if index >= best.0, index <= pageIndex, let y = position(of: anchor),
                       index < pageIndex || y <= readingPosition, (index, y, depth) > best {
                        best = (index, y, depth)
                        match = item
                    }
                }
                if !item.children.isEmpty, let preferred = visit(item.children, depth: depth + 1) {
                    return preferred
                }
            }
            return nil
        }
        return visit(items, depth: 0) ?? match
    }

    private static func position(of destination: PDFDestination) -> CGFloat? {
        guard let page = destination.page else { return nil }
        if destination.point.y == kPDFDestinationUnspecifiedValue { return 0 }
        let geometry = PDFPageDisplayGeometry(page: page, box: .cropBox)
        let point = geometry.point(forPagePoint: destination.point)
        guard point.y.isFinite else { return nil }
        return min(max(0, geometry.bounds.maxY - point.y), geometry.bounds.height)
    }
}
