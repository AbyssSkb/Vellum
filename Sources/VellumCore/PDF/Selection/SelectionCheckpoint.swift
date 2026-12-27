import PDFKit

struct SelectionCheckpoint: Equatable, Sendable {
    let current: Item?
    let saved: Item?

    struct Item: Equatable, Sendable {
        private struct Page: Equatable, Sendable {
            let index: Int
            let characterCount: Int
            let ranges: [NSRange]
        }

        private let pages: [Page]
        let navigation: VimTextSelectionNavigationState?

        // A bounding range would silently select intervening columns and gaps.
        // Geometry-only selections cannot be represented and must stay resident.
        @MainActor
        init?(_ selection: PDFSelection, navigation: VimTextSelectionNavigationState?, in document: PDFDocument) {
            let indexed = navigation?.indexedPages ?? 0..<document.pageCount
            guard indexed.lowerBound >= 0, indexed.upperBound <= document.pageCount else { return nil }
            if let anchor = navigation?.anchorCaret, !indexed.contains(anchor.pageIndex) { return nil }
            if let extent = navigation?.extentCaret, !indexed.contains(extent.pageIndex) { return nil }
            var pages: [Page] = []
            for page in selection.pages {
                guard page.document === document else { return nil }
                let index = document.index(for: page)
                guard indexed.contains(index) else { return nil }
                let count = selection.numberOfTextRanges(on: page)
                guard count > 0 else { return nil }
                let length = page.numberOfCharacters
                var ranges: [NSRange] = []
                ranges.reserveCapacity(count)
                for i in 0..<count {
                    let range = selection.range(at: i, on: page)
                    guard range.location >= 0, range.location < length,
                          range.length > 0, range.length <= length - range.location else { return nil }
                    ranges.append(range)
                }
                pages.append(Page(index: index, characterCount: length, ranges: ranges))
            }
            guard !pages.isEmpty else { return nil }
            self.pages = pages
            self.navigation = navigation
        }

        @MainActor
        func selection(in document: PDFDocument) -> PDFSelection? {
            if let indexed = navigation?.indexedPages, indexed.upperBound > document.pageCount { return nil }
            var selection: PDFSelection?
            for entry in pages {
                guard entry.index < document.pageCount, let page = document.page(at: entry.index),
                      page.numberOfCharacters == entry.characterCount else { return nil }
                for range in entry.ranges {
                    guard let fragment = page.selection(for: range) else { return nil }
                    if let selection {
                        selection.add(fragment)
                    } else {
                        selection = fragment
                    }
                }
            }
            return selection
        }
    }
}
