@preconcurrency import AppKit
import PDFKit

@MainActor
final class ViewportController {
    let animation = ReaderAnimationState()
    let persistence = ViewportPersistence()
    var generation = 0
    var pendingRestore: PendingRestoreAction?
    var pendingReadingNavigation = false

    func invalidateNavigation() {
        generation += 1
        pendingRestore = nil
    }

    var allowsNativeScrollSettlement: Bool {
        pendingRestore == nil && animation.scrollTargetOrigin == nil && animation.zoomTargetScale == nil
    }

    func pageDestination(movingBy delta: Int, on view: VellumPDFView) -> PDFDestination? {
        guard let document = view.document, let current = view.currentPageState() else { return nil }
        let index = current.pageIndex + min(max(delta, -current.pageIndex), document.pageCount - 1 - current.pageIndex)
        guard index != current.pageIndex, let page = document.page(at: index) else { return nil }

        let source = PDFPageDisplayGeometry(page: current.page, box: view.displayBox)
        let target = PDFPageDisplayGeometry(page: page, box: view.displayBox)
        let point = source.point(forPagePoint: current.pointOnPage)
        let xRatio = source.bounds.width > 0 ? point.x / source.bounds.width : 0.5
        let yRatio = source.bounds.height > 0 ? point.y / source.bounds.height : 0.5
        let targetPoint = target.pagePoint(forDisplayPoint: NSPoint(
            x: target.bounds.width * min(max(xRatio, 0), 1),
            y: target.bounds.height * min(max(yRatio, 0), 1)
        ))
        return PDFDestination(page: page, at: targetPoint)
    }

    func scroll(x: CGFloat, y: CGFloat, in scrollView: NSScrollView, on view: VellumPDFView) {
        let clip = scrollView.contentView.bounds
        let width = scrollView.documentView?.bounds.width ?? 0
        let origin = animation.scrollTargetOrigin ?? clip.origin
        var nextX = ScrollGeometry.nextCoordinate(
            origin: origin.x, delta: x, contentLength: width, viewportLength: clip.width,
            maxValue: max(0, width - clip.width)
        )
        if x != 0, let range = view.visibleHorizontalRange(in: scrollView) {
            // A prior page may leave the viewport outside the visible pages' range.
            nextX = x < 0 ? max(nextX, min(origin.x, range.lowerBound)) : min(nextX, max(origin.x, range.upperBound))
        }
        var nextY = origin.y
        if y != 0 {
            // Keyboard deltas use positive y for up; PDFKit's document coordinates can be flipped.
            let delta = scrollView.documentView?.isFlipped == true ? -y : y
            let range = view.verticalScrollRange(in: scrollView)
            nextY = min(max(origin.y + delta, range.lowerBound), range.upperBound)
        }
        animation.scrollTargetOrigin = NSPoint(x: nextX, y: nextY)
        ensureScrollAnimation(in: scrollView, on: view)
    }

    func ensureScrollAnimation(in scrollView: NSScrollView, on view: VellumPDFView) {
        guard !animation.hasActiveScrollTimer else { return }
        animation.lastScrollTick = Date.timeIntervalSinceReferenceDate
        let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self, weak scrollView, weak view] timer in
            guard let self, let scrollView, let view else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                self.stepScrollAnimation(in: scrollView, on: view)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animation.scrollTimer = timer
    }

    func stepScrollAnimation(in scrollView: NSScrollView, on view: VellumPDFView) {
        guard let requestedTarget = animation.scrollTargetOrigin else {
            animation.clearScroll()
            return
        }
        let deltaTime = tick(since: &animation.lastScrollTick, minimum: 1.0 / 240.0)
        let clipView = scrollView.contentView
        let documentBounds = scrollView.documentView?.bounds ?? .zero
        let verticalRange = view.verticalScrollRange(in: scrollView)
        func constrainedOrigin(_ proposed: NSPoint) -> NSPoint {
            // Native constraints round to pixels, which can stall an animation short of a fractional target.
            let x = documentBounds.width > clipView.bounds.width
                ? min(max(proposed.x, documentBounds.minX), documentBounds.maxX - clipView.bounds.width)
                : clipView.constrainBoundsRect(NSRect(origin: proposed, size: clipView.bounds.size)).origin.x
            return NSPoint(x: x, y: min(max(proposed.y, verticalRange.lowerBound), verticalRange.upperBound))
        }
        let target = constrainedOrigin(requestedTarget)
        animation.scrollTargetOrigin = target
        let origin = clipView.bounds.origin
        if AnimationGeometry.isNearTarget(current: origin.x, target: target.x, threshold: 0.45),
           AnimationGeometry.isNearTarget(current: origin.y, target: target.y, threshold: 0.45) {
            clipView.scroll(to: target)
            scrollView.reflectScrolledClipView(clipView)
            animation.clearScroll()
            return
        }
        let progress = AnimationGeometry.exponentialProgress(deltaTime: deltaTime, timeConstant: 0.055)
        let next = NSPoint(
            x: AnimationGeometry.nextValue(current: origin.x, target: target.x, progress: progress),
            y: AnimationGeometry.nextValue(current: origin.y, target: target.y, progress: progress)
        )
        clipView.scroll(to: constrainedOrigin(next))
        scrollView.reflectScrolledClipView(clipView)
    }

    enum Zoom {
        case scale(CGFloat)
        case fitWidth
        case fitPage
    }

    func zoom(_ request: Zoom, on view: VellumPDFView) {
        animation.clearScroll()
        switch request {
        case .scale(let scale):
            animation.zoomPageFitPhase = nil
            view.autoScales = false
            if animation.zoomAnchor == nil {
                animation.zoomAnchor = view.centerDestination() ?? view.currentDestination
            }
            animation.zoomTargetScale = view.clampedScale(scale)
        case .fitWidth:
            animation.zoomPageFitPhase = nil
            guard let anchor = view.centerDestination() ?? view.currentDestination,
                  var page = anchor.page else { return }
            if let scroll = view.pdfScrollView, let document = view.document, document.pageCount > 0 {
                if let first = document.page(at: 0), view.isPinned(.top, of: first, in: scroll) {
                    page = first
                    animation.zoomPageFitPhase = .top
                } else if let last = document.page(at: document.pageCount - 1), view.isPinned(.bottom, of: last, in: scroll) {
                    page = last
                    animation.zoomPageFitPhase = .widthBottom
                }
            }
            guard let scale = view.widthFitScale(for: page) else { return }
            let center = view.convert(view.pageCenterDestination(for: page).point, from: page)
            let anchorPoint = page === anchor.page ? view.convert(anchor.point, from: page) : center
            animation.zoomAnchor = PDFDestination(
                page: page, at: view.convert(NSPoint(x: center.x, y: anchorPoint.y), to: page)
            )
            animation.zoomTargetScale = scale
        case .fitPage:
            guard let scroll = view.pdfScrollView else { return }
            // A short final page can be pinned below the viewport center after G.
            let page: PDFPage
            let pinned: Bool
            if let document = view.document, let last = document.page(at: document.pageCount - 1),
               view.isPinned(.bottom, of: last, in: scroll) {
                page = last
                pinned = true
            } else {
                guard let current = view.currentPageState()?.page else { return }
                page = current
                pinned = view.isPinned(.bottom, of: current, in: scroll)
            }
            guard let scale = view.pageFitScale(for: page) else { return }
            animation.zoomAnchor = view.pageCenterDestination(for: page)
            animation.zoomPageFitPhase = pinned ? .bottom : .top
            animation.zoomTargetScale = scale
        }
        guard !animation.hasActiveZoomTimer else { return }
        animation.lastZoomTick = Date.timeIntervalSinceReferenceDate
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self, weak view] timer in
            guard let self, let view else {
                timer.invalidate()
                return
            }
            MainActor.assumeIsolated {
                self.stepZoomAnimation(on: view)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        animation.zoomTimer = timer
    }

    func stepZoomAnimation(on view: VellumPDFView) {
        guard let target = animation.zoomTargetScale else {
            animation.clearZoom()
            return
        }
        let deltaTime = tick(since: &animation.lastZoomTick, minimum: 1.0 / 120.0)
        if animation.zoomPageFitPhase == .aligningTop {
            guard let page = animation.zoomAnchor?.page, let scrollView = view.pdfScrollView,
                  let targetY = view.pageEdgeOrigin(for: page, edge: .top, in: scrollView) else {
                animation.clearZoom()
                return
            }
            let clipView = scrollView.contentView
            let origin = clipView.bounds.origin
            let finished = AnimationGeometry.isNearTarget(current: origin.y, target: targetY, threshold: 0.45)
            let progress = AnimationGeometry.exponentialProgress(deltaTime: deltaTime, timeConstant: 0.11)
            clipView.scroll(to: NSPoint(x: origin.x, y: finished ? targetY
                : AnimationGeometry.nextValue(current: origin.y, target: targetY, progress: progress)))
            scrollView.reflectScrolledClipView(clipView)
            if finished { animation.clearZoom() }
            return
        }

        let current = view.scaleFactor
        let threshold = max(0.001, target * 0.0008)
        guard AnimationGeometry.isNearTarget(current: current, target: target, threshold: threshold) else {
            let progress = AnimationGeometry.exponentialProgress(deltaTime: deltaTime, timeConstant: 0.11)
            applyZoomScale(AnimationGeometry.nextValue(current: current, target: target, progress: progress), on: view)
            return
        }
        applyZoomScale(target, on: view)
        // Keep one final tick so PDFKit's deferred magnification layout finishes before anchoring.
        guard current == target else { return }
        if animation.zoomPageFitPhase == .widthBottom, let anchor = animation.zoomAnchor {
            animation.zoomTimer?.invalidate()
            DispatchQueue.main.async { [weak self, weak view, weak anchor] in
                guard let self, let view, let anchor,
                      self.animation.zoomPageFitPhase == .widthBottom,
                      self.animation.zoomAnchor === anchor else { return }
                if view.scaleFactor == target {
                    view.centerBothAxes(on: anchor, pageEdge: .bottom)
                }
                self.animation.clearZoom()
            }
        } else if animation.zoomPageFitPhase == .bottom {
            animation.zoomPageFitPhase = .aligningTop
        } else {
            animation.clearZoom()
        }
    }

    func applyZoomScale(_ scale: CGFloat, on view: VellumPDFView) {
        animation.applyingZoomScale = true
        defer { animation.applyingZoomScale = false }
        view.autoScales = false
        let nextScale = view.clampedScale(scale)
        if view.scaleFactor != nextScale {
            // Native magnification avoids PDFView's per-frame page layout and retiling.
            if let scrollView = view.pdfScrollView {
                let clipBounds = scrollView.contentView.bounds
                scrollView.setMagnification(nextScale, centeredAt: NSPoint(x: clipBounds.midX, y: clipBounds.midY))
            } else {
                view.scaleFactor = nextScale
            }
        }
        if let anchor = animation.zoomAnchor {
            let edge: VellumPDFView.VerticalEdge? = switch animation.zoomPageFitPhase {
            case .bottom, .widthBottom: .bottom
            case .top: .top
            case .aligningTop, nil: nil
            }
            view.centerBothAxes(on: anchor, pageEdge: edge)
        }
    }

    private func tick(since lastTick: inout TimeInterval, minimum: TimeInterval) -> TimeInterval {
        let now = Date.timeIntervalSinceReferenceDate
        defer { lastTick = now }
        return AnimationGeometry.clampedDeltaTime(from: lastTick, to: now, minimum: minimum, maximum: 1.0 / 30.0)
    }
}
