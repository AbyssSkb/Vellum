@preconcurrency import PDFKit

// Pages arrive in two increasing runs: anchor...end, then 0..<anchor. Store only
// ordered UTF-16 ranges. Neither appending a page nor wrapping moves earlier hits.
struct PDFSearchIndex {
    struct Page: Sendable {
        let index: Int
        let ranges: [NSRange]
    }

    private struct Run {
        var pages: [(start: Int, page: Page)] = []
        var count = 0

        mutating func append(_ page: Page) {
            pages.append((count, page))
            count += page.ranges.count
        }

        func lowerBound(where precedes: (Int, Page) -> Bool) -> Int {
            var lower = 0, upper = pages.count
            while lower < upper {
                let mid = (lower + upper) / 2
                let entry = pages[mid]
                if precedes(entry.start, entry.page) { lower = mid + 1 } else { upper = mid }
            }
            return lower
        }
    }

    let anchor: Int
    private var before = Run()
    private var after = Run()

    init(anchor: Int = 0) { self.anchor = anchor }

    var count: Int { before.count + after.count }
    var isEmpty: Bool { count == 0 }
    var indices: Range<Int> { 0..<count }

    mutating func append(_ page: Page) {
        guard !page.ranges.isEmpty else { return }
        if page.index < anchor { before.append(page) } else { after.append(page) }
    }

    subscript(index: Int) -> SearchTextMatch {
        let run = index < before.count ? before : after
        let offset = index < before.count ? index : index - before.count
        let position = run.lowerBound { start, page in start + page.ranges.count <= offset }
        let (start, page) = run.pages[position]
        return SearchTextMatch(pageIndex: page.index, range: page.ranges[offset - start])
    }

    // An empty range gives the insertion point for navigating from a page with no hits.
    func indices(on pageIndex: Int) -> Range<Int> {
        let run = pageIndex < anchor ? before : after
        let base = pageIndex < anchor ? 0 : before.count
        let position = run.lowerBound { _, page in page.index < pageIndex }
        guard position < run.pages.count else { return (base + run.count)..<(base + run.count) }
        let (start, page) = run.pages[position]
        let length = page.index == pageIndex ? page.ranges.count : 0
        return (base + start)..<(base + start + length)
    }

    func index(of match: SearchTextMatch) -> Int? {
        let run = match.pageIndex < anchor ? before : after
        let position = run.lowerBound { _, page in page.index < match.pageIndex }
        guard position < run.pages.count else { return nil }
        let (start, page) = run.pages[position]
        guard page.index == match.pageIndex, let local = page.ranges.firstIndex(of: match.range) else { return nil }
        return (match.pageIndex < anchor ? 0 : before.count) + start + local
    }
}

enum PDFSearchScanner {
    // PDFKit retains extracted text and glyph geometry on the document, even if
    // PDFPage.copy() is used. Drop each independent document after a bounded batch.
    static let batchSize = 16

    static func previewPageScanOrder(pageCount: Int, anchorPageIndex: Int) -> [Int] {
        guard pageCount > 0 else { return [] }
        let anchor = min(max(anchorPageIndex, 0), pageCount - 1)
        var order = [Int]()
        order.reserveCapacity(pageCount)
        order.append(contentsOf: anchor..<pageCount)
        order.append(contentsOf: 0..<anchor)
        return order
    }

    @concurrent
    static func scan(
        _ indices: ArraySlice<Int>, term: String, box: PDFDisplayBox,
        pageCount: Int, source: PDFReadSource
    ) async -> [PDFSearchIndex.Page]? {
        guard !Task.isCancelled else { return nil }
        return source.withDocument { document -> [PDFSearchIndex.Page]? in
            guard document.pageCount == pageCount else { return nil }
            var pages: [PDFSearchIndex.Page] = []
            for index in indices {
                guard !Task.isCancelled, let page = document.page(at: index) else { return nil }
                pages.append(matches(on: page, index: index, term: term, box: box))
            }
            return pages
        } ?? nil
    }

    static func matches(on page: PDFPage, index: Int, term: String, box: PDFDisplayBox) -> PDFSearchIndex.Page {
        autoreleasepool {
            guard let text = page.string else { return PDFSearchIndex.Page(index: index, ranges: []) }
            let matches = SearchTextFinder.matches(in: text, term: term)
            guard !matches.isEmpty else { return PDFSearchIndex.Page(index: index, ranges: []) }
            let geometry = PDFPageDisplayGeometry(page: page, box: box)
            let locations = matches.enumerated().map { order, range in
                let bounds = page.characterBounds(at: range.location)
                return SearchResultLocation(
                    pageIndex: index,
                    boundsInDisplay: bounds.isEmpty ? NSRect(x: 0, y: CGFloat.greatestFiniteMagnitude, width: 1, height: 1)
                        : geometry.rect(forPageRect: bounds),
                    documentOrder: order
                )
            }
            let order = SearchResultLocation.orderedIndices(locations)
            return PDFSearchIndex.Page(index: index, ranges: order.map { matches[$0] })
        }
    }
}
