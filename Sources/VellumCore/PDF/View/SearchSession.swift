import Foundation

// The portable part of a search. Even a partially published index can outlive
// its renderer: the scan cursor advances only when its ranges are published.
struct SearchSession {
    enum Jump { case preview, committed }

    struct Update {
        var commit = false
        var jump: Jump?
    }

    // Request tight display bounds only when navigation needs to resolve an
    // anchor. The projection is never stored in the session.
    typealias Geometry = (PDFSearchIndex, SearchAnchor?) -> (SearchAnchor, [SearchResultLocation])

    private enum Phase { case idle, pending, complete }
    private var phase = Phase.idle
    private(set) var query = ""
    private(set) var term = ""
    private(set) var results = PDFSearchIndex()
    private(set) var scannedPageCount = 0
    private(set) var activeIndex: Int?
    private(set) var isPresented = false
    private(set) var initialAnchor: SearchAnchor?
    private(set) var shouldAnchorNextMove = false
    private var pendingMoves: [(direction: SearchResultNavigator.Direction, count: Int)] = []
    private var pendingCommit = false
    private var jumpSource: ReaderSnapshot?
    private var lastCheckpoint: Date?

    var isSearchPending: Bool { phase == .pending }
    var activeMatch: SearchTextMatch? { activeIndex.map { results[$0] } }
    var hasVisibleHighlights: Bool { isPresented && activeIndex != nil }

    mutating func begin(from source: ReaderSnapshot?) {
        initialAnchor = nil
        pendingCommit = false
        jumpSource = source
    }

    mutating func update(query: String, anchor: SearchAnchor? = nil) {
        let source = jumpSource
        self = SearchSession()
        self.query = query
        term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        phase = term.isEmpty ? .idle : .pending
        isPresented = true
        initialAnchor = anchor
        jumpSource = source
    }

    mutating func startScan(at page: Int) {
        results = PDFSearchIndex(anchor: page)
    }

    mutating func markReaderNavigated() {
        shouldAnchorNextMove = true
        discardPendingNavigation()
    }

    mutating func hideMatches() {
        if isSearchPending { phase = .idle }
        isPresented = false
        discardPendingNavigation()
    }

    private mutating func discardPendingNavigation() {
        initialAnchor = nil
        pendingMoves.removeAll()
        pendingCommit = false
        jumpSource = nil
    }

    mutating func recordCheckpoint(_ record: (ReaderSnapshot?) -> Void) {
        let now = Date()
        defer { lastCheckpoint = now }
        if let lastCheckpoint, now.timeIntervalSince(lastCheckpoint) <= 1 { return }
        record(jumpSource)
        jumpSource = nil
    }

    mutating func didJump() {
        shouldAnchorNextMove = false
    }

    mutating func commit() -> Update {
        pendingCommit = isSearchPending
        guard activeIndex != nil else { return Update() }
        isPresented = true
        return Update(commit: true, jump: isSearchPending ? nil : .committed)
    }

    mutating func move(_ direction: SearchResultNavigator.Direction, count: Int, geometry: Geometry) -> Update {
        if phase == .idle { phase = .pending }
        if isSearchPending {
            pendingMoves.append((direction, count))
            return Update()
        }
        guard !results.isEmpty else { return Update() }
        moveSelection(direction, count: count, geometry: geometry)
        return Update(jump: .committed)
    }

    mutating func publish(
        _ pages: [PDFSearchIndex.Page], through cursor: Int, complete: Bool, geometry: Geometry
    ) -> Update {
        let previous = activeMatch
        for page in pages { results.append(page) }
        scannedPageCount = cursor
        phase = complete ? .complete : .pending
        if !results.isEmpty {
            if initialAnchor == nil, let previous {
                // A wrapped batch can insert hits before the current result.
                activeIndex = results.index(of: previous)
            } else {
                activeIndex = anchoredIndex(for: .next, geometry: geometry)
            }
            isPresented = true
        }

        let firstHit = previous == nil && activeIndex != nil
        var update = Update(commit: pendingCommit && firstHit)
        if complete {
            if !results.isEmpty, pendingCommit || !pendingMoves.isEmpty {
                for move in pendingMoves { moveSelection(move.direction, count: move.count, geometry: geometry) }
                update.jump = .committed
            }
            pendingMoves.removeAll()
            pendingCommit = false
            initialAnchor = nil
        }
        if update.jump == nil, firstHit, !shouldAnchorNextMove { update.jump = .preview }
        return update
    }

    private mutating func moveSelection(_ direction: SearchResultNavigator.Direction, count: Int, geometry: Geometry) {
        isPresented = true
        var remaining = count
        if shouldAnchorNextMove {
            activeIndex = SearchResultNavigator.resolvedAnchoredMoveIndex(
                anchoredIndex: anchoredIndex(for: direction, geometry: geometry),
                activeIndex: activeIndex, resultCount: results.count, direction: direction
            )
            remaining -= 1
            shouldAnchorNextMove = false
        }
        if let activeIndex {
            let offset = remaining % results.count
            self.activeIndex = (activeIndex + (direction == .next ? offset : results.count - offset)) % results.count
        }
    }

    private func anchoredIndex(for direction: SearchResultNavigator.Direction, geometry: Geometry) -> Int {
        let (anchor, locations) = geometry(results, initialAnchor)
        let indices = results.indices(on: anchor.pageIndex)
        switch direction {
        case .next:
            let local = SearchResultNavigator.firstIndex(atOrAfter: anchor, in: locations)
            return (indices.lowerBound + (local ?? indices.count)) % results.count
        case .previous:
            let local = SearchResultNavigator.lastIndex(beforeOrAt: anchor, in: locations)
            return (indices.lowerBound + (local ?? -1) + results.count) % results.count
        }
    }
}
