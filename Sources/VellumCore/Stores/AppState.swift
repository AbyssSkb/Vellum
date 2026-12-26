@preconcurrency import AppKit
import Combine
import PDFKit
import SwiftUI

enum ReaderList {
    case tabs, quickOpen, highlights, conversationHistory, explanationHistory

    var blocksBackgroundInteraction: Bool {
        switch self {
        case .tabs, .quickOpen, .highlights: true
        case .conversationHistory, .explanationHistory: false
        }
    }
}

@MainActor
public final class AppState: ObservableObject {
    @Published var tabStore = TabStore()
    @Published var isOutlineVisible = false
    @Published private(set) var presentedReaderList: ReaderList?
    private(set) var readerListGeneration = 0
    let aiConversationUpdates = PassthroughSubject<AIConversationHistoryItem, Never>()
    @Published var aiExplanationHistory: [AIExplanationHistoryItem] = []
    @Published var highlightItems: [HighlightListItem] = []
    @Published var readingFocusGeneration = 0
    var outlineReadingDestination: PDFDestination?
    @Published var outlineReadingItemID: String?
    @Published private(set) var selectedHighlightColor: HighlightColor
    let outlineCache = PDFOutlineCache()
    var outlineStates: [PDFTab.ID: PDFOutlineView.State] = [:]
    var restoreOutlineWhenAvailable = false

    private struct ConversationRecord {
        let saved: AIConversationHistoryItem
        let reply: AIConversationReply?

        @MainActor
        var snapshot: AIConversationHistoryItem {
            guard let reply, !reply.message.content.isEmpty else { return saved }
            var item = saved
            item.messages.append(reply.message)
            item.updatedAt = reply.updatedAt
            return item
        }
    }

    private var allAIConversationHistory: [UUID: ConversationRecord] = [:]
    private var allAIExplanationHistory: [AIExplanationHistoryItem] = []
    let tabLoader: any PDFTabLoading
    let keyboardController: KeyboardController
    let pdfQuickOpenSearch: PDFQuickOpenSearch
    let sessionDefaults: UserDefaults
    let configuration: SettingsConfiguration?
    lazy var externalDocuments = ExternalDocuments()
    private var configurationChanges: AnyCancellable?
    private var lastConfigurationError: ToastMessage?
    private var highlightColorPreferenceObserver: NSObjectProtocol?
    private var appWillResignActiveObserver: NSObjectProtocol?
    private let memoryPressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
    var didRestorePreviousTabs = false
    var unresolvedSession: PersistedAppSession?

    weak var activeReaderController: ReaderController?
    weak var previousReader: VellumPDFView?
    weak var activeOutlineView: PDFOutlineKeyView?
    var requestsOutlineFocus = true
    weak var readerWindow: NSWindow? {
        didSet {
            if oldValue !== readerWindow { observeFileFailureWindowChange(from: oldValue) }
            guard readerWindow != nil, pendingNotification != nil else { return }
            DispatchQueue.main.async { [weak self] in
                self?.showPendingNotification()
            }
        }
    }
    var pendingNotification: ToastMessage?
    var pendingFileFailureDetails: [FileFailureReport] = [] {
        willSet {
            if newValue.isEmpty != pendingFileFailureDetails.isEmpty { objectWillChange.send() }
        }
    }
    var fileFailureRequestedThrough: UUID?
    var fileFailureDetailsSheet: NSWindow?
    var fileFailureWindowObservers: [NSObjectProtocol] = []
    weak var responderBeforeSwitcher: NSResponder?
    var tabBeforeSwitcher: PDFTab.ID?

    public convenience init() {
        self.init(sessionDefaults: .standard, openURLRelay: .shared, configuration: .shared)
    }

    init(
        sessionDefaults: UserDefaults,
        tabLoader: any PDFTabLoading = PDFDocumentLoader(),
        keyboardController: KeyboardController = KeyboardController(),
        pdfQuickOpenSearch: PDFQuickOpenSearch = PDFQuickOpenSearch(),
        openURLRelay: OpenURLRelay? = nil,
        configuration: SettingsConfiguration? = nil
    ) {
        self.sessionDefaults = sessionDefaults
        self.configuration = configuration
        self.tabLoader = tabLoader
        self.keyboardController = keyboardController
        self.pdfQuickOpenSearch = pdfQuickOpenSearch
        let rawHighlightColor = sessionDefaults.string(forKey: AppPreferenceKeys.defaultHighlightColor)
        selectedHighlightColor = rawHighlightColor.flatMap(HighlightColor.init(rawValue:)) ?? .yellow
        keyboardController.delegate = self
        configurationChanges = configuration?.changes.sink { [weak self] in self?.configurationChanged() }
        configurationChanged()
        memoryPressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.releaseReclaimableMemory() }
        }
        memoryPressure.activate()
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
            guard let self else { return }
            self.restorePreviousTabsIfNeeded()
            self.openInNewTabs(urls: urls)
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
        readingFocusGeneration += 1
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

    private func configurationChanged() {
        guard let configuration else { return }
        keyboardController.keyBindings = configuration.keyBindings
        let error = configuration.diagnostic
        let shownInSettings = configuration.settingsWindow?.isMiniaturized == false
        if let previous = lastConfigurationError, previous.text != error || shownInSettings {
            if pendingNotification == previous { pendingNotification = nil }
            VellumToast.invalidate(previous.id, in: readerWindow)
        }
        guard error != lastConfigurationError?.text else { return }
        lastConfigurationError = error.map { ToastMessage($0, kind: .error) }
        if let lastConfigurationError, !shownInSettings { showNotification(lastConfigurationError) }
    }

    func selectHighlightColor(_ color: HighlightColor, preserveFocus: Bool = false) {
        selectedHighlightColor = color
        if let configuration {
            do { try configuration.selectHighlight(color) }
            catch { showNotification(AppUILanguage.saved().text(.configHighlightNotSaved), kind: .warning) }
        } else {
            sessionDefaults.set(color.rawValue, forKey: AppPreferenceKeys.defaultHighlightColor)
        }
        if !preserveFocus { focusActiveReaderSoon() }
    }

    func cycleHighlightColor(preserveFocus: Bool = false) {
        selectHighlightColor(selectedHighlightColor.next, preserveFocus: preserveFocus)
    }

    func presentReaderList(_ list: ReaderList) {
        guard presentedReaderList != list else { return }
        keyboardController.cancelInput()
        if presentedReaderList == nil {
            let responder = readerWindow?.firstResponder
            if let editor = responder as? NSTextView, editor.isFieldEditor,
               let field = editor.delegate as? NSTextField {
                responderBeforeSwitcher = field
            } else {
                responderBeforeSwitcher = responder
            }
            tabBeforeSwitcher = selectedTabID
        }
        readerListGeneration &+= 1
        setPresentedReaderList(list)
    }

    func dismissReaderList(_ list: ReaderList, restoreFocus: Bool = true, action: () -> Void = {}) {
        guard presentedReaderList == list else { return }
        let responder = responderBeforeSwitcher
        let tab = tabBeforeSwitcher
        responderBeforeSwitcher = nil
        tabBeforeSwitcher = nil
        setPresentedReaderList(nil)
        action()
        if restoreFocus { focusActiveReaderSoon(restoring: responder, from: tab) }
    }

    private func setPresentedReaderList(_ list: ReaderList?) {
        if presentedReaderList == .quickOpen { pdfQuickOpenSearch.endSearching() }
        if presentedReaderList == .highlights { highlightItems = [] }
        presentedReaderList = list
        if list == .quickOpen { pdfQuickOpenSearch.beginSearching() }
    }

    func showTabSwitcher() {
        guard hasOpenTabs, presentedReaderList != .tabs else { return }
        // The preview needs the live page, not a write of the entire window session.
        if let id = selectedTabID, let snapshot = activeReaderController?.snapshot(), snapshot != selectedTab?.snapshot {
            tabStore.saveSnapshot(snapshot, for: id)
        }
        presentReaderList(.tabs)
    }

    var aiConversationHistory: [AIConversationHistoryItem] {
        let key = activeReaderController?.documentKey
        return allAIConversationHistory.values.compactMap { record in
            record.saved.context.documentKey == key ? record.snapshot : nil
        }.sorted { $0.updatedAt > $1.updatedAt }
    }

    func showAIConversationHistory() {
        let key = activeReaderController?.documentKey
        guard allAIConversationHistory.values.contains(where: { $0.saved.context.documentKey == key }) else {
            showNotification(AppUILanguage.saved().text(.noAIConversationsInFile), kind: .warning)
            return
        }
        presentReaderList(.conversationHistory)
    }

    func restoreAIConversation(id: UUID) {
        guard let record = allAIConversationHistory[id],
              record.saved.context.documentKey == activeReaderController?.documentKey else { return }
        let item = record.snapshot
        dismissReaderList(.conversationHistory, restoreFocus: false) {
            activeReaderController?.focus()
            activeReaderController?.restoreAIConversation(item)
        }
    }

    func upsertAIConversationHistory(_ item: AIConversationHistoryItem, reply: AIConversationReply? = nil) {
        allAIConversationHistory[item.id] = ConversationRecord(saved: item, reply: reply)
        notifyConversationHistoryChange(id: item.id)
    }

    func updateAIConversationHistory(id: UUID, reply: AIConversationReply, finished: AIConversationHistoryItem? = nil) {
        guard finished != nil || presentedReaderList == .conversationHistory,
              allAIConversationHistory[id]?.reply === reply else { return }
        if let finished {
            allAIConversationHistory[id] = ConversationRecord(saved: finished, reply: nil)
        }
        notifyConversationHistoryChange(id: id)
    }

    private func notifyConversationHistoryChange(id: UUID) {
        guard presentedReaderList == .conversationHistory,
              let record = allAIConversationHistory[id],
              record.saved.context.documentKey == activeReaderController?.documentKey else { return }
        aiConversationUpdates.send(record.snapshot)
    }

    func showAIExplanationHistory() {
        aiExplanationHistory = aiExplanationHistoryItemsForActiveDocument()
        guard !aiExplanationHistory.isEmpty else {
            showNotification(AppUILanguage.saved().text(.noAIExplanationsInFile), kind: .warning)
            return
        }
        presentReaderList(.explanationHistory)
    }

    func restoreAIExplanation(_ item: AIExplanationHistoryItem) {
        dismissReaderList(.explanationHistory, restoreFocus: false) {
            activeReaderController?.focus()
            activeReaderController?.restoreAIExplanation(item)
        }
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
}

extension AppState: KeyboardControllerDelegate {}
