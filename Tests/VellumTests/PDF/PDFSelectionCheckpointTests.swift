@preconcurrency import AppKit
@preconcurrency import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("PDF selection checkpoints")
struct PDFSelectionCheckpointTests {
    @Test
    func discontiguousSelectionAndDifferentHistoryRestoreWithoutScrollingOrFocusing() async throws {
        let document = try makeTextPDF(pages: [
            [("previous", NSPoint(x: 72, y: 720))],
            [("left omitted right", NSPoint(x: 72, y: 720))],
            [("tail", NSPoint(x: 72, y: 720))]
        ])
        let original = reader(document)
        original.setCurrentSelection(try selection("previous", in: document, page: 0), animate: false)
        try #require(original.vimSwapTextSelectionEndpoint())
        let previous = try #require(original.selectionController.saved)
        let selected = try selection("left", in: document, page: 1)
        selected.add(try selection("right", in: document, page: 1))
        selected.add(try selection("tail", in: document, page: 2))
        original.setCurrentSelection(selected, animate: false)
        original.selectionController.saved = previous
        let checkpoint = try #require(original.selectionController.checkpoint())

        let fresh = try reload(document)
        let view = reader(fresh)
        let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            view.stopViewportMovement()
            view.document = nil
            window.close()
        }
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        window.contentView?.addSubview(view)
        window.contentView?.addSubview(editor)
        view.layoutDocumentView()
        view.scrollToDocumentEdge(.top)
        await nextTestMainQueueTurn()
        try #require(window.makeFirstResponder(editor))
        let clip = try #require(view.pdfScrollView).contentView
        let origin = clip.bounds.origin

        view.selectionController.restore(checkpoint)

        #expect(window.firstResponder === editor)
        #expect(clip.bounds.origin == origin)
        let current = try #require(view.currentSelection)
        let page = try #require(fresh.page(at: 1))
        #expect(current.pages.first === page)
        #expect(current.pages.last === fresh.page(at: 2))
        #expect(current.string == selected.string)
        try #require(current.numberOfTextRanges(on: page) == 2)
        #expect(current.range(at: 0, on: page) == NSRange(location: 0, length: 4))
        #expect(current.range(at: 1, on: page) == NSRange(location: 13, length: 5))
        view.vimRestoreTextSelection()
        #expect(view.currentSelection?.string == "previous")
        #expect(view.currentSelection?.pages.first === fresh.page(at: 0))
        #expect(view.selectionController.navigation == previous.navigationState)
    }

    @Test
    func previousOnlyKeepsVerticalColumnForNextMotion() throws {
        let document = try makeTextPDF(pages: [[
            ("one two three", NSPoint(x: 72, y: 720)),
            ("four five six", NSPoint(x: 72, y: 680)),
            ("seven eight nine", NSPoint(x: 72, y: 640))
        ]])
        let original = reader(document)
        original.setCurrentSelection(try selection("two", in: document, page: 0), animate: false)
        try #require(original.vimNavigateTextSelection("j"))
        let state = try #require(original.selectionController.navigation)
        let column = try #require(state.preferredX)
        let text = try #require(original.currentSelection?.string)
        original.clearTextSelectionForVimNavigation()
        let checkpoint = try #require(original.selectionController.checkpoint())
        let fresh = try reload(document)
        let view = reader(fresh)

        view.selectionController.restore(checkpoint)

        #expect(view.currentSelection == nil)
        #expect(view.selectionController.navigation == nil)
        view.vimRestoreTextSelection()
        #expect(view.currentSelection?.pages.first === fresh.page(at: 0))
        #expect(view.currentSelection?.string == text)
        #expect(view.selectionController.navigation == state)
        try #require(view.vimNavigateTextSelection("j"))
        let next = try #require(view.selectionController.navigation)
        #expect(next.preferredX == column)
        #expect(next.extentOffset > state.extentOffset)
    }

    @Test
    func reversedCrossPageSelectionContinuesInItsOriginalOffsetWindow() throws {
        let document = try makeTextPDF(pages: ["unrelated", "north", "south"].map {
            [($0, NSPoint(x: 72, y: 720))]
        })
        let original = reader(document)
        original.setCurrentSelection(try selection("south", in: document, page: 2), animate: false)
        try #require(original.vimSwapTextSelectionEndpoint())
        try #require(original.vimNavigateTextSelection("h"))
        let state = try #require(original.selectionController.navigation)
        original.selectionController.saved = nil
        let checkpoint = try #require(original.selectionController.checkpoint())
        let fresh = try reload(document)
        let view = reader(fresh)

        view.selectionController.restore(checkpoint)

        #expect(view.selectionController.saved == nil)
        #expect(view.selectionController.navigation == state)
        try #require(view.vimNavigateTextSelection("h"))
        let first = try #require(fresh.page(at: 1))
        let current = try #require(view.currentSelection)
        try #require(current.numberOfTextRanges(on: first) == 1)
        #expect(current.range(at: 0, on: first) == NSRange(location: first.numberOfCharacters - 2, length: 2))
        #expect(view.selectionController.navigation?.anchorOffset == state.anchorOffset)
        #expect(view.selectionController.navigation?.extentOffset == state.extentOffset - 1)
    }

    @Test
    func staleHistoryPinsAndInvalidRangesCannotPartiallyRestore() throws {
        let document = try makeTextPDF(pages: [[("first second", NSPoint(x: 72, y: 720))]])
        let source = reader(document)
        let empty = try #require(source.selectionController.checkpoint())
        source.setCurrentSelection(try selection("second", in: document, page: 0), animate: false)
        let checkpoint = try #require(source.selectionController.checkpoint())
        let shorter = try makeTextPDF(pages: [[("tiny", NSPoint(x: 72, y: 720))]])
        let view = reader(shorter)
        view.setCurrentSelection(try selection("tiny", in: shorter, page: 0), animate: false)
        view.selectionController.restore(checkpoint)
        #expect(view.currentSelection?.string == "tiny")
        #expect(view.selectionController.saved?.selection.string == "tiny")

        view.selectionController.saved = try #require(source.selectionController.saved)
        #expect(view.selectionController.checkpoint() == nil)
        view.selectionController.restore(empty)
        #expect(view.currentSelection == nil)
        #expect(view.selectionController.navigation == nil)
        #expect(view.selectionController.saved == nil)
    }

    private func reader(_ document: PDFDocument) -> VellumPDFView {
        _ = NSApplication.shared
        let view = VellumPDFView(frame: NSRect(x: 0, y: 0, width: 700, height: 280))
        view.displayMode = .singlePageContinuous
        view.document = document
        view.autoScales = false
        view.scaleFactor = 1
        return view
    }

    private func reload(_ document: PDFDocument) throws -> PDFDocument {
        let data = try #require(document.dataRepresentation())
        return try #require(PDFDocument(data: data))
    }

    private func selection(_ phrase: String, in document: PDFDocument, page index: Int) throws -> PDFSelection {
        let page = try #require(document.page(at: index))
        let text = try #require(page.string as NSString?)
        let range = text.range(of: phrase)
        try #require(range.location != NSNotFound)
        return try #require(page.selection(for: range))
    }
}
