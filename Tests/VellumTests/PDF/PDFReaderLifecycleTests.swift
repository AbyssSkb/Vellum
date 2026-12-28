import AppKit
import Combine
import PDFKit
import SwiftUI
import Testing
@testable import VellumCore

@MainActor
@Suite("PDF reader teardown")
struct PDFReaderLifecycleTests {
    @Test(arguments: [1, 2])
    func closeCommandReleasesMountedReadersAfterRepeatedOpening(tabCount: Int) async throws {
        let fixture = try CloseCommandFixture(tabCount: tabCount)
        defer { fixture.cleanUp() }

        for _ in 0..<8 {
            autoreleasepool {
                fixture.state.openPDFs(fixture.urls, mode: .newTabs)
            }
            for remainingCount in stride(from: tabCount, through: 1, by: -1) {
                try await waitForTestCondition("Selected reader mounted before closing", dispatchAppKitEvents: true) {
                    fixture.host.layoutSubtreeIfNeeded()
                    return (fixture.state.activeReaderController as? VellumPDFView)?.window === fixture.window
                }
                weak var closingReader: VellumPDFView?
                try autoreleasepool {
                    let reader = try #require(fixture.state.activeReaderController as? VellumPDFView)
                    closingReader = reader
                    #expect((reader.document?.pageCount ?? 0) > 1)
                    reader.layoutDocumentView()
                    fixture.window.displayIfNeeded()
                }

                autoreleasepool {
                    fixture.state.handleVimCommand(.closeTab)
                    #expect(closingReader?.document == nil)
                    fixture.host.layoutSubtreeIfNeeded()
                }
                #expect(fixture.state.tabs.count == remainingCount - 1)
                try await waitForTestCondition("Closed reader detached from its window", dispatchAppKitEvents: true) {
                    autoreleasepool {
                        fixture.host.layoutSubtreeIfNeeded()
                        return closingReader?.window == nil
                    }
                }
                try await waitForTestCondition("Closed reader finally deallocated", dispatchAppKitEvents: true) {
                    autoreleasepool { closingReader == nil }
                }
                await nextTestMainQueueTurn()
            }
            #expect(fixture.state.activeReaderController == nil)
        }
    }

    @Test
    func closeCommandReleasesReaderWithRealDocument() async throws {
        let fixture = try CloseCommandFixture(tabCount: 1, useRealDocument: true)
        defer { fixture.cleanUp() }
        fixture.state.openPDFs(fixture.urls, mode: .newTabs)
        try await waitForTestCondition("Real document reader mounted", dispatchAppKitEvents: true) {
            fixture.host.layoutSubtreeIfNeeded()
            return (fixture.state.activeReaderController as? VellumPDFView)?.window === fixture.window
        }
        weak var closingReader: VellumPDFView?
        try autoreleasepool {
            let reader = try #require(fixture.state.activeReaderController as? VellumPDFView)
            closingReader = reader
            #expect((reader.document?.pageCount ?? 0) > 1)
            reader.layoutDocumentView()
            fixture.window.displayIfNeeded()
        }
        autoreleasepool {
            fixture.state.handleVimCommand(.closeTab)
            #expect(closingReader?.document == nil)
            fixture.host.layoutSubtreeIfNeeded()
        }
        #expect(fixture.state.tabs.isEmpty)
        try await waitForTestCondition("Real document reader detached", dispatchAppKitEvents: true) {
            fixture.host.layoutSubtreeIfNeeded()
            return closingReader?.window == nil
        }
        #expect(fixture.window.isVisible)
        try await waitForTestCondition("Real document reader finally deallocated", timeout: .seconds(60), dispatchAppKitEvents: true) {
            autoreleasepool { closingReader == nil }
        }
        #expect(fixture.window.isVisible)
    }

    @Test(arguments: [false, true], [false, true])
    func coldTabRestoresReadingPositionSelectionAndMarks(resize: Bool, fitWidth: Bool) async throws {
        let fixture = try CloseCommandFixture(tabCount: 4, useRealDocument: true)
        defer { fixture.cleanUp() }
        fixture.state.openPDFs(fixture.urls, mode: .newTabs)

        func activate(_ tab: PDFTab) async throws -> VellumPDFView {
            fixture.state.selectTab(tab.id)
            try await waitForTestCondition("Selected document finished restoring", dispatchAppKitEvents: true) {
                fixture.host.layoutSubtreeIfNeeded()
                guard let view = fixture.state.activeReaderController as? VellumPDFView else { return false }
                return view.document === tab.document && view.window === fixture.window && view.viewport.pendingRestore == nil
            }
            return try #require(fixture.state.activeReaderController as? VellumPDFView)
        }
        func mountedReaders(in view: NSView) -> Int {
            if view is VellumPDFView { return 1 }
            return view.subviews.reduce(0) { $0 + mountedReaders(in: $1) }
        }

        let tab = try #require(fixture.state.selectedTab)
        let reader = try await activate(tab)
        #expect(mountedReaders(in: fixture.host) == 1)
        let document = try #require(tab.document)
        let page = try #require(document.page(at: 2))
        reader.vimGoToPage(3)
        await nextTestMainQueueTurn()
        let selection = try #require(page.selection(for: NSRange(location: 0, length: 5)))
        reader.setCurrentSelection(selection, animate: false)
        reader.vimHighlightSelection(color: .systemPink)
        let mark = try #require(page.annotations.compactMap { HighlightAnnotationMetadata.groupID(for: $0) }.last)
        reader.vimRestoreTextSelection()
        try #require(reader.currentSelection?.string == selection.string)
        if fitWidth {
            try #require(reader.applyWidthFitScaleNow(for: page))
        } else {
            reader.autoScales = false
            reader.scaleFactor = 1.15
            reader.layoutDocumentView()
        }
        let paper = page.bounds(for: .cropBox)
        reader.centerBothAxes(on: PDFDestination(page: page, at: NSPoint(x: paper.midX, y: paper.midY)))
        let original = try #require(reader.snapshot())
        try #require(original.pageIndex == 2)

        let persistence = try #require(PDFAnnotationPersistence.existing(for: document))
        persistence.flush()
        try #require(!persistence.hasUnsavedChanges)
        for other in fixture.state.tabs.prefix(2) { _ = try await activate(other) }
        #expect(tab.document == nil)
        #expect(reader.window == nil)
        #expect(mountedReaders(in: fixture.host) <= 2)
        if resize { fixture.window.setContentSize(NSSize(width: 680, height: 520)) }
        let returned = try await activate(tab)
        #expect(returned.document !== document)
        let restored = try #require(returned.snapshot())
        #expect(restored.pageIndex == original.pageIndex)
        #expect(abs(restored.pointOnPage.y - original.pointOnPage.y) < 2)
        let expectedScale = fitWidth ? try #require(returned.widthFitScale(for: page)) : original.scaleFactor
        #expect(abs(restored.scaleFactor - expectedScale) < 0.002)
        #expect(returned.currentSelection?.string == selection.string)
        let url = try #require(tab.url)
        let reopened = try #require(PDFDocument(url: url))
        #expect(reopened.page(at: 2)?.annotations.contains { HighlightAnnotationMetadata.groupID(for: $0) == mark } == true)
        returned.vimJumpBack()
        try await waitForTestCondition("Jump history still leads back to the first page") {
            returned.snapshot()?.pageIndex == 0
        }
    }

    @Test(arguments: [false, true])
    func searchRestoresAfterParkingOrMemoryPressure(pressure: Bool) async throws {
        let fixture = try CloseCommandFixture(tabCount: 3)
        defer { fixture.cleanUp() }
        let text = try makeTextPDF(pages: Array(repeating: [("alpha", NSPoint(x: 72, y: 650))], count: 4))
        for url in fixture.urls { try #require(text.write(to: url)) }
        fixture.state.openPDFs(fixture.urls, mode: .newTabs)
        func activate(_ tab: PDFTab) async throws -> VellumPDFView {
            fixture.state.selectTab(tab.id)
            try await waitForTestCondition("Reader ready", dispatchAppKitEvents: true) {
                fixture.host.layoutSubtreeIfNeeded()
                guard let view = fixture.state.activeReaderController as? VellumPDFView else { return false }
                return view.document === tab.document && view.window === fixture.window && view.viewport.pendingRestore == nil
            }
            return try #require(fixture.state.activeReaderController as? VellumPDFView)
        }
        let tab = try #require(fixture.state.selectedTab)
        let reader = try await activate(tab)
        let document = try #require(reader.document)
        let search = PDFSearchController(pdfView: reader)
        reader.searchController = search
        search.searchSelectedText("alpha")
        try await waitForTestCondition("Original search is complete") { !search.isSearchPending }
        search.move(.next)
        await nextTestMainQueueTurn()
        let active = try #require(search.activeSearchSelection?.pages.first)
        let activeIndex = document.index(for: active)
        let others = fixture.state.tabs.filter { $0.id != tab.id }
        let current = try await activate(others[0])
        if pressure {
            #expect(reader.document === document)
            fixture.state.releaseReclaimableMemory()
            #expect(current.document === others[0].document)
        } else {
            _ = try await activate(others[1])
        }
        try await waitForTestCondition("Cold search releases PDFView rendering", dispatchAppKitEvents: true) {
            fixture.host.layoutSubtreeIfNeeded()
            return reader.document == nil && reader.window == nil
        }
        #expect(reader.highlightedSelections?.isEmpty != false)
        #expect(tab.document == nil)
        let restored = try await activate(tab)
        let reloaded = try #require(restored.document)
        let resumed = try #require(restored.searchController)
        #expect(reloaded !== document)
        #expect(resumed.activeSearchSelection?.pages.first === reloaded.page(at: activeIndex))
        #expect(restored.highlightedSelections?.isEmpty == false)
        resumed.move(.next)
        #expect(resumed.activeSearchSelection?.pages.first === reloaded.page(at: (activeIndex + 1) % 4))
    }

    @Test
    func closingReaderPreservesSnapshotForReopen() async throws {
        let fixture = try CloseCommandFixture(tabCount: 1, useRealDocument: true)
        defer { fixture.cleanUp() }
        fixture.state.openPDFs(fixture.urls, mode: .newTabs)
        try await waitForTestCondition("Reader restored before navigation", dispatchAppKitEvents: true) {
            fixture.host.layoutSubtreeIfNeeded()
            guard let view = fixture.state.activeReaderController as? VellumPDFView else { return false }
            return view.window === fixture.window && view.viewport.pendingRestore == nil
        }
        let reader = try #require(fixture.state.activeReaderController as? VellumPDFView)
        reader.vimGoToPage(3)
        try await waitForTestCondition("Reader reaches third page") { reader.snapshot()?.pageIndex == 2 }
        let snapshot = try #require(reader.snapshot())
        fixture.state.closeSelectedTab()
        #expect(reader.document == nil)
        fixture.state.restoreClosedPDFTab()
        try await waitForTestCondition("Reopened reader restores its page", dispatchAppKitEvents: true) {
            fixture.host.layoutSubtreeIfNeeded()
            guard let view = fixture.state.activeReaderController as? VellumPDFView else { return false }
            return view.document != nil && view.snapshot()?.pageIndex == snapshot.pageIndex
                && view.viewport.pendingRestore == nil
        }
        let reopened = try #require(fixture.state.activeReaderController as? VellumPDFView)
        #expect(abs(reopened.scaleFactor - snapshot.scaleFactor) < 0.002)
        #expect(abs((reopened.snapshot()?.pointOnPage.y ?? .infinity) - snapshot.pointOnPage.y) < 2)
    }

    @Test(arguments: [false, true])
    func dismantleDefersPublicationAndSavesFinalSnapshot(updated: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let reader = try await fixture.mountedReader()
        if updated {
            fixture.host.rootView = fixture.readerContent(snapshot: .initial)
            fixture.host.layoutSubtreeIfNeeded()
            await nextTestMainQueueTurn()
        }
        reader.invalidatePendingViewportNavigation()
        reader.autoScales = false
        reader.scaleFactor = 1.37
        reader.layoutDocumentView()
        reader.viewport.persistence.pendingSave?.cancel()
        let save = try #require(reader.saveBeforeDismantle)
        var dismantling = false
        var dismantled = false
        var publicationsDuringDismantle = 0
        var finalSnapshot: ReaderSnapshot?
        let observation = fixture.state.objectWillChange.sink {
            if dismantling { publicationsDuringDismantle += 1 }
        }
        defer { observation.cancel() }
        reader.saveBeforeDismantle = { [weak reader] in
            reader?.saveBeforeDismantle = nil
            dismantling = true
            finalSnapshot = reader?.snapshot()
            save()
            dismantling = false
            dismantled = true
        }

        fixture.host.rootView = AnyView(EmptyView())
        fixture.host.layoutSubtreeIfNeeded()
        try await waitForTestCondition("Reader dismantled") { dismantled }
        #expect(publicationsDuringDismantle == 0)
        try #require(finalSnapshot?.scaleFactor == 1.37)
        await nextTestMainQueueTurn()

        #expect(reader.window == nil)
        #expect(reader.document == nil)
        #expect(fixture.state.tabs.first?.snapshot == finalSnapshot)
        #expect(AppSessionPersistence.load(defaults: fixture.defaults)?.tabs.first?.snapshot == finalSnapshot)
    }

    @Test(arguments: [false, true])
    func queuedSaveIgnoresRemovedTabOrReplacedDocument(replaced: Bool) async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let reader = try await fixture.mountedReader()
        reader.invalidatePendingViewportNavigation()
        reader.autoScales = false
        reader.scaleFactor = 1.37
        reader.viewport.persistence.pendingSave?.cancel()
        let save = try #require(reader.saveBeforeDismantle)
        var dismantled = false
        var changingTab = false
        var snapshotPublications = 0
        let observation = fixture.state.$tabStore.dropFirst().sink { _ in
            if !changingTab { snapshotPublications += 1 }
        }
        defer { observation.cancel() }
        reader.saveBeforeDismantle = { [weak reader] in
            reader?.saveBeforeDismantle = nil
            save()
            changingTab = true
            if replaced {
                fixture.state.tabStore.replaceDocument(for: fixture.tab.id, with: PDFDocument())
            } else {
                _ = fixture.state.tabStore.closeTab(fixture.tab.id)
            }
            changingTab = false
            dismantled = true
        }

        fixture.host.rootView = AnyView(EmptyView())
        fixture.host.layoutSubtreeIfNeeded()
        try await waitForTestCondition("Reader dismantled before tab change") { dismantled }
        await nextTestMainQueueTurn()

        #expect(snapshotPublications == 0)
        if replaced {
            #expect(fixture.state.tabs.first?.snapshot == .initial)
        } else {
            #expect(fixture.state.tabs.isEmpty)
        }
    }

    @MainActor
    private struct Fixture {
        let preferences: TestPreferences
        var defaults: UserDefaults { preferences.defaults }
        let state: AppState
        let tab: PDFTab
        let host: NSHostingView<AnyView>
        let window: NSWindow

        init() throws {
            _ = NSApplication.shared
            preferences = try TestPreferences()
            state = makeTestAppState(defaults: preferences.defaults)
            let document = PDFDocument()
            let page = PDFPage()
            page.setBounds(NSRect(x: 0, y: 0, width: 612, height: 1_600), for: .mediaBox)
            document.insert(page, at: 0)
            tab = PDFTab(url: URL(fileURLWithPath: "/tmp/reader-teardown.pdf"),
                         document: document, snapshot: .initial)
            _ = state.tabStore.openInNewTabs([tab])
            host = NSHostingView(rootView: AnyView(ReaderHost(
                tabID: tab.id, buffer: tab.buffer, snapshot: nil, isActive: true
            ).environmentObject(state)))
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            host.frame = window.contentView!.bounds
            window.contentView = host
            host.layoutSubtreeIfNeeded()
        }

        func readerContent(snapshot: ReaderSnapshot?) -> AnyView {
            AnyView(ReaderHost(tabID: tab.id, buffer: tab.buffer, snapshot: snapshot, isActive: true)
                .environmentObject(state))
        }

        func mountedReader() async throws -> VellumPDFView {
            try await waitForTestCondition("Reader mounted in SwiftUI host") {
                host.layoutSubtreeIfNeeded()
                return state.activeReaderController != nil
            }
            return try #require(state.activeReaderController as? VellumPDFView)
        }

        func cleanUp() {
            (state.activeReaderController as? VellumPDFView)?.saveBeforeDismantle = nil
            host.rootView = AnyView(EmptyView())
            window.close()
            preferences.cleanup()
        }
    }

    @MainActor
    private struct CloseCommandFixture {
        let preferences: TestPreferences
        let directory: URL
        let urls: [URL]
        let state: AppState
        let host: NSHostingView<AnyView>
        let window: NSWindow

        init(tabCount: Int, useRealDocument: Bool = false) throws {
            _ = NSApplication.shared
            preferences = try TestPreferences()
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            self.directory = directory
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let sample: URL
            if useRealDocument {
                sample = URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent().deletingLastPathComponent()
                    .deletingLastPathComponent().deletingLastPathComponent()
                    .appendingPathComponent("docs/samples/the-shape-of-attention.pdf")
            } else {
                sample = directory.appendingPathComponent("sample.pdf")
                let data = NSMutableData()
                var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
                let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
                let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
                for _ in 0..<2 {
                    context.beginPDFPage(nil)
                    context.setStrokeColor(NSColor.black.cgColor)
                    context.stroke(CGRect(x: 72, y: 72, width: 468, height: 648))
                    context.endPDFPage()
                }
                context.closePDF()
                try (data as Data).write(to: sample)
            }
            urls = try (0..<tabCount).map { index in
                let url = directory.appendingPathComponent("reader-close-\(index).pdf")
                try FileManager.default.copyItem(at: sample, to: url)
                return url
            }
            state = makeTestAppState(defaults: preferences.defaults)
            host = NSHostingView(rootView: AnyView(ReaderStack(emptyScale: 1).environmentObject(state)))
            window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            host.layoutSubtreeIfNeeded()
        }

        func cleanUp() {
            window.contentView = nil
            window.close()
            preferences.cleanup()
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
