@preconcurrency import AppKit
import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("App state reader controller")
struct AppStateReaderControllerTests {
    @Test
    func outlineToggleShowsWarningOnlyForLoadedDocumentsWithoutContents() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let state = makeTestAppState(defaults: preferences.defaults)

        state.handleVimCommand(.toggleOutline)
        #expect(!state.isOutlineVisible)
        #expect(state.pendingNotification == nil)

        let tab = PDFTab(url: nil, document: nil)
        _ = state.tabStore.openInNewTabs([tab])
        state.handleVimCommand(.toggleOutline)
        #expect(!state.isOutlineVisible)
        #expect(state.pendingNotification == nil)

        let document = PDFDocument()
        state.tabStore.replaceDocument(for: tab.id, with: document)
        for root in [nil, PDFOutline()] {
            document.outlineRoot = root
            state.handleVimCommand(.toggleOutline)
            #expect(!state.isOutlineVisible)
            #expect(state.pendingNotification?.text == AppUILanguage.saved().text(.noContents))
            #expect(state.pendingNotification?.kind == .warning)
        }

        let root = PDFOutline()
        root.insertChild(PDFOutline(), at: 0)
        document.outlineRoot = root
        state.pendingNotification = nil
        state.handleVimCommand(.toggleOutline)
        #expect(state.isOutlineVisible)
        #expect(state.pendingNotification == nil)

        document.outlineRoot = nil
        state.handleVimCommand(.toggleOutline)
        #expect(!state.isOutlineVisible)
        #expect(state.pendingNotification == nil)
    }

    @Test
    func closingAllFilesClearsTemporarilyHiddenOutlinePreference() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let state = makeTestAppState(defaults: preferences.defaults)
        let document = PDFDocument()
        let root = PDFOutline()
        root.insertChild(PDFOutline(), at: 0)
        document.outlineRoot = root
        let tab = PDFTab(url: nil, document: document)
        let emptyTab = PDFTab(url: nil, document: PDFDocument())
        _ = state.tabStore.openInNewTabs([tab])
        state.toggleOutlineSidebar()
        _ = state.tabStore.openInNewTabs([emptyTab])
        _ = state.tabStore.selectTab(tab.id)
        state.selectTab(emptyTab.id)
        #expect(!state.isOutlineVisible)
        #expect(state.restoreOutlineWhenAvailable)

        state.closeTab(tab.id)
        state.closeTab(emptyTab.id)
        #expect(!state.restoreOutlineWhenAvailable)
        _ = state.tabStore.openInNewTabs([tab])
        state.prepareForSelectedReaderChange()
        #expect(!state.isOutlineVisible)
    }

    @Test
    func selectedTabActivatesReaderControllerAndRoutesCommands() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let tab = PDFTab(url: URL(fileURLWithPath: "/tmp/sample.pdf"), document: nil)
        let reader = RecordingReaderController()

        _ = appState.tabStore.openInNewTabs([tab])
        appState.setActiveReaderController(reader, for: tab.id)

        let routes: [(VimCommand, RecordingReaderController.Action)] = [
            (.scrollDown, .scroll(x: 0, y: -VimCommandMetrics.lineScrollDelta)),
            (.scrollUp, .scroll(x: 0, y: VimCommandMetrics.lineScrollDelta)),
            (.largeScrollDown, .scroll(x: 0, y: -VimCommandMetrics.largeScrollDelta)),
            (.largeScrollUp, .scroll(x: 0, y: VimCommandMetrics.largeScrollDelta)),
            (.extraLargeScrollDown, .scroll(x: 0, y: -VimCommandMetrics.extraLargeScrollDelta)),
            (.extraLargeScrollUp, .scroll(x: 0, y: VimCommandMetrics.extraLargeScrollDelta)),
            (.scrollLeft, .scroll(x: -VimCommandMetrics.horizontalScrollDelta, y: 0)),
            (.scrollRight, .scroll(x: VimCommandMetrics.horizontalScrollDelta, y: 0)),
            (.pageDown, .moveByPage(1)), (.pageUp, .moveByPage(-1)),
            (.firstPage, .firstPage), (.lastPage, .lastPage), (.jumpToPage(12), .goToPage(12)),
            (.jumpBack, .jumpBack), (.jumpForward, .jumpForward),
            (.beginSearch, .beginSearch), (.searchSelectedText, .searchSelectedText),
            (.beginWordJump, .beginWordJump), (.beginLinkJump, .beginLinkJump), (.beginLinkPreview, .beginLinkPreview),
            (.searchNext, .searchNext), (.searchPrevious, .searchPrevious),
            (.restoreTextSelection, .restoreTextSelection), (.materializeSearchSelection, .materializeSearchSelection),
            (.selectInnerWord, .innerWord), (.selectInnerParagraph, .innerParagraph),
            (.previousParagraph, .paragraph(-1)), (.nextParagraph, .paragraph(1)),
            (.copySelection, .copySelection), (.highlightSelection, .highlightSelection),
            (.nextHighlight, .navigateHighlight(1)), (.previousHighlight, .navigateHighlight(-1)),
            (.explainSelection, .explainSelection), (.startAIConversation, .startAIConversation),
            (.lookupDictionary, .lookupDictionary),
            (.zoomIn, .zoom(VimCommandMetrics.zoomStepFactor)), (.zoomOut, .zoom(1 / VimCommandMetrics.zoomStepFactor)),
            (.zoomPageFit, .zoomPageFit), (.zoomFit, .zoomFit)
        ]
        for (command, _) in routes {
            appState.handleVimCommand(command)
        }
        #expect(reader.actions == routes.map(\.1))
    }

    @Test
    func countedCommandsCombineNavigationAndLeaveSingleActionsUnrepeated() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let state = makeTestAppState(defaults: preferences.defaults)
        let first = PDFTab(url: nil, document: nil)
        let second = PDFTab(url: nil, document: nil)
        let reader = RecordingReaderController()
        _ = state.tabStore.openInNewTabs([first, second])
        state.setActiveReaderController(reader, for: second.id)

        state.handleVimCommand(.counted(.pageDown, Int.max))
        state.handleVimCommand(.counted(.pageUp, 4))
        state.handleVimCommand(.counted(.scrollDown, 10))
        state.handleVimCommand(.counted(.searchNext, 3))
        state.handleVimCommand(.counted(.searchPrevious, 2))
        state.handleVimCommand(.counted(.previousParagraph, 4))
        state.handleVimCommand(.counted(.nextParagraph, 5))
        state.handleVimCommand(.counted(.selectInnerParagraph, 9))
        state.handleVimCommand(.counted(.copySelection, 5))
        #expect(reader.actions == [
            .moveByPage(VimInputController.maximumRepeatCount), .moveByPage(-4),
            .scroll(x: 0, y: -VimCommandMetrics.lineScrollDelta * 10),
            .searchBy(3), .searchBy(-2), .paragraph(-4), .paragraph(5), .innerParagraph, .copySelection
        ])

        state.handleVimCommand(.previousTab)
        #expect(state.selectedTabID == first.id)
        state.handleVimCommand(.nextTab)
        #expect(state.selectedTabID == second.id)
        state.handleVimCommand(.counted(.closeTab, 5))
        #expect(state.tabs.map(\.id) == [first.id])

        let color = state.selectedHighlightColor
        state.handleVimCommand(.counted(.cycleHighlightColor, 5))
        #expect(state.selectedHighlightColor == color.next)
        #expect(state.sessionDefaults.string(forKey: AppPreferenceKeys.defaultHighlightColor) == color.next.rawValue)
    }

    @Test
    func mismatchedTabDoesNotReplaceActiveReaderController() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let selectedTab = PDFTab(url: URL(fileURLWithPath: "/tmp/selected.pdf"), document: nil)
        let otherTab = PDFTab(url: URL(fileURLWithPath: "/tmp/other.pdf"), document: nil)
        let selectedReader = RecordingReaderController()
        let otherReader = RecordingReaderController()

        _ = appState.tabStore.openInNewTabs([selectedTab])
        appState.setActiveReaderController(selectedReader, for: selectedTab.id)
        appState.setActiveReaderController(otherReader, for: otherTab.id)

        appState.handleVimCommand(.jumpToPage(5))

        #expect(selectedReader.actions == [.goToPage(5)])
        #expect(otherReader.actions == [])
    }

    @Test
    func changingSelectedTabClearsActiveReaderController() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let firstTab = PDFTab(url: URL(fileURLWithPath: "/tmp/first.pdf"), document: nil)
        let secondTab = PDFTab(url: URL(fileURLWithPath: "/tmp/second.pdf"), document: nil)
        let reader = RecordingReaderController()

        _ = appState.tabStore.openInNewTabs([firstTab, secondTab])
        appState.setActiveReaderController(reader, for: secondTab.id)
        appState.selectPreviousTab()
        appState.handleVimCommand(.jumpToPage(7))

        #expect(appState.activeReaderController == nil)
        #expect(reader.actions == [])
    }

    @Test
    func activeReaderSnapshotIsSavedForSelectedTab() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let snapshot = ReaderSnapshot(
            pageIndex: 4,
            pointOnPage: NSPoint(x: 12, y: 34),
            scrollOrigin: NSPoint(x: 2, y: 8),
            scaleFactor: 1.5,
            autoScales: false
        )
        let tab = PDFTab(url: URL(fileURLWithPath: "/tmp/sample.pdf"), document: nil)
        let reader = RecordingReaderController(snapshot: snapshot)

        _ = appState.tabStore.openInNewTabs([tab])
        appState.setActiveReaderController(reader, for: tab.id)
        appState.saveActiveReaderState()

        #expect(appState.snapshotForSelectedTab() == snapshot)
    }

    @Test
    func openingTabSwitcherRefreshesOnlyTheActiveReadingSnapshot() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let snapshot = ReaderSnapshot(
            pageIndex: 4,
            pointOnPage: NSPoint(x: 12, y: 34),
            scrollOrigin: NSPoint(x: 2, y: 8),
            scaleFactor: 1.5,
            autoScales: false
        )
        let otherTab = PDFTab(url: URL(fileURLWithPath: "/tmp/other.pdf"), document: nil, snapshot: .initial)
        let currentTab = PDFTab(url: URL(fileURLWithPath: "/tmp/current.pdf"), document: nil, snapshot: .initial)
        let reader = RecordingReaderController(snapshot: snapshot)
        _ = appState.tabStore.openInNewTabs([otherTab, currentTab])
        appState.setActiveReaderController(reader, for: currentTab.id)

        appState.handleVimCommand(.showTabSwitcher)

        #expect(appState.presentedReaderList == .tabs)
        #expect(appState.snapshotForSelectedTab() == snapshot)
        #expect(appState.tabs.first?.snapshot == .initial)
        #expect(appState.selectedTabID == currentTab.id)
        #expect(appState.activeReaderController === reader)
        #expect(reader.actions.isEmpty)
    }

    @Test
    func sessionSaveDoesNotCopyOldReaderSnapshotToNewlySelectedTab() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let firstSnapshot = ReaderSnapshot(
            pageIndex: 5,
            pointOnPage: NSPoint(x: 40, y: 80),
            scrollOrigin: NSPoint(x: 6, y: 12),
            scaleFactor: 1.75,
            autoScales: false
        )
        let firstTab = PDFTab(url: URL(fileURLWithPath: "/tmp/first.pdf"), document: nil)
        let secondTab = PDFTab(url: URL(fileURLWithPath: "/tmp/second.pdf"), document: nil)
        let firstReader = RecordingReaderController(snapshot: firstSnapshot)

        _ = appState.tabStore.openInNewTabs([firstTab])
        appState.setActiveReaderController(firstReader, for: firstTab.id)
        appState.saveActiveReaderState()

        _ = appState.tabStore.openInNewTabs([secondTab])
        appState.saveCurrentSession()

        #expect(appState.tabStore.tabs.first?.snapshot == firstSnapshot)
        #expect(appState.tabStore.tabs.last?.snapshot == nil)
    }

    @Test
    func conversationHistoryIsScopedToActiveDocument() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let tab = PDFTab(url: URL(fileURLWithPath: "/tmp/current.pdf"), document: nil)
        let reader = RecordingReaderController(documentKey: "/tmp/current.pdf")

        _ = appState.tabStore.openInNewTabs([tab])
        appState.setActiveReaderController(reader, for: tab.id)
        appState.upsertAIConversationHistory(conversationHistoryItem(
            selectedText: "current",
            documentKey: "/tmp/current.pdf"
        ))
        appState.upsertAIConversationHistory(conversationHistoryItem(
            selectedText: "other",
            documentKey: "/tmp/other.pdf"
        ))

        appState.handleVimCommand(.showAIConversationHistory)

        #expect(appState.presentedReaderList == .conversationHistory)
        #expect(appState.aiConversationHistory.map(\.selectedText) == ["current"])
    }

    @Test
    func explanationHistoryIncludesCurrentDocumentTransientAndAnnotationItems() async throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let tab = PDFTab(url: URL(fileURLWithPath: "/tmp/current.pdf"), document: nil)
        let reader = RecordingReaderController(
            documentKey: "/tmp/current.pdf",
            aiExplanationHistory: [
                AIExplanationHistoryItem(
                    id: UUID(),
                    selectedText: "saved",
                    explanation: "Saved explanation",
                    fileName: "current.pdf",
                    documentKey: "/tmp/current.pdf",
                    pageNumbers: [2],
                    updatedAt: Date(timeIntervalSince1970: 2)
                )
            ]
        )

        _ = appState.tabStore.openInNewTabs([tab])
        appState.setActiveReaderController(reader, for: tab.id)
        appState.upsertAIExplanationHistory(AIExplanationHistoryItem(
            id: UUID(),
            selectedText: "transient",
            explanation: "Transient explanation",
            fileName: "current.pdf",
            documentKey: "/tmp/current.pdf",
            pageNumbers: [1],
            updatedAt: Date(timeIntervalSince1970: 3)
        ))
        appState.upsertAIExplanationHistory(AIExplanationHistoryItem(
            id: UUID(),
            selectedText: "other",
            explanation: "Other explanation",
            fileName: "other.pdf",
            documentKey: "/tmp/other.pdf",
            pageNumbers: [1],
            updatedAt: Date(timeIntervalSince1970: 4)
        ))

        appState.handleVimCommand(.showAIExplanationHistory)
        try await waitForTestCondition("Saved explanations finish loading") { !appState.isLoadingAnnotations }
        #expect(appState.presentedReaderList == .explanationHistory)
        #expect(appState.aiExplanationHistory.map(\.selectedText) == ["transient", "saved"])
    }

    @Test(arguments: [false, true], [false, true])
    func changingDocumentsDismissesAIHistory(conversation: Bool, closesLastFile: Bool) throws {
        _ = NSApplication.shared
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let tab = PDFTab(url: URL(fileURLWithPath: "/tmp/current.pdf"), document: nil)
        let nextTab = PDFTab(url: URL(fileURLWithPath: "/tmp/next.pdf"), document: nil)
        _ = appState.tabStore.openInNewTabs(closesLastFile ? [tab] : [tab, nextTab])
        _ = appState.tabStore.selectTab(tab.id)
        let reader = RecordingReaderController(documentKey: "/tmp/current.pdf")
        appState.setActiveReaderController(reader, for: tab.id)
        if conversation {
            appState.upsertAIConversationHistory(conversationHistoryItem(
                selectedText: "current", documentKey: "/tmp/current.pdf"
            ))
            appState.showAIConversationHistory()
        } else {
            appState.upsertAIExplanationHistory(AIExplanationHistoryItem(
                id: UUID(), selectedText: "current", explanation: "answer", fileName: "current.pdf",
                documentKey: "/tmp/current.pdf", pageNumbers: [1], updatedAt: Date()
            ))
            appState.showAIExplanationHistory()
        }
        #expect(appState.hasBlockingReaderPresentation)
        #expect(appState.readerListOrigin?.tabID == tab.id)

        if closesLastFile {
            appState.closeSelectedTab()
        } else {
            appState.selectTab(nextTab.id)
        }

        #expect(appState.presentedReaderList == nil)
        #expect(!appState.hasBlockingReaderPresentation)
        #expect(appState.readerListOrigin == nil)
        #expect(appState.selectedTabID == (closesLastFile ? nil : nextTab.id))
    }

    @Test(arguments: [false, true])
    func tabSwitcherKeepsFocusSnapshotDuringCommitOrInPlaceReload(commitsSelection: Bool) throws {
        _ = NSApplication.shared
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let tab = PDFTab(url: URL(fileURLWithPath: "/tmp/current.pdf"), document: nil)
        let nextTab = PDFTab(url: URL(fileURLWithPath: "/tmp/next.pdf"), document: nil)
        _ = appState.tabStore.openInNewTabs([tab, nextTab])
        _ = appState.tabStore.selectTab(tab.id)
        appState.showTabSwitcher()

        if commitsSelection {
            appState.selectTab(nextTab.id, keepingTabSwitcherOpen: true)
        } else {
            appState.tabStore.replaceDocument(for: tab.id, with: PDFDocument())
            appState.prepareForSelectedReaderChange()
        }

        #expect(appState.presentedReaderList == .tabs)
        #expect(appState.readerListOrigin?.tabID == tab.id)
    }

    @Test
    func emptyAIHistoryShowsReaderNotification() async throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let tab = PDFTab(url: URL(fileURLWithPath: "/tmp/current.pdf"), document: nil)
        let reader = RecordingReaderController(documentKey: "/tmp/current.pdf")

        _ = appState.tabStore.openInNewTabs([tab])
        appState.setActiveReaderController(reader, for: tab.id)

        appState.showAIExplanationHistory()
        try await waitForTestCondition("The empty explanation list closes") { !appState.isLoadingAnnotations }
        #expect(appState.presentedReaderList != .explanationHistory)
        #expect(appState.pendingNotification?.text == AppUILanguage.saved().text(.noAIExplanationsInFile))
        #expect(appState.pendingNotification?.kind == .warning)

        appState.showAIConversationHistory()
        #expect(appState.presentedReaderList != .conversationHistory)
        #expect(appState.pendingNotification?.text == AppUILanguage.saved().text(.noAIConversationsInFile))
        #expect(appState.pendingNotification?.kind == .warning)
    }

    private func conversationHistoryItem(
        selectedText: String,
        documentKey: String
    ) -> AIConversationHistoryItem {
        AIConversationHistoryItem(
            id: UUID(),
            context: AIExplanationContext(
                selectedText: selectedText,
                currentParagraph: selectedText,
                nearbyText: selectedText,
                fileName: URL(fileURLWithPath: documentKey).lastPathComponent,
                documentKey: documentKey,
                pageNumbers: [1]
            ),
            messages: [AIConversationMessage(role: .user, content: selectedText)],
            updatedAt: Date()
        )
    }
}

@MainActor
private final class RecordingReaderController: ReaderController {
    var isAIInteractionActive = false
    var hasNavigableTextSelection = false
    var hasSearchTextTarget = false
    var isPageOverviewActive = false
    var isWordJumpActive = false
    var documentKey: String?
    var aiExplanationHistory: [AIExplanationHistoryItem]
    private let savedSnapshot: ReaderSnapshot?
    private(set) var actions: [Action] = []

    init(
        snapshot: ReaderSnapshot? = nil,
        documentKey: String? = nil,
        aiExplanationHistory: [AIExplanationHistoryItem] = []
    ) {
        self.savedSnapshot = snapshot
        self.documentKey = documentKey
        self.aiExplanationHistory = aiExplanationHistory
    }

    func snapshot() -> ReaderSnapshot? {
        savedSnapshot
    }

    func focus() {
        actions.append(.focus)
    }

    func beginPageOverview() -> Bool {
        actions.append(.beginPageOverview)
        isPageOverviewActive = true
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

    func beginSearchCommand() {
        actions.append(.beginSearch)
    }

    func beginWordJumpCommand() {
        actions.append(.beginWordJump)
        isWordJumpActive = true
    }

    func beginLinkJumpCommand() {
        actions.append(.beginLinkJump)
        isWordJumpActive = true
    }

    func beginLinkPreviewCommand() {
        actions.append(.beginLinkPreview)
        isWordJumpActive = true
    }

    func handleWordJumpKey(_ event: NSEvent) -> Bool {
        isWordJumpActive
    }

    func cancelWordJump() {
        isWordJumpActive = false
    }

    func handleAIKeyEvent(_ event: NSEvent) -> Bool {
        false
    }

    func dismissSearch() -> Bool {
        let active = hasSearchTextTarget
        hasSearchTextTarget = false
        return active
    }

    func handleTextSelectionKey(_ rawKey: String, eventType: NSEvent.EventType) -> Bool {
        false
    }

    func vimDeleteHighlightsForSelection() -> Bool {
        false
    }

    func aiExplanationHistoryItems() -> [AIExplanationHistoryItem] {
        aiExplanationHistory
    }

    func vimScroll(x: CGFloat, y: CGFloat) {
        actions.append(.scroll(x: x, y: y))
    }

    func vimMoveByPage(_ delta: Int) {
        actions.append(.moveByPage(delta))
    }

    func vimGoToFirstPage() {
        actions.append(.firstPage)
    }

    func vimGoToLastPage() {
        actions.append(.lastPage)
    }

    func vimGoToPage(_ pageNumber: Int) {
        actions.append(.goToPage(pageNumber))
    }

    func vimGoToDestination(_ destination: PDFDestination) {
        actions.append(.destination)
    }

    func vimJumpBack() {
        actions.append(.jumpBack)
    }

    func vimJumpForward() {
        actions.append(.jumpForward)
    }

    func vimSwapTextSelectionEndpoint() -> Bool { false }

    func vimSearchSelectedText() {
        actions.append(.searchSelectedText)
    }

    func vimSearchNext() {
        actions.append(.searchNext)
    }

    func vimSearchPrevious() {
        actions.append(.searchPrevious)
    }

    func vimSearchBy(_ delta: Int) {
        actions.append(.searchBy(delta))
    }

    func vimRestoreTextSelection() {
        actions.append(.restoreTextSelection)
    }

    func vimMaterializeSearchSelection() {
        actions.append(.materializeSearchSelection)
    }

    func vimSelectInnerWord() { actions.append(.innerWord) }
    func vimSelectInnerParagraph() { actions.append(.innerParagraph) }
    func vimMoveByParagraph(_ delta: Int) { actions.append(.paragraph(delta)) }

    func vimCopySelection() {
        actions.append(.copySelection)
    }

    func vimHighlightSelection(color: NSColor) {
        actions.append(.highlightSelection)
    }

    func explainSelection() {
        actions.append(.explainSelection)
    }

    func vimNavigateHighlight(_ direction: Int) {
        actions.append(.navigateHighlight(direction))
    }

    func vimLookupDictionary() {
        actions.append(.lookupDictionary)
    }

    func vimStartAIConversation() {
        actions.append(.startAIConversation)
    }

    func vimZoom(by factor: CGFloat) {
        actions.append(.zoom(factor))
    }

    func vimZoomToPageFit() {
        actions.append(.zoomPageFit)
    }

    func vimZoomToFit() {
        actions.append(.zoomFit)
    }

    enum Action: Equatable {
        case focus
        case beginPageOverview
        case movePageOverview(PageOverviewNavigation)
        case finishPageOverview
        case scroll(x: CGFloat, y: CGFloat)
        case moveByPage(Int)
        case firstPage
        case lastPage
        case goToPage(Int)
        case destination
        case jumpBack
        case jumpForward
        case beginSearch
        case searchSelectedText
        case beginWordJump
        case beginLinkJump
        case beginLinkPreview
        case searchNext
        case searchPrevious
        case searchBy(Int)
        case restoreTextSelection
        case materializeSearchSelection
        case innerWord, innerParagraph, paragraph(Int)
        case copySelection
        case highlightSelection
        case navigateHighlight(Int)
        case lookupDictionary
        case explainSelection
        case startAIConversation
        case zoom(CGFloat)
        case zoomPageFit
        case zoomFit
    }
}
