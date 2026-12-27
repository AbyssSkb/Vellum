enum VimCommand: Equatable, Sendable {
    indirect case counted(VimCommand, Int)
    case open
    case openInNewTab
    case closeTab
    case restoreClosedTab
    case nextTab
    case previousTab
    case showTabSwitcher
    case showPDFQuickOpen
    case scrollDown
    case scrollUp
    case largeScrollDown
    case largeScrollUp
    case scrollLeft
    case scrollRight
    case pageDown
    case pageUp
    case extraLargeScrollDown
    case extraLargeScrollUp
    case firstPage
    case lastPage
    case jumpToPage(Int)
    case jumpBack
    case jumpForward
    case beginSearch
    case searchSelectedText
    case beginWordJump
    case beginLinkJump
    case beginLinkPreview
    case searchNext
    case searchPrevious
    case restoreTextSelection
    case materializeSearchSelection
    case selectInnerWord
    case selectInnerParagraph
    case previousParagraph
    case nextParagraph
    case toggleOutline
    case copySelection
    case highlightSelection
    case showHighlights
    case nextHighlight
    case previousHighlight
    case cycleHighlightColor
    case explainSelection
    case startAIConversation
    case lookupDictionary
    case showAIExplanationHistory
    case showAIConversationHistory
    case zoomIn
    case zoomOut
    case zoomPageFit
    case zoomFit

    var acceptsCount: Bool {
        switch self {
        case .scrollDown, .scrollUp, .largeScrollDown, .largeScrollUp,
             .extraLargeScrollDown, .extraLargeScrollUp, .scrollLeft, .scrollRight,
             .pageDown, .pageUp, .searchNext, .searchPrevious, .previousParagraph, .nextParagraph:
            return true
        default:
            return false
        }
    }
}
