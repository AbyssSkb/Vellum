@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func finishMouseSelectionSequence() {
        let doubleClickPoint = selectionController.mouse.doubleClickPoint
        let clickHorizontalOrigin = selectionController.mouse.horizontalOrigin
        let isInitialPointerInteraction = !selectionController.mouse.completedInitialInteraction
        selectionController.mouse.doubleClickPoint = nil
        selectionController.mouse.horizontalOrigin = nil
        let shouldClearTransientSelection = !selectionController.mouse.didDrag
            && doubleClickPoint == nil
            && isInitialPointerInteraction
            && currentSelection?.string?.trimmingCharacters(in: .whitespacesAndNewlines).count == 1
        let shouldRestoreHorizontalOrigin = !selectionController.mouse.didDrag
        selectionController.mouse.didDrag = false
        selectionController.mouse.completedInitialInteraction = true
        if shouldRestoreHorizontalOrigin {
            DispatchQueue.main.async { [weak self] in
                self?.restoreHorizontalOrigin(clickHorizontalOrigin)
                if shouldClearTransientSelection {
                    self?.clearSelection()
                }
            }
        }
        let completeSelection: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self else { return }
            self.isMouseSelectingText = false
            guard NSApp.isActive, let window = self.window, window.isKeyWindow, window.isVisible,
                  !window.isMiniaturized, window.attachedSheet == nil else { return }
            self.performDoubleClickActionIfNeeded(at: doubleClickPoint)
        }
        if doubleClickPoint != nil, AppPreferences.doubleClickAction() == .dictionary {
            DispatchQueue.main.async(execute: completeSelection)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: completeSelection)
        }
    }

    func scrollPDFViewDuringMouseTextSelection(with event: NSEvent) {
        guard let scrollView = pdfScrollView else { return }

        let clipView = scrollView.contentView
        let originBeforeScroll = clipView.bounds.origin
        scrollView.scrollWheel(with: event)
        if clipView.bounds.origin != originBeforeScroll {
            viewport.persistence.scheduleSave(in: self)
            scheduleReadingPositionReport(userNavigated: true)
        }
    }

    func doubleClickTextSelectionPoint(for event: NSEvent) -> NSPoint? {
        guard event.clickCount == 2,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return nil
        }

        return convert(event.locationInWindow, from: nil)
    }

    func clickHorizontalOriginToPreserve(for event: NSEvent) -> CGFloat? {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            return nil
        }
        guard event.clickCount == 2 || !selectionController.mouse.completedInitialInteraction else { return nil }

        let pointInView = convert(event.locationInWindow, from: nil)
        guard linkAnnotation(at: pointInView) == nil else { return nil }

        return currentHorizontalOrigin()
    }

    func handleDoubleClickTextSelectionMouseDown(with event: NSEvent) -> Bool {
        guard let pointInView = selectionController.mouse.doubleClickPoint,
              event.clickCount == 2,
              linkAnnotation(at: pointInView) == nil,
              let page = page(for: pointInView, nearest: false) else {
            return false
        }

        let pointOnPage = convert(pointInView, to: page)
        guard let selection = smartWordSelection(at: pointOnPage, on: page),
              selection.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return false
        }

        invalidatePendingViewportNavigation()
        selectionController.mouse.handledDoubleClick = true
        setCurrentSelection(selection, animate: false)
        needsDisplay = true
        restoreHorizontalOrigin(selectionController.mouse.horizontalOrigin)
        return true
    }

    @discardableResult
    func recordJumpSourceIfNeededForLinkClick(with event: NSEvent) -> Bool {
        guard event.clickCount == 1 else { return false }

        let pointInView = convert(event.locationInWindow, from: nil)
        guard PDFLinkNavigation.shouldRecordJumpSource(for: linkAnnotation(at: pointInView)) else { return false }

        recordJumpSource()
        return true
    }

    func linkAnnotation(at pointInView: NSPoint) -> PDFAnnotation? {
        guard let page = page(for: pointInView, nearest: false) else { return nil }

        let pointOnPage = convert(pointInView, to: page)
        let annotation = page.annotation(at: pointOnPage)
        return annotation?.type == "Link" ? annotation : nil
    }

    func performDoubleClickActionIfNeeded(at point: NSPoint?) {
        guard let point,
              appState == nil || appState?.activeReaderController === self,
              overlays.aiInteraction.isActive == false,
              !isDictionaryInteractionActive,
              let selection = currentSelection,
              selectionCovers(point, selection: selection),
              selection.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false else {
            return
        }

        switch AppPreferences.doubleClickAction() {
        case .dictionary:
            vimLookupDictionary()
        case .ai:
            explainSelection()
        case .none:
            break
        }
    }

    func explainSelectedTextIfNeededForMiddleClick(with event: NSEvent) -> Bool {
        let pointInView = convert(event.locationInWindow, from: nil)
        let selection = currentSelection
        let selectedText = selection?.string?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard AIExplanationMouseTrigger.shouldExplainSelection(
            eventType: event.type,
            buttonNumber: event.buttonNumber,
            clickCount: event.clickCount,
            modifierFlags: event.modifierFlags,
            isAIInteractionActive: overlays.aiInteraction.isActive,
            hasSelectedText: selectedText?.isEmpty == false,
            pointIsInsideSelection: selection.map { selectionCovers(pointInView, selection: $0) } ?? false
        ) else {
            return false
        }

        focus()
        explainSelection()
        return true
    }

    @objc func openAIConversationFromContextMenu() {
        focus()
        vimStartAIConversation()
    }

    func selectionCovers(_ pointInView: NSPoint, selection: PDFSelection) -> Bool {
        guard let page = page(for: pointInView, nearest: false),
              selection.pages.contains(page) else {
            return false
        }

        let pointOnPage = convert(pointInView, to: page)
        let lineSelections = selection.selectionsByLine()
        let selections = lineSelections.isEmpty ? [selection] : lineSelections

        return selections.contains { lineSelection in
            lineSelection.pages.contains(page)
                && lineSelection.bounds(for: page).insetBy(dx: -2, dy: -2).contains(pointOnPage)
        }
    }
}
