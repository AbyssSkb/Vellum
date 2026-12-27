@preconcurrency import AppKit
@preconcurrency import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("PDF search recreation")
struct PDFSearchRecreationTests {
    @Test(arguments: [false, true])
    func completedSearchRebuildsTheSameRangeAndPresentation(hidden: Bool) async throws {
        let pdf = try makeTextPDF(pages: [[
            ("alpha first", NSPoint(x: 72, y: 710)),
            ("alpha second", NSPoint(x: 72, y: 640)),
            ("alpha last", NSPoint(x: 72, y: 570))
        ]])
        let bytes = try #require(pdf.dataRepresentation())
        let original = try reader(bytes)
        let search = try #require(original.searchController)
        let page = try #require(original.document?.page(at: 0))
        let matches = SearchTextFinder.matches(in: try #require(page.string), term: "alpha")
        let firstRange = try #require(matches.first)
        let first = try #require(page.selection(for: firstRange))
        original.setCurrentSelection(first, animate: false)
        original.vimSearchSelectedText()
        try await waitForTestCondition("Selected text search completes") { !search.isSearchPending }
        original.vimSearchNext()
        let selected = try #require(search.activeSearchSelection)
        let bounds = selected.bounds(for: page)
        let lastRange = try #require(matches.last)
        let last = try #require(page.selection(for: lastRange))
        #expect(bounds == last.bounds(for: page))
        if hidden { #expect(search.handleEscape()) }
        search.park()
        original.document = nil
        let session = try #require(search.detachForRecreation())
        #expect(search.activeSearchSelection == nil)
        #expect(overlay(in: original) == nil)

        let replacement = try reader(bytes, session: session)
        let restored = try #require(replacement.searchController)
        defer { restored.clear() }
        let newPage = try #require(replacement.document?.page(at: 0))
        #expect(newPage !== page)
        restored.resume()
        #expect(!restored.isSearchPending)
        let active = try #require(restored.activeSearchSelection)
        #expect(active !== selected)
        #expect(active.pages.first === newPage)
        #expect(active.bounds(for: newPage) == bounds)
        #expect(restored.hasVisibleHighlights == !hidden)
        if hidden {
            #expect(overlay(in: replacement) == nil)
            #expect(replacement.highlightedSelections?.isEmpty != false)
        } else {
            let highlights = try #require(replacement.highlightedSelections)
            #expect(highlights.contains { $0.bounds(for: newPage) == bounds })
            #expect(highlights.allSatisfy { $0.pages.first === newPage })
            try expectMini(in: replacement, status: "3 / 3")
        }
        replacement.vimSearchNext()
        #expect(restored.activeSearchSelection?.bounds(for: newPage) == first.bounds(for: page))
        try expectMini(in: replacement, status: "1 / 3")
        restored.clear()
        #expect(!restored.canHandleEscape)
        #expect(restored.detachForRecreation() == nil)
    }

    @Test(arguments: [false, true])
    func pendingSearchResumesItsAnchorAndQueuedMoves(afterPartialBatch: Bool) async throws {
        let pdf = try makeTextPDF(pages: Array(repeating: [("alpha", NSPoint(x: 72, y: 650))], count: 4))
        let bytes = try #require(pdf.dataRepresentation())
        let original = try reader(bytes)
        let search = try #require(original.searchController)
        let source = try #require(original.document?.page(at: 1))
        original.setCurrentSelection(try #require(source.selection(for: NSRange(location: 0, length: 5))), animate: false)
        var saved: SearchSession?
        let observation = original.observe(\.highlightedSelections, options: [.new]) { _, _ in
            MainActor.assumeIsolated {
                guard afterPartialBatch, search.isSearchPending, search.hasVisibleHighlights else { return }
                saved = search.detachForRecreation()
            }
        }
        defer { observation.invalidate() }
        original.vimSearchSelectedText()
        original.vimSearchBy(2)
        if afterPartialBatch {
            try await waitForTestCondition("First batch detached") { saved != nil }
        } else {
            saved = search.detachForRecreation()
        }
        original.document = nil

        let replacement = try reader(bytes, session: try #require(saved))
        let restored = try #require(replacement.searchController)
        defer { restored.clear() }
        restored.resume()
        #expect(restored.isSearchPending)
        if afterPartialBatch {
            #expect(restored.activeSearchSelection?.pages.first === replacement.document?.page(at: 1))
        }
        try await waitForTestCondition("Rebound search completes") { !restored.isSearchPending }
        // From the selection on page 1, the first subsequent hit is page 2;
        // two queued moves wrap to page 0, counting each scanned page once.
        #expect(restored.activeSearchSelection?.pages.first === replacement.document?.page(at: 0))
        try expectMini(in: replacement, status: "1 / 4")
        #expect(!search.hasTextTarget)
        #expect(original.highlightedSelections?.isEmpty != false)
        #expect(overlay(in: original) == nil)
    }

    private func reader(_ bytes: Data, session: SearchSession = SearchSession()) throws -> VellumPDFView {
        _ = NSApplication.shared
        let view = VellumPDFView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        view.document = try #require(PDFDocument(data: bytes))
        view.layoutDocumentView()
        view.searchController = PDFSearchController(pdfView: view, session: session)
        return view
    }

    private func overlay(in view: VellumPDFView) -> SearchCommandOverlayView? {
        view.subviews.compactMap { $0 as? SearchCommandOverlayView }.first
    }

    private func expectMini(in view: VellumPDFView, status: String) throws {
        let hud = try #require(overlay(in: view))
        let surface = try #require(hud.subviews.first)
        let labels = surface.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isHidden }
        #expect(labels.contains { $0.identifier?.rawValue == "pdf-search-query" && $0.stringValue == "alpha" })
        #expect(labels.contains { $0.identifier?.rawValue == "pdf-search-status" && $0.stringValue == status })
        #expect(!hud.ownsFocus)
    }
}
