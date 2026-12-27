import AppKit
import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("Shared PDF layout and text objects")
struct PageLayoutEngineTests {
    @Test(arguments: [0, 90, 180, 270])
    func interleavedColumnsHaveIndependentParagraphsAndCountedJumps(rotation: Int) throws {
        let document = try makeTextPDF(pages: [[
            ("Left opening", CGPoint(x: 70, y: 665)), ("Right opening", CGPoint(x: 330, y: 665)),
            ("left continuation", CGPoint(x: 70, y: 641)), ("right continuation", CGPoint(x: 330, y: 641)),
            ("Next paragraph", CGPoint(x: 70, y: 575)), ("Final paragraph", CGPoint(x: 330, y: 575))
        ], [], [("Following page", CGPoint(x: 80, y: 610))]])
        let page = try #require(document.page(at: 0))
        page.setBounds(CGRect(x: 30, y: 60, width: 520, height: 650), for: .cropBox)
        page.rotation = rotation
        let view = VellumPDFView(frame: .zero)
        view.document = document
        view.displayBox = .cropBox
        let text = try #require(page.string as NSString?)
        view.setCurrentSelection(page.selection(for: text.range(of: "Left")), animate: false)
        view.vimSelectInnerParagraph()
        let paragraph = try #require(view.currentSelection)
        #expect(view.selectionController.copyText(for: paragraph) == "Left opening\nleft continuation")
        #expect(paragraph.string?.contains("Right") == false)
        view.vimMoveByParagraph(2)
        #expect(view.currentSelection?.string == "Right")
        view.vimMoveByParagraph(2)
        #expect(view.currentSelection?.string == "Following")
        #expect(view.currentSelection?.pages.first === document.page(at: 2))
        let atEnd = view.currentSelection
        view.vimMoveByParagraph(1)
        #expect(view.currentSelection === atEnd)
        view.vimMoveByParagraph(-3)
        #expect(view.currentSelection?.string == "Next")
    }

    @Test(arguments: [false, true])
    func wordAndMouseExpansionExcludeTheOtherColumn(reversed: Bool) throws {
        let document = try makeTextPDF(pages: [[
            ("first second", CGPoint(x: 45, y: 680)), ("unrelated", CGPoint(x: 350, y: 680)),
            ("third fourth", CGPoint(x: 45, y: 655)), ("elsewhere", CGPoint(x: 350, y: 655))
        ]])
        let page = try #require(document.page(at: 0))
        let text = try #require(page.string as NSString?)
        let view = VellumPDFView(frame: .zero)
        view.document = document
        let second = text.range(of: "second"), third = text.range(of: "third")
        view.setCurrentSelection(page.selection(for: second), animate: false)
        try #require(view.vimNavigateTextSelection("e"))
        let keyboard = try #require(view.currentSelection)
        #expect(view.selectionController.copyText(for: keyboard) == "second\nthird")
        let start = MouseTextSelectionEndpoint(pageIndex: 0, lowerOffset: second.location, upperOffset: second.location + 1)
        let end = MouseTextSelectionEndpoint(pageIndex: 0, lowerOffset: NSMaxRange(third) - 1, upperOffset: NSMaxRange(third))
        try #require(view.selectionController.applyMouseTextSelection(anchor: reversed ? end : start, extent: reversed ? start : end))
        let mouse = try #require(view.currentSelection)
        #expect(view.selectionController.copyText(for: mouse) == "second\nthird")
        view.vimSelectInnerWord()
        #expect(view.currentSelection?.string == (reversed ? "second" : "third"))
    }

    @Test(arguments: [0, 90, 180, 270])
    func wrappedWordUsesEitherFragmentAndKeepsTheNativeRange(rotation: Int) throws {
        let document = try makeTextPDF(pages: [[
            ("A broken-", CGPoint(x: 70, y: 680)), ("word here", CGPoint(x: 70, y: 655)),
            ("well-made example", CGPoint(x: 70, y: 565))
        ]])
        let page = try #require(document.page(at: 0))
        page.rotation = rotation
        let view = VellumPDFView(frame: .zero)
        view.document = document
        let text = try #require(page.string as NSString?)
        let expected = text.range(of: "broken-\nword")
        try #require(expected.location != NSNotFound)
        for fragment in ["broken", "word"] {
            view.setCurrentSelection(page.selection(for: text.range(of: fragment)), animate: false)
            view.vimSelectInnerWord()
            #expect(view.currentSelection?.range(at: 0, on: page) == expected)
        }
        view.setCurrentSelection(page.selection(for: text.range(of: "made")), animate: false)
        view.vimSelectInnerParagraph()
        let authorHyphen = try #require(view.currentSelection)
        #expect(view.selectionController.copyText(for: authorHyphen) == "well-made example")
    }

    @Test
    func selectingAtTheViewportSkipsOffscreenLinesAndAnEmptyTargetKeepsTheSelection() async throws {
        _ = NSApplication.shared
        let document = try makeTextPDF(pages: [[
            ("Hidden start", CGPoint(x: 70, y: 710)), ("Visible target", CGPoint(x: 70, y: 100)),
            ("...", CGPoint(x: 70, y: 45))
        ]])
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 720, height: 235),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = VellumPDFView(frame: try #require(window.contentView).bounds)
        window.contentView = view
        view.document = document
        view.autoScales = false
        view.scaleFactor = 1
        view.layoutDocumentView()
        await nextTestMainQueueTurn()
        view.scrollToDocumentEdge(.bottom)
        view.vimSelectInnerWord()
        #expect(view.currentSelection?.string == "Visible")
        let page = try #require(document.page(at: 0))
        let text = try #require(page.string as NSString?)
        view.setCurrentSelection(page.selection(for: text.range(of: "...")), animate: false)
        let selection = try #require(view.currentSelection)
        view.vimSelectInnerWord()
        #expect(view.currentSelection === selection)
    }

    @Test
    func aCrossPageCopyKeepsOnlySelectedFragmentsAndHardHyphens() throws {
        let document = try makeTextPDF(pages: [
            [("omit Alpha-Beta", CGPoint(x: 60, y: 685))],
            [("Gamma-Delta omit", CGPoint(x: 70, y: 670))]
        ])
        let first = try #require(document.page(at: 0))
        let second = try #require(document.page(at: 1))
        second.rotation = 270
        second.setBounds(CGRect(x: 30, y: 10, width: 490, height: 720), for: .cropBox)
        let view = VellumPDFView(frame: .zero)
        view.document = document
        let left = try #require(first.string as NSString?).range(of: "Alpha-Beta")
        let right = try #require(second.string as NSString?).range(of: "Gamma-Delta")
        let selection = try #require(document.selection(from: first, atCharacterIndex: left.location,
                                                       to: second, atCharacterIndex: NSMaxRange(right) - 1))
        #expect(view.selectionController.copyText(for: selection) == "Alpha-Beta\nGamma-Delta")
    }

    @Test
    func imageOnlyPagesDoNotInventTextOrHistory() throws {
        let document = try makeTextPDF(pages: [[], []])
        let view = VellumPDFView(frame: .zero)
        view.document = document
        view.vimSelectInnerWord()
        view.vimSelectInnerParagraph()
        view.vimMoveByParagraph(Int.min)
        view.vimMoveByParagraph(Int.max)
        #expect(view.currentSelection == nil)
        #expect(view.selectionController.saved == nil)
        #expect(view.session.history.back.isEmpty)
    }

    @Test
    func cachedLayoutDoesNotRetainNativePagesOrDocuments() throws {
        let engine = PageLayoutEngine()
        weak var oldDocument: PDFDocument?
        weak var oldPage: PDFPage?
        let layout = try autoreleasepool {
            let document = try makeTextPDF(pages: [[("alpha beta", CGPoint(x: 64, y: 640))]])
            let page = try #require(document.page(at: 0))
            oldDocument = document
            oldPage = page
            let layout = engine.layout(on: page)
            #expect(layout.tokens.map(\.start) == [0, 6])
            return layout
        }
        #expect(oldDocument == nil)
        #expect(oldPage == nil)
        #expect(layout.lines.first?.text == "alpha beta")
    }
}
