import PDFKit

@MainActor
final class PDFTextSelectionCache {
    private weak var document: PDFDocument?
    private var pageCount = 0
    private(set) var indexedPages = 0..<0
    private var starts: [Int] = []
    private var lengths: [Int: Int] = [:]
    private let pageTexts = NSCache<PDFPage, NSString>()
    private let lines = NSCache<NSNumber, CachedLines>()

    init() {
        pageTexts.countLimit = 12
        pageTexts.totalCostLimit = 1 << 20
        lines.countLimit = 12
        lines.totalCostLimit = 8 * 1024 * 1024
    }

    // Even numberOfCharacters can make PDFKit keep a page's complete text layout.
    // Offsets start at the first selected page. Leading zeros keep PDF page indices
    // usable without extracting any text from preceding pages.
    func pageStarts(in document: PDFDocument, pages: Range<Int>) -> [Int] {
        prepare(document)
        if indexedPages == pages, !starts.isEmpty { return starts }
        var result = Array(repeating: 0, count: pages.upperBound + 1)
        for index in pages {
            result[index + 1] = result[index] + length(of: index, in: document)
        }
        starts = result
        indexedPages = pages
        return result
    }

    func extending(_ pages: Range<Int>, direction: Int, in document: PDFDocument) -> Range<Int>? {
        var index = direction > 0 ? pages.upperBound : pages.lowerBound - 1
        while (0..<document.pageCount).contains(index) {
            if length(of: index, in: document) > 0 {
                return direction > 0 ? pages.lowerBound..<(index + 1) : index..<pages.upperBound
            }
            index += direction
        }
        return nil
    }

    private func length(of index: Int, in document: PDFDocument) -> Int {
        if let count = lengths[index] { return count }
        let count = document.page(at: index)?.numberOfCharacters ?? 0
        lengths[index] = count
        return count
    }

    func text(on page: PDFPage, in document: PDFDocument) -> NSString? {
        prepare(document)
        if let text = pageTexts.object(forKey: page) { return text }
        guard let text = page.string as NSString? else { return nil }
        pageTexts.setObject(text, forKey: page, cost: text.length * 2)
        return text
    }

    func visualLines(
        on page: PDFPage,
        in document: PDFDocument,
        pageIndex: Int,
        pageStart: Int,
        box: PDFDisplayBox,
        build: () -> [VisualLine]
    ) -> [VisualLine] {
        prepare(document)
        let key = NSNumber(value: pageIndex)
        let characterCount = page.numberOfCharacters
        let bounds = page.bounds(for: box)
        if let cached = lines.object(forKey: key),
           cached.page === page,
           cached.pageStart == pageStart,
           cached.characterCount == characterCount,
           cached.rotation == page.rotation,
           cached.box == box,
           cached.bounds == bounds {
            return cached.value
        }
        let value = autoreleasepool(invoking: build)
        lines.setObject(CachedLines(
            page: page, pageStart: pageStart, characterCount: characterCount,
            box: box, bounds: bounds, value: value
        ), forKey: key, cost: value.reduce(0) { $0 + $1.characters.count * 64 })
        return value
    }

    private func prepare(_ document: PDFDocument) {
        guard self.document !== document || pageCount != document.pageCount else { return }
        clear()
        self.document = document
        pageCount = document.pageCount
    }

    func clear() {
        document = nil
        indexedPages = 0..<0
        starts.removeAll()
        lengths.removeAll()
        pageTexts.removeAllObjects()
        lines.removeAllObjects()
    }

    private final class CachedLines {
        weak var page: PDFPage?
        let pageStart: Int
        let characterCount: Int
        let rotation: Int
        let box: PDFDisplayBox
        let bounds: CGRect
        let value: [VisualLine]

        init(page: PDFPage, pageStart: Int, characterCount: Int, box: PDFDisplayBox, bounds: CGRect, value: [VisualLine]) {
            self.page = page
            self.pageStart = pageStart
            self.characterCount = characterCount
            rotation = page.rotation
            self.box = box
            self.bounds = bounds
            self.value = value
        }
    }
}
