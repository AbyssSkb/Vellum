@preconcurrency import AppKit
@preconcurrency import PDFKit
import SwiftUI
import Testing
@testable import VellumCore

@MainActor
@Suite("Highlight switcher")
struct HighlightSwitcherTests {
    @Test
    func emptyListShowsWarningWithoutChangingFocus() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        #expect(fixture.window.makeFirstResponder(fixture.reader))
        fixture.state.handleVimCommand(.showHighlights)
        try await waitForTestCondition("Cold index finishes before showing the empty result") {
            !fixture.state.isLoadingAnnotations
        }

        #expect(fixture.state.highlightItems.isEmpty)
        #expect(fixture.state.presentedReaderList != .highlights)
        #expect(!fixture.state.hasBlockingReaderPresentation)
        #expect(fixture.window.firstResponder === fixture.reader)
        let toast = fixture.window.contentView?.superview?.subviews.compactMap { $0 as? ToastView }.first
        #expect(toast?.message == AppUILanguage.saved().text(.noHighlightsInFile))
        #expect(toast?.kind == .warning)
    }

    @Test
    func nativeEditCommandsFollowTheReaderAndLeaveEditorsAlone() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let reader = fixture.reader
        let selection = try #require(reader.document?.findString("Alpha", withOptions: []).first)
        try #require(fixture.window.makeFirstResponder(reader))
        reader.setCurrentSelection(selection, animate: false)
        reader.vimHighlightSelection(color: .yellow)

        let undo = NSMenuItem(title: "Undo", action: NSSelectorFromString("undo:"), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: NSSelectorFromString("redo:"), keyEquivalent: "Z")
        let target = try #require(reader.supplementalTarget(forAction: undo.action!, sender: undo) as? AnnotationUndoManager)
        #expect(target.validateMenuItem(undo))
        #expect(!target.validateMenuItem(redo))
        try #require(NSApp.sendAction(undo.action!, to: target, from: undo))
        #expect(reader.highlightListItems().isEmpty)
        #expect(!target.validateMenuItem(undo))
        #expect(target.validateMenuItem(redo))
        try #require(NSApp.sendAction(redo.action!, to: target, from: redo))
        #expect(reader.highlightListItems().map(\.text) == ["Alpha"])

        _ = try await fixture.show()
        #expect(reader.supplementalTarget(forAction: undo.action!, sender: undo) == nil)
        fixture.state.dismissReaderList(.highlights)
        try #require(fixture.window.makeFirstResponder(fixture.editor))
        #expect(reader.supplementalTarget(forAction: undo.action!, sender: undo) == nil)
    }

    @Test
    func escapeRestoresOriginalFocus() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let selection = try #require(fixture.reader.document?.findString("Alpha", withOptions: []).first)
        _ = fixture.reader.annotations.addHighlightAnnotations(for: selection, color: .yellow)
        #expect(fixture.window.makeFirstResponder(fixture.editor))
        let field = try await fixture.show()
        #expect(fixture.state.highlightItems.count == 1)
        #expect(fixture.state.hasBlockingReaderPresentation)

        #expect(field.performCommand(#selector(NSResponder.cancelOperation(_:))))
        #expect(fixture.state.presentedReaderList != .highlights)
        #expect(!fixture.state.hasBlockingReaderPresentation)
        try await waitForTestCondition("Escape did not restore the original responder") {
            fixture.window.firstResponder === fixture.editor
        }
    }

    @Test
    func replacingTheHighlightListKeepsItsOriginalFocusForTheNextList() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let selection = try #require(fixture.reader.document?.findString("Alpha", withOptions: []).first)
        _ = fixture.reader.annotations.addHighlightAnnotations(for: selection, color: .yellow)
        #expect(fixture.window.makeFirstResponder(fixture.editor))
        _ = try await fixture.show()

        fixture.state.showTabSwitcher()
        #expect(fixture.state.highlightItems.isEmpty)
        fixture.state.dismissReaderList(.highlights)
        #expect(fixture.state.presentedReaderList == .tabs)
        fixture.state.dismissReaderList(.tabs)
        try await waitForTestCondition("Closing the replacement list did not restore the original focus") {
            fixture.window.firstResponder === fixture.editor
        }
    }

    @Test
    func filteredEnterSelectsHighlightedTextAndReturnsToReader() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        for text in ["Alpha", "Beta"] {
            let selection = try #require(fixture.reader.document?.findString(text, withOptions: []).first)
            _ = fixture.reader.annotations.addHighlightAnnotations(for: selection, color: .yellow)
        }
        let field = try await fixture.show()
        #expect(fixture.state.highlightItems.count == 2)
        let fieldFrame = field.convert(field.bounds, to: nil)
        field.stringValue = "beta"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        fixture.host.layoutSubtreeIfNeeded()
        await nextTestMainQueueTurn()
        await nextTestMainQueueTurn()
        fixture.host.layoutSubtreeIfNeeded()
        #expect(field.convert(field.bounds, to: nil) == fieldFrame)

        #expect(field.performCommand(#selector(NSResponder.insertNewline(_:))))
        #expect(fixture.state.presentedReaderList != .highlights)
        #expect(fixture.state.highlightItems.isEmpty)
        #expect(fixture.reader.currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines) == "Beta")
        try await waitForTestCondition("Opening a highlight did not focus the reader") {
            fixture.window.firstResponder === fixture.reader
        }
    }

    @Test
    func commandDigitsFilterFromSearchBeforeOpeningTheColorMenu() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let reader = fixture.reader
        for (text, color) in [("Alpha", HighlightColor.yellow), ("Beta", .green)] {
            let selection = try #require(reader.document?.findString(text, withOptions: []).first)
            reader.annotations.addHighlightAnnotations(for: selection, color: color.annotationColor)
        }
        let field = try await fixture.show()
        func press(_ key: String, code: UInt16) async throws {
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                      timestamp: 0, windowNumber: fixture.window.windowNumber, context: nil,
                                                      characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            try #require(fixture.window.performKeyEquivalent(with: event))
            await nextTestMainQueueTurn()
            fixture.host.layoutSubtreeIfNeeded()
        }

        try await press("3", code: 20)
        #expect(field.performCommand(#selector(NSResponder.insertNewline(_:))))
        #expect(fixture.state.presentedReaderList == .highlights)
        #expect(reader.currentSelection == nil)

        try await press("0", code: 29)
        try await press("2", code: 19)
        #expect(fixture.window.firstResponder === field.currentEditor())
        #expect(field.performCommand(#selector(NSResponder.insertNewline(_:))))
        #expect(reader.currentSelection?.string == "Beta")
    }

    @Test
    func readerChangeClosesListAndRejectsStaleSelection() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let selection = try #require(fixture.reader.document?.findString("Alpha", withOptions: []).first)
        _ = fixture.reader.annotations.addHighlightAnnotations(for: selection, color: .yellow)
        fixture.state.showHighlights()
        try await waitForTestCondition("Index loaded") { !fixture.state.isLoadingAnnotations }
        let item = try #require(fixture.state.highlightItems.first)

        fixture.state.prepareForSelectedReaderChange()
        #expect(fixture.state.presentedReaderList != .highlights)
        #expect(fixture.state.highlightItems.isEmpty)
        fixture.state.openHighlight(item)
        #expect(fixture.reader.currentSelection == nil)
    }

    @Test
    func anEditThatInsertsAnEarlierRowPreservesThePreviewedPassageAndReadingPosition() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let reader = fixture.reader
        let alpha = try #require(reader.document?.findString("Alpha", withOptions: []).first)
        let beta = try #require(reader.document?.findString("Beta", withOptions: []).first)
        reader.annotations.addHighlightAnnotations(for: beta, color: HighlightColor.green.annotationColor)
        let before = reader.snapshot()
        let field = try await fixture.show()
        reader.annotations.addHighlightAnnotations(for: alpha, color: HighlightColor.yellow.annotationColor, in: reader)
        try await waitForTestCondition("The open picker refreshes in reading order") {
            fixture.host.layoutSubtreeIfNeeded()
            return fixture.state.highlightItems.map(\.text) == ["Alpha", "Beta"] && !fixture.state.isLoadingAnnotations
        }
        await nextTestMainQueueTurn()
        #expect(reader.currentSelection == nil)
        #expect(reader.snapshot() == before)
        #expect(field.performCommand(#selector(NSResponder.insertNewline(_:))))
        #expect(reader.currentSelection?.string == "Beta")
    }

    @Test
    func closingDuringLoadAndReopeningRejectsOldInputAndLateResults() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let reader = fixture.reader
        fixture.state.showHighlights()
        fixture.state.showTabSwitcher()
        await nextTestMainQueueTurn()
        #expect(fixture.state.presentedReaderList == .tabs)
        #expect(fixture.state.pendingNotification == nil)
        fixture.state.dismissReaderList(.tabs)
        let selection = try #require(reader.document?.findString("Alpha", withOptions: []).first)
        reader.annotations.addHighlightAnnotations(for: selection, color: HighlightColor.cyan.annotationColor)
        let first = try await fixture.show()
        let staleCommit = try #require(first.onCommit)
        let staleCancel = try #require(first.onCancel)
        fixture.state.dismissReaderList(.highlights)
        fixture.state.showHighlights()
        try await waitForTestCondition("A fresh list is ready") { !fixture.state.isLoadingAnnotations }
        staleCommit()
        staleCancel()
        #expect(fixture.state.presentedReaderList == .highlights)
        #expect(reader.currentSelection == nil)
    }

    @Test(arguments: AppUILanguage.allCases)
    func colorAndQueryExportOnlyMatchingNotesAndSavedExplanations(_ language: AppUILanguage) async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let reader = fixture.reader
        let first = try #require(reader.document?.findString("Alpha", withOptions: []).first)
        let second = try #require(reader.document?.findString("Beta", withOptions: []).first)
        let mark = try #require(reader.annotations.addHighlightAnnotations(
            for: first, color: HighlightColor.cyan.annotationColor, explanation: "A saved answer"
        ).first)
        AIExplanationAnnotation.saveNote("**笔记**\n- reference", in: mark)
        reader.annotations.addHighlightAnnotations(for: second, color: HighlightColor.pink.annotationColor)
        let items = await reader.loadHighlightItems()
        let matches = items.matchingHighlights(query: "  SAVED answer ", color: .cyan)
        #expect(matches.map(\.text) == ["Alpha"])
        #expect(items.matchingHighlights(query: "笔记", color: nil).map(\.id) == matches.map(\.id))
        #expect(items.matchingHighlights(query: "ALPHA", color: .pink).isEmpty)
        #expect(items.matchingHighlights(query: "1", color: .pink).map(\.text) == ["Beta"])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).md")
        defer { try? FileManager.default.removeItem(at: url) }
        try await HighlightMarkdown.write(matches, title: "Paper [A]\n# not a heading", language: language, to: url)
        let output = try String(contentsOf: url, encoding: .utf8)
        #expect(!output.contains("\n# not a heading"))
        #expect(output.contains("## \(language.text(.outlinePage(1))) · \(HighlightColor.cyan.helpText(language: language))"))
        #expect(output.contains("> Alpha\n"))
        #expect(output.contains("**笔记**\n- reference"))
        #expect(output.contains("A saved answer"))
        #expect(!output.contains("Beta"))
        #expect(!output.contains("Vellum AI Explanation"))
    }

    @Test(arguments: [0, 90, 180, 270])
    func previewKeepsCroppedRotatedPageEdgesAndCenteredHighlightsVisible(rotation: Int) throws {
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
        page.setBounds(CGRect(x: 40, y: 60, width: 480, height: 640), for: .cropBox)
        page.rotation = rotation
        let geometry = PDFPageDisplayGeometry(page: page, box: .cropBox)
        let size = CGSize(width: 310, height: 240)
        let area = CGRect(origin: .zero, size: size)
        for rect in [CGRect(x: 40, y: 60, width: 52, height: 16), CGRect(x: 430, y: 678, width: 90, height: 22),
                     CGRect(x: 55, y: 222, width: 440, height: 294)] {
            let crop = try #require(HighlightPreviewCrop(geometry: geometry, bounds: rect, available: size))
            #expect(area.insetBy(dx: -0.01, dy: -0.01).contains(crop.focus))
            #expect(crop.pageSize.width <= size.width + 0.01)
            #expect(CGRect(origin: .zero, size: crop.window).insetBy(dx: -0.01, dy: -0.01).contains(crop.focus))
            #expect(crop.focus.width > 0 && crop.focus.height > 0)
        }
        let center = try #require(HighlightPreviewCrop(geometry: geometry, bounds: CGRect(x: 256, y: 370, width: 48, height: 20),
                                                      available: size))
        #expect(abs(center.focus.midX - area.midX) < 0.01)
        let verticalMargin = (size.height - center.window.height) / 2
        #expect(abs(verticalMargin + center.focus.midY - area.midY) < 0.01)
    }

    private final class FocusTestWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    @MainActor
    private final class Fixture {
        let preferences: TestPreferences
        let state: AppState
        let reader = VellumPDFView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        let host = NSHostingView(rootView: AnyView(EmptyView()))
        let window: NSWindow

        init() throws {
            _ = NSApplication.shared
            preferences = try TestPreferences()
            state = makeTestAppState(defaults: preferences.defaults)
            let document = try makeTextPDF(pages: [[("Alpha", NSPoint(x: 50, y: 700)),
                                                    ("Beta", NSPoint(x: 50, y: 650))]])
            let tab = PDFTab(url: nil, document: document)
            _ = state.tabStore.openInNewTabs([tab])
            reader.document = document
            reader.appState = state
            window = FocusTestWindow(contentRect: reader.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(reader)
            window.contentView?.addSubview(editor)
            host.frame = reader.frame
            window.contentView?.addSubview(host)
            state.readerWindow = window
            state.setActiveReaderController(reader, for: tab.id)
            window.orderFront(nil)
            reader.layoutDocumentView()
        }

        func show() async throws -> ListSearchTextField {
            state.showHighlights()
            host.rootView = AnyView(HighlightSwitcherOverlay().environmentObject(state))
            host.layoutSubtreeIfNeeded()
            func fields(in view: NSView) -> [ListSearchTextField] {
                (view as? ListSearchTextField).map { [$0] } ?? view.subviews.flatMap(fields)
            }
            let field = try #require(fields(in: host).first)
            try await waitForTestCondition("Highlight search did not receive initial focus") {
                !self.state.isLoadingAnnotations && field.currentEditor().map { self.window.firstResponder === $0 } == true
            }
            return field
        }

        func close() {
            if let list = state.presentedReaderList { state.dismissReaderList(list, restoreFocus: false) }
            state.keyboardController.cancelInput()
            state.activeReaderController = nil
            state.readerWindow = nil
            reader.searchController?.clear()
            reader.stopViewportMovement()
            reader.viewport.persistence.pendingSave?.cancel()
            reader.viewport.persistence.pendingReport?.cancel()
            reader.appState = nil
            window.makeFirstResponder(nil)
            host.rootView = AnyView(EmptyView())
            window.contentView = nil
            window.close()
            preferences.cleanup()
        }
    }
}
