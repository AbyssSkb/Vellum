@preconcurrency import AppKit
import PDFKit
extension VellumPDFView {
    func textPageStarts(in document: PDFDocument) -> [Int] {
        if let pages = selectionController.navigation?.indexedPages, pages.upperBound <= document.pageCount {
            return selectionController.cache.pageStarts(in: document, pages: pages)
        }
        let selected = currentSelection?.pages.map { document.index(for: $0) } ?? []
        let pages: Range<Int>
        if let first = selected.min(), let last = selected.max(), last < document.pageCount {
            pages = first..<(last + 1)
        } else {
            pages = 0..<document.pageCount
        }
        return selectionController.cache.pageStarts(in: document, pages: pages)
    }

    func wordForwardOffset(from offset: Int, in document: PDFDocument, pageStarts: [Int]) -> Int {
        wordOffset(from: offset, in: document, pageStarts: pageStarts, motion: .forward)
    }

    func wordBackwardOffset(from offset: Int, in document: PDFDocument, pageStarts: [Int]) -> Int {
        wordOffset(from: offset, in: document, pageStarts: pageStarts, motion: .backward)
    }

    func wordEndOffset(from offset: Int, in document: PDFDocument, pageStarts: [Int]) -> Int {
        wordOffset(from: offset, in: document, pageStarts: pageStarts, motion: .end)
    }

    private func wordOffset(from offset: Int, in document: PDFDocument, pageStarts: [Int],
                            motion: PageLayout.Motion) -> Int {
        let backward = motion == .backward
        let active = backward ? offset - 1 : offset
        let limit = pageStarts.last ?? 0
        guard active >= 0, active < limit,
              var index = pageIndex(containing: active, pageStarts: pageStarts) else { return backward ? 0 : limit }
        while index >= 0, index + 1 < pageStarts.count, pageStarts[index + 1] > 0 {
            if pageStarts[index] != pageStarts[index + 1], let page = document.page(at: index) {
                let layout = selectionController.cache.layout(on: page, box: displayBox)
                if let local = layout.wordOffset(from: offset - pageStarts[index], motion: motion) {
                    return pageStarts[index] + local
                }
            }
            index += backward ? -1 : 1
        }
        return backward ? 0 : limit
    }

    func readingCharacterOffset(from offset: Int, direction: Int, in document: PDFDocument, pageStarts: [Int]) -> Int {
        let active = direction > 0 ? offset : offset - 1
        guard active >= 0, active < (pageStarts.last ?? 0),
              let index = pageIndex(containing: active, pageStarts: pageStarts),
              let page = document.page(at: index) else { return offset + direction }
        let layout = selectionController.cache.layout(on: page, box: displayBox)
        return pageStarts[index] + layout.characterOffset(from: offset - pageStarts[index], direction: direction)
    }

    func isNewlineCharacter(at offset: Int, in text: NSString?) -> Bool {
        TextWordNavigator.isNewlineCharacter(at: offset, in: text)
    }
}
