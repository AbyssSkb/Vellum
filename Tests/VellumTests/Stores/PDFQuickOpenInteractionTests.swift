@preconcurrency import AppKit
import PDFKit
import SwiftUI
import Synchronization
import Testing
@testable import VellumCore

@MainActor
@Suite("PDF quick open interaction")
struct PDFQuickOpenInteractionTests {
    @Test
    func holdingTabShowsTheOpenPDFWithoutRequestingQuickOpenAccess() async throws {
        let accessed = Mutex<[String]>([])
        let fixture = try Fixture(openImmediately: false) { folder in
            accessed.withLock { $0.append(folder.lastPathComponent) }
            throw CocoaError(.fileReadNoPermission)
        }
        defer { fixture.close() }
        let tab = try #require(PDFDocumentLoader().tab(for: fixture.pdfURL))
        _ = fixture.state.tabStore.openInNewTabs([tab])
        let reader = VellumPDFView(frame: fixture.host.frame)
        reader.appState = fixture.state
        fixture.window.contentView?.addSubview(reader)
        fixture.state.setActiveReaderController(reader, for: tab.id)
        reader.document = tab.document
        reader.layoutDocumentView()
        fixture.window.orderFront(nil)
        defer { reader.cancelPageOverview(); reader.appState = nil }
        try #require(fixture.window.makeFirstResponder(reader))
        let moved = fixture.directory.appendingPathComponent("moved.pdf")
        try FileManager.default.moveItem(at: fixture.pdfURL, to: moved)

        func tabEvent(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: fixture.window.windowNumber, context: nil,
                                          characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
        }
        let press = try tabEvent(.keyDown)
        let release = try tabEvent(.keyUp)
        #expect(fixture.state.handleKeyEvent(press))
        try await waitForTestCondition("Holding Tab presents the gallery after moving the file") {
            reader.overlays.pageOverviewController?.overlay.alphaValue == 1
        }
        #expect(fixture.state.handleKeyEvent(release))
        #expect(reader.overlays.pageOverviewController == nil)
        #expect(fixture.state.presentedReaderList == nil)
        #expect(accessed.withLock { $0.isEmpty })

        fixture.state.handleVimCommand(.showPDFQuickOpen)
        try await waitForTestCondition("Only explicit Quick Open asks for folder access") {
            accessed.withLock { $0.count == 3 }
        }
        #expect(accessed.withLock { $0 } == ["Documents", "Downloads", "Desktop"])
    }

    @Test
    func emptyWindowSearchFocusAndEscapeRestoreTheOriginalResponder() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let field = try await fixture.readyField()
        #expect(!fixture.state.hasOpenTabs)
        #expect(fixture.state.hasBlockingReaderPresentation)
        let editor = try #require(field.currentEditor() as? NSTextView)

        #expect(field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))) == true)
        try await waitForTestCondition("Escape did not restore the empty window focus") {
            fixture.state.presentedReaderList != .quickOpen && fixture.window.firstResponder === fixture.originalFocus
        }
        #expect(!fixture.state.hasBlockingReaderPresentation)
        #expect(fixture.state.pdfQuickOpenSearch.results.isEmpty)
    }

    @Test
    func returnOpensThePDFAndReopeningReusesItsTab() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        for _ in 0..<2 {
            let field = try await fixture.readyField()
            let editor = try #require(field.currentEditor() as? NSTextView)
            #expect(field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) == true)
            try await waitForTestCondition("Return did not open the chosen PDF") {
                fixture.state.presentedReaderList != .quickOpen && fixture.state.selectedTab?.url == fixture.pdfURL
            }
            #expect(fixture.state.tabs.count == 1)
            #expect(fixture.state.selectedTab?.document?.pageCount == 1)
            await nextTestMainQueueTurn()
            fixture.state.showPDFQuickOpen()
        }
    }

    @Test
    func returnWithNoResultsKeepsSearchOpen() async throws {
        let fixture = try Fixture()
        defer { fixture.close() }
        let field = try await fixture.readyField()
        let editor = try #require(field.currentEditor() as? NSTextView)
        field.stringValue = "no-matching-document"
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        try await waitForTestCondition("Search did not finish") { !fixture.state.pdfQuickOpenSearch.isSearching }
        #expect(fixture.state.pdfQuickOpenSearch.results.isEmpty)
        #expect(field.delegate?.control?(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))) == true)
        await nextTestMainQueueTurn()
        #expect(fixture.state.presentedReaderList == .quickOpen)
        #expect(!fixture.state.hasOpenTabs)
    }

    @Test
    func typingKeepsTheSearchFieldAndResultsAreaStable() async throws {
        let fixture = try Fixture(candidateCount: 12, matchingScript: "/bin/sleep 0.3\n/bin/cat >/dev/null\nexit 1")
        defer { fixture.close() }
        let field = try await fixture.readyField()
        let editor = try #require(field.currentEditor() as? NSTextView)
        fixture.host.layoutSubtreeIfNeeded()
        let fieldFrame = field.convert(field.bounds, to: nil)
        let scrollView = try #require(fixture.resultsScrollView())
        let resultsHeight = scrollView.bounds.height

        var typedQuery = ""
        for character in "DeepSeek-V2.pdf" {
            typedQuery.append(character)
            editor.insertText(String(character), replacementRange: editor.selectedRange())
            try await waitForTestCondition("Typing did not start matching") {
                fixture.state.pdfQuickOpenSearch.query == typedQuery && fixture.state.pdfQuickOpenSearch.isSearching
            }
            await nextTestMainQueueTurn()
            fixture.host.layoutSubtreeIfNeeded()
            #expect(field.convert(field.bounds, to: nil) == fieldFrame)
            #expect(scrollView.bounds.height == resultsHeight)
            #expect(fixture.window.firstResponder === editor)
            #expect(editor.selectedRange() == NSRange(location: typedQuery.utf16.count, length: 0))
            #expect(try await fixture.readyField() === field)
        }

        try await waitForTestCondition("Matching did not finish") { !fixture.state.pdfQuickOpenSearch.isSearching }
        await nextTestMainQueueTurn()
        fixture.host.layoutSubtreeIfNeeded()
        #expect(fixture.state.pdfQuickOpenSearch.results.isEmpty)
        #expect(field.convert(field.bounds, to: nil) == fieldFrame)
        #expect(scrollView.bounds.height == resultsHeight)
        #expect(fixture.window.firstResponder === editor)
        #expect(editor.selectedRange() == NSRange(location: typedQuery.utf16.count, length: 0))

        editor.setMarkedText("深", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
        await nextTestMainQueueTurn()
        fixture.host.layoutSubtreeIfNeeded()
        #expect(editor.hasMarkedText())
        #expect(fixture.window.firstResponder === editor)
        for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.cancelOperation(_:))] {
            #expect(field.delegate?.control?(field, textView: editor, doCommandBy: selector) == false)
        }
        #expect(fixture.state.presentedReaderList == .quickOpen)
        editor.unmarkText()
    }

    private struct Presentation: View {
        @ObservedObject var state: AppState
        var body: some View {
            if state.presentedReaderList == .quickOpen {
                PDFQuickOpenOverlay(search: state.pdfQuickOpenSearch).environmentObject(state)
            } else {
                Color.clear
            }
        }
    }

    private final class FocusWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    private final class FocusView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    @MainActor
    private final class Fixture {
        let preferences: TestPreferences
        let directory: URL
        let pdfURL: URL
        let state: AppState
        let window: NSWindow
        let originalFocus = FocusView(frame: .zero)
        let host: NSHostingView<AnyView>

        init(candidateCount: Int = 1, matchingScript: String? = nil, openImmediately: Bool = true,
             folderAccess: (@Sendable (URL) throws -> Void)? = nil) throws {
            _ = NSApplication.shared
            preferences = try TestPreferences()
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            pdfURL = directory.appendingPathComponent("Quick open 中文.pdf")
            let document = PDFDocument()
            let page = PDFPage()
            page.setBounds(NSRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
            document.insert(page, at: 0)
            try #require(document.write(to: pdfURL))
            let executableURL: URL
            if let matchingScript {
                executableURL = directory.appendingPathComponent("fzf")
                try ("#!/bin/sh\n" + matchingScript + "\n").write(to: executableURL, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executableURL.path)
            } else {
                executableURL = URL(fileURLWithPath: "/usr/bin/true")
            }
            let paths = [pdfURL] + (1..<candidateCount).map { [directory] in directory.appendingPathComponent("Paper \($0).pdf") }
            state = AppState(sessionDefaults: preferences.defaults, keyboardController: KeyboardController(
                installsKeyMonitor: false, notificationCenter: NotificationCenter()
            ), pdfQuickOpenSearch: PDFQuickOpenSearch(executableURL: executableURL, initialPaths: paths, folderAccess: folderAccess))
            window = FocusWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 650),
                                 styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView?.addSubview(originalFocus)
            state.readerWindow = window
            #expect(window.makeFirstResponder(originalFocus))
            host = NSHostingView(rootView: AnyView(Presentation(state: state)))
            host.frame = window.contentView?.bounds ?? .zero
            window.contentView?.addSubview(host)
            if openImmediately { state.handleVimCommand(.showPDFQuickOpen) }
            host.layoutSubtreeIfNeeded()
        }

        private func searchField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable { return field }
            return view.subviews.lazy.compactMap { self.searchField(in: $0) }.first
        }

        func resultsScrollView() -> NSScrollView? {
            func find(in view: NSView) -> NSScrollView? {
                if let scrollView = view as? NSScrollView { return scrollView }
                return view.subviews.lazy.compactMap { find(in: $0) }.first
            }
            return find(in: host)
        }

        func readyField() async throws -> NSTextField {
            try await waitForTestCondition("Quick open search did not receive focus") {
                guard let field = searchField(in: host), let editor = field.currentEditor() else { return false }
                return window.firstResponder === editor
            }
            return try #require(searchField(in: host))
        }

        func close() {
            state.dismissReaderList(.quickOpen)
            state.keyboardController.cancelInput()
            state.readerWindow = nil
            host.rootView = AnyView(EmptyView())
            window.makeFirstResponder(nil)
            window.contentView = nil
            window.close()
            try? FileManager.default.removeItem(at: directory)
            preferences.cleanup()
        }
    }
}
