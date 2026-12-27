@preconcurrency import AppKit
@preconcurrency import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("Tab switcher previews")
struct TabSwitcherPreviewTests {
    @Test
    func previewsUseEachDocumentsLastReadingPageAndClampItsIndex() async throws {
        let first = PDFTab(url: nil, document: try document(colors: [.red, .green]),
                           snapshot: snapshot(pageIndex: 1))
        let second = PDFTab(url: nil, document: try document(colors: [.red, .blue]),
                            snapshot: snapshot(pageIndex: 99))
        let store = TabSwitcherPreviewStore()
        defer { store.cancel() }
        store.update(tabs: [first, second], maximumPixelSize: NSSize(width: 120, height: 160))
        try await waitForTestCondition("The tab preview did not finish rendering") { store.images.count == 2 }
        let firstColor = try color(of: #require(store.images[first.id]))
        let secondColor = try color(of: #require(store.images[second.id]))
        #expect(firstColor.greenComponent > 0.9)
        #expect(firstColor.greenComponent > firstColor.redComponent + 0.3)
        #expect(secondColor.blueComponent > 0.9)
        #expect(secondColor.redComponent < 0.1)
    }

    @Test
    func replacementPagesAndLargerViewsRefreshWhileAdequatePreviewsAreReused() async throws {
        var tab = PDFTab(url: nil, document: try document(colors: [.red, .green]))
        let store = TabSwitcherPreviewStore()
        defer { store.cancel() }
        let size = NSSize(width: 120, height: 160)
        store.update(tabs: [tab], maximumPixelSize: size)
        try await waitForTestCondition("The tab preview did not finish rendering") { store.images[tab.id] != nil }
        let original = try #require(store.images[tab.id])
        for pixels in [size, NSSize(width: 60, height: 80)] {
            store.update(tabs: [tab], maximumPixelSize: pixels)
            #expect(store.images[tab.id] === original)
        }

        tab.snapshot = snapshot(pageIndex: 1)
        store.update(tabs: [tab], maximumPixelSize: size)
        #expect(store.images[tab.id] == nil)
        try await waitForTestCondition("The tab preview did not finish rendering") { store.images[tab.id] != nil }
        #expect(try color(of: #require(store.images[tab.id])).greenComponent > 0.9)

        tab.buffer = DocumentBuffer(document: try document(colors: [.blue]))
        store.update(tabs: [tab], maximumPixelSize: size)
        #expect(store.images[tab.id] == nil)
        try await waitForTestCondition("The tab preview did not finish rendering") { store.images[tab.id] != nil }
        let replacement = try #require(store.images[tab.id])
        #expect(try color(of: replacement).blueComponent > 0.9)
        store.update(tabs: [tab], maximumPixelSize: NSSize(width: 240, height: 320))
        #expect(store.images[tab.id] === replacement)
        try await waitForTestCondition("The tab preview did not finish rendering") { store.images[tab.id] !== replacement }
        #expect(store.images[tab.id]?.representations.first?.pixelsWide == 240)

        let completedPreview = try #require(store.images[tab.id])
        store.cancel()
        #expect(store.images.isEmpty)
        store.update(tabs: [tab], maximumPixelSize: NSSize(width: 240, height: 320))
        #expect(store.images.isEmpty)
        try await waitForTestCondition("A canceled preview did not render again") { store.images[tab.id] != nil }
        #expect(store.images[tab.id] !== completedPreview)
        #expect(try color(of: #require(store.images[tab.id])).blueComponent > 0.9)

        store.update(tabs: [], maximumPixelSize: size)
        #expect(store.images.isEmpty)
    }

    @Test(arguments: [false, true])
    func samePathReplacementBeforeTheFirstRequestDoesNotReplaceAnOpenTab(registered: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tab-replaced-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let originalPDF = try document(colors: [.red])
        try #require(originalPDF.write(to: url))
        let opened = try #require(registered ? PDFDocumentLoader().tab(for: url)?.document : PDFDocument(url: url))
        let tab = PDFTab(url: url, document: opened)
        let externalPDF = try document(colors: [.blue])
        let replacement = try #require(externalPDF.dataRepresentation())
        try replacement.write(to: url, options: .atomic)
        let store = TabSwitcherPreviewStore()
        defer { store.cancel() }
        let size = NSSize(width: 160, height: 160)
        store.update(tabs: [tab], maximumPixelSize: size)
        try await waitForTestCondition("The tab shows the open document's page") { store.images[tab.id] != nil }
        let original = try #require(store.images[tab.id])
        let center = try color(of: original)
        #expect(center.redComponent > 0.9 && center.redComponent > center.blueComponent + 0.5)

        let page = try #require(opened.page(at: 0))
        page.rotation = 90
        store.update(tabs: [tab], maximumPixelSize: size)
        #expect(store.images[tab.id] == nil)
        try await waitForTestCondition("Same tab and pixel budget reflect its live rotation") { store.images[tab.id] != nil }
        let rotated = try #require(store.images[tab.id])
        #expect(rotated.size.width > rotated.size.height)
        #expect(try color(of: rotated).redComponent > 0.9)
    }

    @Test(arguments: [false, true])
    func coldPreviewUsesAuthorizedFileAndDoesNotWakeOrRetargetTheReader(replaced: Bool) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cold-preview-\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try #require(try document(colors: [.red, .green]).write(to: url))
        var tab = try #require(PDFDocumentLoader().backgroundTab(for: url))
        tab.restoreSnapshot(snapshot(pageIndex: 1))
        if replaced {
            let replacement = try #require(try document(colors: [.blue, .blue]).dataRepresentation())
            try replacement.write(to: url, options: .atomic)
        } else {
            try FileManager.default.removeItem(at: url)
        }
        let store = TabSwitcherPreviewStore()
        defer { store.cancel() }
        let size = NSSize(width: 120, height: 160)
        store.update(tabs: [tab], maximumPixelSize: size)
        store.cancel()
        tab.snapshot = snapshot(pageIndex: 0)
        store.update(tabs: [tab], maximumPixelSize: size)
        try await waitForTestCondition("Canceled cold requests cannot replace a newer selection") { store.images[tab.id] != nil }
        #expect(try color(of: #require(store.images[tab.id])).redComponent > 0.9)
        tab.snapshot = snapshot(pageIndex: 1)
        store.update(tabs: [tab], maximumPixelSize: size)
        try await waitForTestCondition("A cold preview uses the original descriptor") { store.images[tab.id] != nil }
        let center = try color(of: #require(store.images[tab.id]))
        #expect(center.greenComponent > 0.9 && center.blueComponent < 0.2)
        #expect(tab.document == nil)
        #expect(tab.pageCount == 2)
    }

    private final class RecoveringPage: PDFPage {
        var canExport = false
        override var dataRepresentation: Data? { canExport ? super.dataRepresentation : nil }
    }

    @Test
    func aFailedPreviewCanRetryAtTheSameSizeWithoutChangingTabs() async throws {
        let document = PDFDocument()
        let page = RecoveringPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 120, height: 160), for: .mediaBox)
        document.insert(page, at: 0)
        let tab = PDFTab(url: nil, document: document)
        let store = TabSwitcherPreviewStore()
        defer { store.cancel() }
        let size = NSSize(width: 120, height: 160)
        store.update(tabs: [tab], maximumPixelSize: size)
        try await waitForTestCondition("Unavailable preview is reported") { store.failedTabIDs.contains(tab.id) }
        #expect(store.images[tab.id] == nil)
        page.canExport = true
        store.update(tabs: [tab], maximumPixelSize: size)
        try await waitForTestCondition("Recovered preview is delivered") { store.images[tab.id] != nil }
        #expect(!store.failedTabIDs.contains(tab.id))
    }

    private func snapshot(pageIndex: Int) -> ReaderSnapshot {
        var value = ReaderSnapshot.initial
        value.pageIndex = pageIndex
        return value
    }

    private func color(of image: NSImage) throws -> NSColor {
        let pixels = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: pixels)
        return try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
    }

    private func document(colors: [NSColor]) throws -> PDFDocument {
        let data = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: 120, height: 160)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
        for color in colors {
            context.beginPDFPage(nil)
            context.setFillColor(color.cgColor)
            context.fill(mediaBox)
            context.endPDFPage()
        }
        context.closePDF()
        return try #require(PDFDocument(data: data as Data))
    }
}
