@preconcurrency import AppKit
@preconcurrency import PDFKit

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
    private static let inactiveMatchColor = VellumColors.blue.withAlphaComponent(0.32)
    private static let activeMatchColor = NSColor(calibratedRed: 1.0, green: 0.64, blue: 0.20, alpha: 0.58)

    enum Direction {
        case next
        case previous
    }

    private let engine: PDFSearchEngine
    private weak var pdfView: VellumPDFView?
    private weak var returnFocusView: NSView?
    private var overlay: SearchCommandOverlayView?
    // Page and range stay stable when a later batch inserts hits before the anchor.
    private var materializedSelections: [SearchTextMatch: PDFSelection] = [:]
    private var displayedPages = Set<Int>()
    private var displayedActiveMatch: SearchTextMatch?
    private var isParked: Bool
    private var refreshScheduled = false
    nonisolated(unsafe) private var visiblePagesObserver: NSObjectProtocol?

    var document: PDFDocument? { pdfView?.document }
    var displayBox: PDFDisplayBox { pdfView?.displayBox ?? .cropBox }
    var isSearchPending: Bool { engine.session.isSearchPending }
    var hasVisibleHighlights: Bool { engine.session.hasVisibleHighlights }
    var hasTextTarget: Bool { engine.session.activeIndex != nil }
    var canHandleEscape: Bool { overlay != nil || !engine.session.query.isEmpty }

    var needsAttachedDocument: Bool {
        overlay?.ownsFocus == true
    }

    func releaseInactiveCaches() {
        guard isParked || !hasVisibleHighlights else { return }
        materializedSelections.removeAll()
        displayedPages.removeAll()
        displayedActiveMatch = nil
    }

    func resetProjection() {
        releaseInactiveCaches()
        pdfView?.highlightedSelections = []
    }

    func park() {
        isParked = true
        engine.cancel()
        overlay?.canFocus = { false }
        resetProjection()
    }

    func detachForRecreation() -> SearchSession? {
        let reusable = !engine.session.term.isEmpty && (document == nil || document === engine.document)
        let session = reusable ? engine.session : nil
        if let visiblePagesObserver {
            NotificationCenter.default.removeObserver(visiblePagesObserver)
            self.visiblePagesObserver = nil
        }
        clear()
        pdfView = nil
        return session
    }

    func resume() {
        guard isParked, document != nil else { return }
        isParked = false
        engine.resume(in: self)
        if engine.session.isPresented { ensureMiniOverlay() }
        refreshVisibleMatches()
    }

    init(pdfView: VellumPDFView, session: SearchSession = SearchSession()) {
        self.pdfView = pdfView
        engine = PDFSearchEngine(session: session, document: pdfView.document)
        isParked = !session.term.isEmpty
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
        guard hasVisibleHighlights, !isParked, !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshScheduled = false
            self?.refreshVisibleMatches()
        }
    }

    func refreshVisibleMatches() {
        guard hasVisibleHighlights, !isParked else { return }
        if materializeVisibleMatchesAroundActive() {
            applyVisibleHighlights()
        }
    }

    func begin() {
        guard let pdfView, pdfView.document != nil, overlay?.ownsFocus != true else { return }
        pdfView.appState?.recordReadingFocusIntent(outline: false)
        let focusGeneration = pdfView.appState?.readingFocusGeneration

        returnFocusView = pdfView.window?.firstResponder as? NSView

        pdfView.overlays.prepareForReadingOverlay(in: pdfView)

        if overlay == nil && !hasVisibleHighlights {
            engine.clear()
            releaseInactiveCaches()
        }
        engine.session.begin(from: pdfView.snapshot())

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
        guard let pdfView, pdfView.document != nil else { return }
        let anchor = currentSearchAnchor()
        let source = pdfView.snapshot()
        pdfView.appState?.recordReadingFocusIntent(outline: false)
        pdfView.overlays.prepareForReadingOverlay(in: pdfView)
        dismissOverlay(returnFocus: false)
        pdfView.selectionController.navigation = nil
        pdfView.clearSelection()
        engine.session.begin(from: source)
        engine.update(query: text, anchor: anchor, in: self)
        ensureMiniOverlay()
        commit()
    }

    func move(_ direction: Direction, count: Int = 1) {
        guard count > 0 else { return }
        guard !engine.session.term.isEmpty else {
            pdfView?.showNotification(AppUILanguage.saved().text(.noSearchQuery), kind: .warning)
            return
        }
        guard !isParked, document != nil else { return }
        let update = engine.move(direction == .next ? .next : .previous, count: count, in: self)
        publish([], update: update)
    }

    func markReaderNavigated() {
        engine.session.markReaderNavigated()
    }

    @discardableResult
    func handleEscape() -> Bool {
        if overlay != nil {
            dismissOverlay(returnFocus: true)
            if engine.session.results.isEmpty {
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

        if canHandleEscape {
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
        pdfView.selectionController.navigation = nil
        pdfView.setCurrentSelection(materializedSelection, animate: false)
        pdfView.focus()
        return true
    }

    func hideMatchesAfterTextAction() {
        guard activeSearchSelection != nil else { return }
        hideMatches()
    }

    var activeSearchSelection: PDFSelection? {
        guard let match = engine.session.activeMatch else { return nil }
        return materializedSelection(for: match)
    }

    private func update(query: String) {
        guard !isParked, document != nil else { return }
        engine.update(query: query, in: self)
        updateOverlayStatus()
    }

    private func commit() {
        guard !isParked, document != nil else { return }
        publish([], update: engine.commit(in: self))
    }

    func publish(_ pages: [PDFSearchIndex.Page], update: SearchSession.Update) {
        let generation = engine.generation
        for page in pages where !page.ranges.isEmpty { displayedPages.remove(page.index) }
        if update.commit {
            let shouldRestoreFocus = overlay?.ownsFocus == true
            overlay?.showMini(query: engine.session.term)
            if shouldRestoreFocus { restoreFocus() }
        }
        refreshVisibleMatches()
        // Highlight observers can synchronously replace, park or cancel the query.
        guard generation == engine.generation, !isParked else { return }
        updateOverlayStatus()
        switch update.jump {
        case .committed:
            ensureMiniOverlay()
            jumpToSelectedMatch(recordJump: true)
        case .preview where !engine.session.shouldAnchorNextMove:
            jumpToSelectedMatch(recordJump: false)
        default:
            break
        }
    }

    func clear() {
        engine.clear()
        dismissOverlay(returnFocus: false)
        resetProjection()
    }

    func hideMatches() {
        engine.cancel()
        engine.session.hideMatches()
        dismissOverlay(returnFocus: false)
        resetProjection()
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
              hasTextTarget else { return }

        guard let selection = activeSearchSelection else {
            pdfView.showNotification(AppUILanguage.saved().text(.searchMatchUnavailable), kind: .warning)
            return
        }
        let previous = pdfView.readingDestination()

        pdfView.invalidatePendingViewportNavigation()
        if recordJump {
            engine.session.recordCheckpoint { pdfView.recordJumpSource($0) }
        }
        pdfView.stopScrollAnimation()
        pdfView.stopZoomState()
        let horizontalOrigin = selection.pages.first.flatMap { page in
            pdfView.horizontalOriginIfVisible(selection.bounds(for: page), on: page)
        }
        pdfView.go(to: selection)
        pdfView.restoreHorizontalOrigin(horizontalOrigin)

        let generation = engine.generation
        let viewportGeneration = pdfView.viewport.generation
        DispatchQueue.main.async { [weak self, weak pdfView, weak selection] in
            guard let self, let pdfView, let selection,
                  pdfView.appState == nil || pdfView.appState?.activeReaderController === pdfView,
                  self.engine.generation == generation,
                  pdfView.document === self.engine.document,
                  pdfView.viewport.generation == viewportGeneration else { return }
            pdfView.go(to: selection)
            pdfView.restoreHorizontalOrigin(horizontalOrigin)
            self.engine.session.didJump()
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

    private func materializedSelection(for match: SearchTextMatch) -> PDFSelection? {
        guard !isParked, let document, document === engine.document,
              match.pageIndex < document.pageCount else { return nil }
        if let selection = materializedSelections[match] { return selection }
        guard let page = document.page(at: match.pageIndex),
              let selection = page.selection(for: match.range),
              !selection.bounds(for: page).isEmpty else { return nil }
        materializedSelections[match] = selection
        return selection
    }

    @discardableResult
    private func materializeVisibleMatchesAroundActive() -> Bool {
        guard let pdfView, let document, document === engine.document else { return false }
        let visible = Set(pdfView.visiblePages.map { document.index(for: $0) })
        let active = engine.session.activeMatch
        guard displayedPages != visible || displayedActiveMatch != active else { return false }
        displayedPages = visible
        displayedActiveMatch = active
        if materializedSelections.keys.contains(where: { $0 != active && !visible.contains($0.pageIndex) }) {
            materializedSelections = materializedSelections.filter { $0.key == active || visible.contains($0.key.pageIndex) }
        }
        let results = engine.session.results
        for page in visible {
            for index in results.indices(on: page) { _ = materializedSelection(for: results[index]) }
        }
        if let active, !visible.contains(active.pageIndex) { _ = materializedSelection(for: active) }
        return true
    }

    func anchorGeometry(_ results: PDFSearchIndex, initialAnchor: SearchAnchor?) -> (SearchAnchor, [SearchResultLocation]) {
        let anchor = initialAnchor ?? currentSearchAnchor()
        let indices = results.indices(on: anchor.pageIndex)
        guard !indices.isEmpty, let pdfView, let page = document?.page(at: anchor.pageIndex) else {
            return (anchor, [])
        }
        let geometry = PDFPageDisplayGeometry(page: page, box: pdfView.displayBox)
        let cacheLocations = pdfView.visiblePages.contains { $0 === page }
        let locations = indices.map { index in
            let match = results[index]
            let selection = cacheLocations ? materializedSelection(for: match)
                : materializedSelections[match] ?? page.selection(for: match.range)
            let bounds = selection.flatMap { HighlightGeometry.tightBounds(for: $0.selectionsByLine().first ?? $0, on: page) }
                ?? page.characterBounds(at: match.range.location)
            return SearchResultLocation(pageIndex: anchor.pageIndex,
                                        boundsInDisplay: geometry.rect(forPageRect: bounds), documentOrder: index)
        }
        return (anchor, locations)
    }

    private func applyVisibleHighlights() {
        guard let pdfView else { return }
        let active = engine.session.activeMatch
        pdfView.highlightedSelections = materializedSelections.map { match, selection in
            selection.color = match == active ? Self.activeMatchColor : Self.inactiveMatchColor
            return selection
        }
    }

    func currentSearchAnchor() -> SearchAnchor {
        guard let pdfView, let document else {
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
        let session = engine.session
        if session.term.isEmpty { return .hint("") }
        if isSearchPending {
            return .searching(current: session.activeIndex.map { $0 + 1 }, total: session.results.count)
        }
        guard let active = session.activeIndex else {
            return .noMatch(AppUILanguage.saved().text(.searchNoMatch))
        }
        return .count(current: active + 1, total: session.results.count)
    }

    private func installOverlay(in pdfView: VellumPDFView) -> SearchCommandOverlayView {
        let overlay = SearchCommandOverlayView(query: engine.session.query)
        overlay.frame = pdfView.bounds
        overlay.autoresizingMask = [.width, .height]
        overlay.onReopen = { [weak self] in self?.begin() }
        overlay.onQueryChanged = { [weak self] in self?.update(query: $0) }
        overlay.onCommit = { [weak self] in self?.commit() }
        overlay.onCancel = { [weak self] in self?.handleEscape() }
        pdfView.addSubview(overlay)
        self.overlay = overlay
        return overlay
    }

    private func ensureMiniOverlay() {
        guard overlay == nil, let pdfView else { return }
        let overlay = installOverlay(in: pdfView)
        overlay.update(status: overlayStatus())
        overlay.showMini(query: engine.session.term)
    }
}
