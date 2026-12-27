import PDFKit

@MainActor
final class PageLayoutEngine {
    private weak var document: PDFDocument?
    private var pageCount = 0
    private(set) var indexedPages = 0..<0
    private var starts: [Int] = []
    private var lengths: [Int: Int] = [:]
    // Never key on a PDFPage: NSCache retains its keys, including the native
    // text layout, and that can keep an evicted tab's backing file alive.
    private let pages = NSCache<NSNumber, Entry>()

    init() {
        pages.countLimit = 12
        pages.totalCostLimit = 8 * 1024 * 1024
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
        let count = autoreleasepool { document.page(at: index)?.numberOfCharacters ?? 0 }
        if lengths.count >= 512 { lengths.removeAll(keepingCapacity: true) }
        lengths[index] = count
        return count
    }

    func text(on page: PDFPage, in document: PDFDocument) -> NSString? {
        prepare(document)
        return entry(on: page, index: document.index(for: page)).text
    }

    func layout(on page: PDFPage, box: PDFDisplayBox = .cropBox) -> PageLayout {
        let index: Int
        if let document = page.document {
            prepare(document)
            index = document.index(for: page)
        } else {
            index = NSNotFound
        }
        var snapshot = entry(on: page, index: index)
        if let value = snapshot.layout {
            if value.characterCount != page.numberOfCharacters {
                pages.removeObject(forKey: NSNumber(value: index))
                snapshot = entry(on: page, index: index)
                lengths[index] = nil
                starts.removeAll()
            } else if value.box == box, value.bounds == page.bounds(for: box), value.rotation == page.rotation {
                return value
            }
        }
        let layout = autoreleasepool {
            PageLayout(page: page, index: index, box: box, text: snapshot.text ?? "")
        }
        snapshot.layout = layout
        return layout
    }

    private func entry(on page: PDFPage, index: Int) -> Entry {
        let key = NSNumber(value: index)
        if let cached = pages.object(forKey: key), cached.identity == ObjectIdentifier(page) {
            return cached
        }
        let entry = Entry(page: page)
        // Account for lazy glyphs, display projection, words and line metadata,
        // not just the UTF-16 buffer. A single giant page is not retained.
        let cost = max(1, entry.text?.length ?? 0) * 256
        if index != NSNotFound, cost <= pages.totalCostLimit {
            pages.setObject(entry, forKey: key, cost: cost)
        }
        return entry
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
        pages.removeAllObjects()
    }

    private final class Entry {
        let identity: ObjectIdentifier
        let text: NSString?
        var layout: PageLayout?

        init(page: PDFPage) {
            identity = ObjectIdentifier(page)
            text = page.string as NSString?
        }
    }
}
