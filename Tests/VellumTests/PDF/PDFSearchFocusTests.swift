@preconcurrency import AppKit
@preconcurrency import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("PDF search focus")
struct PDFSearchFocusTests {
    @Test(arguments: [false, true])
    func longResultCountsHaveRoomBesideTheProgressIndicator(mini: Bool) async throws {
        _ = NSApplication.shared
        let overlay = SearchCommandOverlayView(query: "alpha", language: .english)
        overlay.frame = NSRect(x: 0, y: 0, width: 700, height: 600)
        if mini { overlay.showMini(query: "alpha") }
        let surface = try #require(overlay.subviews.first as? NSVisualEffectView)
        let identifier = mini ? "pdf-search-query" : "pdf-search-input"
        let input = try #require(surface.subviews.first { $0.identifier?.rawValue == identifier } as? NSTextField)
        let status = try #require(surface.subviews.first { $0.identifier?.rawValue == "pdf-search-status" } as? NSTextField)
        let progress = try #require(surface.subviews.first { $0.identifier?.rawValue == "pdf-search-progress" })

        overlay.layoutSubtreeIfNeeded()
        let initialInputFrame = input.frame
        #expect(surface.layer?.cornerRadius == surface.bounds.height / 2)
        #expect(surface.layer?.cornerCurve == .circular)
        #expect(surface.layer?.masksToBounds == true)
        for state in [SearchCommandOverlayView.Status.searching(current: nil, total: 0),
                      .searching(current: 1, total: 100), .count(current: 1, total: 100),
                      .searching(current: 100, total: 100), .count(current: 100, total: 100),
                      .noMatch(AppUILanguage.english.text(.searchNoMatch)),
                      .noMatch(AppUILanguage.chinese.text(.searchNoMatch)), .hint("")] {
            overlay.update(status: state)
            overlay.layoutSubtreeIfNeeded()
            if !mini { #expect(input.frame == initialInputFrame) }
        }

        var pendingInputFrame: NSRect?
        for pending in [true, false] {
            overlay.update(status: pending ? .searching(current: 100000, total: 1000000) : .count(current: 100000, total: 1000000))
            overlay.layoutSubtreeIfNeeded()
            let measuredTextWidth = ceil(status.stringValue.size(withAttributes: [.font: try #require(status.font)]).width)
            #expect(status.frame.width >= measuredTextWidth + 4)
            if pending {
                try await waitForTestCondition("A sustained search shows progress") { !progress.isHidden }
            }
            #expect(progress.isHidden == !pending)
            #expect(progress.frame.maxX < input.frame.minX)
            #expect(input.frame.maxX < status.frame.minX)
            #expect(surface.bounds.contains(status.frame))
            #expect(input.frame.width >= input.intrinsicContentSize.width)
            if !mini { #expect(input.frame == initialInputFrame) }
            #expect(surface.layer?.cornerRadius == surface.bounds.height / 2)
            if pending {
                pendingInputFrame = input.frame
            } else {
                #expect(input.frame == pendingInputFrame)
            }
        }
    }

    @Test
    func compactSearchShowsAnOrdinaryPhraseWithoutTruncation() throws {
        _ = NSApplication.shared
        let phrase = "reading behavior"
        let overlay = SearchCommandOverlayView(query: phrase, language: .english)
        overlay.frame = NSRect(x: 0, y: 0, width: 720, height: 540)
        overlay.showMini(query: phrase)
        overlay.update(status: .count(current: 1, total: 1))
        overlay.layoutSubtreeIfNeeded()
        let surface = try #require(overlay.subviews.first)
        let label = try #require(surface.subviews.first { $0.identifier?.rawValue == "pdf-search-query" } as? NSTextField)
        let cell = try #require(label.cell)
        let drawingWidth = cell.drawingRect(forBounds: label.bounds).width
        #expect(drawingWidth >= label.intrinsicContentSize.width)
        #expect(surface.frame.width < 300)
    }

    @Test
    func compactSearchFitsTheQueryWithoutShiftingAcrossDigitBoundaries() throws {
        _ = NSApplication.shared
        let overlay = SearchCommandOverlayView(query: "ink", language: .english)
        overlay.frame = NSRect(x: 0, y: 0, width: 700, height: 540)
        let surface = try #require(overlay.subviews.first)
        overlay.showMini(query: "ink")
        overlay.update(status: .count(current: 9, total: 123))
        overlay.layoutSubtreeIfNeeded()
        let compact = surface.frame
        let status = try #require(surface.subviews.first { $0.identifier?.rawValue == "pdf-search-status" } as? NSTextField)
        let countFrame = status.frame
        for index in [10, 100, 123] {
            overlay.update(status: .count(current: index, total: 123))
            overlay.layoutSubtreeIfNeeded()
            #expect(surface.frame == compact)
            #expect(status.frame == countFrame)
            #expect(status.frame.width >= status.intrinsicContentSize.width)
            #expect(overlay.accessibilityValue() as? String == "\(index) / 123")
        }

        overlay.showMini(query: "reading behavior")
        overlay.layoutSubtreeIfNeeded()
        #expect(surface.frame.width > compact.width)
        #expect(surface.frame.midX == compact.midX)
        overlay.frame.size.width = 290
        overlay.showMini(query: String(repeating: "a long search phrase ", count: 8))
        overlay.layoutSubtreeIfNeeded()
        #expect(overlay.bounds.contains(surface.frame))
        #expect(surface.bounds.contains(status.frame))
        #expect(status.frame.width >= status.intrinsicContentSize.width)
    }

    @Test
    func searchUsesOneSurfaceAndKeepsTheInputStableAcrossStatuses() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let field = try fixture.begin()
        let surface = try #require(field.superview as? NSVisualEffectView)
        let status = try #require(surface.subviews.first { $0.identifier?.rawValue == "pdf-search-status" } as? NSTextField)
        let progress = try #require(surface.subviews.first { $0.identifier?.rawValue == "pdf-search-progress" } as? NSProgressIndicator)
        fixture.reader.layoutSubtreeIfNeeded()
        let inputFrame = field.frame
        #expect(surface.subviews.allSatisfy { !($0 is NSVisualEffectView) })
        #expect(surface.bounds.contains(inputFrame))
        #expect(status.stringValue.isEmpty)
        #expect(progress.isHidden)

        let controller = try #require(fixture.reader.searchController)
        for query in ["alpha", "missing"] {
            field.stringValue = query
            field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
            fixture.reader.layoutSubtreeIfNeeded()
            #expect(controller.isSearchPending)
            #expect(progress.isHidden)
            #expect(field.frame == inputFrame)
            try await waitForTestCondition("Search status is complete") { !controller.isSearchPending }
            fixture.reader.layoutSubtreeIfNeeded()
            #expect(progress.isHidden)
            #expect(field.frame == inputFrame)
            #expect(status.stringValue == (query == "alpha" ? "1 / 1" : AppUILanguage.saved().text(.searchNoMatch)))
            if query == "alpha" {
                let count = status.attributedStringValue
                #expect(count.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor == VellumColors.foreground)
                #expect(count.attribute(.foregroundColor, at: count.length - 1, effectiveRange: nil) as? NSColor == VellumColors.muted)
            } else {
                #expect(status.textColor == NSColor.systemOrange)
            }
        }
    }

    @Test(arguments: [AppUILanguage.english, .chinese])
    func searchAndStartupFeedbackUseTheReadersLanguage(language: AppUILanguage) throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        preferences.defaults.set(language.rawValue, forKey: AppPreferenceKeys.appLanguage)
        let state = makeTestAppState(defaults: preferences.defaults)
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.reader.appState = state
        let field = try fixture.begin()
        #expect(field.placeholderAttributedString?.string == language.text(.search))
        #expect(field.accessibilityLabel() == language.text(.search))
        state.restoreClosedPDFTab()
        #expect(state.pendingNotification?.text == language.text(.noClosedTabs))
    }

    @Test
    func editingAPhraseUsesFreeCounterSpaceAndKeepsTheInsertionPointVisible() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let field = try fixture.begin()
        let editor = try await fixture.focusedEditor(for: field)
        let surface = try #require(field.superview)
        let status = try #require(surface.subviews.first { $0.identifier?.rawValue == "pdf-search-status" } as? NSTextField)
        let origin = field.frame.origin
        let phrase = "Visual hierarchy and navigation"
        editor.insertText(phrase, replacementRange: editor.selectedRange)
        let controller = try #require(fixture.reader.searchController)
        try await waitForTestCondition("Phrase search completes") { !controller.isSearchPending }
        fixture.reader.layoutSubtreeIfNeeded()
        let phraseWidth = ceil(phrase.size(withAttributes: [.font: try #require(field.font)]).width)
        #expect(field.frame.origin == origin)
        #expect(field.frame.width >= phraseWidth + 4)
        #expect(field.frame.maxX < status.frame.minX)
        #expect(status.frame.width >= status.intrinsicContentSize.width)

        editor.insertText(String(repeating: " in a document", count: 6), replacementRange: editor.selectedRange)
        fixture.reader.layoutSubtreeIfNeeded()
        let selection = editor.selectedRange
        #expect(selection.location == editor.string.utf16.count)
        let overlay = try #require(surface.superview as? SearchCommandOverlayView)
        overlay.showMini(query: editor.string)
        try #require(fixture.window.makeFirstResponder(fixture.reader))
        overlay.focus()
        let resumed = try await fixture.focusedEditor(for: field)
        #expect(resumed.selectedRange == selection)
        #expect(resumed.visibleRect.minX > 0)
    }

    @Test
    func clickingCommittedQueryResumesEditingWithoutMovingOrClearingTheMatch() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let field = try fixture.begin()
        let surface = try #require(field.superview as? NSVisualEffectView)
        let overlay = try #require(surface.superview)
        let controller = try #require(fixture.reader.searchController)
        let editor = try await fixture.focusedEditor(for: field)
        editor.insertText("alpha", replacementRange: editor.selectedRange)
        let caret = NSRange(location: 2, length: 0)
        editor.selectedRange = caret
        try await waitForTestCondition("Search finds its result") { !controller.isSearchPending }
        fixture.reader.layoutSubtreeIfNeeded()
        let editingFrame = surface.frame
        let status = try #require(surface.subviews.first { $0.identifier?.rawValue == "pdf-search-status" } as? NSTextField)

        #expect(field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) == true)
        fixture.reader.layoutSubtreeIfNeeded()

        let query = try #require(surface.subviews.first { $0.identifier?.rawValue == "pdf-search-query" } as? NSTextField)
        #expect(surface.superview === overlay)
        #expect(field.isHidden)
        #expect(!query.isHidden && query.stringValue == "alpha")
        #expect(surface.frame.width < editingFrame.width)
        #expect(surface.frame.midX == editingFrame.midX)
        #expect(query.font == field.font)
        #expect(query.frame.maxX < status.frame.minX)
        #expect(overlay.hitTest(NSPoint(x: surface.frame.minX - 1, y: surface.frame.midY)) == nil)

        await nextTestMainQueueTurn()
        let active = try #require(controller.activeSearchSelection)
        let clip = try #require(fixture.reader.pdfScrollView?.contentView)
        let origin = clip.bounds.origin
        let point = query.convert(NSPoint(x: query.bounds.midX, y: query.bounds.midY), to: nil)
        let hit = try #require(fixture.container.hitTest(point))
        try #require(hit === overlay)
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                                                    timestamp: 0, windowNumber: fixture.window.windowNumber,
                                                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        hit.mouseDown(with: click)
        let reopened = try await fixture.focusedEditor(for: field)
        #expect(reopened.string == "alpha")
        #expect(reopened.selectedRange == caret)
        #expect(surface.frame == editingFrame)
        #expect(controller.activeSearchSelection === active)
        #expect(controller.hasVisibleHighlights && !controller.isSearchPending)
        #expect(status.stringValue == "1 / 1")
        #expect(clip.bounds.origin == origin)
    }

    @Test(arguments: [false, true])
    func noMatchCommitKeepsTheQueryEditable(previewComplete: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try #require(fixture.window.makeFirstResponder(fixture.outline))
        let field = try fixture.begin()
        let editor = try await fixture.focusedEditor(for: field)
        field.stringValue = "missing"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        let controller = try #require(fixture.reader.searchController)
        if previewComplete {
            try await waitForTestCondition("Preview completes without matching text") { !controller.isSearchPending }
        }

        #expect(field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) == true)

        try await waitForTestCondition("Committed search completes without matching text") { !controller.isSearchPending }
        #expect(fixture.window.firstResponder === editor)
        #expect(!field.isHiddenOrHasHiddenAncestor)
        #expect(!controller.hasVisibleHighlights)
    }

    @Test
    func narrowViewportKeepsComposingFieldInsideReaderAndStable() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        fixture.reader.setFrameSize(NSSize(width: 290, height: 600))
        let field = try fixture.begin()
        let editor = try await fixture.focusedEditor(for: field)
        let surface = try #require(field.superview)
        let overlay = try #require(surface.superview as? SearchCommandOverlayView)
        let frame = field.frame
        editor.setMarkedText("正在输入一个很长的搜索短语", selectedRange: NSRange(location: 2, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        overlay.update(status: .searching(current: 100000, total: 1000000))
        fixture.reader.layoutSubtreeIfNeeded()
        #expect(overlay.bounds.contains(surface.frame))
        #expect(surface.bounds.contains(field.frame))
        #expect(editor.hasMarkedText())
        #expect(field.frame == frame)
        editor.unmarkText()
    }

    @Test
    func unicodeCaretUsesUTF16AndIMEKeepsEnterAndEscape() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try #require(fixture.window.makeFirstResponder(fixture.outline))
        let field = try fixture.begin()
        field.stringValue = "🧭e\u{301}标题"
        let editor = try await fixture.focusedEditor(for: field)
        #expect(editor.selectedRange == NSRange(location: field.stringValue.utf16.count, length: 0))

        editor.setMarkedText("测", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        try #require(editor.hasMarkedText())
        for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:))] {
            #expect(field.delegate?.control?(field, textView: editor, doCommandBy: selector) == false)
            #expect(fixture.window.firstResponder === editor)
        }
        editor.unmarkText()
        #expect(try #require(fixture.reader.searchController).handleEscape())
        #expect(fixture.window.firstResponder === fixture.outline)
    }

    @Test
    func committingAndReopeningSearchRestoreTheOutlinePane() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try #require(fixture.window.makeFirstResponder(fixture.outline))
        let field = try fixture.begin()
        let editor = try await fixture.focusedEditor(for: field)
        field.stringValue = "alpha"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        fixture.reader.layoutSubtreeIfNeeded()
        let surface = try #require(field.superview)
        let editingFrame = surface.frame
        #expect(field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) == true)
        let controller = try #require(fixture.reader.searchController)
        try await waitForTestCondition("Committed search returns focus to outline") {
            controller.hasVisibleHighlights && fixture.window.firstResponder === fixture.outline
        }
        fixture.reader.layoutSubtreeIfNeeded()
        #expect(surface.frame.width < editingFrame.width)

        let reopened = try fixture.begin()
        _ = try await fixture.focusedEditor(for: reopened)
        #expect(controller.handleEscape())
        #expect(fixture.window.firstResponder === fixture.outline)
    }

    @Test
    func removedReturnPaneFallsBackToReader() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try #require(fixture.window.makeFirstResponder(fixture.outline))
        _ = try await fixture.focusedEditor(for: fixture.begin())
        fixture.outline.removeFromSuperview()
        #expect(try #require(fixture.reader.searchController).handleEscape())
        #expect(fixture.window.firstResponder === fixture.reader)
    }

    @Test
    func newerFocusRequestSurvivesSearchDismissal() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try #require(fixture.window.makeFirstResponder(fixture.outline))
        _ = try await fixture.focusedEditor(for: fixture.begin())
        let otherEditor = NSTextView(frame: .zero)
        fixture.container.addSubview(otherEditor)
        try #require(fixture.window.makeFirstResponder(otherEditor))
        #expect(try #require(fixture.reader.searchController).handleEscape())
        #expect(fixture.window.firstResponder === otherEditor)
    }

    @Test
    func clearingSearchCancelsItsQueuedFocusRequest() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let otherEditor = NSTextView(frame: .zero)
        fixture.container.addSubview(otherEditor)
        try #require(fixture.window.makeFirstResponder(otherEditor))
        _ = try fixture.begin()
        try #require(fixture.reader.searchController).clear()
        await nextTestMainQueueTurn()
        #expect(fixture.window.firstResponder === otherEditor)
    }

    @MainActor
    private struct Fixture {
        let window: NSWindow
        let container: NSView
        let reader: VellumPDFView
        let outline: PDFOutlineKeyView

        init() throws {
            _ = NSApplication.shared
            let data = NSMutableData()
            var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
            let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            ("alpha" as NSString).draw(at: NSPoint(x: 72, y: 720), withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
            context.closePDF()

            let document = try #require(PDFDocument(data: data as Data))
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            container = try #require(window.contentView)
            reader = VellumPDFView(frame: NSRect(x: 200, y: 0, width: 700, height: 600))
            reader.document = document
            outline = PDFOutlineKeyView(frame: NSRect(x: 0, y: 0, width: 200, height: 600))
            container.addSubview(reader)
            container.addSubview(outline)
        }

        func begin() throws -> NSTextField {
            reader.beginSearchCommand()
            return try #require(fields(in: reader).first { $0.isEditable })
        }

        func focusedEditor(for field: NSTextField) async throws -> NSTextView {
            try await waitForTestCondition("Search field editor receives focus") {
                guard let editor = field.currentEditor() else { return false }
                return window.firstResponder === editor
            }
            return try #require(field.currentEditor() as? NSTextView)
        }

        func cleanUp() {
            reader.searchController?.clear()
            reader.stopScrollAnimation()
            reader.stopZoomState()
            window.close()
        }

        private func fields(in view: NSView) -> [NSTextField] {
            (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap { fields(in: $0) }
        }
    }
}
