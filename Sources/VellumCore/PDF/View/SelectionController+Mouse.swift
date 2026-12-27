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
              let range = MouseTextSelectionEndpoint.selectionRange(anchor: anchor, extent: extent) else {
            return false
        }

        let selection = PDFSelection(document: document)
        for pageIndex in range.startPageIndex...range.endPageIndex {
            guard let page = document.page(at: pageIndex) else { continue }
            let start = pageIndex == range.startPageIndex ? range.start : 0
            let end = pageIndex == range.endPageIndex ? range.end : page.numberOfCharacters
            view.addPageSelection(page: page, start: start, end: end, to: selection)
        }

        guard !selection.pages.isEmpty else { return false }
        view.setCurrentSelection(selection, animate: false)
        let reversed = (extent.pageIndex, extent.lowerOffset) < (anchor.pageIndex, anchor.lowerOffset)
        if var state = state(pageStarts: view.textPageStarts(in: document)),
           reversed != (state.extentOffset < state.anchorOffset) {
            swap(&state.anchorOffset, &state.extentOffset)
            swap(&state.anchorCaret, &state.extentCaret)
            navigation = state
        }
        view.needsDisplay = true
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
