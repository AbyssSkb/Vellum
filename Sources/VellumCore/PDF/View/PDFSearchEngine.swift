@preconcurrency import PDFKit

// A binding to a live document is deliberately shorter-lived than SearchSession.
// Only the scanner's independent read source may cross a suspension point.
@MainActor
final class PDFSearchEngine {
    var session: SearchSession
    private(set) weak var document: PDFDocument?
    private(set) var generation = 0
    private var task: Task<Void, Never>?
    private var debouncing = false

    init(session: SearchSession, document: PDFDocument?) {
        self.session = session
        self.document = document
    }

    func cancel() {
        generation += 1
        task?.cancel()
        task = nil
        debouncing = false
    }

    func clear() {
        cancel()
        document = nil
        session = SearchSession()
    }

    func update(query: String, anchor: SearchAnchor? = nil, in controller: PDFSearchController) {
        cancel()
        document = controller.document
        session.update(query: query, anchor: anchor)
        controller.resetProjection()
        if session.isSearchPending { start(in: controller, debounce: anchor == nil) }
    }

    func resume(in controller: PDFSearchController) {
        document = controller.document
        if session.isSearchPending { start(in: controller) }
    }

    func commit(in controller: PDFSearchController) -> SearchSession.Update {
        prepareForCommand(in: controller)
        return session.commit()
    }

    func move(_ direction: SearchResultNavigator.Direction, count: Int, in controller: PDFSearchController) -> SearchSession.Update {
        prepareForCommand(in: controller)
        let update = session.move(direction, count: count) { controller.anchorGeometry($0, initialAnchor: $1) }
        if session.isSearchPending && task == nil { start(in: controller) }
        return update
    }

    private func prepareForCommand(in controller: PDFSearchController) {
        if document !== controller.document {
            // Only an explicit recreation can reuse ranges on a new document.
            cancel()
            document = controller.document
            session.update(query: session.query)
            controller.resetProjection()
        }
        if debouncing { cancel() }
        if session.isSearchPending && task == nil { start(in: controller) }
    }

    private func start(in controller: PDFSearchController, debounce: Bool = false) {
        guard let document else { return }
        debouncing = debounce
        let generation = self.generation
        task = Task { @MainActor [weak self, weak controller, weak document] in
            if debounce { try? await Task.sleep(for: .milliseconds(160)) }
            guard let self, !Task.isCancelled, self.generation == generation,
                  let pageCount = document?.pageCount, controller?.document === document,
                  let box = controller?.displayBox else { return }
            self.debouncing = false
            let term = self.session.term
            var cursor = self.session.scannedPageCount
            if cursor == 0 {
                let anchor = self.session.initialAnchor ?? controller?.currentSearchAnchor()
                self.session.startScan(at: anchor?.pageIndex ?? 0)
            }
            let order = PDFSearchScanner.previewPageScanOrder(
                pageCount: pageCount, anchorPageIndex: self.session.results.anchor
            )
            var source = document.flatMap { PDFReadSource.existing(for: $0) }
            var batch: [PDFSearchIndex.Page] = []
            var lastPublish = Date.distantPast
            repeat {
                guard !Task.isCancelled, self.generation == generation,
                      document != nil, controller?.document === document else { return }
                if cursor > 0, cursor < pageCount, let reader = source {
                    let end = min(cursor + PDFSearchScanner.batchSize, pageCount)
                    let pages = await PDFSearchScanner.scan(
                        order[cursor..<end], term: term, box: box, pageCount: pageCount, source: reader
                    )
                    guard !Task.isCancelled, self.generation == generation,
                          document != nil, controller?.document === document else { return }
                    guard let pages else {
                        source = nil
                        continue
                    }
                    batch.append(contentsOf: pages)
                    cursor = end
                } else if cursor < pageCount {
                    // Publish the reading page immediately; yield between live pages.
                    let index = order[cursor]
                    if let page = document?.page(at: index) {
                        batch.append(PDFSearchScanner.matches(on: page, index: index, term: term, box: box))
                    }
                    cursor += 1
                }

                let complete = cursor >= pageCount
                if complete || cursor == 1 || Date().timeIntervalSince(lastPublish) > 0.035 {
                    guard let controller, self.generation == generation, controller.document === document else { return }
                    if complete { self.task = nil }
                    let update = self.session.publish(batch, through: cursor, complete: complete) {
                        controller.anchorGeometry($0, initialAnchor: $1)
                    }
                    controller.publish(batch, update: update)
                    batch.removeAll(keepingCapacity: true)
                    lastPublish = Date()
                }
                if !complete { await Task.yield() }
            } while cursor < pageCount
        }
    }
}
