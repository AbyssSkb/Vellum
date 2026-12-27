@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    @discardableResult
    func vimSwapTextSelectionEndpoint() -> Bool {
        selectionController.swapEndpoint()
    }

    @discardableResult
    func vimNavigateTextSelection(_ key: String, count: Int = 1) -> Bool {
        selectionController.navigate(key, count: count)
    }
}

extension SelectionController {
    func swapEndpoint() -> Bool {
        guard let view, let document = view.document, view.hasNavigableTextSelection,
              var state = state(pageStarts: view.textPageStarts(in: document)) else { return false }

        view.beginInteractionAtReadingPosition()
        view.stopScrollAnimation()
        view.stopZoomState()
        state.readingForward = state.readingForward.map { !$0 }
        swap(&state.anchorOffset, &state.extentOffset)
        swap(&state.anchorCaret, &state.extentCaret)
        state.preferredX = nil
        navigation = state
        return true
    }

    func navigate(_ key: String, count: Int) -> Bool {
        let key = key.lowercased()
        guard VellumPDFView.textSelectionNavigationKeys.contains(key),
              let view, let document = view.document, view.hasNavigableTextSelection else {
            return false
        }

        var pageStarts = view.textPageStarts(in: document)
        guard var totalLength = pageStarts.last, totalLength > 0,
              var state = state(pageStarts: pageStarts) else { return false }
        let isLineBoundary = key == "^" || key == "$"
        let useVisualSelection = key == "j" || key == "k" || isLineBoundary
        var scrollCaretAfterSelection: VimTextCaret?
        var didMove = false
        var remaining = isLineBoundary ? 1 : min(max(count, 1), VimInputController.maximumRepeatCount)
        while remaining > 0 {
            var nextExtent: Int?
            var nextExtentCaret: VimTextCaret?
            var movementDirection = 0

            switch key {
            case "h":
                nextExtent = view.readingCharacterOffset(from: state.extentOffset, direction: -1, in: document, pageStarts: pageStarts)
                movementDirection = -1
                state.preferredX = nil
            case "l":
                nextExtent = view.readingCharacterOffset(from: state.extentOffset, direction: 1, in: document, pageStarts: pageStarts)
                movementDirection = 1
                state.preferredX = nil
            case "b":
                nextExtent = view.wordBackwardOffset(from: state.extentOffset, in: document, pageStarts: pageStarts)
                movementDirection = -1
                state.preferredX = nil
            case "w":
                nextExtent = view.wordForwardOffset(from: state.extentOffset, in: document, pageStarts: pageStarts)
                movementDirection = 1
                state.preferredX = nil
            case "e":
                nextExtent = view.wordEndOffset(from: state.extentOffset, in: document, pageStarts: pageStarts)
                movementDirection = 1
                state.preferredX = nil
            case "j", "k":
                let verticalMove = view.verticalSelectionCaret(
                    from: state.extentCaret,
                    fallbackExtentOffset: state.extentOffset,
                    anchorOffset: state.anchorOffset,
                    anchorCaret: state.anchorCaret,
                    direction: key == "j" ? 1 : -1,
                    preferredX: state.preferredX,
                    pageStarts: pageStarts
                )
                nextExtent = verticalMove?.caret.offset
                nextExtentCaret = verticalMove?.caret
                state.preferredX = verticalMove?.preferredX ?? state.preferredX
                movementDirection = key == "j" ? 1 : -1
            case "^", "$":
                nextExtentCaret = view.lineBoundarySelectionCaret(
                    from: state.extentCaret,
                    fallbackExtentOffset: state.extentOffset,
                    anchorOffset: state.anchorOffset,
                    moveToEnd: key == "$",
                    pageStarts: pageStarts
                )
                nextExtent = nextExtentCaret?.offset
                state.preferredX = nil
            default:
                return false
            }

            // A word or visual line may continue across a page boundary. Retry the
            // same motion with one more text page, keeping both endpoints aligned.
            let atBoundary: Bool
            switch key {
            case "j", "k": atBoundary = nextExtent == nil
            case "b": atBoundary = nextExtent == 0
            case "w", "e": atBoundary = nextExtent == totalLength
            case "h": atBoundary = state.extentOffset == 0 || (nextExtent == 0 && state.anchorOffset == 0)
            case "l": atBoundary = state.extentOffset == totalLength
                || (nextExtent == totalLength && state.anchorOffset == totalLength)
            default: atBoundary = false
            }
            if atBoundary, let pages = state.indexedPages,
               let expanded = cache.extending(pages, direction: movementDirection, in: document) {
                pageStarts = cache.pageStarts(in: document, pages: expanded)
                state.rebase(by: pageStarts[pages.lowerBound], in: expanded)
                totalLength = pageStarts[expanded.upperBound]
                continue
            }
            remaining -= 1
            guard var extent = nextExtent else { break }
            extent = min(max(extent, 0), totalLength)
            if !useVisualSelection, extent == state.anchorOffset {
                extent = min(max(state.anchorOffset + movementDirection, 0), totalLength)
            }
            if useVisualSelection {
                guard nextExtentCaret != nil,
                      !view.sameVisualCaret(nextExtentCaret, state.anchorCaret) else { break }
                if isLineBoundary, extent == state.anchorOffset { break }
            } else {
                guard extent != state.anchorOffset else { break }
            }

            let caret = nextExtentCaret ?? view.textCaret(
                atInsertionOffset: extent,
                preferTrailingEdge: extent >= state.anchorOffset,
                pageStarts: pageStarts
            )
            guard extent != state.extentOffset || (useVisualSelection && !view.sameVisualCaret(caret, state.extentCaret)) else { break }
            if let anchor = state.anchorCaret, let caret, anchor.pageIndex == caret.pageIndex,
               let page = document.page(at: anchor.pageIndex) {
                let layout = cache.layout(on: page, box: view.displayBox)
                let start = pageStarts[anchor.pageIndex]
                state.readingForward = layout.hasColumns ? layout.precedes(state.anchorOffset - start, extent - start) : nil
            } else {
                state.readingForward = nil
            }
            state.extentOffset = extent
            state.extentCaret = caret
            scrollCaretAfterSelection = nextExtentCaret
            didMove = true
        }
        guard didMove else { return true }

        let appliedVisually = useVisualSelection && view.applyVisualTextSelection(
            anchorCaret: state.anchorCaret, extentCaret: state.extentCaret, pageStarts: pageStarts
        )
        guard appliedVisually || view.applyTextSelection(
            anchorOffset: state.anchorOffset, extentOffset: state.extentOffset,
            pageStarts: pageStarts, scrollToEndpoint: scrollCaretAfterSelection == nil
        ) else {
            navigation = nil
            return false
        }

        if !appliedVisually, let scrollCaretAfterSelection {
            view.scrollTextCaretToVisible(scrollCaretAfterSelection)
        }

        navigation = state
        return true
    }

    func state(pageStarts: [Int]) -> VimTextSelectionNavigationState? {
        if let navigation { return navigation }
        guard let view, let range = view.currentSelectionCharacterRange(pageStarts: pageStarts) else { return nil }
        let state = VimTextSelectionNavigationState(
            anchorOffset: range.start,
            extentOffset: range.end,
            preferredX: nil,
            anchorCaret: view.textCaret(
                atInsertionOffset: range.start,
                preferTrailingEdge: false,
                pageStarts: pageStarts
            ),
            extentCaret: view.textCaret(
                atInsertionOffset: range.end,
                preferTrailingEdge: true,
                pageStarts: pageStarts
            ),
            indexedPages: cache.indexedPages
        )
        navigation = state
        return state
    }
}
