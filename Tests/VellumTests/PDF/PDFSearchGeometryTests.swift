@preconcurrency import AppKit
@preconcurrency import PDFKit
import Testing
@testable import VellumCore

@Suite("PDF search geometry")
struct PDFSearchGeometryTests {
    @Test(arguments: ["centered", "zoomedVisible", "zoomedOffscreen"]) @MainActor
    func searchOnlyMovesHorizontallyForOffscreenMatches(scenario: String) async throws {
        let (window, view) = try makeReader(pageCount: 2, wordPage: 1)
        defer { view.searchController?.clear(); view.stopZoomState(); window.close() }
        view.scaleFactor = scenario == "centered" ? 1 : 2
        view.layoutDocumentView()
        await nextTestMainQueueTurn()
        let scrollView = try #require(view.pdfScrollView)
        let clip = scrollView.contentView
        if scenario != "centered" {
            clip.scroll(to: NSPoint(x: scenario == "zoomedOffscreen" ? 100 : 40, y: clip.bounds.origin.y))
        }
        let originX = clip.bounds.origin.x
        let page = try #require(view.document?.page(at: 1))
        let selection = try #require(page.selection(for: NSRange(location: 0, length: 5)))
        let documentView = try #require(scrollView.documentView)
        let target = view.convert(view.convert(selection.bounds(for: page), from: page), to: documentView)
        #expect((target.minX >= clip.bounds.minX && target.maxX <= clip.bounds.maxX) == (scenario != "zoomedOffscreen"))
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        enter("alpha", into: try #require(searchField(in: view)))
        try await waitForTestCondition("Search reveals its result on the next page") {
            !controller.isSearchPending && controller.activeSearchSelection?.pages.first === view.document?.page(at: 1)
        }
        await nextTestMainQueueTurn()
        #expect(target.minX >= clip.bounds.minX && target.maxX <= clip.bounds.maxX)
        if scenario != "zoomedOffscreen" {
            #expect(abs(clip.bounds.origin.x - originX) < 0.5,
                    "Search moved x from \(originX) to \(clip.bounds.origin.x), scenario=\(scenario)")
        }
    }

    @Test(arguments: ["z", "0", "=", "-"], [false, true]) @MainActor
    func keyboardZoomCancelsPendingSearchJumps(key: String, afterPartialPreview: Bool) async throws {
        let (window, view) = try makeReader(pageCount: 3, wordPage: afterPartialPreview ? 0 : 1)
        defer { view.searchController?.clear(); view.stopZoomState(); window.close() }
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        let field = try #require(searchField(in: view))
        var startedZoom = false
        var targetScale: CGFloat?
        let commitThenZoom: @MainActor () -> Void = {
            startedZoom = true
            #expect(controller.isSearchPending)
            _ = field.delegate?.control?(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
            switch key {
            case "z": view.vimZoomToFit()
            case "0": view.vimZoomToPageFit()
            case "=": view.vimZoom(by: 1.1)
            default: view.vimZoom(by: 1 / 1.1)
            }
            targetScale = view.viewport.animation.zoomTargetScale
            // Keep the zoom in progress while the remaining search batches finish.
            view.viewport.animation.zoomTimer?.invalidate()
        }
        let observation = view.observe(\.highlightedSelections, options: [.new]) { _, _ in
            MainActor.assumeIsolated {
                guard afterPartialPreview, !startedZoom, controller.hasVisibleHighlights else { return }
                commitThenZoom()
            }
        }
        defer { observation.invalidate() }

        enter("alpha", into: field)
        if !afterPartialPreview { commitThenZoom() }

        try await waitForTestCondition("Search completes without interrupting keyboard zoom") {
            startedZoom && !controller.isSearchPending
        }
        await nextTestMainQueueTurn()
        let target = try #require(targetScale)
        #expect(target != view.scaleFactor)
        #expect(view.viewport.animation.zoomTargetScale == target)
        #expect(view.viewport.animation.zoomAnchor != nil)
        #expect(view.currentPage === view.document?.page(at: 0))
        #expect(view.session.history.back.isEmpty)
    }

    @Test(arguments: [false, true]) @MainActor
    func readerNavigationCancelsPendingSearchJumps(afterPartialPreview: Bool) async throws {
        let (window, view) = try makeReader(pageCount: 3, wordPage: afterPartialPreview ? 0 : 1)
        defer { view.searchController?.clear(); window.close() }
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        let field = try #require(searchField(in: view))
        var navigated = false
        let commitThenNavigate: @MainActor () -> Void = {
            navigated = true
            _ = field.delegate?.control?(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
            controller.move(.next)
            view.vimGoToLastPage()
        }
        let observation = view.observe(\.highlightedSelections, options: [.new]) { _, _ in
            MainActor.assumeIsolated {
                guard afterPartialPreview, !navigated, controller.hasVisibleHighlights else { return }
                commitThenNavigate()
            }
        }
        defer { observation.invalidate() }

        enter("alpha", into: field)
        if !afterPartialPreview { commitThenNavigate() }

        try await waitForTestCondition("Search completes after explicit reader navigation") {
            navigated && !controller.isSearchPending
        }
        await nextTestMainQueueTurn()
        #expect(view.currentPage === view.document?.page(at: 2))
        #expect(view.session.history.back.count == 1)
    }

    @Test(arguments: [false, true]) @MainActor
    func suspendingReaderCancelsPendingSearchJumps(afterPartialPreview: Bool) async throws {
        let (window, view) = try makeReader(pageCount: 3, wordPage: afterPartialPreview ? 0 : 1)
        defer { view.searchController?.clear(); window.close() }
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        let field = try #require(searchField(in: view))
        var suspended = false
        var before: ReaderSnapshot?
        let commitThenSuspend: @MainActor () -> Void = {
            suspended = true
            _ = field.delegate?.control?(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
            controller.move(.next)
            before = view.snapshot()
            view.suspendInactiveTab()
        }
        let observation = view.observe(\.highlightedSelections, options: [.new]) { _, _ in
            MainActor.assumeIsolated {
                guard afterPartialPreview, !suspended, controller.hasVisibleHighlights else { return }
                commitThenSuspend()
            }
        }
        defer { observation.invalidate() }
        enter("alpha", into: field)
        if !afterPartialPreview { commitThenSuspend() }

        try await waitForTestCondition("Inactive search completes") {
            suspended && !controller.isSearchPending
        }
        await nextTestMainQueueTurn()
        #expect(NavigationHistory.sameLocation(try #require(view.snapshot()), try #require(before)))
        #expect(view.session.history.back.isEmpty)
        #expect(controller.hasVisibleHighlights)
    }

    @Test @MainActor
    func unchangedViewportDoesNotResubmitSearchHighlights() async throws {
        let (window, view) = try makeReader(pageCount: 1, wordPage: 0)
        defer { view.searchController?.clear(); window.close() }
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        enter("alpha", into: try #require(searchField(in: view)))
        try await waitForTestCondition("Search highlights the matching page") {
            view.highlightedSelections?.count == 1
        }
        let activeSelection = try #require(controller.activeSearchSelection)
        controller.refreshVisibleMatches()
        var highlightWrites = 0
        let observation = view.observe(\.highlightedSelections, options: [.new]) { _, _ in
            MainActor.assumeIsolated { highlightWrites += 1 }
        }
        defer { observation.invalidate() }

        for _ in 0..<100 { controller.refreshVisibleMatches() }

        #expect(highlightWrites == 0)
        #expect(controller.activeSearchSelection === activeSelection)
        #expect(view.highlightedSelections?.count == 1)
    }

    @Test(arguments: [SearchResultNavigator.Direction.next, .previous], [false, true]) @MainActor
    func pendingSearchMovesAccumulateBeforeOneFinalJump(direction: SearchResultNavigator.Direction, counted: Bool) async throws {
        let (window, view) = try makeReader(pageCount: 3, wordPage: nil)
        defer { view.searchController?.clear(); window.close() }
        let original = try #require(view.snapshot())
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        var queuedMoves = false
        let queueMoves: @MainActor () -> Void = {
            guard !queuedMoves, controller.hasVisibleHighlights else { return }
            queuedMoves = true
            if counted {
                controller.move(direction, count: 2)
            } else {
                controller.move(direction)
                controller.move(direction)
            }
            let stayedOnFirstPage = controller.activeSearchSelection?.pages.first === view.document?.page(at: 0)
            #expect(stayedOnFirstPage)
        }
        let observation = view.observe(\.highlightedSelections, options: [.new]) { _, _ in
            MainActor.assumeIsolated { queueMoves() }
        }
        defer { observation.invalidate() }

        enter("alpha", into: try #require(searchField(in: view)))

        let expectedPage = direction == .next ? 2 : 1
        try await waitForTestCondition("Queued search moves apply to all results") {
            controller.activeSearchSelection?.pages.first === view.document?.page(at: expectedPage)
                && !view.session.history.back.isEmpty
        }
        let source = try #require(view.session.history.back.last)
        #expect(source.pageIndex == original.pageIndex)
        #expect(source.pointOnPage == original.pointOnPage)
        #expect(view.session.history.back.count == 1)
    }

    @Test @MainActor
    func countedSearchWrapsToFinalMatchWithoutIntermediateJumps() async throws {
        let (window, view) = try makeReader(pageCount: 3, wordPage: nil)
        defer { view.searchController?.clear(); window.close() }
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        enter("alpha", into: try #require(searchField(in: view)))
        try await waitForTestCondition("Search completes with three results") {
            controller.hasVisibleHighlights && !controller.isSearchPending
        }

        view.vimSearchBy(5)
        #expect(controller.activeSearchSelection?.pages.first === view.document?.page(at: 2))
        #expect(view.session.history.back.count == 1)

        view.vimSearchBy(-4)
        #expect(controller.activeSearchSelection?.pages.first === view.document?.page(at: 1))
        view.vimSearchBy(0)
        #expect(controller.activeSearchSelection?.pages.first === view.document?.page(at: 1))
    }

    @Test @MainActor
    func replacingQueryCancelsPendingCommitAndMoves() async throws {
        let (window, view) = try makeReader(pageCount: 3, wordPage: 0)
        defer { view.searchController?.clear(); window.close() }
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        let field = try #require(searchField(in: view))
        var replacedQuery = false
        let observation = view.observe(\.highlightedSelections, options: [.new]) { _, _ in
            MainActor.assumeIsolated {
                guard !replacedQuery, controller.hasVisibleHighlights else { return }
                replacedQuery = true
                _ = field.delegate?.control?(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
                controller.move(.next)
                enter("other", into: field)
            }
        }
        defer { observation.invalidate() }

        enter("alpha", into: field)

        try await waitForTestCondition("Replacement query completes at its first result") {
            replacedQuery && !controller.isSearchPending
                && controller.activeSearchSelection?.pages.first === view.document?.page(at: 1)
        }
        #expect(view.session.history.back.isEmpty)
    }

    @Test @MainActor
    func committedSearchRecordsPositionBeforePreview() async throws {
        let (window, view) = try makeReader(pageCount: 3, wordPage: 2)
        defer { view.searchController?.clear(); window.close() }
        let original = try #require(view.snapshot())
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        let field = try #require(searchField(in: view))
        enter("alpha", into: field)
        try await waitForTestCondition("Search preview reaches its matching page") {
            guard controller.hasVisibleHighlights,
                  let selection = controller.activeSearchSelection,
                  let page = selection.pages.first,
                  page === view.document?.page(at: 2) else { return false }
            return view.convert(selection.bounds(for: page), from: page).intersects(view.bounds)
        }
        #expect(view.session.history.back.isEmpty)
        let previewSelection = try #require(controller.activeSearchSelection)

        _ = field.delegate?.control?(
            field,
            textView: NSTextView(),
            doCommandBy: #selector(NSResponder.insertNewline(_:))
        )

        let source = try #require(view.session.history.back.last)
        #expect(source.pageIndex == original.pageIndex)
        #expect(source.pointOnPage == original.pointOnPage)
        #expect(source.scrollOrigin == original.scrollOrigin)
        #expect(controller.activeSearchSelection === previewSelection)
    }

    @Test @MainActor
    func scrollingMaterializesEveryVisiblePageWithoutChangingActiveMatch() async throws {
        let (window, view) = try makeReader(pageCount: 6, wordPage: nil, pageSize: NSSize(width: 400, height: 400))
        defer { view.searchController?.clear(); window.close() }
        view.scaleFactor = 0.4
        view.layoutSubtreeIfNeeded()
        view.pdfScrollView?.layoutSubtreeIfNeeded()
        view.layoutDocumentView()
        view.goToFirstPage(nil)
        view.scrollToDocumentEdge(.top)
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        enter("alpha", into: try #require(searchField(in: view)))
        try await waitForTestCondition("Search materializes highlights on visible pages") {
            (view.highlightedSelections?.count ?? 0) >= 3
        }
        let activePage = try #require(controller.activeSearchSelection?.pages.first)
        let visibleBefore = Set(view.visiblePages.map(ObjectIdentifier.init))
        #expect(visibleBefore.count > 2)
        #expect(visibleBefore.isSubset(of: highlightedPages(in: view)))

        view.scrollToDocumentEdge(.bottom)
        try await waitForTestCondition("Scrolled pages receive highlights and offscreen pages release them") {
            let visible = Set(view.visiblePages.map(ObjectIdentifier.init))
            return !visible.isEmpty && visible != visibleBefore && !visible.contains(ObjectIdentifier(activePage))
                && highlightedPages(in: view) == visible.union([ObjectIdentifier(activePage)])
        }
        #expect(controller.activeSearchSelection?.pages.first === activePage)
    }

    @Test @MainActor
    func movingThroughDenseMatchesKeepsOnlyVisibleAndActiveHighlights() async throws {
        let (window, view) = try makeReader(pageCount: 12, wordPage: nil, multipleMatches: true)
        let controller = PDFSearchController(pdfView: view)
        view.searchController = controller
        defer { controller.clear(); window.close() }
        controller.searchSelectedText("alpha")
        try await waitForTestCondition("All dense matches indexed") { !controller.isSearchPending }
        var visited = Set<ObjectIdentifier>()
        for _ in 0..<12 {
            controller.move(.next, count: 3)
            controller.refreshVisibleMatches()
            let active = try #require(controller.activeSearchSelection?.pages.first)
            let visible = Set(view.visiblePages.map(ObjectIdentifier.init))
            visited.insert(ObjectIdentifier(active))
            #expect(highlightedPages(in: view) == visible.union([ObjectIdentifier(active)]))
            #expect((view.highlightedSelections?.count ?? 0) <= 3 * visible.count + 1)
        }
        #expect(visited.count == 12)
    }

    @Test @MainActor
    func parkingBeforeFirstPublicationRestartsTheUnfinishedSearchOnReturn() async throws {
        let (window, view) = try makeReader(pageCount: 4, wordPage: 3)
        let document = try #require(view.document)
        let controller = PDFSearchController(pdfView: view)
        view.searchController = controller
        defer { controller.clear(); window.close() }
        controller.searchSelectedText("alpha")
        try #require(controller.isSearchPending)
        view.suspendInactiveTab()
        view.parkRenderingIfPossible()
        await nextTestMainQueueTurn()
        #expect(view.document == nil)
        #expect(controller.activeSearchSelection == nil)
        window.contentView = view
        view.displayDocument(document, restoring: nil)
        try await waitForTestCondition("Resumed search finds the last page") {
            !controller.isSearchPending && controller.activeSearchSelection?.pages.first === document.page(at: 3)
        }
        #expect(view.session.history.back.isEmpty)
    }

    enum FileChange: CaseIterable { case none, moved, deleted, replaced }

    @Test(arguments: FileChange.allCases) @MainActor
    func fileSearchUsesTheOpenDocument(change: FileChange) async throws {
        let (window, view) = try makeReader(pageCount: 35, wordPage: 34)
        defer { view.searchController?.clear(); window.close() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try #require(view.document?.write(to: url) == true)
        let document = try #require(PDFDocumentLoader().tab(for: url)?.document)
        view.document = document
        view.layoutDocumentView()
        view.goToFirstPage(nil)
        let moved = url.appendingPathExtension("moved")
        defer { try? FileManager.default.removeItem(at: moved) }
        switch change {
        case .none: break
        case .moved: try FileManager.default.moveItem(at: url, to: moved)
        case .deleted: try FileManager.default.removeItem(at: url)
        case .replaced:
            let other = try makeTextPDF(pages: Array(repeating: [("other", NSPoint(x: 72, y: 650))], count: document.pageCount))
            try #require(other.dataRepresentation()).write(to: url, options: .atomic)
        }
        let controller = PDFSearchController(pdfView: view)
        view.searchController = controller
        controller.searchSelectedText("alpha")
        try await waitForTestCondition("File search completed") { !controller.isSearchPending }
        let match = try #require(controller.activeSearchSelection)
        #expect(match.string == "alpha")
        #expect(match.pages.first === document.page(at: 34))
    }

    @Test(arguments: [0, 90, 180, 270]) @MainActor
    func selectionLinesUseDisplayedTextRangeBounds(rotation: Int) async throws {
        let (window, view) = try makeReader(pageCount: 1, wordPage: 0)
        defer { window.close() }
        let page = try #require(view.document?.page(at: 0))
        page.setBounds(NSRect(x: 20, y: 30, width: 500, height: 700), for: .cropBox)
        page.rotation = rotation
        // PDFKit queues a document-view layout for rotation. Keep its window
        // alive for that turn, even when no background analysis retains it.
        await nextTestMainQueueTurn()
        let lines = view.textLines(onPageAt: 0, pageStarts: [0, page.numberOfCharacters])
        let characters = lines.flatMap(\.characters)
        let geometry = PDFPageDisplayGeometry(page: page, box: view.displayBox)
        #expect(!characters.isEmpty)
        for character in characters {
            let selection = try #require(page.selection(for: NSRange(location: character.sourceIndex, length: 1)))
            let bounds = geometry.rect(forPageRect: selection.bounds(for: page))
            #expect(character.minX == bounds.minX)
            #expect(character.centerX == bounds.midX)
            #expect(character.centerY == bounds.midY)
        }
    }

    @Test @MainActor
    func rotatedSearchMovesInDisplayedReadingOrder() async throws {
        let (window, view) = try makeReader(pageCount: 1, wordPage: 0, multipleMatches: true)
        defer { view.searchController?.clear(); window.close() }
        let page = try #require(view.document?.page(at: 0))
        page.rotation = 180
        view.layoutDocumentView()
        view.scrollToDocumentEdge(.top)
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        enter("alpha", into: try #require(searchField(in: view)))
        try await waitForTestCondition("All rotated search matches are highlighted") {
            (view.highlightedSelections?.count ?? 0) == 3
        }

        let firstY = try #require(controller.activeSearchSelection).bounds(for: page).midY
        view.vimSearchBy(1)
        let secondY = try #require(controller.activeSearchSelection).bounds(for: page).midY
        view.vimSearchBy(1)
        let thirdY = try #require(controller.activeSearchSelection).bounds(for: page).midY
        #expect(firstY < secondY)
        #expect(secondY < thirdY)
    }

    @Test @MainActor
    func rotatedSelectionCaretsUseLogicalCharacterEdges() async throws {
        let (window, view) = try makeReader(pageCount: 1, wordPage: 0)
        defer { window.close() }
        let page = try #require(view.document?.page(at: 0))
        page.rotation = 180
        await nextTestMainQueueTurn()
        let range = (try #require(page.string) as NSString).range(of: "alpha")
        let pageStarts = [0, page.numberOfCharacters]
        let start = try #require(view.textCaret(atInsertionOffset: range.location, preferTrailingEdge: false, pageStarts: pageStarts))
        let end = try #require(view.textCaret(atInsertionOffset: range.location + range.length, preferTrailingEdge: true, pageStarts: pageStarts))
        #expect(start.point.x > end.point.x)
        #expect(start.slotIndex > end.slotIndex)
    }

    @MainActor
    private func makeReader(
        pageCount: Int,
        wordPage: Int?,
        pageSize: NSSize = NSSize(width: 612, height: 792),
        multipleMatches: Bool = false
    ) throws -> (NSWindow, VellumPDFView) {
        _ = NSApplication.shared
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        for index in 0..<pageCount {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            ((wordPage == nil || wordPage == index ? "alpha" : "other") as NSString).draw(
                at: NSPoint(x: 72, y: pageSize.height - 100),
                withAttributes: [.font: NSFont.systemFont(ofSize: 18)]
            )
            if multipleMatches {
                for y: CGFloat in [300, 100] {
                    ("alpha" as NSString).draw(at: NSPoint(x: 72, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
                }
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = VellumPDFView(frame: window.contentView!.bounds)
        window.contentView = view
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(data: data as Data)
        view.autoScales = false
        view.scaleFactor = 1
        view.layoutSubtreeIfNeeded()
        view.pdfScrollView?.layoutSubtreeIfNeeded()
        view.layoutDocumentView()
        view.goToFirstPage(nil)
        view.scrollToDocumentEdge(.top)
        return (window, view)
    }

    @MainActor
    private func searchField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { searchField(in: $0) }.first
    }

    @MainActor
    private func enter(_ query: String, into field: NSTextField) {
        field.stringValue = query
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    @MainActor
    private func highlightedPages(in view: VellumPDFView) -> Set<ObjectIdentifier> {
        Set((view.highlightedSelections ?? []).flatMap(\.pages).map(ObjectIdentifier.init))
    }

}
