@preconcurrency import AppKit
import PDFKit

@MainActor
final class ViewportPersistence {
    private var observers: [NSObjectProtocol] = []
    private weak var observedScrollClipView: NSClipView?
    private var observedReadingScrollOrigin: NSPoint?
    var pendingSave: DispatchWorkItem?
    var pendingReport: DispatchWorkItem?

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        pendingSave?.cancel()
        pendingReport?.cancel()
    }

    func cancel() {
        pendingSave?.cancel()
        pendingSave = nil
        pendingReport?.cancel()
        pendingReport = nil
    }

    func scheduleSave(in view: VellumPDFView, delay: TimeInterval = 0.35) {
        guard view.window != nil, let document = view.document else { return }
        pendingSave?.cancel()
        let workItem = DispatchWorkItem { [weak view, weak document] in
            MainActor.assumeIsolated {
                guard let view, let document, view.document === document,
                      let state = view.appState, state.activeReaderController === view else { return }
                state.saveActiveReaderState()
            }
        }
        pendingSave = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: workItem)
    }

    func observe(_ scrollView: NSScrollView, in view: VellumPDFView) {
        let clipView = scrollView.contentView
        PDFNativeScrollBoundsConstraint.install(on: scrollView, for: view)
        guard observedScrollClipView !== clipView else { return }

        observers.forEach(NotificationCenter.default.removeObserver)
        observedScrollClipView = clipView
        observedReadingScrollOrigin = clipView.bounds.origin
        clipView.postsBoundsChangedNotifications = true
        let scrollBoundsObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: clipView,
            queue: .main
        ) { [weak view, weak clipView, weak scrollView] _ in
            MainActor.assumeIsolated {
                guard let view, let clipView, let scrollView else { return }
                PDFNativeScrollBoundsConstraint.boundsDidChange(in: scrollView)
                let event = NSApp?.currentEvent
                var scrollHit: NSView?
                if let event, [.leftMouseDown, .leftMouseDragged].contains(event.type),
                   let scrollView = view.pdfScrollView {
                    let point = scrollView.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow
                    scrollHit = scrollView.hitTest(point)
                    while let hit = scrollHit, !(hit is NSScroller) { scrollHit = hit.superview }
                }
                let draggingContent = event?.type == .leftMouseDragged
                    && ((view.isMouseSelectingText && view.selectionController.mouse.didDrag) || scrollHit is NSScroller)
                if scrollHit is NSScroller { view.stopZoomState() }
                view.correctZoomEdgeIfNeeded(in: scrollView)
                let moved = view.viewport.persistence.observedReadingScrollOrigin != clipView.bounds.origin
                if moved { view.cancelWordJump() }
                view.viewport.persistence.observedReadingScrollOrigin = clipView.bounds.origin
                let userScrolling = view.window?.inLiveResize != true && view.viewport.pendingRestore == nil
                    && view.viewport.animation.zoomTargetScale == nil
                    && (view.viewport.animation.scrollTargetOrigin != nil
                        || event?.type == .scrollWheel || draggingContent)
                view.searchController?.scheduleVisibleMatchRefresh()
                view.updateSelectionEndpointOverlay()
                view.viewport.persistence.scheduleSave(in: view)
                view.scheduleReadingPositionReport(userNavigated: moved && userScrolling)
            }
        }
        let nativeScrollStartObserver = NotificationCenter.default.addObserver(
            forName: NSScrollView.willStartLiveScrollNotification,
            object: scrollView,
            queue: .main
        ) { [weak scrollView] _ in
            MainActor.assumeIsolated {
                guard let scrollView else { return }
                PDFNativeScrollBoundsConstraint.beginLiveScroll(in: scrollView)
            }
        }
        let nativeScrollEndObserver = NotificationCenter.default.addObserver(
            forName: NSScrollView.didEndLiveScrollNotification,
            object: scrollView,
            queue: .main
        ) { [weak scrollView] _ in
            MainActor.assumeIsolated {
                guard let scrollView else { return }
                PDFNativeScrollBoundsConstraint.endLiveScroll(in: scrollView)
            }
        }
        observers = [scrollBoundsObserver, nativeScrollStartObserver, nativeScrollEndObserver]
    }
}
