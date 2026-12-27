import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import VellumCore

@Suite("PDF page fit animation")
struct PDFPageFitAnimationTests {
    @Test(arguments: [0, 90, 180, 270], [(1, false), (3, false), (1, true), (3, true)]) @MainActor
    func bottomAlignedPageFitsBeforeMovingToTop(rotation: Int, configuration: (pageCount: Int, short: Bool)) async throws {
        let (window, view, page) = try makeReader(
            rotation: rotation, pageCount: configuration.pageCount, short: configuration.short
        )
        defer { view.stopZoomState(); view.stopScrollAnimation(); window.close() }
        let scrollView = try #require(view.pdfScrollView)
        let clipView = scrollView.contentView
        let documentView = try #require(scrollView.documentView)
        view.vimZoomToFit()
        try await finishZoom(in: view)
        view.vimGoToLastPage()
        await nextTestMainQueueTurn()
        try await waitForNativeLayout(in: view, page: page)

        func gaps() -> (top: CGFloat, bottom: CGFloat, height: CGFloat) {
            let paper = view.convert(view.convert(page.bounds(for: view.displayBox), from: page), to: documentView)
            let viewport = clipView.bounds
            return documentView.isFlipped
                ? (paper.minY - viewport.minY, viewport.maxY - paper.maxY, paper.height)
                : (viewport.maxY - paper.maxY, paper.minY - viewport.minY, paper.height)
        }
        #expect(abs(gaps().bottom) < 0.5)
        let startingScale = view.scaleFactor
        view.vimZoomToPageFit()
        #expect(view.viewport.animation.zoomPageFitPhase == .bottom)
        #expect(view.viewport.animation.zoomAnchor?.page === page)
        #expect(abs(gaps().bottom) < 0.5)
        let target = try #require(view.viewport.animation.zoomTargetScale)
        view.viewport.animation.zoomTimer?.invalidate()
        var sawShrinking = false
        var sawAlignment = false
        var previousBottomGap: CGFloat = 0
        for _ in 0..<120 {
            if view.scaleFactor == target, view.viewport.animation.zoomPageFitPhase == .bottom {
                try await waitForNativeLayout(in: view, page: page)
            }
            view.viewport.animation.lastZoomTick = Date.timeIntervalSinceReferenceDate - 1.0 / 30.0
            view.viewport.stepZoomAnimation(on: view)
            let frame = gaps()
            if view.scaleFactor > target + 0.001 {
                sawShrinking = true
                #expect(abs(frame.bottom) < 0.5)
            } else if frame.bottom > 0.5 {
                sawAlignment = true
                #expect(abs(view.scaleFactor - target) < 0.001)
                #expect(frame.bottom >= previousBottomGap - 0.5)
                #expect(frame.bottom - previousBottomGap < max(1, (clipView.bounds.height - frame.height) * 0.5))
                previousBottomGap = frame.bottom
            }
            await nextTestMainQueueTurn()
            if view.viewport.animation.zoomPageFitPhase == .bottom, view.scaleFactor > target + 0.001 {
                #expect(abs(gaps().bottom) < 0.5)
            }
            if view.viewport.animation.zoomTargetScale == nil { break }
        }
        #expect(view.viewport.animation.zoomTargetScale == nil)
        #expect(!view.viewport.animation.hasActiveZoomTimer)
        #expect(abs(view.scaleFactor - target) < 0.001)
        #expect(abs(gaps().top) < 0.5)
        #expect(gaps().height <= clipView.bounds.height + 0.5)
        #expect(startingScale <= target + 0.001 || sawShrinking)
        #expect(clipView.bounds.height - gaps().height <= 0.5 || sawAlignment)
    }

    @Test(arguments: [false, true], ["scroll", "page", "zoom", "widthFit", "pageFit", "restore", "dismantle"]) @MainActor
    func newInteractionCancelsEitherPageFitStage(aligningTop: Bool, interaction: String) async throws {
        let (window, view, page) = try makeReader(rotation: aligningTop ? 90 : 0, pageCount: 3)
        defer { view.invalidatePendingViewportNavigation(); view.stopZoomState(); view.stopScrollAnimation(); window.close() }
        let container = try #require(view.superview as? PDFReaderContainer)
        #expect(view.applyWidthFitScaleNow(for: page))
        view.scrollToDocumentEdge(.bottom)
        view.vimZoomToPageFit()
        #expect(view.viewport.animation.zoomPageFitPhase == .bottom)
        view.viewport.animation.zoomTimer?.invalidate()
        view.viewport.animation.lastZoomTick = Date.timeIntervalSinceReferenceDate - 1.0 / 30.0
        view.viewport.stepZoomAnimation(on: view)
        if aligningTop {
            #expect(view.viewport.animation.zoomPageFitPhase == .aligningTop)
            view.viewport.animation.lastZoomTick = Date.timeIntervalSinceReferenceDate - 1.0 / 30.0
            view.viewport.stepZoomAnimation(on: view)
        }
        let target = try #require(view.viewport.animation.zoomTargetScale)
        switch interaction {
        case "scroll": view.vimScroll(x: 0, y: 100)
        case "page": view.vimGoToFirstPage()
        case "zoom": view.vimZoom(to: target * 2)
        case "widthFit": view.vimZoomToFit()
        case "pageFit": view.vimZoomToPageFit()
        case "restore": view.restore(nil)
        default: ReaderHost.dismantleNSView(container, coordinator: ())
        }
        if interaction == "pageFit" {
            #expect(view.viewport.animation.zoomPageFitPhase == (aligningTop ? .top : .bottom))
        } else if interaction == "widthFit" {
            #expect(view.viewport.animation.zoomPageFitPhase != .bottom)
            #expect(view.viewport.animation.zoomPageFitPhase != .aligningTop)
        } else {
            #expect(view.viewport.animation.zoomPageFitPhase == nil)
        }
        if ["zoom", "widthFit", "pageFit"].contains(interaction) {
            let nextTarget = try #require(view.viewport.animation.zoomTargetScale)
            try await finishZoom(in: view)
            #expect(abs(view.scaleFactor - nextTarget) < 0.001)
        } else {
            #expect(!view.viewport.animation.hasActiveZoomTimer)
            #expect(view.viewport.animation.zoomTargetScale == nil)
            await nextTestMainQueueTurn()
            if interaction == "dismantle" {
                #expect(view.document == nil)
                #expect(view.window == nil)
                view.viewport.stepZoomAnimation(on: view)
                #expect(view.viewport.animation.zoomTargetScale == nil)
            } else {
                let origin = try #require(view.pdfScrollView?.contentView.bounds.origin)
                view.viewport.stepZoomAnimation(on: view)
                #expect(view.pdfScrollView?.contentView.bounds.origin == origin)
            }
        }
    }

    @Test @MainActor
    func replacingDocumentCancelsPendingTopAlignment() async throws {
        let (window, initialView, _) = try makeReader(rotation: 90, pageCount: 3)
        let document = try #require(initialView.document)
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let tab = PDFTab(url: URL(fileURLWithPath: "/tmp/page-fit-replacement.pdf"), document: document)
        _ = appState.tabStore.openInNewTabs([tab])
        let hostingView = NSHostingView(rootView: ReaderHost(
            tabID: tab.id, buffer: tab.buffer, snapshot: nil, isActive: true
        ).environmentObject(appState))
        window.contentView = hostingView
        defer { window.close() }
        hostingView.layoutSubtreeIfNeeded()
        try await waitForTestCondition("Page-fit replacement reader is mounted and restored") {
            guard let reader = appState.activeReaderController as? VellumPDFView else { return false }
            return reader.window === window && reader.viewport.pendingRestore == nil
        }
        let view = try #require(appState.activeReaderController as? VellumPDFView)
        let container = try #require(view.superview as? PDFReaderContainer)
        defer { view.saveBeforeDismantle = nil; ReaderHost.dismantleNSView(container, coordinator: ()) }
        #expect(view.applyWidthFitScaleNow())
        view.scrollToDocumentEdge(.bottom)
        view.vimZoomToPageFit()
        view.viewport.stepZoomAnimation(on: view)
        #expect(view.viewport.animation.zoomPageFitPhase == .aligningTop)
        let timer = try #require(view.viewport.animation.zoomTimer)

        let replacement = PDFDocument()
        let page = PDFPage()
        page.setBounds(NSRect(x: 0, y: 0, width: 600, height: 900), for: .mediaBox)
        replacement.insert(page, at: 0)
        hostingView.rootView = ReaderHost(
            tabID: tab.id, buffer: DocumentBuffer(document: replacement), snapshot: nil, isActive: true
        ).environmentObject(appState)
        hostingView.layoutSubtreeIfNeeded()
        try await waitForTestCondition("Reader mounts the replacement PDF document") {
            view.document === replacement
        }
        #expect(!timer.isValid)
        #expect(view.viewport.animation.zoomPageFitPhase == nil)
        #expect(view.viewport.animation.zoomTargetScale == nil)
    }

    @Test(arguments: [false, true]) @MainActor
    func newInteractionCancelsFinalPageFitTick(newZoom: Bool) async throws {
        let (window, view, page) = try makeCenteredReader()
        defer { view.stopZoomState(); view.stopScrollAnimation(); window.close() }
        view.vimZoomToPageFit()
        let target = try #require(view.viewport.animation.zoomTargetScale)
        view.viewport.applyZoomScale(target * 1.0005, on: view)
        view.viewport.stepZoomAnimation(on: view)
        #expect(view.scaleFactor == target)
        #expect(view.viewport.animation.hasActiveZoomTimer)

        if newZoom {
            view.vimZoom(to: target * 2)
            #expect(view.viewport.animation.zoomPageFitPhase == nil)
            try await finishZoom(in: view)
            let center = view.convert(view.pageCenterDestination(for: page).point, from: page)
            #expect(abs(center.y - view.bounds.midY) < 1)
        } else {
            let scrollView = try #require(view.pdfScrollView)
            view.vimScroll(x: 0, y: 100)
            let targetOrigin = try #require(view.viewport.animation.scrollTargetOrigin)
            #expect(!view.viewport.animation.hasActiveZoomTimer)
            #expect(view.viewport.animation.zoomPageFitPhase == nil)
            view.viewport.animation.scrollTimer?.invalidate()
            for _ in 0..<60 {
                view.viewport.animation.lastScrollTick = Date.timeIntervalSinceReferenceDate - 1.0 / 30.0
                view.viewport.stepScrollAnimation(in: scrollView, on: view)
                await nextTestMainQueueTurn()
                if view.viewport.animation.scrollTargetOrigin == nil { break }
            }
            #expect(view.viewport.animation.scrollTargetOrigin == nil)
            #expect(abs(scrollView.contentView.bounds.origin.y - targetOrigin.y) < 0.001)
        }
    }

    @MainActor
    private func finishZoom(in view: VellumPDFView) async throws {
        view.viewport.animation.zoomTimer?.invalidate()
        for _ in 0..<120 {
            if let target = view.viewport.animation.zoomTargetScale,
               view.scaleFactor == target,
               view.viewport.animation.zoomPageFitPhase != .aligningTop,
               let page = view.viewport.animation.zoomAnchor?.page {
                try await waitForNativeLayout(in: view, page: page)
            }
            view.viewport.animation.lastZoomTick = Date.timeIntervalSinceReferenceDate - 1.0 / 30.0
            view.viewport.stepZoomAnimation(on: view)
            await nextTestMainQueueTurn()
            if view.viewport.animation.zoomTargetScale == nil { break }
        }
        try #require(view.viewport.animation.zoomTargetScale == nil)
    }

    @MainActor
    private func waitForNativeLayout(in view: VellumPDFView, page: PDFPage) async throws {
        let scrollView = try #require(view.pdfScrollView)
        let documentView = try #require(scrollView.documentView)
        func geometry() -> [NSRect] {
            [view.convert(view.convert(page.bounds(for: view.displayBox), from: page), to: documentView),
             documentView.bounds, scrollView.contentView.bounds]
        }
        var previous = geometry()
        var quietSince = ContinuousClock.now
        // PDFKit magnification can enqueue layout beyond the next main-queue turn.
        try await waitForTestCondition("Native PDF paper and viewport layout settles") {
            let current = geometry()
            if current != previous {
                previous = current
                quietSince = ContinuousClock.now
            }
            return quietSince.duration(to: ContinuousClock.now) >= .milliseconds(30)
        }
    }

    @MainActor
    private func makeCenteredReader() throws -> (NSWindow, VellumPDFView, PDFPage) {
        let (window, view, _) = try makeReader(rotation: 0, pageCount: 3)
        let document = PDFDocument()
        for index in 0..<3 {
            let page = PDFPage()
            page.setBounds(NSRect(x: 0, y: 0, width: 2_000, height: 2_400), for: .mediaBox)
            page.setBounds(index == 1
                ? NSRect(x: 40, y: 60, width: 1_000, height: 1_400)
                : NSRect(x: 0, y: 0, width: 2_000, height: 2_400), for: .cropBox)
            document.insert(page, at: index)
        }
        view.document = document
        view.scaleFactor = 1
        view.layoutDocumentView()
        let page = try #require(document.page(at: 1))
        view.centerBothAxes(on: view.pageCenterDestination(for: page))
        return (window, view, page)
    }

    @MainActor
    private func makeReader(rotation: Int, pageCount: Int, short: Bool = false) throws -> (NSWindow, VellumPDFView, PDFPage) {
        _ = NSApplication.shared
        let document = PDFDocument()
        for index in 0..<pageCount {
            let page = PDFPage()
            page.setBounds(NSRect(x: 0, y: 0, width: 800, height: 1_100), for: .mediaBox)
            page.setBounds(NSRect(x: 40, y: 60, width: 600, height: short ? 100 : 900), for: .cropBox)
            page.rotation = rotation
            document.insert(page, at: index)
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = VellumPDFView(frame: window.contentView!.bounds)
        window.contentView = PDFReaderContainer(reader: view)
        view.displayMode = .singlePageContinuous
        view.document = document
        view.autoScales = false
        view.scaleFactor = 1.2
        view.layoutDocumentView()
        return (window, view, try #require(document.page(at: pageCount - 1)))
    }
}
