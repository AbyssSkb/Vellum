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
        TextWordNavigator.wordForwardOffset(from: offset, length: pageStarts.last ?? 0) {
            characterClass(at: $0, in: document, pageStarts: pageStarts)
        }
    }

    func wordBackwardOffset(from offset: Int, in document: PDFDocument, pageStarts: [Int]) -> Int {
        TextWordNavigator.wordBackwardOffset(from: offset, length: pageStarts.last ?? 0) {
            characterClass(at: $0, in: document, pageStarts: pageStarts)
        }
    }

    func wordEndOffset(from offset: Int, in document: PDFDocument, pageStarts: [Int]) -> Int {
        TextWordNavigator.wordEndOffset(from: offset, length: pageStarts.last ?? 0) {
            characterClass(at: $0, in: document, pageStarts: pageStarts)
        }
    }

    func characterClass(at offset: Int, in text: NSString) -> VimTextCharacterClass {
        TextWordNavigator.characterClass(at: offset, in: text)
    }

    private func characterClass(at offset: Int, in document: PDFDocument, pageStarts: [Int]) -> VimTextCharacterClass {
        guard let pageIndex = pageIndex(containing: offset, pageStarts: pageStarts),
              let page = document.page(at: pageIndex),
              let text = selectionController.cache.text(on: page, in: document) else { return .punctuation }
        return TextWordNavigator.characterClass(at: offset - pageStarts[pageIndex], in: text)
    }

    func isNewlineCharacter(at offset: Int, in text: NSString?) -> Bool {
        TextWordNavigator.isNewlineCharacter(at: offset, in: text)
    }
}
