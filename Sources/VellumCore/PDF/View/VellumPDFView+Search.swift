@preconcurrency import AppKit
@preconcurrency import PDFKit

struct SearchResultLocation: Equatable {
    var pageIndex: Int
    var boundsInDisplay: NSRect
    var documentOrder: Int
}

struct SearchTextMatch: Hashable {
    let pageIndex: Int
    let range: NSRange
}

enum SearchTextFinder {
    static func matches(in text: String, term: String) -> [NSRange] {
        guard !term.isEmpty else { return [] }

        let haystack = text as NSString
        var matches: [NSRange] = []
        var searchRange = NSRange(location: 0, length: haystack.length)

        while searchRange.length > 0 {
            let foundRange = haystack.range(
                of: term,
                options: [.caseInsensitive, .diacriticInsensitive],
                range: searchRange
            )
            guard foundRange.location != NSNotFound, foundRange.length > 0 else { break }

            matches.append(foundRange)

            let nextLocation = foundRange.location + foundRange.length
            guard nextLocation < haystack.length else { break }
            searchRange = NSRange(
                location: nextLocation,
                length: haystack.length - nextLocation
            )
        }

        return matches
    }
}

extension SearchResultLocation {
    static func orderedIndices(_ locations: [SearchResultLocation]) -> [Int] {
        let topToBottom = locations.indices.sorted {
            let lhs = locations[$0]
            let rhs = locations[$1]
            if lhs.pageIndex != rhs.pageIndex { return lhs.pageIndex < rhs.pageIndex }
            if lhs.boundsInDisplay.midY != rhs.boundsInDisplay.midY {
                return lhs.boundsInDisplay.midY > rhs.boundsInDisplay.midY
            }
            return lhs.documentOrder < rhs.documentOrder
        }
        var ordered: [Int] = []
        var rowStart = 0
        while rowStart < topToBottom.count {
            let first = locations[topToBottom[rowStart]]
            var rowEnd = rowStart + 1
            // Anchor each row to its topmost result; pairwise tolerance is not transitive.
            while rowEnd < topToBottom.count {
                let next = locations[topToBottom[rowEnd]]
                guard next.pageIndex == first.pageIndex,
                      first.boundsInDisplay.midY - next.boundsInDisplay.midY <= 2 else { break }
                rowEnd += 1
            }
            ordered.append(contentsOf: topToBottom[rowStart..<rowEnd].sorted {
                let lhs = locations[$0]
                let rhs = locations[$1]
                if lhs.boundsInDisplay.minX != rhs.boundsInDisplay.minX {
                    return lhs.boundsInDisplay.minX < rhs.boundsInDisplay.minX
                }
                return lhs.documentOrder < rhs.documentOrder
            })
            rowStart = rowEnd
        }
        return ordered
    }
}

struct SearchAnchor: Equatable {
    var pageIndex: Int
    var pointInDisplay: NSPoint
}

enum SearchResultNavigator {
    enum Direction {
        case next
        case previous
    }

    static func firstIndex(atOrAfter anchor: SearchAnchor, in locations: [SearchResultLocation]) -> Int? {
        locations.firstIndex { isAtOrAfterAnchor($0, anchor: anchor) }
    }

    static func lastIndex(beforeOrAt anchor: SearchAnchor, in locations: [SearchResultLocation]) -> Int? {
        locations.lastIndex { isBeforeOrAtAnchor($0, anchor: anchor) }
    }

    static func resolvedAnchoredMoveIndex(
        anchoredIndex: Int?,
        activeIndex: Int?,
        resultCount: Int,
        direction: Direction
    ) -> Int? {
        guard resultCount > 0 else { return nil }
        guard let anchoredIndex else { return activeIndex ?? 0 }
        guard anchoredIndex == activeIndex else { return anchoredIndex }

        switch direction {
        case .next:
            return (anchoredIndex + 1) % resultCount
        case .previous:
            return (anchoredIndex + resultCount - 1) % resultCount
        }
    }

    private static func isAtOrAfterAnchor(_ location: SearchResultLocation, anchor: SearchAnchor) -> Bool {
        if location.pageIndex != anchor.pageIndex {
            return location.pageIndex > anchor.pageIndex
        }

        let verticalTolerance: CGFloat = 2
        if location.boundsInDisplay.maxY < anchor.pointInDisplay.y - verticalTolerance {
            return true
        }

        let sameLine = location.boundsInDisplay.minY <= anchor.pointInDisplay.y + verticalTolerance
            && location.boundsInDisplay.maxY >= anchor.pointInDisplay.y - verticalTolerance
        if sameLine {
            return location.boundsInDisplay.midX >= anchor.pointInDisplay.x
        }

        return false
    }

    private static func isBeforeOrAtAnchor(_ location: SearchResultLocation, anchor: SearchAnchor) -> Bool {
        if location.pageIndex != anchor.pageIndex {
            return location.pageIndex < anchor.pageIndex
        }

        let verticalTolerance: CGFloat = 2
        if location.boundsInDisplay.minY > anchor.pointInDisplay.y + verticalTolerance {
            return true
        }

        let sameLine = location.boundsInDisplay.minY <= anchor.pointInDisplay.y + verticalTolerance
            && location.boundsInDisplay.maxY >= anchor.pointInDisplay.y - verticalTolerance
        if sameLine {
            return location.boundsInDisplay.midX <= anchor.pointInDisplay.x
        }

        return false
    }
}

extension VellumPDFView {
    func beginSearchCommand() {
        guard document != nil else { return }

        if searchController == nil {
            searchController = PDFSearchController(pdfView: self)
        }

        searchController?.begin()
    }

    func vimSearchNext() {
        vimSearchBy(1)
    }

    func vimSearchSelectedText() {
        guard let text = currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty, document != nil else {
            showNotification(AppUILanguage.saved().text(.noTextToSearch), kind: .warning)
            return
        }

        if searchController == nil {
            searchController = PDFSearchController(pdfView: self)
        }
        searchController?.searchSelectedText(text)
    }

    func vimSearchPrevious() {
        vimSearchBy(-1)
    }

    func vimSearchBy(_ delta: Int) {
        guard delta != 0 else { return }
        guard let searchController else {
            showNotification(AppUILanguage.saved().text(.noSearchQuery), kind: .warning)
            return
        }
        let count = Int(min(delta.magnitude, UInt(VimInputController.maximumRepeatCount)))
        searchController.move(delta > 0 ? .next : .previous, count: count)
    }

    func vimMaterializeSearchSelection() {
        guard let searchController else {
            showNotification(AppUILanguage.saved().text(.noSearchMatch), kind: .warning)
            return
        }
        searchController.materializeActiveMatch()
    }
}

@MainActor
final class PDFSearchController {
    private static let debounceDelay: TimeInterval = 0.16
    private static let jumpCoalescingInterval: TimeInterval = 1.0
    private static let inactiveMatchColor = VellumColors.blue.withAlphaComponent(0.32)
    private static let activeMatchColor = NSColor(calibratedRed: 1.0, green: 0.64, blue: 0.20, alpha: 0.58)

    enum Direction {
        case next
        case previous
    }

    private func navigatorDirection(for direction: Direction) -> SearchResultNavigator.Direction {
        switch direction {
        case .next:
            return .next
        case .previous:
            return .previous
        }
    }

    private weak var pdfView: VellumPDFView?
    private weak var returnFocusView: NSView?
    private var overlay: SearchCommandOverlayView?
    private var query = ""
    private var results = PDFSearchIndex()
    // Page and range stay stable when a later batch inserts hits before the anchor.
    private var materializedSelections: [SearchTextMatch: PDFSelection] = [:]
    private var displayedPages = Set<Int>()
    private var displayedActiveMatch: SearchTextMatch?
    private var isParked = false
    private var activeIndex: Int?
    private var areMatchesVisible = false
    private var shouldAnchorNextMove = false
    private var debounceTimer: Timer?
    private var previewSearchTask: Task<Void, Never>?
    private var searchGeneration = 0
    private(set) var isSearchPending = false
    private weak var searchDocument: PDFDocument?
    private var completedQuery: String?
    private var lastJumpCheckpointTime: Date?
    private var pendingSearchJumpSource: ReaderSnapshot?
    private var initialSearchAnchor: SearchAnchor?
    private var pendingMoves: [(direction: Direction, count: Int)] = []
    private var shouldCommitAfterSearch = false
    private var refreshScheduled = false
    nonisolated(unsafe) private var visiblePagesObserver: NSObjectProtocol?

    var hasVisibleHighlights: Bool {
        areMatchesVisible && !results.isEmpty
    }

    var needsAttachedDocument: Bool {
        overlay?.ownsFocus == true
    }

    func releaseInactiveCaches() {
        guard isParked || !areMatchesVisible else { return }
        materializedSelections.removeAll()
        displayedPages.removeAll()
        displayedActiveMatch = nil
    }

    func park() {
        isParked = true
        searchGeneration += 1
        cancelScheduledSearch()
        pdfView?.highlightedSelections = []
        releaseInactiveCaches()
    }

    func resume() {
        guard isParked else { return }
        isParked = false
        if isSearchPending {
            startPreviewSearch(generation: searchGeneration, preferAnchor: true)
        } else {
            refreshVisibleMatches()
        }
    }

    var hasTextTarget: Bool {
        activeIndex != nil && !results.isEmpty
    }

    var canHandleEscape: Bool {
        overlay != nil || !results.isEmpty || !query.isEmpty || isSearchPending
    }

    init(pdfView: VellumPDFView) {
        self.pdfView = pdfView
        visiblePagesObserver = NotificationCenter.default.addObserver(
            forName: .PDFViewVisiblePagesChanged,
            object: pdfView,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleVisibleMatchRefresh()
            }
        }
    }

    deinit {
        if let visiblePagesObserver {
            NotificationCenter.default.removeObserver(visiblePagesObserver)
        }
    }

    // During a scroll PDFKit may report the union of the old and new pages.
    // Coalesce clip and PDF notifications until the new layout has settled.
    func scheduleVisibleMatchRefresh() {
        guard areMatchesVisible, !isParked, !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshScheduled = false
            self?.refreshVisibleMatches()
        }
    }

    func refreshVisibleMatches() {
        guard areMatchesVisible, !isParked else { return }
        if materializeVisibleMatchesAroundActive() {
            applyVisibleHighlights()
        }
    }

    func begin() {
        guard let pdfView, pdfView.document != nil, overlay?.ownsFocus != true else { return }
        initialSearchAnchor = nil
        pdfView.appState?.recordReadingFocusIntent(outline: false)
        let focusGeneration = pdfView.appState?.readingFocusGeneration

        returnFocusView = pdfView.window?.firstResponder as? NSView

        pdfView.stopScrollAnimation()
        pdfView.stopZoomState()
        pdfView.endAIInteraction()

        if overlay == nil && !hasVisibleHighlights {
            resetSearchStateForNewCommand()
        }
        shouldCommitAfterSearch = false
        pendingSearchJumpSource = pdfView.snapshot()

        let overlay = self.overlay ?? installOverlay(in: pdfView)
        overlay.canFocus = { [weak self, weak pdfView, weak overlay] in
            guard let self, let pdfView, let overlay,
                  self.overlay === overlay, overlay.superview === pdfView,
                  pdfView.appState?.readingFocusGeneration == focusGeneration,
                  pdfView.appState?.canFocusReaderContent != false,
                  pdfView.appState == nil || pdfView.appState?.activeReaderController === pdfView else { return false }
            return true
        }

        updateOverlayStatus()
        overlay.focus()
    }

    func searchSelectedText(_ text: String) {
        guard let pdfView, let document = pdfView.document else { return }
        initialSearchAnchor = nil
        let anchor = currentSearchAnchor(in: document)
        let source = pdfView.snapshot()
        pdfView.appState?.recordReadingFocusIntent(outline: false)
        pdfView.stopScrollAnimation()
        pdfView.stopZoomState()
        pdfView.endAIInteraction()
        dismissOverlay(returnFocus: false)
        pdfView.textSelectionNavigationState = nil
        pdfView.clearSelection()
        update(query: text, resetSelection: true)
        initialSearchAnchor = anchor
        pendingSearchJumpSource = source
        ensureMiniOverlay()
        commit()
    }

    func move(_ direction: Direction, count: Int = 1) {
        guard count > 0 else { return }
        guard !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            pdfView?.showNotification(AppUILanguage.saved().text(.noSearchQuery), kind: .warning)
            return
        }
        guard continueSearchIfNeeded() else {
            if isSearchPending { pendingMoves.append((direction, count)) }
            return
        }
        guard !results.isEmpty else { return }

        moveSelection(direction, count: count)
        materializeVisibleMatchesAroundActive()
        applyVisibleHighlights()
        ensureMiniOverlay()
        updateOverlayStatus()
        jumpToSelectedMatch(recordJump: true)
    }

    private func moveSelection(_ direction: Direction, count: Int = 1) {
        areMatchesVisible = true
        if shouldAnchorNextMove {
            activeIndex = SearchResultNavigator.resolvedAnchoredMoveIndex(
                anchoredIndex: anchoredIndex(for: direction, materializeLocations: true),
                activeIndex: activeIndex,
                resultCount: results.count,
                direction: navigatorDirection(for: direction)
            )
        } else {
            let current = activeIndex ?? anchoredIndex(for: direction, materializeLocations: true) ?? 0
            switch direction {
            case .next:
                activeIndex = (current + 1) % results.count
            case .previous:
                activeIndex = (current + results.count - 1) % results.count
            }
        }
        if let current = activeIndex {
            let remaining = (count - 1) % results.count
            switch direction {
            case .next:
                activeIndex = (current + remaining) % results.count
            case .previous:
                activeIndex = (current + results.count - remaining) % results.count
            }
        }
        shouldAnchorNextMove = false
    }

    func markReaderNavigated() {
        initialSearchAnchor = nil
        shouldAnchorNextMove = true
        pendingMoves.removeAll()
        shouldCommitAfterSearch = false
        pendingSearchJumpSource = nil
    }

    @discardableResult
    func handleEscape() -> Bool {
        if overlay != nil {
            dismissOverlay(returnFocus: true)
            if results.isEmpty {
                clear()
            } else {
                hideMatches()
            }
            return true
        }

        if hasVisibleHighlights {
            hideMatches()
            return true
        }

        if !results.isEmpty || !query.isEmpty || isSearchPending {
            clear()
            return true
        }

        return false
    }

    @discardableResult
    func materializeActiveMatch() -> Bool {
        guard let pdfView, let selection = activeSearchSelection else {
            if hasTextTarget {
                pdfView?.showNotification(AppUILanguage.saved().text(.searchMatchUnavailable), kind: .warning)
            } else if overlay == nil {
                pdfView?.showNotification(AppUILanguage.saved().text(.noSearchMatch), kind: .warning)
            }
            return false
        }

        let materializedSelection = selection.copy() as? PDFSelection ?? selection
        materializedSelection.color = nil
        hideMatches()
        pdfView.textSelectionNavigationState = nil
        pdfView.setCurrentSelection(materializedSelection, animate: false)
        pdfView.focus()
        return true
    }

    func hideMatchesAfterTextAction() {
        guard activeSearchSelection != nil else { return }
        hideMatches()
    }

    var activeSearchSelection: PDFSelection? {
        guard let activeIndex, results.indices.contains(activeIndex) else { return nil }
        return materializedSelection(at: activeIndex)
    }

    private func update(query nextQuery: String, resetSelection: Bool) {
        query = nextQuery
        initialSearchAnchor = nil
        pendingMoves.removeAll()
        shouldCommitAfterSearch = false
        completedQuery = nil
        searchGeneration += 1
        debounceTimer?.invalidate()
        previewSearchTask?.cancel()
        previewSearchTask = nil
        lastJumpCheckpointTime = nil

        guard let pdfView, pdfView.document != nil else {
            resetResults()
            shouldAnchorNextMove = false
            isSearchPending = false
            updateOverlayStatus()
            return
        }

        let term = nextQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            resetResults()
            shouldAnchorNextMove = false
            isSearchPending = false
            pdfView.highlightedSelections = []
            updateOverlayStatus()
            previewSearchTask = nil
            return
        }

        isSearchPending = true
        resetResults()
        shouldAnchorNextMove = false
        pdfView.highlightedSelections = []
        scheduleSearch(generation: searchGeneration, preferAnchor: resetSelection)
        updateOverlayStatus()
    }

    private func commit() {
        let isComplete = continueSearchIfNeeded()
        guard isComplete || isSearchPending else { return }
        guard !results.isEmpty else {
            shouldCommitAfterSearch = isSearchPending
            return
        }
        showCommittedSearch()
        guard isComplete else {
            shouldCommitAfterSearch = true
            return
        }
        areMatchesVisible = true
        materializeVisibleMatchesAroundActive()
        applyVisibleHighlights()
        updateOverlayStatus()
        jumpToSelectedMatch(recordJump: true)
    }

    private func showCommittedSearch() {
        let shouldRestoreFocus = overlay?.ownsFocus == true
        overlay?.showMini(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
        if shouldRestoreFocus { restoreFocus() }
    }

    private func cancel() {
        _ = handleEscape()
    }

    func clear() {
        cancelScheduledSearch()
        resetSearchStateForNewCommand()
        pdfView?.highlightedSelections = []
        dismissOverlay(returnFocus: false)
        releaseInactiveCaches()
    }

    private func resetSearchStateForNewCommand() {
        searchGeneration += 1
        query = ""
        resetResults()
        shouldAnchorNextMove = false
        isSearchPending = false
        completedQuery = nil
        lastJumpCheckpointTime = nil
        pendingSearchJumpSource = nil
        initialSearchAnchor = nil
        pendingMoves.removeAll()
        shouldCommitAfterSearch = false
    }

    func hideMatches() {
        cancelScheduledSearch()
        isSearchPending = false
        searchGeneration += 1
        areMatchesVisible = false
        pendingSearchJumpSource = nil
        initialSearchAnchor = nil
        pendingMoves.removeAll()
        shouldCommitAfterSearch = false
        pdfView?.highlightedSelections = []
        dismissOverlay(returnFocus: false)
        releaseInactiveCaches()
        updateOverlayStatus()
    }

    private func dismissOverlay(returnFocus: Bool) {
        let shouldRestoreFocus = overlay?.ownsFocus == true
        overlay?.removeFromSuperview()
        overlay = nil

        if returnFocus && shouldRestoreFocus {
            restoreFocus()
        }
        returnFocusView = nil
    }

    private func restoreFocus() {
        guard let pdfView, let window = pdfView.window,
              pdfView.appState?.canFocusReaderContent != false,
              pdfView.appState == nil || pdfView.appState?.activeReaderController === pdfView,
              NSApp.modalWindow == nil, window.attachedSheet == nil,
              NSApp.keyWindow == nil || window.isKeyWindow else { return }
        if let returnFocusView, returnFocusView.window === window,
           !returnFocusView.isHiddenOrHasHiddenAncestor,
           returnFocusView === pdfView || (returnFocusView is PDFOutlineKeyView && pdfView.appState?.isOutlineVisible != false) {
            window.makeFirstResponder(returnFocusView)
        } else if let appState = pdfView.appState {
            appState.focusActiveReaderSoon()
        } else {
            pdfView.focus()
        }
        returnFocusView = nil
    }

    private func jumpToSelectedMatch(recordJump: Bool) {
        guard let pdfView,
              pdfView.appState == nil || pdfView.appState?.activeReaderController === pdfView,
              let activeIndex,
              results.indices.contains(activeIndex) else { return }

        guard let selection = materializedSelection(at: activeIndex) else {
            pdfView.showNotification(AppUILanguage.saved().text(.searchMatchUnavailable), kind: .warning)
            return
        }
        let previous = pdfView.readingDestination()

        pdfView.invalidatePendingViewportNavigation()
        if recordJump, shouldRecordJumpCheckpoint() {
            pdfView.recordJumpSource(pendingSearchJumpSource)
            pendingSearchJumpSource = nil
        }
        pdfView.stopScrollAnimation()
        pdfView.stopZoomState()
        let horizontalOrigin = selection.pages.first.flatMap { page in
            pdfView.horizontalOriginIfVisible(selection.bounds(for: page), on: page)
        }
        pdfView.go(to: selection)
        pdfView.restoreHorizontalOrigin(horizontalOrigin)

        let generation = searchGeneration
        let viewportNavigationGeneration = pdfView.viewportNavigationGeneration
        DispatchQueue.main.async { [weak self, weak pdfView, weak selection] in
            guard let self, let pdfView, let selection,
                  pdfView.appState == nil || pdfView.appState?.activeReaderController === pdfView,
                  self.searchGeneration == generation,
                  pdfView.viewportNavigationGeneration == viewportNavigationGeneration else { return }
            pdfView.go(to: selection)
            pdfView.restoreHorizontalOrigin(horizontalOrigin)
            self.shouldAnchorNextMove = false
            if recordJump, let page = selection.pages.first {
                let geometry = PDFPageDisplayGeometry(page: page, box: pdfView.displayBox)
                let bounds = geometry.rect(forPageRect: selection.bounds(for: page))
                let target = PDFDestination(page: page, at: geometry.pagePoint(forDisplayPoint: NSPoint(
                    x: bounds.midX, y: bounds.maxY
                )))
                pdfView.pinReadingSection(at: target)
            } else {
                pdfView.scheduleReadingPositionReport(userNavigated: pdfView.readingPositionChanged(from: previous))
            }
        }
    }

    private func shouldRecordJumpCheckpoint() -> Bool {
        let now = Date()
        defer { lastJumpCheckpointTime = now }

        guard let lastJumpCheckpointTime else { return true }
        return now.timeIntervalSince(lastJumpCheckpointTime) > Self.jumpCoalescingInterval
    }

    private func scheduleSearch(generation: Int, preferAnchor: Bool) {
        previewSearchTask?.cancel()
        let timer = Timer(timeInterval: Self.debounceDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.searchGeneration == generation else { return }
                self.startPreviewSearch(
                    generation: generation,
                    preferAnchor: preferAnchor
                )
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        debounceTimer = timer
    }

    private func continueSearchIfNeeded() -> Bool {
        guard let pdfView, let document = pdfView.document else {
            resetResults()
            shouldAnchorNextMove = false
            isSearchPending = false
            updateOverlayStatus()
            return false
        }

        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            resetResults()
            shouldAnchorNextMove = false
            isSearchPending = false
            pdfView.highlightedSelections = []
            updateOverlayStatus()
            return false
        }

        guard completedQuery != term || searchDocument !== document else { return true }
        if searchDocument !== document {
            cancelScheduledSearch()
            searchGeneration += 1
            pendingMoves.removeAll()
            shouldCommitAfterSearch = false
            prepareSearchDocument(document)
            resetResults()
            pdfView.highlightedSelections = []
        }
        isSearchPending = true
        if previewSearchTask == nil {
            debounceTimer?.invalidate()
            debounceTimer = nil
            startPreviewSearch(generation: searchGeneration, preferAnchor: true)
        }
        updateOverlayStatus()
        return false
    }

    private func startPreviewSearch(generation: Int, preferAnchor: Bool) {
        previewSearchTask?.cancel()
        previewSearchTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.searchGeneration == generation else { return }
            guard let document = self.pdfView?.document else {
                self.resetResults()
                self.publishPreviewResults([], preferAnchor: preferAnchor, isComplete: true)
                return
            }
            self.prepareSearchDocument(document)

            let pageCount = document.pageCount
            let term = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
            let anchor = self.currentSearchAnchor(in: document).pageIndex
            let order = Self.previewPageScanOrder(pageCount: pageCount, anchorPageIndex: anchor)
            let box = self.pdfView?.displayBox ?? .cropBox
            self.resetResults(anchor: anchor)
            guard !term.isEmpty, !order.isEmpty else {
                self.publishPreviewResults([], preferAnchor: preferAnchor, isComplete: true)
                return
            }

            // Publish the reading page immediately. Without a snapshot, yield between live pages.
            var source = PDFReadSource.existing(for: document)
            var batch: [PDFSearchIndex.Page] = []
            var lastPublish = Date.distantPast
            var cursor = 0
            while cursor < pageCount {
                guard !Task.isCancelled, self.searchGeneration == generation,
                      self.pdfView?.document === document else { return }
                if cursor > 0, let reader = source {
                    let end = min(cursor + PDFSearchScanner.batchSize, pageCount)
                    let pages = await PDFSearchScanner.scan(
                        order[cursor..<end], term: term, box: box, pageCount: pageCount, source: reader
                    )
                    guard !Task.isCancelled, self.searchGeneration == generation,
                          self.pdfView?.document === document else { return }
                    guard let pages else {
                        source = nil
                        continue
                    }
                    batch.append(contentsOf: pages)
                    cursor = end
                } else {
                    let index = order[cursor]
                    if let page = document.page(at: index) {
                        batch.append(PDFSearchScanner.matches(on: page, index: index, term: term, box: box))
                    }
                    cursor += 1
                }

                let isComplete = cursor == pageCount
                if isComplete || cursor == 1 || Date().timeIntervalSince(lastPublish) > 0.035 {
                    self.publishPreviewResults(batch, preferAnchor: preferAnchor, isComplete: isComplete)
                    batch.removeAll(keepingCapacity: true)
                    lastPublish = Date()
                }
                if !isComplete { await Task.yield() }
            }
        }
    }

    nonisolated static func previewPageScanOrder(pageCount: Int, anchorPageIndex: Int) -> [Int] {
        guard pageCount > 0 else { return [] }
        let anchor = min(max(anchorPageIndex, 0), pageCount - 1)
        var order = [Int]()
        order.reserveCapacity(pageCount)
        order.append(contentsOf: anchor..<pageCount)
        order.append(contentsOf: 0..<anchor)
        return order
    }

    private func publishPreviewResults(
        _ pages: [PDFSearchIndex.Page],
        preferAnchor: Bool,
        isComplete: Bool
    ) {
        let activeMatch = activeIndex.map { results[$0] }
        let hadActiveResult = activeMatch != nil
        for page in pages where !page.ranges.isEmpty {
            results.append(page)
            displayedPages.remove(page.index)
        }
        isSearchPending = !isComplete
        completedQuery = isComplete ? query.trimmingCharacters(in: .whitespacesAndNewlines) : nil
        if isComplete { previewSearchTask = nil }

        if results.isEmpty {
            activeIndex = nil
            areMatchesVisible = false
        } else {
            if initialSearchAnchor == nil, let activeMatch {
                activeIndex = results.index(of: activeMatch)
            } else {
                activeIndex = anchoredIndex(for: .next, materializeLocations: true) ?? 0
            }
            areMatchesVisible = true
        }

        if shouldCommitAfterSearch, !hadActiveResult, !results.isEmpty {
            showCommittedSearch()
        }
        let shouldRecordJump = isComplete && (shouldCommitAfterSearch || !pendingMoves.isEmpty)
        if isComplete {
            let moves = pendingMoves
            pendingMoves.removeAll()
            shouldCommitAfterSearch = false
            if !results.isEmpty {
                for move in moves { moveSelection(move.direction, count: move.count) }
            }
        }
        if !areMatchesVisible || materializeVisibleMatchesAroundActive() {
            applyVisibleHighlights()
        }
        updateOverlayStatus()

        if shouldRecordJump, activeIndex != nil {
            ensureMiniOverlay()
            jumpToSelectedMatch(recordJump: true)
        } else if preferAnchor, !hadActiveResult, activeIndex != nil, !shouldAnchorNextMove {
            jumpToSelectedMatch(recordJump: false)
        }
        if isComplete { initialSearchAnchor = nil }
    }

    private func cancelScheduledSearch() {
        debounceTimer?.invalidate()
        debounceTimer = nil
        previewSearchTask?.cancel()
        previewSearchTask = nil
    }

    private func prepareSearchDocument(_ document: PDFDocument) {
        if searchDocument !== document {
            completedQuery = nil
            searchDocument = document
        }
    }

    private func resetResults(anchor: Int = 0) {
        results = PDFSearchIndex(anchor: anchor)
        activeIndex = nil
        areMatchesVisible = false
        releaseInactiveCaches()
    }

    private func materializedSelection(at index: Int) -> PDFSelection? {
        guard let document = pdfView?.document, document === searchDocument,
              results.indices.contains(index) else { return nil }
        let match = results[index]
        guard match.pageIndex < document.pageCount else { return nil }
        if let selection = materializedSelections[match] { return selection }
        guard let page = document.page(at: match.pageIndex),
              let selection = page.selection(for: match.range),
              !selection.bounds(for: page).isEmpty else { return nil }
        materializedSelections[match] = selection
        return selection
    }

    @discardableResult
    private func materializeVisibleMatchesAroundActive() -> Bool {
        guard let pdfView, let document = pdfView.document, document === searchDocument else { return false }
        let visible = Set(pdfView.visiblePages.map { document.index(for: $0) })
        let active = activeIndex.map { results[$0] }
        guard displayedPages != visible || displayedActiveMatch != active else { return false }
        displayedPages = visible
        displayedActiveMatch = active
        if materializedSelections.keys.contains(where: { $0 != active && !visible.contains($0.pageIndex) }) {
            materializedSelections = materializedSelections.filter { $0.key == active || visible.contains($0.key.pageIndex) }
        }
        for page in visible {
            for index in results.indices(on: page) { _ = materializedSelection(at: index) }
        }
        if let activeIndex { _ = materializedSelection(at: activeIndex) }
        return true
    }

    private func anchoredIndex(for direction: Direction, materializeLocations: Bool) -> Int? {
        guard let pdfView, let document = pdfView.document, !results.isEmpty else { return nil }
        let anchor = currentSearchAnchor(in: document)
        let indices = results.indices(on: anchor.pageIndex)
        guard !indices.isEmpty, let page = document.page(at: anchor.pageIndex) else {
            return direction == .next ? indices.upperBound % results.count
                : (indices.lowerBound + results.count - 1) % results.count
        }
        let geometry = PDFPageDisplayGeometry(page: page, box: pdfView.displayBox)
        let cacheLocations = materializeLocations && pdfView.visiblePages.contains { $0 === page }
        let locations = indices.map { index in
            let match = results[index]
            let selection = cacheLocations ? materializedSelection(at: index)
                : materializedSelections[match] ?? (materializeLocations ? page.selection(for: match.range) : nil)
            let bounds = selection.flatMap { HighlightGeometry.tightBounds(for: $0.selectionsByLine().first ?? $0, on: page) }
                ?? page.characterBounds(at: match.range.location)
            return SearchResultLocation(pageIndex: anchor.pageIndex,
                                        boundsInDisplay: geometry.rect(forPageRect: bounds), documentOrder: index)
        }
        switch direction {
        case .next:
            let local = SearchResultNavigator.firstIndex(atOrAfter: anchor, in: locations)
            return (indices.lowerBound + (local ?? indices.count)) % results.count
        case .previous:
            let local = SearchResultNavigator.lastIndex(beforeOrAt: anchor, in: locations)
            return (indices.lowerBound + (local ?? -1) + results.count) % results.count
        }
    }

    private func applyVisibleHighlights() {
        guard let pdfView else { return }
        guard areMatchesVisible else {
            pdfView.highlightedSelections = []
            return
        }

        let active = activeIndex.map { results[$0] }
        pdfView.highlightedSelections = materializedSelections.map { match, selection in
            selection.color = match == active ? Self.activeMatchColor : Self.inactiveMatchColor
            return selection
        }
    }

    private func currentSearchAnchor(in document: PDFDocument) -> SearchAnchor {
        if let initialSearchAnchor { return initialSearchAnchor }
        guard let pdfView else {
            return SearchAnchor(pageIndex: 0, pointInDisplay: .zero)
        }

        if let selection = pdfView.currentSelection,
           let page = selection.pages.last {
            let pageIndex = document.index(for: page)
            if pageIndex != NSNotFound {
                let bounds = selection.bounds(for: page)
                if !bounds.isEmpty {
                    let displayBounds = PDFPageDisplayGeometry(page: page, box: pdfView.displayBox).rect(forPageRect: bounds)
                    return SearchAnchor(
                        pageIndex: pageIndex,
                        pointInDisplay: NSPoint(x: displayBounds.maxX, y: displayBounds.minY)
                    )
                }
            }
        }

        if let scrollView = pdfView.pdfScrollView {
            let clipView = scrollView.contentView
            let anchorPoint = NSPoint(
                x: clipView.bounds.minX,
                y: SearchReadingAnchor.pointY(
                    visibleMinY: clipView.bounds.minY,
                    visibleHeight: clipView.bounds.height,
                    isFlipped: clipView.isFlipped
                )
            )
            let pointInPDFView = pdfView.convert(anchorPoint, from: clipView)

            if let page = pdfView.page(for: pointInPDFView, nearest: true) {
                let pageIndex = document.index(for: page)
                if pageIndex != NSNotFound {
                    return SearchAnchor(
                        pageIndex: min(max(pageIndex, 0), document.pageCount - 1),
                        pointInDisplay: PDFPageDisplayGeometry(page: page, box: pdfView.displayBox)
                            .point(forPagePoint: pdfView.convert(pointInPDFView, to: page))
                    )
                }
            }
        }

        if let page = pdfView.currentPage {
            let index = document.index(for: page)
            if index != NSNotFound {
                return SearchAnchor(
                    pageIndex: min(max(index, 0), document.pageCount - 1),
                    pointInDisplay: NSPoint(
                        x: PDFPageDisplayGeometry(page: page, box: pdfView.displayBox).bounds.midX,
                        y: PDFPageDisplayGeometry(page: page, box: pdfView.displayBox).bounds.midY
                    )
                )
            }
        }

        return SearchAnchor(pageIndex: 0, pointInDisplay: .zero)
    }

    private func updateOverlayStatus() {
        overlay?.update(status: overlayStatus())
    }

    private func overlayStatus() -> SearchCommandOverlayView.Status {
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .hint("")
        } else if isSearchPending, !results.isEmpty {
            let displayIndex = activeIndex ?? anchoredIndex(for: .next, materializeLocations: false) ?? 0
            return .searching(current: displayIndex + 1, total: results.count)
        } else if isSearchPending {
            return .searching(current: nil, total: 0)
        } else if results.isEmpty {
            return .noMatch(AppUILanguage.saved().text(.searchNoMatch))
        } else {
            let displayIndex = activeIndex ?? anchoredIndex(for: .next, materializeLocations: false) ?? 0
            return .count(current: displayIndex + 1, total: results.count)
        }
    }

    private func installOverlay(in pdfView: VellumPDFView) -> SearchCommandOverlayView {
        let overlay = SearchCommandOverlayView(query: query)
        overlay.frame = pdfView.bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.onReopen = { [weak self] in self?.begin() }
        overlay.onQueryChanged = { [weak self] in self?.update(query: $0, resetSelection: true) }
        overlay.onCommit = { [weak self] in self?.commit() }
        overlay.onCancel = { [weak self] in self?.cancel() }
        pdfView.addSubview(overlay)
        self.overlay = overlay
        return overlay
    }

    private func ensureMiniOverlay() {
        guard overlay == nil, let pdfView else { return }
        let overlay = installOverlay(in: pdfView)
        overlay.update(status: overlayStatus())
        overlay.showMini(query: query.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

@MainActor
final class SearchCommandOverlayView: NSView, NSTextFieldDelegate {
    private enum Presentation {
        case editing
        case mini
    }

    enum Status {
        case hint(String)
        case searching(current: Int?, total: Int)
        case noMatch(String)
        case count(current: Int, total: Int)

        var text: String {
            switch self {
            case .hint(let text), .noMatch(let text):
                return text
            case .searching(let current, let total):
                return current.map { "\($0) / \(total)" } ?? ""
            case .count(let current, let total):
                return "\(current) / \(total)"
            }
        }

        var isSearching: Bool {
            if case .searching = self { return true }
            return false
        }

        var color: NSColor {
            if case .noMatch = self { return ToastKind.warning.color }
            return VellumColors.muted
        }
    }

    var onReopen: (() -> Void)?
    var onQueryChanged: ((String) -> Void)?
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    var canFocus: (() -> Bool)?

    var ownsFocus: Bool {
        guard let responder = window?.firstResponder else { return false }
        return responder === textField || responder === textField.currentEditor()
    }

    private let container = NSVisualEffectView()
    private let iconView = NSImageView()
    private let textField = SearchCommandTextField()
    private let queryLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()
    private var presentation: Presentation = .editing
    private var currentStatus: Status = .hint("")
    private var savedSelection: NSRange?

    init(query: String) {
        super.init(frame: .zero)
        configureContainer()
        configureLabels()
        configureTextField(query: query)

        addSubview(container)
        container.addSubview(iconView)
        container.addSubview(textField)
        container.addSubview(queryLabel)
        container.addSubview(statusLabel)
        container.addSubview(progressIndicator)
        updatePresentation()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()

        let availableWidth = max(0, bounds.width - 40)
        let progressWidth: CGFloat = currentStatus.isSearching ? 20 : 0
        // Neither composing text nor changing result counts should move the field editor.
        let editing = presentation == .editing
        // AppKit also insets the glyphs inside the query cell's drawing rect.
        let compactQueryWidth = ceil(queryLabel.intrinsicContentSize.width) + 16
        let width = min(editing ? 520 : min(340, max(224, 32 + compactQueryWidth + 10 + 76 + 12)), availableWidth)
        let preferredStatusWidth = editing ? min(140, width * 0.35)
            : max(76, measuredWidth(currentStatus.text, font: statusLabel.font) + 24)
        let height: CGFloat = 36
        container.frame = NSRect(x: bounds.midX - width / 2, y: 24, width: width, height: height)
        container.layer?.cornerRadius = height / 2

        iconView.frame = NSRect(x: 12, y: (height - 12) / 2, width: 12, height: 12)
        let statusWidth = min(preferredStatusWidth, max(0, width - 96))
        let statusMinX = width - statusWidth - 12
        let progressSlotWidth = min(progressWidth, statusWidth)
        statusLabel.frame = NSRect(x: statusMinX + progressSlotWidth, y: (height - 22) / 2,
                                   width: statusWidth - progressSlotWidth, height: 22)
        let textFrame = NSRect(x: 32, y: (height - 24) / 2,
                               width: max(0, statusMinX - 42), height: 24)
        textField.frame = textFrame
        queryLabel.frame = textFrame
        progressIndicator.frame = NSRect(
            x: statusMinX + 3,
            y: (height - 14) / 2, width: 14, height: 14
        )
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = container.convert(point, from: superview)
        guard container.bounds.contains(local) else { return nil }
        let radius = min(container.bounds.width, container.bounds.height) / 2
        let centerX = min(max(local.x, radius), container.bounds.width - radius)
        guard hypot(local.x - centerX, local.y - container.bounds.midY) <= container.bounds.height / 2 else { return nil }
        return presentation == .mini ? self : super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        if presentation == .mini { onReopen?() }
    }

    func focus() {
        let selection = savedSelection
        presentation = .editing
        updatePresentation()
        layoutSubtreeIfNeeded()

        let expectedResponder = window?.firstResponder
        DispatchQueue.main.async { [weak self, weak expectedResponder] in
            guard let self, self.presentation == .editing,
                  self.superview != nil, let window = self.window,
                  self.canFocus?() != false,
                  NSApp.modalWindow == nil, window.attachedSheet == nil,
                  NSApp.keyWindow == nil || window.isKeyWindow,
                  window.firstResponder === expectedResponder || self.ownsFocus else { return }
            window.makeFirstResponder(self.textField)
            self.textField.currentEditor()?.selectedRange = selection ?? NSRange(
                location: self.textField.stringValue.utf16.count,
                length: 0
            )
        }
    }

    func update(status: Status) {
        currentStatus = status
        statusLabel.stringValue = status.text
        statusLabel.textColor = status.color
        progressIndicator.isHidden = !status.isSearching
        if status.isSearching {
            progressIndicator.startAnimation(nil)
        } else {
            progressIndicator.stopAnimation(nil)
        }
        updateBorder()
        needsLayout = true
    }

    func showMini(query: String) {
        if presentation == .editing { savedSelection = textField.currentEditor()?.selectedRange }
        queryLabel.stringValue = query
        presentation = .mini
        updatePresentation()
    }

    func controlTextDidChange(_ notification: Notification) {
        onQueryChanged?(textField.stringValue)
    }

    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch SearchCommandEditingCommand.action(for: commandSelector) {
        case .commit:
            onCommit?()
            return true
        case .cancel:
            onCancel?()
            return true
        case nil:
            return false
        }
    }

    private func configureContainer() {
        container.identifier = NSUserInterfaceItemIdentifier("pdf-search-bar")
        container.material = .hudWindow
        container.blendingMode = .withinWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.backgroundColor = VellumColors.background.withAlphaComponent(0.92).cgColor
        container.layer?.borderWidth = 0.75
        container.layer?.cornerCurve = .circular
        container.layer?.masksToBounds = true
    }

    private func configureLabels() {
        iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        iconView.contentTintColor = VellumColors.muted

        queryLabel.identifier = NSUserInterfaceItemIdentifier("pdf-search-query")
        statusLabel.identifier = NSUserInterfaceItemIdentifier("pdf-search-status")
        for label in [queryLabel, statusLabel] {
            label.cell = VerticallyCenteredTextFieldCell(textCell: "")
            label.isBordered = false
            label.isBezeled = false
            label.drawsBackground = false
            label.isEditable = false
            label.isSelectable = false
            label.maximumNumberOfLines = 1
            label.cell?.usesSingleLineMode = true
        }
        queryLabel.font = .systemFont(ofSize: 13, weight: .regular)
        queryLabel.textColor = VellumColors.foreground
        queryLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusLabel.alignment = .right
        statusLabel.textColor = VellumColors.muted
        statusLabel.lineBreakMode = .byClipping

        progressIndicator.identifier = NSUserInterfaceItemIdentifier("pdf-search-progress")
        progressIndicator.style = .spinning
        progressIndicator.controlSize = .small
        progressIndicator.isDisplayedWhenStopped = false
        progressIndicator.isHidden = true
    }

    private func configureTextField(query: String) {
        textField.identifier = NSUserInterfaceItemIdentifier("pdf-search-input")
        textField.cell = VerticallyCenteredTextFieldCell(textCell: "")
        textField.stringValue = query
        textField.font = .systemFont(ofSize: 13, weight: .regular)
        textField.textColor = VellumColors.foreground
        textField.placeholderAttributedString = NSAttributedString(
            string: AppUILanguage.saved().text(.search),
            attributes: [
                .foregroundColor: VellumColors.muted,
                .font: NSFont.systemFont(ofSize: 13, weight: .regular)
            ]
        )
        textField.isBordered = false
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.isEditable = true
        textField.isSelectable = true
        textField.isEnabled = true
        textField.focusRingType = .none
        textField.cell?.usesSingleLineMode = true
        textField.cell?.wraps = false
        textField.cell?.isScrollable = true
        textField.delegate = self
        textField.onCommit = { [weak self] in
            self?.onCommit?()
        }
        textField.onCancel = { [weak self] in
            self?.onCancel?()
        }
    }

    private func updatePresentation() {
        let isEditing = presentation == .editing
        textField.isHidden = !isEditing
        queryLabel.isHidden = isEditing
        updateBorder()
        needsLayout = true
    }

    private func updateBorder() {
        let color = presentation == .editing
            ? VellumColors.blue.withAlphaComponent(0.32)
            : VellumColors.border
        container.layer?.borderColor = color.cgColor
    }

    private func measuredWidth(_ text: String, font: NSFont?) -> CGFloat {
        ceil(text.size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 13)]).width)
    }
}

enum SearchCommandEditingAction: Equatable {
    case commit
    case cancel
}

enum SearchCommandEditingCommand {
    static func action(for selector: Selector) -> SearchCommandEditingAction? {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)),
             #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            return .commit
        case #selector(NSResponder.cancelOperation(_:)):
            return .cancel
        default:
            return nil
        }
    }
}

private final class VerticallyCenteredTextFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        verticallyCenteredRect(super.drawingRect(forBounds: rect))
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(
            withFrame: verticallyCenteredRect(rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            event: event
        )
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(
            withFrame: verticallyCenteredRect(rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
    }

    private func verticallyCenteredRect(_ rect: NSRect) -> NSRect {
        let font = font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let textHeight = ceil(font.boundingRectForFont.height) + 2
        let height = min(rect.height, textHeight)
        return NSRect(
            x: rect.minX,
            y: rect.midY - height / 2,
            width: rect.width,
            height: height
        )
    }
}

private final class SearchCommandTextField: NSTextField {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if let editor = currentEditor() as? NSTextView, editor.hasMarkedText() {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 36, 76:
            onCommit?()
        case 53:
            onCancel?()
        default:
            super.keyDown(with: event)
        }
    }
}
