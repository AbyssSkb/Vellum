@preconcurrency import AppKit
import PDFKit

@MainActor
protocol ReaderController: AnyObject {
    var isAIInteractionActive: Bool { get }
    var isDictionaryInteractionActive: Bool { get }
    var isWaitingForDictionary: Bool { get }
    var isReferencePreviewActive: Bool { get }
    var isSearchInteractionActive: Bool { get }
    var hasAnyTextSelection: Bool { get }
    var hasNavigableTextSelection: Bool { get }
    var hasSearchTextTarget: Bool { get }
    var isPageOverviewActive: Bool { get }
    var isWordJumpActive: Bool { get }
    var documentKey: String? { get }

    func snapshot() -> ReaderSnapshot?
    func focus()
    func beginPageOverview() -> Bool
    func movePageOverview(_ navigation: PageOverviewNavigation) -> Bool
    func finishPageOverview()
    func cancelPageOverview()
    func beginSearchCommand()
    func beginWordJumpCommand()
    func beginLinkJumpCommand()
    func beginLinkPreviewCommand()
    func handleWordJumpKey(_ event: NSEvent) -> Bool
    func cancelWordJump()
    func handleReferencePreviewKey(_ event: NSEvent) -> Bool
    func cancelLinkPreview()
    func handleAIKeyEvent(_ event: NSEvent) -> Bool
    func handleDictionaryKeyEvent(_ event: NSEvent) -> Bool
    func dismissSearch() -> Bool
    func handleTextSelectionKey(_ rawKey: String, eventType: NSEvent.EventType, count: Int) -> Bool
    func vimDeleteHighlightsForSelection() -> Bool
    func vimScroll(x: CGFloat, y: CGFloat)
    func vimMoveByPage(_ delta: Int)
    func vimGoToFirstPage()
    func vimGoToLastPage()
    func vimGoToPage(_ pageNumber: Int)
    func vimGoToDestination(_ destination: PDFDestination)
    func vimPerformPDFAction(_ action: PDFAction)
    func vimJumpBack()
    func vimJumpForward()
    func vimSwapTextSelectionEndpoint() -> Bool
    func vimSearchSelectedText()
    func vimSearchBy(_ delta: Int)
    func vimRestoreTextSelection()
    func vimMaterializeSearchSelection()
    func vimSelectInnerWord()
    func vimSelectInnerParagraph()
    func vimMoveByParagraph(_ delta: Int)
    func vimCopySelection()
    func vimHighlightSelection(color: NSColor)
    func loadHighlightItems() async -> [HighlightListItem]
    func vimSelectHighlight(_ item: HighlightListItem)
    func vimNavigateHighlight(_ direction: Int)
    func explainSelection()
    func vimStartAIConversation()
    func vimLookupDictionary()
    func aiExplanationHistoryItems() async -> [AIExplanationHistoryItem]
    func restoreAIExplanation(_ item: AIExplanationHistoryItem)
    func restoreAIConversation(_ item: AIConversationHistoryItem)
    func vimZoom(by factor: CGFloat)
    func vimZoomToPageFit()
    func vimZoomToFit()
}
