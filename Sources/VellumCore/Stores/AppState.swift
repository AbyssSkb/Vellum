@preconcurrency import AppKit
import PDFKit
import SwiftUI

@MainActor
public final class AppState: ObservableObject {
    @Published var tabStore = TabStore()
    @Published var isOutlineVisible = false
    @Published var isTabSwitcherPresented = false
    @Published var isPDFQuickOpenPresented = false
    @Published var isAIConversationHistoryPresented = false
    @Published var isAIExplanationHistoryPresented = false
    @Published var isHighlightsPresented = false
    @Published var aiConversationHistory: [AIConversationHistoryItem] = []
    @Published var aiExplanationHistory: [AIExplanationHistoryItem] = []
    @Published var highlightItems: [HighlightListItem] = []
    @Published var outlineFocusGeneration = 0
    var outlineReadingDestination: PDFDestination?
    @Published var outlineReadingItemID: String?
    @Published private(set) var selectedHighlightColor: HighlightColor
    var outlineStates: [PDFTab.ID: PDFOutlineView.State] = [:]
    var restoreOutlineWhenAvailable = false

    private var allAIConversationHistory: [AIConversationHistoryItem] = []
    private var allAIExplanationHistory: [AIExplanationHistoryItem] = []
    let tabLoader: any PDFTabLoading
    let keyboardController: KeyboardController
    let pdfQuickOpenSearch: PDFQuickOpenSearch
    let sessionDefaults: UserDefaults
    private var highlightColorPreferenceObserver: NSObjectProtocol?
    private var appWillResignActiveObserver: NSObjectProtocol?
    var didRestorePreviousTabs = false
    var unresolvedSession: PersistedAppSession?

    weak var activeReaderController: ReaderController?
    weak var activeOutlineView: PDFOutlineKeyView?
    var requestsOutlineFocus = true
    weak var readerWindow: NSWindow? {
        didSet {
            if oldValue !== readerWindow { observeFileFailureWindowChange(from: oldValue) }
            guard readerWindow != nil, pendingNotification != nil || !pendingFileFailureDetails.isEmpty else { return }
            DispatchQueue.main.async { [weak self] in
                self?.showPendingNotification()
                self?.showPendingFileFailureDetails()
            }
        }
    }
    var pendingNotification: ToastMessage?
    var pendingFileFailureDetails: [(title: String, details: String)] = []
    var fileFailureDetailsSheet: NSWindow?
    var fileFailureWindowObservers: [NSObjectProtocol] = []
    weak var responderBeforeSwitcher: NSResponder?
    var tabBeforeSwitcher: PDFTab.ID?

    public convenience init() {
        self.init(sessionDefaults: .standard, openURLRelay: .shared)
    }

    init(
        sessionDefaults: UserDefaults,
        tabLoader: any PDFTabLoading = PDFDocumentLoader(),
        keyboardController: KeyboardController = KeyboardController(),
        pdfQuickOpenSearch: PDFQuickOpenSearch = PDFQuickOpenSearch(),
        openURLRelay: OpenURLRelay? = nil
    ) {
        self.sessionDefaults = sessionDefaults
        self.tabLoader = tabLoader
        self.keyboardController = keyboardController
        self.pdfQuickOpenSearch = pdfQuickOpenSearch
        let rawHighlightColor = UserDefaults.standard.string(forKey: AppPreferenceKeys.defaultHighlightColor)
        selectedHighlightColor = rawHighlightColor.flatMap(HighlightColor.init(rawValue:)) ?? .yellow
        keyboardController.delegate = self
        highlightColorPreferenceObserver = NotificationCenter.default.addObserver(
            forName: VellumAppNotification.highlightColorPreferenceChanged,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let rawValue = notification.userInfo?["color"] as? String,
                  let color = HighlightColor(rawValue: rawValue) else { return }
            Task { @MainActor [weak self] in
                self?.selectedHighlightColor = color
            }
        }
        appWillResignActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.saveActiveReaderState()
            }
        }
        openURLRelay?.activate { [weak self] urls in
            self?.openInNewTabs(urls: urls)
        }
    }

    deinit {
        fileFailureWindowObservers.forEach { NotificationCenter.default.removeObserver($0) }
        if let highlightColorPreferenceObserver {
            NotificationCenter.default.removeObserver(highlightColorPreferenceObserver)
        }
        if let appWillResignActiveObserver {
            NotificationCenter.default.removeObserver(appWillResignActiveObserver)
        }
    }

    var tabs: [PDFTab] {
        tabStore.tabs
    }

    var selectedTabID: PDFTab.ID? {
        tabStore.selectedTabID
    }

    var hasOpenTabs: Bool {
        tabStore.hasOpenTabs
    }

    var selectedTab: PDFTab? {
        tabStore.selectedTab
    }

    func toggleOutlineSidebar() {
        keyboardController.cancelInput()
        guard hasOpenTabs else {
            isOutlineVisible = false
            return
        }

        if !isOutlineVisible {
            guard let document = selectedTab?.document else { return }
            guard (document.outlineRoot?.numberOfChildren ?? 0) > 0 else {
                showNotification(AppUILanguage.saved().text(.noContents), kind: .warning)
                return
            }
        }

        isOutlineVisible.toggle()
        if isOutlineVisible {
            focusOutlineSidebar()
        } else {
            focusReaderContent()
        }
    }

    func focusOutlineSidebar() {
        guard isOutlineVisible else { return }
        keyboardController.cancelInput()
        recordReadingFocusIntent(outline: true)
    }

    func switchReadingFocus() {
        guard hasOpenTabs, canFocusReaderContent else { return }
        if !isOutlineVisible {
            toggleOutlineSidebar()
        } else if readerWindow?.firstResponder is PDFOutlineKeyView {
            focusReaderContent()
        } else {
            focusOutlineSidebar()
        }
    }

    func focusReaderContent() {
        keyboardController.cancelInput()
        recordReadingFocusIntent(outline: false)
        focusReaderSoon()
    }

    func recordReadingFocusIntent(outline: Bool) {
        requestsOutlineFocus = outline
        outlineFocusGeneration += 1
        activeOutlineView?.cancelPendingFocus()
    }

    func jumpToOutlineDestination(_ destination: PDFDestination, itemID: String? = nil) {
        outlineReadingItemID = itemID
        outlineReadingDestination = destination
        activeReaderController?.vimGoToDestination(destination)
    }

    func jumpToOutlineAction(_ action: PDFAction, itemID: String? = nil) {
        if let action = action as? PDFActionGoTo {
            outlineReadingItemID = itemID
            outlineReadingDestination = action.destination
        }
        activeReaderController?.vimPerformPDFAction(action)
    }

    func selectHighlightColor(_ color: HighlightColor) {
        selectedHighlightColor = color
        UserDefaults.standard.set(color.rawValue, forKey: AppPreferenceKeys.defaultHighlightColor)
        focusActiveReaderSoon()
    }

    func cycleHighlightColor(preserveFocus: Bool = false) {
        selectedHighlightColor = selectedHighlightColor.next
        UserDefaults.standard.set(selectedHighlightColor.rawValue, forKey: AppPreferenceKeys.defaultHighlightColor)
        if !preserveFocus {
            focusActiveReaderSoon()
        }
    }

    func handleVimCommand(_ command: VimCommand) {
        vimCommandDispatcher.perform(command, on: self)
    }

    func showTabSwitcher() {
        guard hasOpenTabs else { return }
        saveActiveReaderState()
        rememberFocusBeforeSwitcher()
        isTabSwitcherPresented = true
    }

    func hideTabSwitcher() {
        isTabSwitcherPresented = false
        restoreFocusAfterSwitcher()
    }

    func showAIConversationHistory() {
        aiConversationHistory = aiConversationHistoryItemsForActiveDocument()
        guard !aiConversationHistory.isEmpty else {
            showNotification(AppUILanguage.saved().text(.noAIConversationsInFile), kind: .warning)
            return
        }
        rememberFocusBeforeSwitcher()
        isAIConversationHistoryPresented = true
    }

    func hideAIConversationHistory() {
        isAIConversationHistoryPresented = false
        restoreFocusAfterSwitcher()
    }

    func restoreAIConversation(_ item: AIConversationHistoryItem) {
        isAIConversationHistoryPresented = false
        responderBeforeSwitcher = nil
        tabBeforeSwitcher = nil
        activeReaderController?.focus()
        activeReaderController?.restoreAIConversation(item)
    }

    func upsertAIConversationHistory(_ item: AIConversationHistoryItem) {
        if let index = allAIConversationHistory.firstIndex(where: { $0.id == item.id }) {
            allAIConversationHistory[index] = item
        } else {
            allAIConversationHistory.insert(item, at: 0)
        }
        allAIConversationHistory.sort { $0.updatedAt > $1.updatedAt }
        aiConversationHistory = aiConversationHistoryItemsForActiveDocument()
    }

    func showAIExplanationHistory() {
        aiExplanationHistory = aiExplanationHistoryItemsForActiveDocument()
        guard !aiExplanationHistory.isEmpty else {
            showNotification(AppUILanguage.saved().text(.noAIExplanationsInFile), kind: .warning)
            return
        }
        rememberFocusBeforeSwitcher()
        isAIExplanationHistoryPresented = true
    }

    func hideAIExplanationHistory() {
        isAIExplanationHistoryPresented = false
        restoreFocusAfterSwitcher()
    }

    func restoreAIExplanation(_ item: AIExplanationHistoryItem) {
        isAIExplanationHistoryPresented = false
        responderBeforeSwitcher = nil
        tabBeforeSwitcher = nil
        activeReaderController?.focus()
        activeReaderController?.restoreAIExplanation(item)
    }

    func upsertAIExplanationHistory(_ item: AIExplanationHistoryItem) {
        if let index = allAIExplanationHistory.firstIndex(where: { $0.id == item.id }) {
            allAIExplanationHistory[index] = item
        } else {
            allAIExplanationHistory.insert(item, at: 0)
        }
        allAIExplanationHistory.sort { $0.updatedAt > $1.updatedAt }
        aiExplanationHistory = aiExplanationHistoryItemsForActiveDocument()
    }

    private func aiConversationHistoryItemsForActiveDocument() -> [AIConversationHistoryItem] {
        let key = activeReaderController?.documentKey
        return allAIConversationHistory
            .filter { $0.context.documentKey == key }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    private func aiExplanationHistoryItemsForActiveDocument() -> [AIExplanationHistoryItem] {
        let key = activeReaderController?.documentKey
        let transientItems = allAIExplanationHistory.filter { $0.documentKey == key }
        let annotationItems = activeReaderController?.aiExplanationHistoryItems() ?? []
        var seen = Set<String>()

        return (transientItems + annotationItems)
            .filter { item in
                let dedupeKey = [
                    item.documentKey ?? "",
                    item.selectedText,
                    item.explanation,
                    item.pageNumbers.map(String.init).joined(separator: ",")
                ].joined(separator: "\u{1f}")
                return seen.insert(dedupeKey).inserted
            }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    private let vimCommandDispatcher = VimCommandDispatcher()
}

extension AppState: KeyboardControllerDelegate {}
