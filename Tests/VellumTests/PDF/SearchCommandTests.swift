@preconcurrency import AppKit
@preconcurrency import PDFKit
import Testing
@testable import VellumCore

@Suite("Search command")
struct SearchCommandTests {
    @Test(arguments: ["alpha", nil] as [String?])
    @MainActor
    func committingCompletedPreviewDoesNotScanAgain(text: String?) async throws {
        let (view, controller, field, pages) = try makeCountingSearchReader(texts: [text, text])
        defer { controller.clear() }
        enter("alpha", into: field)
        try await waitForTestCondition("Preview scans every page") {
            pages.allSatisfy { $0.stringReads > 0 }
        }
        let stringReads = pages.map(\.stringReads)
        let boundsReads = pages.map(\.characterBoundsReads)
        if text != nil { #expect(boundsReads.allSatisfy { $0 > 0 }) }

        commit(field)
        commit(field)

        #expect(pages.map(\.stringReads) == stringReads)
        #expect(pages.map(\.characterBoundsReads) == boundsReads)
        #expect(controller.hasVisibleHighlights == (text != nil))
        #expect(view.searchController === controller)
    }

    @Test
    @MainActor
    func committingPartialPreviewContinuesWithoutScanningSynchronously() async throws {
        let (view, controller, field, pages) = try makeCountingSearchReader(texts: ["alpha", "alpha", "alpha"])
        defer { controller.clear() }
        var committedPartialPreview = false
        let commitPartialPreview: @MainActor () -> Void = {
            guard !committedPartialPreview, controller.hasVisibleHighlights,
                  pages[0].stringReads > 0, pages[1].stringReads == 0 else { return }
            committedPartialPreview = true
            let stringReads = pages.map(\.stringReads)
            let boundsReads = pages.map(\.characterBoundsReads)
            commit(field)
            #expect(pages.map(\.stringReads) == stringReads)
            #expect(pages.map(\.characterBoundsReads) == boundsReads)
        }
        let observation = view.observe(\.highlightedSelections, options: [.new]) { _, _ in
            MainActor.assumeIsolated { commitPartialPreview() }
        }
        defer { observation.invalidate() }

        enter("alpha", into: field)

        try await waitForTestCondition("Return commits the first partial preview") { committedPartialPreview }
        try await waitForTestCondition("Committed preview scans the remaining pages") {
            pages.allSatisfy { $0.stringReads > 0 && $0.characterBoundsReads > 0 }
        }
        #expect(controller.hasVisibleHighlights)
    }

    @Test(arguments: [PDFSearchController.Direction.next, .previous])
    @MainActor
    func movingPartialPreviewContinuesWithoutScanningSynchronously(direction: PDFSearchController.Direction) async throws {
        let (view, controller, field, pages) = try makeCountingSearchReader(texts: ["alpha", "alpha", "alpha"])
        defer { controller.clear() }
        var movedPartialPreview = false
        let movePartialPreview: @MainActor () -> Void = {
            guard !movedPartialPreview, controller.hasVisibleHighlights,
                  pages[0].stringReads > 0, pages[1].stringReads == 0 else { return }
            movedPartialPreview = true
            let stringReads = pages.map(\.stringReads)
            let boundsReads = pages.map(\.characterBoundsReads)
            controller.move(direction)
            let stringReadsAfterMove = pages.map(\.stringReads)
            let boundsReadsAfterMove = pages.map(\.characterBoundsReads)
            #expect(stringReadsAfterMove == stringReads)
            #expect(boundsReadsAfterMove == boundsReads)
        }
        let observation = view.observe(\.highlightedSelections, options: [.new]) { _, _ in
            MainActor.assumeIsolated { movePartialPreview() }
        }
        defer { observation.invalidate() }

        enter("alpha", into: field)

        try await waitForTestCondition("Movement queues during the partial preview") { movedPartialPreview }
        try await waitForTestCondition("Search movement scans the remaining pages") {
            pages.allSatisfy { $0.stringReads > 0 && $0.characterBoundsReads > 0 }
        }
        #expect(controller.hasVisibleHighlights)
    }

    @Test(arguments: [false, true])
    @MainActor
    func dismissingPartialPreviewCancelsPendingCommitAndMoves(clear: Bool) async throws {
        let (view, controller, field, pages) = try makeCountingSearchReader(texts: ["alpha", "alpha", "alpha"])
        defer { controller.clear() }
        var dismissed = false
        let observation = view.observe(\.highlightedSelections, options: [.new]) { _, _ in
            MainActor.assumeIsolated {
                guard !dismissed, controller.hasVisibleHighlights else { return }
                dismissed = true
                commit(field)
                controller.move(.next)
                if clear {
                    controller.clear()
                } else {
                    #expect(controller.handleEscape())
                }
            }
        }
        defer { observation.invalidate() }

        enter("alpha", into: field)

        try await waitForTestCondition("Partial search is dismissed") { dismissed }
        await nextTestMainQueueTurn()
        #expect(pages[1].stringReads == 0)
        #expect(!controller.hasVisibleHighlights)
        #expect(view.highlightedSelections?.isEmpty == true)
        #expect(controller.canHandleEscape == !clear)
    }

    @Test
    @MainActor
    func replacementDocumentIsScannedInsteadOfReusingCompletedPreview() async throws {
        let (view, controller, field, pages) = try makeCountingSearchReader(texts: ["alpha"])
        defer { controller.clear() }
        enter("alpha", into: field)
        try await waitForTestCondition("Original preview completes") { pages[0].characterBoundsReads > 0 }
        let replacement = PDFDocument()
        let replacementPage = SearchReadCountingPage(text: "other")
        replacement.insert(replacementPage, at: 0)
        view.document = replacement
        replacementPage.resetCounts()

        commit(field)

        #expect(replacementPage.stringReads == 0)
        try await waitForTestCondition("Replacement search scans its document") { replacementPage.stringReads > 0 }
        #expect(!controller.hasVisibleHighlights)
    }

    @Test
    @MainActor
    func escapeKeepsProgressiveResultsHiddenUntilNextSearchMove() async throws {
        let (document, view, controller, field) = try makeTwoPageSearchReader()
        defer { controller.clear() }

        var escaped = false
        // Escape at the first partial publication, before the next page can be scanned.
        let observation = view.observe(\.highlightedSelections, options: [.new]) { _, change in
            let highlightedCount = change.newValue.flatMap { $0 }?.count
            MainActor.assumeIsolated {
                guard !escaped, controller.hasVisibleHighlights else { return }
                escaped = true
                #expect(highlightedCount == 1)
                #expect(controller.handleEscape())
                #expect(!controller.hasVisibleHighlights)
            }
        }
        defer { observation.invalidate() }

        enter("alpha", into: field)

        try await waitForTestCondition("Escape dismisses the first progressive search publication") { escaped }
        await nextTestMainQueueTurn()
        #expect(!controller.hasVisibleHighlights)
        #expect(view.highlightedSelections?.isEmpty == true)

        view.vimSearchNext()
        try await waitForTestCondition("Next resumes the search and advances to the next page") {
            controller.hasVisibleHighlights
                && controller.activeSearchSelection?.pages.first === document.page(at: 1)
        }
    }

    @Test
    @MainActor
    func reclaimedHiddenSearchRestoresItsTextTargetAndNavigation() async throws {
        let (document, view, controller, field) = try makeTwoPageSearchReader()
        defer { controller.clear() }
        enter("alpha", into: field)
        try await waitForTestCondition("Both pages are searched") {
            !controller.isSearchPending && controller.hasVisibleHighlights
        }
        commit(field)
        view.vimSearchNext()
        #expect(controller.activeSearchSelection?.pages.first === document.page(at: 1))
        let oldSelection = try #require(controller.activeSearchSelection)
        #expect(controller.handleEscape())
        #expect(!controller.needsAttachedDocument)
        let rebuilt = try #require(controller.activeSearchSelection)
        #expect(rebuilt !== oldSelection)
        #expect(rebuilt.pages.first === document.page(at: 1))
        #expect(rebuilt.string == oldSelection.string)

        controller.releaseInactiveCaches()
        view.document = nil
        view.document = document
        controller.refreshVisibleMatches()
        #expect(view.highlightedSelections?.isEmpty != false)

        #expect(controller.materializeActiveMatch())
        #expect(view.currentSelection?.string == "alpha")
        #expect(view.currentSelection?.pages.first === document.page(at: 1))
        #expect(view.highlightedSelections?.isEmpty != false)
        view.vimSearchPrevious()
        #expect(controller.hasVisibleHighlights)
        #expect(controller.activeSearchSelection?.pages.first === document.page(at: 0))
    }

    @Test
    func resultNavigatorChoosesLaterResultOnSamePage() {
        let locations = [
            SearchResultLocation(
                pageIndex: 2,
                boundsInDisplay: NSRect(x: 20, y: 760, width: 60, height: 16),
                documentOrder: 0
            ),
            SearchResultLocation(
                pageIndex: 2,
                boundsInDisplay: NSRect(x: 20, y: 500, width: 60, height: 16),
                documentOrder: 1
            ),
            SearchResultLocation(
                pageIndex: 3,
                boundsInDisplay: NSRect(x: 20, y: 780, width: 60, height: 16),
                documentOrder: 2
            )
        ]

        let index = SearchResultNavigator.firstIndex(
            atOrAfter: SearchAnchor(pageIndex: 2, pointInDisplay: NSPoint(x: 0, y: 620)),
            in: locations
        )

        #expect(index == 1)
    }

    @Test
    func resultNavigatorFallsThroughToLaterPage() {
        let locations = [
            SearchResultLocation(
                pageIndex: 2,
                boundsInDisplay: NSRect(x: 20, y: 760, width: 60, height: 16),
                documentOrder: 0
            ),
            SearchResultLocation(
                pageIndex: 3,
                boundsInDisplay: NSRect(x: 20, y: 780, width: 60, height: 16),
                documentOrder: 1
            )
        ]

        let index = SearchResultNavigator.firstIndex(
            atOrAfter: SearchAnchor(pageIndex: 2, pointInDisplay: NSPoint(x: 0, y: 100)),
            in: locations
        )

        #expect(index == 1)
    }

    @Test
    func resultNavigatorUsesXPositionOnSameLine() {
        let locations = [
            SearchResultLocation(
                pageIndex: 1,
                boundsInDisplay: NSRect(x: 40, y: 300, width: 40, height: 18),
                documentOrder: 0
            ),
            SearchResultLocation(
                pageIndex: 1,
                boundsInDisplay: NSRect(x: 160, y: 300, width: 40, height: 18),
                documentOrder: 1
            )
        ]

        let index = SearchResultNavigator.firstIndex(
            atOrAfter: SearchAnchor(pageIndex: 1, pointInDisplay: NSPoint(x: 100, y: 309)),
            in: locations
        )

        #expect(index == 1)
    }

    @Test
    func resultNavigatorKeepsMatchWhenAnchorIsAtMatchStart() {
        let locations = [
            SearchResultLocation(
                pageIndex: 1,
                boundsInDisplay: NSRect(x: 40, y: 300, width: 40, height: 18),
                documentOrder: 0
            ),
            SearchResultLocation(
                pageIndex: 1,
                boundsInDisplay: NSRect(x: 160, y: 300, width: 40, height: 18),
                documentOrder: 1
            )
        ]

        let index = SearchResultNavigator.firstIndex(
            atOrAfter: SearchAnchor(pageIndex: 1, pointInDisplay: NSPoint(x: 40, y: 300)),
            in: locations
        )

        #expect(index == 0)
    }

    @Test
    func resultNavigatorChoosesPreviousResultFromAnchor() {
        let locations = [
            SearchResultLocation(
                pageIndex: 1,
                boundsInDisplay: NSRect(x: 40, y: 760, width: 40, height: 18),
                documentOrder: 0
            ),
            SearchResultLocation(
                pageIndex: 1,
                boundsInDisplay: NSRect(x: 40, y: 300, width: 40, height: 18),
                documentOrder: 1
            ),
            SearchResultLocation(
                pageIndex: 2,
                boundsInDisplay: NSRect(x: 40, y: 760, width: 40, height: 18),
                documentOrder: 2
            )
        ]

        let index = SearchResultNavigator.lastIndex(
            beforeOrAt: SearchAnchor(pageIndex: 1, pointInDisplay: NSPoint(x: 0, y: 620)),
            in: locations
        )

        #expect(index == 0)
    }

    @Test(arguments: [SearchResultNavigator.Direction.next, .previous])
    func anchoredMoveAdvancesWhenAnchorResolvesToCurrentResult(direction: SearchResultNavigator.Direction) {
        let index = SearchResultNavigator.resolvedAnchoredMoveIndex(
            anchoredIndex: 2,
            activeIndex: 2,
            resultCount: 5,
            direction: direction
        )

        #expect(index == (direction == .next ? 3 : 1))
    }

    @Test
    func anchoredMoveUsesRecomputedAnchorWhenItChanged() {
        let index = SearchResultNavigator.resolvedAnchoredMoveIndex(
            anchoredIndex: 4,
            activeIndex: 2,
            resultCount: 5,
            direction: .next
        )

        #expect(index == 4)
    }

    @Test
    func resultLocationsSortByPageReadingPositionAndX() {
        let locations = [
            SearchResultLocation(
                pageIndex: 2,
                boundsInDisplay: NSRect(x: 20, y: 700, width: 40, height: 18),
                documentOrder: 3
            ),
            SearchResultLocation(
                pageIndex: 1,
                boundsInDisplay: NSRect(x: 140, y: 500, width: 40, height: 18),
                documentOrder: 2
            ),
            SearchResultLocation(
                pageIndex: 1,
                boundsInDisplay: NSRect(x: 40, y: 500, width: 40, height: 18),
                documentOrder: 1
            ),
            SearchResultLocation(
                pageIndex: 1,
                boundsInDisplay: NSRect(x: 20, y: 760, width: 40, height: 18),
                documentOrder: 0
            )
        ]

        let sorted = SearchResultLocation.orderedIndices(locations).map { locations[$0] }

        #expect(sorted.map(\.documentOrder) == [0, 1, 2, 3])
    }

    @Test
    func nearbySearchRowsHaveTheSameOrderForEveryInputPermutation() {
        let locations = [
            SearchResultLocation(pageIndex: 0, boundsInDisplay: NSRect(x: 10, y: 100, width: 1, height: 1), documentOrder: 0),
            SearchResultLocation(pageIndex: 0, boundsInDisplay: NSRect(x: 20, y: 101.5, width: 1, height: 1), documentOrder: 1),
            SearchResultLocation(pageIndex: 0, boundsInDisplay: NSRect(x: 30, y: 103, width: 1, height: 1), documentOrder: 2)
        ]
        // Pairwise tolerance previously produced 0 < 1 < 2 < 0.
        for order in [[0, 1, 2], [0, 2, 1], [1, 0, 2], [1, 2, 0], [2, 0, 1], [2, 1, 0]] {
            let shuffled = order.map { locations[$0] }
            let sorted = SearchResultLocation.orderedIndices(shuffled).map { shuffled[$0] }
            #expect(sorted.map(\.documentOrder) == [1, 2, 0])
        }
    }

    @Test
    func textFinderMatchesCaseAndDiacriticsInsensitively() {
        let matches = SearchTextFinder.matches(
            in: "Cafe CAFÉ cafe",
            term: "café",
            pageIndex: 4,
            startingDocumentOrder: 7
        )

        #expect(matches.map(\.pageIndex) == [4, 4, 4])
        #expect(matches.map(\.documentOrder) == [7, 8, 9])
        #expect(matches.map(\.range.location) == [0, 5, 10])
    }

    @Test
    func textFinderFindsMultipleMatchesOnOnePage() {
        let matches = SearchTextFinder.matches(
            in: "alpha beta alpha alpha",
            term: "alpha",
            pageIndex: 2,
            startingDocumentOrder: 3
        )

        #expect(matches.map(\.range.location) == [0, 11, 17])
        #expect(matches.map(\.range.length) == [5, 5, 5])
        #expect(matches.map(\.documentOrder) == [3, 4, 5])
    }

    @Test
    func textFinderRejectsEmptyInputs() {
        #expect(
            SearchTextFinder.matches(
                in: "",
                term: "needle",
                pageIndex: 0,
                startingDocumentOrder: 0
            ).isEmpty
        )
        #expect(
            SearchTextFinder.matches(
                in: "haystack",
                term: "",
                pageIndex: 0,
                startingDocumentOrder: 0
            ).isEmpty
        )
    }

    @Test
    func previewSearchScansForwardFromCurrentPageBeforeWrapping() {
        #expect(PDFSearchController.previewPageScanOrder(pageCount: 5, anchorPageIndex: 2) == [2, 3, 4, 0, 1])
        #expect(PDFSearchController.previewPageScanOrder(pageCount: 5, anchorPageIndex: -3) == [0, 1, 2, 3, 4])
        #expect(PDFSearchController.previewPageScanOrder(pageCount: 5, anchorPageIndex: 12) == [4, 0, 1, 2, 3])
        #expect(PDFSearchController.previewPageScanOrder(pageCount: 0, anchorPageIndex: 2) == [])
    }

    @Test
    func activePreviewMatchIsPreservedWhenFullResultsArePublished() {
        let activeMatch = SearchTextMatch(
            pageIndex: 2,
            range: NSRange(location: 40, length: 3),
            documentOrder: 0
        )
        let results = [
            PDFSearchResult(
                match: SearchTextMatch(pageIndex: 0, range: NSRange(location: 12, length: 3), documentOrder: 0),
                location: nil
            ),
            PDFSearchResult(
                match: SearchTextMatch(pageIndex: 2, range: NSRange(location: 40, length: 3), documentOrder: 4),
                location: nil
            ),
            PDFSearchResult(
                match: SearchTextMatch(pageIndex: 2, range: NSRange(location: 90, length: 3), documentOrder: 5),
                location: nil
            )
        ]

        #expect(PDFSearchController.index(of: activeMatch, in: results) == 1)
    }

    @Test(arguments: [false, true])
    func readingAnchorUsesVisualTop(isFlipped: Bool) {
        #expect(SearchReadingAnchor.pointY(visibleMinY: 100, visibleHeight: 900, isFlipped: isFlipped)
                == (isFlipped ? 100 : 1000))
    }

    @Test(arguments: [
        (#selector(NSResponder.insertNewline(_:)), SearchCommandEditingAction.commit as SearchCommandEditingAction?),
        (#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), .commit),
        (#selector(NSResponder.cancelOperation(_:)), .cancel),
        (#selector(NSResponder.moveDown(_:)), nil)
    ])
    func fieldEditorCommandsMapToTheirAction(selector: Selector, expected: SearchCommandEditingAction?) {
        #expect(SearchCommandEditingCommand.action(for: selector) == expected)
    }

    @MainActor
    private func makeTwoPageSearchReader() throws -> (PDFDocument, VellumPDFView, PDFSearchController, NSTextField) {
        _ = NSApplication.shared
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        for _ in 0..<2 {
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            ("alpha" as NSString).draw(
                at: NSPoint(x: 72, y: 720),
                withAttributes: [.font: NSFont.systemFont(ofSize: 18)]
            )
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }
        context.closePDF()

        let document = try #require(PDFDocument(data: data as Data))
        let view = VellumPDFView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.document = document
        view.beginSearchCommand()
        let controller = try #require(view.searchController)
        let field = try #require(searchField(in: view))
        return (document, view, controller, field)
    }

    @MainActor
    private func searchField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable { return field }
        return view.subviews.lazy.compactMap { searchField(in: $0) }.first
    }

    @MainActor
    private func makeCountingSearchReader(texts: [String?]) throws -> (
        VellumPDFView, PDFSearchController, NSTextField, [SearchReadCountingPage]
    ) {
        _ = NSApplication.shared
        let document = PDFDocument()
        let pages = texts.map(SearchReadCountingPage.init(text:))
        for (index, page) in pages.enumerated() { document.insert(page, at: index) }
        let view = VellumPDFView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.document = document
        view.beginSearchCommand()
        let field = try #require(searchField(in: view))
        let controller = try #require(view.searchController)
        pages.forEach { $0.resetCounts() }
        return (view, controller, field, pages)
    }

    @MainActor
    private func enter(_ query: String, into field: NSTextField) {
        field.stringValue = query
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    @MainActor
    private func commit(_ field: NSTextField) {
        _ = field.delegate?.control?(field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
    }
}

private final class SearchReadCountingPage: PDFPage {
    private let text: String?
    var stringReads = 0
    var characterBoundsReads = 0

    init(text: String?) {
        self.text = text
        super.init()
        setBounds(NSRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
    }

    override var string: String? {
        stringReads += 1
        return text
    }

    override var numberOfCharacters: Int { (text as NSString?)?.length ?? 0 }

    override func characterBounds(at index: Int) -> CGRect {
        characterBoundsReads += 1
        return NSRect(x: 72 + index * 10, y: 720, width: 8, height: 16)
    }

    func resetCounts() {
        stringReads = 0
        characterBoundsReads = 0
    }
}
