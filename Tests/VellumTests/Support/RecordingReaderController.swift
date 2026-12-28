@preconcurrency import AppKit
import PDFKit
@testable import VellumCore

@MainActor
final class RecordingReaderController: ReaderController {
    enum Action: Equatable {
        case focus, beginPageOverview, finishPageOverview, cancelPageOverview
        case movePageOverview(PageOverviewNavigation)
        case beginWordJump, beginLinkJump, beginLinkPreview, cancelWordJump, cancelLinkPreview
        case wordJumpKey(String), referencePreviewKey(String), dictionaryKey(String), aiKey
        case countedSelection(String, Int), swapSelectionEndpoint, deleteHighlights
        case scroll(x: CGFloat, y: CGFloat), moveByPage(Int), firstPage, lastPage, goToPage(Int)
        case destination, pdfAction, jumpBack, jumpForward
        case beginSearch, searchSelectedText, searchBy(Int), restoreTextSelection, materializeSearchSelection
        case innerWord, innerParagraph, paragraph(Int), copySelection, highlightSelection
        case selectHighlight, navigateHighlight(Int), lookupDictionary
        case explainSelection, startAIConversation, restoreAIExplanation, restoreAIConversation
        case zoom(CGFloat), zoomPageFit, zoomFit
    }

    var isAIInteractionActive = false
    var isDictionaryInteractionActive = false
    var isWaitingForDictionary = false
    var isReferencePreviewActive = false
    var hasNavigableTextSelection = false
    var hasAnyTextSelection: Bool { hasNavigableTextSelection }
    var hasSearchTextTarget = false
    var isSearchInteractionActive: Bool { hasSearchTextTarget }
    var isPageOverviewActive = false
    var isWordJumpActive = false
    var deleteHighlightsResult = false
    var aiKeyResult = false
    var dictionaryKeyResult = false
    var textSelectionKeyResult = false
    var onBeginPageOverview: (() -> Void)?
    var onBeginWordJump: (() -> Void)?
    var onWordJumpKey: (() -> Void)?
    private(set) var textSelectionKeys: [String] = []
    private(set) var referencePreviewEventTypes: [NSEvent.EventType] = []
    private(set) var actions: [Action] = []
    private let savedSnapshot: ReaderSnapshot?
    let documentKey: String?
    let aiExplanationHistory: [AIExplanationHistoryItem]
    var highlights: [HighlightListItem] = []

    init(
        snapshot: ReaderSnapshot? = nil,
        documentKey: String? = nil,
        aiExplanationHistory: [AIExplanationHistoryItem] = []
    ) {
        self.savedSnapshot = snapshot
        self.documentKey = documentKey
        self.aiExplanationHistory = aiExplanationHistory
    }

    func snapshot() -> ReaderSnapshot? { savedSnapshot }
    func focus() { actions.append(.focus) }

    func beginPageOverview() -> Bool {
        actions.append(.beginPageOverview)
        isPageOverviewActive = true
        onBeginPageOverview?()
        return true
    }

    func movePageOverview(_ navigation: PageOverviewNavigation) -> Bool {
        actions.append(.movePageOverview(navigation))
        return true
    }

    func finishPageOverview() {
        actions.append(.finishPageOverview)
        isPageOverviewActive = false
    }

    func cancelPageOverview() {
        actions.append(.cancelPageOverview)
        isPageOverviewActive = false
    }

    private func beginLabels(_ action: Action) {
        actions.append(action)
        isWordJumpActive = true
        onBeginWordJump?()
    }

    func beginWordJumpCommand() { beginLabels(.beginWordJump) }
    func beginLinkJumpCommand() { beginLabels(.beginLinkJump) }
    func beginLinkPreviewCommand() { beginLabels(.beginLinkPreview) }

    func handleWordJumpKey(_ event: NSEvent) -> Bool {
        actions.append(.wordJumpKey(event.charactersIgnoringModifiers ?? ""))
        onWordJumpKey?()
        return isWordJumpActive
    }

    func cancelWordJump() {
        guard isWordJumpActive else { return }
        actions.append(.cancelWordJump)
        isWordJumpActive = false
    }

    func handleReferencePreviewKey(_ event: NSEvent) -> Bool {
        guard isReferencePreviewActive else { return false }
        referencePreviewEventTypes.append(event.type)
        if event.type == .keyDown, let key = event.charactersIgnoringModifiers {
            actions.append(.referencePreviewKey(key))
            if ["p", "\u{1b}", "\r", "\n", "x"].contains(key), !event.modifierFlags.contains(.control) {
                isReferencePreviewActive = false
            }
        }
        return true
    }

    func cancelLinkPreview() {
        guard isReferencePreviewActive else { return }
        actions.append(.cancelLinkPreview)
        isReferencePreviewActive = false
    }

    func handleAIKeyEvent(_ event: NSEvent) -> Bool {
        actions.append(.aiKey)
        return aiKeyResult
    }

    func handleDictionaryKeyEvent(_ event: NSEvent) -> Bool {
        actions.append(.dictionaryKey(event.charactersIgnoringModifiers ?? ""))
        return dictionaryKeyResult
    }

    func dismissSearch() -> Bool {
        defer { hasSearchTextTarget = false }
        return hasSearchTextTarget
    }

    func handleTextSelectionKey(_ rawKey: String, eventType: NSEvent.EventType, count: Int) -> Bool {
        textSelectionKeys.append(rawKey)
        if count > 1 { actions.append(.countedSelection(rawKey, count)) }
        return textSelectionKeyResult
    }

    func vimDeleteHighlightsForSelection() -> Bool {
        actions.append(.deleteHighlights)
        return deleteHighlightsResult
    }

    func vimSwapTextSelectionEndpoint() -> Bool {
        actions.append(.swapSelectionEndpoint)
        return hasNavigableTextSelection
    }

    func vimScroll(x: CGFloat, y: CGFloat) { actions.append(.scroll(x: x, y: y)) }
    func vimMoveByPage(_ delta: Int) { actions.append(.moveByPage(delta)) }
    func vimGoToFirstPage() { actions.append(.firstPage) }
    func vimGoToLastPage() { actions.append(.lastPage) }
    func vimGoToPage(_ pageNumber: Int) { actions.append(.goToPage(pageNumber)) }
    func vimGoToDestination(_ destination: PDFDestination) { actions.append(.destination) }
    func vimPerformPDFAction(_ action: PDFAction) { actions.append(.pdfAction) }
    func vimJumpBack() { actions.append(.jumpBack) }
    func vimJumpForward() { actions.append(.jumpForward) }
    func beginSearchCommand() { actions.append(.beginSearch) }
    func vimSearchSelectedText() { actions.append(.searchSelectedText) }
    func vimSearchBy(_ delta: Int) { actions.append(.searchBy(delta)) }
    func vimRestoreTextSelection() { actions.append(.restoreTextSelection) }
    func vimMaterializeSearchSelection() { actions.append(.materializeSearchSelection) }
    func vimSelectInnerWord() { actions.append(.innerWord) }
    func vimSelectInnerParagraph() { actions.append(.innerParagraph) }
    func vimMoveByParagraph(_ delta: Int) { actions.append(.paragraph(delta)) }
    func vimCopySelection() { actions.append(.copySelection) }
    func vimHighlightSelection(color: NSColor) { actions.append(.highlightSelection) }
    func loadHighlightItems() async -> [HighlightListItem] { highlights }
    func vimSelectHighlight(_ item: HighlightListItem) { actions.append(.selectHighlight) }
    func vimNavigateHighlight(_ direction: Int) { actions.append(.navigateHighlight(direction)) }
    func vimLookupDictionary() { actions.append(.lookupDictionary) }
    func explainSelection() { actions.append(.explainSelection) }
    func vimStartAIConversation() { actions.append(.startAIConversation) }
    func aiExplanationHistoryItems() async -> [AIExplanationHistoryItem] { aiExplanationHistory }
    func restoreAIExplanation(_ item: AIExplanationHistoryItem) { actions.append(.restoreAIExplanation) }
    func restoreAIConversation(_ item: AIConversationHistoryItem) { actions.append(.restoreAIConversation) }
    func vimZoom(by factor: CGFloat) { actions.append(.zoom(factor)) }
    func vimZoomToPageFit() { actions.append(.zoomPageFit) }
    func vimZoomToFit() { actions.append(.zoomFit) }
}
