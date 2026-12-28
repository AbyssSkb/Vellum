import AppKit
import Darwin
import PDFKit
import SwiftUI
import Testing
@testable import VellumCore

/// Run alone in a fresh test host: VELLUM_READER_PROBE=1 scripts/test.sh --filter ReaderWorkloadTests
/// Footprint is the whole process at each checkpoint, not a sum of PDF file sizes.
@MainActor
struct ReaderWorkloadTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VELLUM_READER_PROBE"] == "1"))
    func exerciseReader() async throws {
        _ = NSApplication.shared
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let sample = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/samples/the-shape-of-attention.pdf")
        let urls = try (0..<12).map { index in
            let url = directory.appendingPathComponent("paper-\(index).pdf")
            try FileManager.default.copyItem(at: sample, to: url)
            return url
        }
        let book = directory.appendingPathComponent("book.pdf")
        try autoreleasepool {
            let pages = (0..<160).map { page in
                [("Reader workload page \(page + 1)", NSPoint(x: 60, y: 690)), ("needle", NSPoint(x: 60, y: 560))]
            }
            let pdf = try makeTextPDF(pages: pages)
            for index in stride(from: 0, to: pages.count, by: 4) {
                let page = try #require(pdf.page(at: index))
                let word = try #require(page.selection(for: CGRect(x: 54, y: 545, width: 140, height: 48)))
                let mark = PDFAnnotation(bounds: word.bounds(for: page), forType: .highlight, withProperties: nil)
                mark.color = HighlightColor.yellow.annotationColor
                page.addAnnotation(mark)
            }
            try #require(pdf.write(to: book))
        }
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let state = makeTestAppState(defaults: preferences.defaults)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 840, height: 620),
                              styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ReaderStack(emptyScale: 1).environmentObject(state))
        window.contentView = host
        state.readerWindow = window
        window.orderFront(nil)
        defer { window.contentView = nil; window.close() }
        func ready() async throws {
            try await waitForTestCondition("The selected document reaches a settled viewport", dispatchAppKitEvents: true) {
                host.layoutSubtreeIfNeeded()
                guard let view = state.activeReaderController as? VellumPDFView, view.window === window,
                      let document = view.document, document === state.selectedTab?.document else { return false }
                return view.viewport.pendingRestore == nil
            }
        }
        func measure(_ label: String, _ run: () async throws -> Void) async throws {
            let started = ProcessInfo.processInfo.systemUptime
            try await run()
            let ms = (ProcessInfo.processInfo.systemUptime - started) * 1_000
            await nextTestMainQueueTurn()
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
            let capacity = Int(count)
            let status = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            try #require(status == KERN_SUCCESS && info.phys_footprint > 0)
            let documents = state.tabs.count { $0.document != nil }
            print(String(format: "READER %@ %.3f ms %.1f MiB %d documents", label, ms,
                         Double(info.phys_footprint) / 1_048_576, documents))
        }
        func closeAll() async throws {
            for id in state.tabs.map(\.id) { state.closeTab(id) }
            host.layoutSubtreeIfNeeded()
            try await waitForTestCondition("The workspace is empty") { state.tabs.isEmpty && state.activeReaderController == nil }
        }
        try await measure("book-160") {
            state.openPDFs([book], mode: .newTabs)
            try await ready()
            #expect(state.selectedTab?.document?.pageCount == 160)
        }
        for phase in ["cold", "warm"] {
            try await measure("highlights-\(phase)") {
                let reader = try #require(state.activeReaderController)
                let items = await reader.loadHighlightItems()
                #expect(items.count == 40 && items.last?.pageNumbers == [157])
                #expect(items.first?.text == "needle")
            }
        }
        for phase in ["cold", "warm"] {
            try await measure("layout-8-\(phase)") {
                let view = try #require(state.activeReaderController as? VellumPDFView)
                let document = try #require(view.document)
                var readable = 0
                for index in 12..<20 {
                    let page = try #require(document.page(at: index))
                    let layout = view.selectionController.cache.layout(on: page)
                    readable += layout.paragraphs.count
                }
                #expect(readable == 16)
            }
        }

        try await measure("search") {
            let view = try #require(state.activeReaderController as? VellumPDFView)
            let search = PDFSearchController(pdfView: view)
            view.searchController = search
            search.searchSelectedText("needle")
            try await waitForTestCondition("Search settles with the expected text") {
                !search.isSearchPending && search.activeSearchSelection?.string == "needle"
            }
        }
        try await measure("preview-5") {
            let document = try #require(state.selectedTab?.document)
            let thumbnails = PageOverviewThumbnailLoader()
            thumbnails.update(document: document, pageIndexes: [0, 1, 2, 3, 4], selectedIndex: 2,
                              maximumPixelSize: NSSize(width: 512, height: 720)) {}
            try await waitForTestCondition("All five thumbnails render") { thumbnails.images.count == 5 }
            #expect(thumbnails.failedIndexes.isEmpty)
            thumbnails.cancel()
        }
        try await closeAll()
        try await measure("open-12") {
            state.openPDFs(urls, mode: .newTabs)
            try await ready()
            #expect(state.tabs.count == urls.count)
        }
        try await measure("visit-12") {
            for id in state.tabs.map(\.id) {
                state.selectTab(id)
                try await ready()
                #expect(state.selectedTabID == id)
            }
        }
        try await measure("pressure") {
            state.releaseReclaimableMemory()
            try await ready()
        }
        let session = try #require(AppSessionPersistence.load(defaults: preferences.defaults))
        try await measure("close-12") { try await closeAll() }
        try await measure("reopen-close-4") {
            for _ in 0..<4 {
                state.openPDFs([urls[0]], mode: .newTabs)
                try await ready()
                try await closeAll()
            }
        }
        preferences.defaults.set(try JSONEncoder().encode(session), forKey: "VellumPreviousSession")
        preferences.defaults.set(true, forKey: AppPreferenceKeys.restorePreviousTabs)
        try await measure("restore-12") {
            state.restorePreviousTabsIfNeeded()
            try await ready()
            #expect(state.tabs.count == urls.count)
            #expect(state.selectedTab?.url?.path == session.selectedURLPath)
        }
        try await closeAll()
    }
}
