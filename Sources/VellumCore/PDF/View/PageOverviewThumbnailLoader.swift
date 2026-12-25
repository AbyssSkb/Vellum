@preconcurrency import AppKit
@preconcurrency import PDFKit

@MainActor
final class PageOverviewThumbnailLoader {
    private struct Highlight: Equatable {
        let bounds: CGRect
        let color: NSColor
        let points: [NSValue]?
        let contents: String?
        let displayed: Bool
    }

    // Cache only value metadata, not PDFKit pages or annotations with links back to the reader.
    private struct Revision: Equatable {
        let rotation: Int
        let mediaBounds: CGRect
        let cropBounds: CGRect
        let highlights: [Highlight]
        let popups: [PDFPopupSnapshot]

        init(page: PDFPage) {
            rotation = page.rotation
            mediaBounds = page.bounds(for: .mediaBox)
            cropBounds = page.bounds(for: .cropBox)
            highlights = page.annotations.compactMap {
                guard $0.type == "Highlight" else { return nil }
                return Highlight(bounds: $0.bounds, color: $0.color, points: $0.quadrilateralPoints,
                                 contents: $0.contents, displayed: $0.shouldDisplay)
            }
            popups = PDFPopupSnapshot.capture(from: page)
        }

        static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.rotation == rhs.rotation && lhs.mediaBounds == rhs.mediaBounds && lhs.cropBounds == rhs.cropBounds
                && lhs.highlights == rhs.highlights && lhs.popups.elementsEqual(rhs.popups) {
                    $0.bounds == $1.bounds && $0.isOpen == $1.isOpen
                }
        }
    }

    private enum Source {
        case verifiedFile
        case page(Data)
        case unlocked(PDFDocument)
    }

    // Main owns the request until submission, then only the serial worker touches its
    // detached PDFKit objects. Delivery hands the raster (not its source) back to main.
    private final class Request: @unchecked Sendable {
        let index: Int
        let pixelSize: NSSize
        let revision: Revision
        var source: Source?
        var highlights: [PDFAnnotation]
        var image: NSImage?
        var needsPageSnapshot = false
        var operation: BlockOperation?

        init(index: Int, pixelSize: NSSize, revision: Revision, source: Source, page: PDFPage) {
            self.index = index
            self.pixelSize = pixelSize
            self.revision = revision
            self.source = source
            highlights = page.annotations.compactMap {
                guard $0.type == "Highlight", let copy = $0.copy() as? PDFAnnotation else { return nil }
                copy.page = nil
                return copy
            }
        }

        func render(file: PDFDocument?, using renderer: (PDFPage, NSSize) -> NSImage?) {
            defer { source = nil; highlights.removeAll() }
            let document: PDFDocument?
            let pageIndex: Int
            switch source {
            case .verifiedFile: document = file; pageIndex = index
            case .page(let data): document = PDFDocument(data: data); pageIndex = 0
            case .unlocked(let copy): document = copy; pageIndex = index
            case nil: return
            }
            guard let document, let page = document.page(at: pageIndex),
                  highlights.count == revision.highlights.count,
                  PDFPopupSnapshot.restore(revision.popups, to: page) else {
                if case .verifiedFile = source { needsPageSnapshot = true }
                return
            }
            if page.bounds(for: .mediaBox) != revision.mediaBounds {
                page.setBounds(revision.mediaBounds, for: .mediaBox)
            }
            if page.bounds(for: .cropBox) != revision.cropBounds {
                page.setBounds(revision.cropBounds, for: .cropBox)
            }
            if page.rotation != revision.rotation { page.rotation = revision.rotation }
            for annotation in page.annotations where annotation.type == "Highlight" {
                page.removeAnnotation(annotation)
            }
            for highlight in highlights { page.addAnnotation(highlight) }
            guard operation?.isCancelled == false else { return }
            image = withExtendedLifetime(document) { renderer(page, pixelSize) }
        }
    }

    // Queued blocks, including pending main-queue deliveries, must not retain obsolete
    // page snapshots or bitmaps when navigation outruns rendering.
    private struct Ticket: Sendable {
        weak var request: Request?
    }

    private static let worker = OperationQueue()
    private let queue: OperationQueue
    private let render: @Sendable (PDFPage, NSSize) -> NSImage?
    private weak var document: PDFDocument?
    private var selectedIndex = 0
    private static let neighborEdge: CGFloat = 2048
    private var pending: [Int: Request] = [:]
    private var cache: [Int: (revision: Revision, size: NSSize)] = [:]
    private(set) var images: [Int: NSImage] = [:]
    private(set) var failedIndexes: Set<Int> = []

    init(
        queue: OperationQueue? = nil,
        render: @escaping @Sendable (PDFPage, NSSize) -> NSImage? = { page, size in
            let thumbnail = page.thumbnail(of: size, for: .cropBox)
            guard let bitmap = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            // Materialize the requested pixels: PDFKit's snapshot representation can
            // advertise a 2x size while scaling a lower-resolution raster during drawing.
            let image = NSImage(size: thumbnail.size)
            image.addRepresentation(NSBitmapImageRep(cgImage: bitmap))
            return image
        }
    ) {
        self.queue = queue ?? Self.worker
        self.render = render
        self.queue.maxConcurrentOperationCount = 1
        self.queue.qualityOfService = .userInitiated
    }

    deinit {
        for request in pending.values { request.operation?.cancel() }
    }

    func update(
        document: PDFDocument,
        pageIndexes: [Int],
        selectedIndex: Int,
        maximumPixelSize: NSSize,
        selectedMaximumPixelSize: NSSize? = nil,
        didLoad: @escaping @MainActor @Sendable () -> Void
    ) {
        cancelPending()
        if self.document !== document {
            images.removeAll()
            cache.removeAll()
            self.document = document
        }
        self.selectedIndex = selectedIndex
        let neighborWidth = min(maximumPixelSize.width, Self.neighborEdge)
        let neighborHeight = min(maximumPixelSize.height, Self.neighborEdge)
        for (index, entry) in cache where index != selectedIndex {
            if abs(index - selectedIndex) > 4 || entry.size.width > neighborWidth + 1
                || entry.size.height > neighborHeight + 1 {
                evict(index)
            }
        }

        // Never establish a baseline at preview time: an unregistered document may
        // already differ from its URL. Only a verified, pinned read can use the disk.
        let file = !document.isEncrypted && document.documentURL != nil
            ? PDFAnnotationPersistence.existing(for: document) : nil
        var unlocked: PDFDocument?
        var tickets: [Ticket] = []
        for index in pageIndexes where abs(index - selectedIndex) <= 4 && pending[index] == nil {
            let selected = index == selectedIndex
            let maximum = selected ? selectedMaximumPixelSize ?? maximumPixelSize : maximumPixelSize
            guard let page = document.page(at: index),
                  let size = Self.pixelSize(for: page, maximum: maximum, selected: selected) else {
                evict(index)
                failedIndexes.insert(index)
                continue
            }
            let revision = Revision(page: page)
            if let cached = cache[index] {
                if cached.revision != revision { evict(index) }
                else if cached.size.width + 1 >= size.width, cached.size.height + 1 >= size.height { continue }
            }
            let source: Source?
            if document.isEncrypted {
                if unlocked == nil, !document.isLocked { unlocked = document.copy() as? PDFDocument }
                source = unlocked.map(Source.unlocked)
            } else if file != nil {
                source = .verifiedFile
            } else {
                source = autoreleasepool { page.dataRepresentation.map(Source.page) }
            }
            guard let source else {
                if images[index] == nil { failedIndexes.insert(index) }
                continue
            }
            let request = Request(index: index, pixelSize: size, revision: revision, source: source, page: page)
            pending[index] = request
            tickets.append(Ticket(request: request))
        }
        if !tickets.isEmpty { enqueue(tickets, file: file, didLoad: didLoad) }
        if !failedIndexes.isEmpty { didLoad() }
    }

    private func enqueue(_ tickets: [Ticket], file: PDFAnnotationPersistence?,
                         didLoad: @escaping @MainActor @Sendable () -> Void) {
        let operation = BlockOperation()
        for ticket in tickets { ticket.request?.operation = operation }
        let renderer = render
        let renderPages: @Sendable (PDFDocument?) -> Void = { [weak self, weak operation] document in
            for ticket in tickets {
                guard operation?.isCancelled == false, let request = ticket.request else { return }
                autoreleasepool { request.render(file: document, using: renderer) }
                guard operation?.isCancelled == false else { return }
                DispatchQueue.main.async { [weak self, weak request] in
                    guard let self, let request, self.pending[request.index] === request else { return }
                    self.finish(request, didLoad: didLoad)
                }
            }
        }
        operation.addExecutionBlock { [weak operation] in
            guard operation?.isCancelled == false else { return }
            autoreleasepool {
                if let file, file.withVerifiedReadDocument({ renderPages($0) }) != nil { return }
                renderPages(nil)
            }
        }
        queue.addOperation(operation)
    }

    private func finish(_ request: Request, didLoad: @escaping @MainActor @Sendable () -> Void) {
        let index = request.index
        pending.removeValue(forKey: index)
        if let image = request.image {
            images[index] = image
            cache[index] = (request.revision, Self.pixelSize(of: image))
            trimDistantRasters()
        } else if request.needsPageSnapshot, let page = document?.page(at: index),
                  let data = autoreleasepool(invoking: { page.dataRepresentation }) {
            // Missing/replaced source or mismatched native popups: use only this open page.
            let fallback = Request(index: index, pixelSize: request.pixelSize, revision: Revision(page: page),
                                   source: .page(data), page: page)
            pending[index] = fallback
            enqueue([Ticket(request: fallback)], file: nil, didLoad: didLoad)
            return
        } else if images[index] == nil {
            failedIndexes.insert(index)
        }
        didLoad()
    }

    private func trimDistantRasters() {
        // One 4096² selection plus two 2048² neighbors: ~96 MiB of RGBA at most.
        // Small thumbnails may keep the wider nine-page navigation window.
        guard cache.count > 3 else { return }
        var pixels = cache.values.reduce(CGFloat.zero) { $0 + $1.size.width * $1.size.height }
        while pixels > 24 * 1024 * 1024, cache.count > 3 {
            guard let farthest = cache.max(by: {
                abs($0.key - selectedIndex) < abs($1.key - selectedIndex)
            }) else { break }
            pixels -= farthest.value.size.width * farthest.value.size.height
            evict(farthest.key)
        }
    }

    private func evict(_ index: Int) {
        images.removeValue(forKey: index)
        cache.removeValue(forKey: index)
    }

    private func cancelPending() {
        for request in pending.values { request.operation?.cancel() }
        pending.removeAll()
        failedIndexes.removeAll()
    }

    func cancel() {
        cancelPending()
        images.removeAll()
        cache.removeAll()
        document = nil
    }

    private static func pixelSize(for page: PDFPage, maximum: NSSize, selected: Bool) -> NSSize? {
        let size = PDFPageDisplayGeometry(page: page, box: .cropBox).bounds.size
        guard size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite,
              maximum.width > 0, maximum.height > 0 else { return nil }
        // A zoomed reader or an oversized display must not allocate unbounded rasters.
        let edge: CGFloat = selected ? 4096 : neighborEdge
        let scale = min(min(maximum.width, edge) / size.width, min(maximum.height, edge) / size.height)
        return NSSize(width: ceil(size.width * scale), height: ceil(size.height * scale))
    }

    private static func pixelSize(of image: NSImage) -> NSSize {
        let representations = image.representations
        guard !representations.isEmpty else { return image.size }
        return representations.reduce(.zero) { size, rep in
            NSSize(width: max(size.width, CGFloat(rep.pixelsWide)), height: max(size.height, CGFloat(rep.pixelsHigh)))
        }
    }
}
