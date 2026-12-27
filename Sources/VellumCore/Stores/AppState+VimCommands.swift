@preconcurrency import AppKit

extension AppState {
    func handleVimCommand(_ command: VimCommand) {
        handleVimCommand(command, count: 1)
    }

    private func handleVimCommand(_ command: VimCommand, count: Int) {
        switch command {
        case .counted(let command, let requestedCount):
            let count = min(max(requestedCount, 1), VimInputController.maximumRepeatCount)
            handleVimCommand(command, count: command.acceptsCount ? count : 1)
        case .open:
            openPanel(mode: AppPreferences.defaultPDFOpenMode())
        case .openInNewTab:
            openPanel(mode: .newTabs)
        case .closeTab:
            closeSelectedTab()
        case .restoreClosedTab:
            restoreClosedPDFTab()
        case .nextTab:
            selectNextTab()
        case .previousTab:
            selectPreviousTab()
        case .showTabSwitcher:
            showTabSwitcher()
        case .showPDFQuickOpen:
            showPDFQuickOpen()
        case .scrollDown:
            activeReaderController?.vimScroll(x: 0, y: -VimCommandMetrics.lineScrollDelta * CGFloat(count))
        case .scrollUp:
            activeReaderController?.vimScroll(x: 0, y: VimCommandMetrics.lineScrollDelta * CGFloat(count))
        case .largeScrollDown:
            activeReaderController?.vimScroll(x: 0, y: -VimCommandMetrics.largeScrollDelta * CGFloat(count))
        case .largeScrollUp:
            activeReaderController?.vimScroll(x: 0, y: VimCommandMetrics.largeScrollDelta * CGFloat(count))
        case .extraLargeScrollDown:
            activeReaderController?.vimScroll(x: 0, y: -VimCommandMetrics.extraLargeScrollDelta * CGFloat(count))
        case .extraLargeScrollUp:
            activeReaderController?.vimScroll(x: 0, y: VimCommandMetrics.extraLargeScrollDelta * CGFloat(count))
        case .scrollLeft:
            activeReaderController?.vimScroll(x: -VimCommandMetrics.horizontalScrollDelta * CGFloat(count), y: 0)
        case .scrollRight:
            activeReaderController?.vimScroll(x: VimCommandMetrics.horizontalScrollDelta * CGFloat(count), y: 0)
        case .pageDown:
            activeReaderController?.vimMoveByPage(count)
        case .pageUp:
            activeReaderController?.vimMoveByPage(-count)
        case .firstPage:
            activeReaderController?.vimGoToFirstPage()
        case .lastPage:
            activeReaderController?.vimGoToLastPage()
        case .jumpToPage(let pageNumber):
            activeReaderController?.vimGoToPage(pageNumber)
        case .jumpBack:
            activeReaderController?.vimJumpBack()
        case .jumpForward:
            activeReaderController?.vimJumpForward()
        case .beginSearch:
            activeReaderController?.beginSearchCommand()
        case .searchSelectedText:
            activeReaderController?.vimSearchSelectedText()
        case .beginWordJump:
            activeReaderController?.beginWordJumpCommand()
        case .beginLinkJump:
            activeReaderController?.beginLinkJumpCommand()
        case .beginLinkPreview:
            activeReaderController?.beginLinkPreviewCommand()
        case .searchNext:
            if count == 1 {
                activeReaderController?.vimSearchNext()
            } else {
                activeReaderController?.vimSearchBy(count)
            }
        case .searchPrevious:
            if count == 1 {
                activeReaderController?.vimSearchPrevious()
            } else {
                activeReaderController?.vimSearchBy(-count)
            }
        case .restoreTextSelection:
            activeReaderController?.vimRestoreTextSelection()
        case .materializeSearchSelection:
            activeReaderController?.vimMaterializeSearchSelection()
        case .selectInnerWord:
            activeReaderController?.vimSelectInnerWord()
        case .selectInnerParagraph:
            activeReaderController?.vimSelectInnerParagraph()
        case .previousParagraph:
            activeReaderController?.vimMoveByParagraph(-count)
        case .nextParagraph:
            activeReaderController?.vimMoveByParagraph(count)
        case .toggleOutline:
            toggleOutlineSidebar()
        case .copySelection:
            activeReaderController?.vimCopySelection()
        case .highlightSelection:
            activeReaderController?.vimHighlightSelection(color: selectedHighlightColor.annotationColor)
        case .showHighlights:
            showHighlights()
        case .nextHighlight:
            activeReaderController?.vimNavigateHighlight(1)
        case .previousHighlight:
            activeReaderController?.vimNavigateHighlight(-1)
        case .cycleHighlightColor:
            cycleHighlightColor()
        case .explainSelection:
            activeReaderController?.explainSelection()
        case .startAIConversation:
            activeReaderController?.vimStartAIConversation()
        case .lookupDictionary:
            activeReaderController?.vimLookupDictionary()
        case .showAIExplanationHistory:
            showAIExplanationHistory()
        case .showAIConversationHistory:
            showAIConversationHistory()
        case .zoomIn:
            activeReaderController?.vimZoom(by: VimCommandMetrics.zoomStepFactor)
        case .zoomOut:
            activeReaderController?.vimZoom(by: 1 / VimCommandMetrics.zoomStepFactor)
        case .zoomPageFit:
            activeReaderController?.vimZoomToPageFit()
        case .zoomFit:
            activeReaderController?.vimZoomToFit()
        }
    }
}
