import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import VellumCore

@Suite("PDF reader reload")
struct PDFReaderReloadTests {
    @Test @MainActor
    func closeCallbackOnlyCleansUpItsOwnDocument() throws {
        _ = NSApplication.shared
        let view = VellumPDFView()
        let url = URL(fileURLWithPath: "/tmp/reader-reload.pdf")
        let original = PDFDocument()
        let replacement = PDFDocument()
        let originalPersistence = PDFAnnotationPersistence(url: url)
        let replacementPersistence = PDFAnnotationPersistence(url: url)
        PDFAnnotationPersistence.register(original, state: originalPersistence)
        PDFAnnotationPersistence.register(replacement, state: replacementPersistence)

        view.displayDocument(original, restoring: nil)
        let closeOriginal = try #require(originalPersistence.onPrepareToClose)
        view.displayDocument(replacement, restoring: nil)
        let closeReplacement = try #require(replacementPersistence.onPrepareToClose)
        let references = PDFReferenceController(reader: view)
        view.overlays.referenceController = references

        closeOriginal()
        #expect(view.overlays.referenceController === references)
        #expect(view.document === replacement)
        closeReplacement()
        #expect(view.overlays.referenceController == nil)
        #expect(view.document == nil)
    }

    @Test @MainActor
    func replacingDocumentKeepsReaderAndDiscardsOldDocumentState() async throws {
        _ = NSApplication.shared
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let original = try makeDocument(text: "alpha")
        let replacement = try makeDocument(text: "beta")
        let tab = PDFTab(url: URL(fileURLWithPath: "/tmp/reader-reload.pdf"), document: original)
        _ = appState.tabStore.openInNewTabs([tab])
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hostingView = NSHostingView(rootView: AnyView(ReaderHost(
            tabID: tab.id, buffer: tab.buffer, snapshot: nil, isActive: true
        ).environmentObject(appState)))
        defer {
            (appState.activeReaderController as? VellumPDFView)?.saveBeforeDismantle = nil
            hostingView.rootView = AnyView(EmptyView())
            window.close()
        }
        hostingView.frame = window.contentView!.bounds
        window.contentView = hostingView
        hostingView.layoutSubtreeIfNeeded()
        try await waitForTestCondition("Reader mounted before document replacement") { appState.activeReaderController != nil }
        let reader = try #require(appState.activeReaderController as? VellumPDFView)
        defer { reader.searchController?.clear() }

        reader.beginSearchCommand()
        let oldSearchController = try #require(reader.searchController)
        let searchOverlay = try #require(reader.subviews.first { searchField(in: $0) != nil })
        enter("alpha", into: try #require(searchField(in: reader)))
        reader.vimSearchNext()
        try await waitForTestCondition("Original document search completes") { !oldSearchController.isSearchPending }
        try #require(oldSearchController.hasVisibleHighlights)
        try #require(reader.beginPageOverview())
        let overviewOverlay = try #require(reader.overlays.pageOverviewController?.overlay)
        let oldPage = try #require(original.page(at: 0))
        let selection = try #require(oldPage.selection(for: NSRange(location: 0, length: 5)))
        reader.setCurrentSelection(selection, animate: false)
        reader.selectionController.navigation = VimTextSelectionNavigationState(
            anchorOffset: 0, extentOffset: 5, preferredX: nil, anchorCaret: nil, extentCaret: nil
        )
        let annotation = PDFAnnotation(bounds: selection.bounds(for: oldPage), forType: .highlight, withProperties: nil)
        reader.overlays.aiInteraction.suppressedHoverKey = "old"
        reader.overlays.aiInteraction.suppressedHoverAnnotation = annotation
        reader.overlays.aiInteraction.suppressedHoverText = "old"
        let snapshot = ReaderSnapshot(
            pageIndex: 0, pointOnPage: NSPoint(x: 80, y: 600), scrollOrigin: nil,
            scaleFactor: 1.25, autoScales: false
        )
        reader.session.history.back = [snapshot]
        reader.session.history.forward = [snapshot]

        hostingView.rootView = AnyView(ReaderHost(
            tabID: tab.id, buffer: DocumentBuffer(document: replacement), snapshot: snapshot, isActive: true
        ).environmentObject(appState))
        hostingView.layoutSubtreeIfNeeded()
        try await waitForTestCondition("Replacement document and reader snapshot restored") {
            reader.document === replacement && reader.viewport.pendingRestore == nil
        }

        #expect(appState.activeReaderController === reader)
        #expect(reader.scaleFactor == snapshot.scaleFactor)
        #expect(reader.currentPage === replacement.page(at: snapshot.pageIndex))
        #expect(reader.overlays.pageOverviewController == nil)
        #expect(overviewOverlay.superview == nil)
        #expect(reader.searchController == nil)
        #expect(searchOverlay.superview == nil)
        #expect(!oldSearchController.canHandleEscape)
        #expect(reader.highlightedSelections?.isEmpty != false)
        #expect(reader.currentSelection == nil)
        #expect(reader.selectionController.navigation == nil)
        #expect(reader.session.history.back.isEmpty)
        #expect(reader.session.history.forward.isEmpty)
        #expect(reader.overlays.aiInteraction.suppressedHoverKey == nil)
        #expect(reader.overlays.aiInteraction.suppressedHoverAnnotation == nil)
        #expect(reader.overlays.aiInteraction.suppressedHoverText == nil)

        reader.beginSearchCommand()
        let newSearchController = try #require(reader.searchController)
        #expect(newSearchController !== oldSearchController)
        enter("beta", into: try #require(searchField(in: reader)))
        reader.vimSearchNext()
        try await waitForTestCondition("Replacement document search completes") { !newSearchController.isSearchPending }
        #expect(newSearchController.activeSearchSelection?.string == "beta")
        #expect(newSearchController.activeSearchSelection?.pages.first === replacement.page(at: 0))
    }

    @MainActor
    private func makeDocument(text: String) throws -> PDFDocument {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        (text as NSString).draw(at: NSPoint(x: 72, y: 700), withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
        return try #require(PDFDocument(data: data as Data))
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

}
