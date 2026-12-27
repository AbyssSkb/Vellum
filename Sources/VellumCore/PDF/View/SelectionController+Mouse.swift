@preconcurrency import AppKit
import PDFKit

extension SelectionController {
    func trackMouseTextSelection(from mouseDownEvent: NSEvent) -> Bool {
        guard let view, mouseDownEvent.clickCount == 1,
              mouseDownEvent.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let window = view.window,
              view.linkAnnotation(at: view.convert(mouseDownEvent.locationInWindow, from: nil)) == nil,
              let anchor = mouseTextSelectionEndpoint(
                atWindowPoint: mouseDownEvent.locationInWindow,
                nearestPage: false,
                requiresCharacterHit: true
              ) else {
            return false
        }

        var didApplySelection = false
        var didBeginDragSelection = false
        var latestMouseLocation = mouseDownEvent.locationInWindow
        let eventMask: NSEvent.EventTypeMask = [.leftMouseDragged, .leftMouseUp, .scrollWheel]
        let dragThreshold: CGFloat = 3

        while true {
            guard let event = window.nextEvent(
                matching: eventMask,
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true
            ) else {
                continue
            }

            switch event.type {
            case .leftMouseDragged:
                latestMouseLocation = event.locationInWindow
                didBeginDragSelection = didBeginDragSelection
                    || abs(latestMouseLocation.x - mouseDownEvent.locationInWindow.x) >= dragThreshold
                    || abs(latestMouseLocation.y - mouseDownEvent.locationInWindow.y) >= dragThreshold

                guard didBeginDragSelection else { continue }
                prepareMouseTextSelectionDrag()
                didApplySelection = updateMouseTextSelection(
                    anchor: anchor,
                    windowPoint: latestMouseLocation
                ) || didApplySelection

            case .scrollWheel:
                latestMouseLocation = event.locationInWindow
                didBeginDragSelection = true
                prepareMouseTextSelectionDrag(cancelNativeScroll: false)
                view.scrollPDFViewDuringMouseTextSelection(with: event)
                didApplySelection = updateMouseTextSelection(
                    anchor: anchor,
                    windowPoint: latestMouseLocation
                ) || didApplySelection

            case .leftMouseUp:
                if !didApplySelection {
                    view.clearSelection()
                    view.needsDisplay = true
                }
                view.finishMouseSelectionSequence()
                return true

            default:
                continue
            }
        }
    }

    func prepareMouseTextSelectionDrag(cancelNativeScroll: Bool = true) {
        guard let view else { return }
        view.isMouseSelectingText = true
        mouse.doubleClickPoint = nil
        mouse.handledDoubleClick = false
        mouse.didDrag = true
        mouse.horizontalOrigin = nil
        view.invalidatePendingViewportNavigation(cancelNativeScroll: cancelNativeScroll)
        view.searchController?.markReaderNavigated()
        view.endAIInteraction()
    }

    @discardableResult
    private func updateMouseTextSelection(
        anchor: MouseTextSelectionEndpoint,
        windowPoint: NSPoint
    ) -> Bool {
        guard let extent = mouseTextSelectionEndpoint(
            atWindowPoint: windowPoint,
            nearestPage: true,
            requiresCharacterHit: false
        ) else {
            return false
        }

        return applyMouseTextSelection(anchor: anchor, extent: extent)
    }

    @discardableResult
    func applyMouseTextSelection(anchor: MouseTextSelectionEndpoint, extent: MouseTextSelectionEndpoint) -> Bool {
        guard let view, let document = view.document,
              let anchorPage = document.page(at: anchor.pageIndex),
              let extentPage = document.page(at: extent.pageIndex) else { return false }
        let anchorLayout = cache.layout(on: anchorPage, box: view.displayBox)
        let extentLayout = anchorPage === extentPage ? anchorLayout : cache.layout(on: extentPage, box: view.displayBox)
        let reversed = anchor.pageIndex == extent.pageIndex
            ? anchorLayout.precedes(extent.lowerOffset, anchor.lowerOffset)
            : extent.pageIndex < anchor.pageIndex
        let first = reversed ? extentLayout : anchorLayout
        let last = reversed ? anchorLayout : extentLayout
        let lower = reversed ? extent.lowerOffset : anchor.lowerOffset
        let upper = reversed ? anchor.upperOffset : extent.upperOffset
        guard let selection = view.readingSelection(from: first, start: lower, to: last, end: upper) else { return false }
        let pages = first.index..<(last.index + 1)
        let starts = cache.pageStarts(in: document, pages: pages)
        let start = starts[first.index] + lower, end = starts[last.index] + upper
        let leading = view.textCaret(atInsertionOffset: start, preferTrailingEdge: false, pageStarts: starts)
        let trailing = view.textCaret(atInsertionOffset: end, preferTrailingEdge: true, pageStarts: starts)
        let state = VimTextSelectionNavigationState(
            anchorOffset: reversed ? end : start, extentOffset: reversed ? start : end, preferredX: nil,
            anchorCaret: reversed ? trailing : leading, extentCaret: reversed ? leading : trailing,
            indexedPages: pages, readingForward: !reversed
        )
        installSelection(selection, navigation: state)
        return true
    }

    private func mouseTextSelectionEndpoint(
        atWindowPoint windowPoint: NSPoint,
        nearestPage: Bool,
        requiresCharacterHit: Bool
    ) -> MouseTextSelectionEndpoint? {
        guard let view, let document = view.document else { return nil }

        let pointInView = view.convert(windowPoint, from: nil)
        guard nearestPage || view.bounds.insetBy(dx: -4, dy: -4).contains(pointInView),
              let page = view.page(for: pointInView, nearest: nearestPage) else {
            return nil
        }

        let pageIndex = document.index(for: page)
        guard pageIndex != NSNotFound else { return nil }

        let pointOnPage = view.convert(pointInView, to: page)
        return mouse.endpoint(
            in: view, on: page,
            pageIndex: pageIndex,
            pointOnPage: pointOnPage,
            requiresCharacterHit: requiresCharacterHit
        )
    }
}
