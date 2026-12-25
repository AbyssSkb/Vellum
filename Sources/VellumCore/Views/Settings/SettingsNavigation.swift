import AppKit
import Combine

@MainActor
public final class SettingsNavigation: ObservableObject {
    let configuration: SettingsConfiguration
    var preferences: SettingsPreferences { configuration.preferences }
    let session = AISettingsSession()
    weak var searchField: ListSearchTextField?
    var window: NSWindow? { searchField?.window }
    @Published private(set) var language: AppUILanguage
    @Published private(set) var page = SettingsPage.general
    @Published private(set) var destination: SettingsAnchor?
    @Published private(set) var revealToken = 0
    @Published private(set) var query = ""
    @Published private(set) var results: [SettingsSearchIndex.Result] = []
    @Published private(set) var selectedResult = 0
    @Published var message: String?
    private var searchIndex: SettingsSearchIndex?
    private var changes: AnyCancellable?

    public convenience init() { self.init(configuration: .shared) }

    init(configuration: SettingsConfiguration) {
        self.configuration = configuration
        language = AppUILanguage.saved(in: configuration.preferences.defaults)
        changes = configuration.changes.sink { [weak self] in
            self?.message = nil
            self?.refresh()
        }
    }

    public func prepareToShow(page: SettingsPage?) {
        configuration.reload()
        configuration.prompts.reload()
        if let page { show(page) }
    }

    public func windowClosing() {
        commitInput()
        session.invalidate()
    }

    func show(_ page: SettingsPage, anchor: SettingsAnchor? = nil) {
        guard commitInput() else { return }
        if !query.isEmpty { cancelSearch() }
        message = nil
        if page != self.page { self.page = page }
        destination = anchor
        revealToken &+= 1
    }

    func refresh() {
        let updated = AppUILanguage.saved(in: preferences.defaults)
        if language != updated { language = updated }
        searchIndex = nil
        if !query.isEmpty { updateSearch(query) }
        else { objectWillChange.send() }
    }

    func edit(_ option: SettingOption, text: String, for target: AISettingsTarget) {
        guard target.page == page else { return }
        if let input = session.input, input.option != option { commitInput() }
        session.input = AISettingsSession.Input(target: target, option: option, text: text)
    }

    @discardableResult
    func commitInput() -> Bool {
        guard let input = session.input else { return true }
        session.input = nil
        guard preferences.value(input.target.providerOption) == input.target.preset.id else { return false }
        return apply(input.option, value: input.text)
    }

    @discardableResult
    func set(_ option: SettingOption, value: String, supportedReasoningEfforts: [String]? = nil) -> Bool {
        guard commitInput() else { return false }
        return apply(option, value: value, supportedReasoningEfforts: supportedReasoningEfforts)
    }

    private func apply(_ option: SettingOption, value: String, supportedReasoningEfforts: [String]? = nil) -> Bool {
        message = nil
        do {
            if option.usesNativeTool {
                try preferences.set(option, value: value, supportedReasoningEfforts: supportedReasoningEfforts)
                switch option {
                case .provider, .explanationProvider, .conversationProvider:
                    session.invalidate()
                case .conversationModel, .explanationModel, .explanationEffort, .conversationEffort:
                    let target = AISettingsTarget(page: option.page, preferences: preferences)
                    session.validation(for: target.preset).invalidate(clearModels: false)
                default: break
                }
                refresh()
            } else {
                try configuration.set(option, value: value)
            }
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    func reloadConfiguration() {
        message = nil
        configuration.reload()
        configuration.prompts.reload()
        if let window, configuration.diagnostic == nil {
            VellumToast.show(language.text(.configReloaded), kind: .success, in: window)
        }
    }

    func focusSearch() {
        guard let searchField, let window, window.attachedSheet == nil else { return }
        window.makeFirstResponder(searchField)
        searchField.selectText(nil)
    }

    func updateSearch(_ value: String) {
        query = value
        selectedResult = 0
        guard !value.isEmpty else { results = []; return }
        if searchIndex == nil { searchIndex = SettingsSearchIndex(preferences: preferences, language: language) }
        results = searchIndex?.matches(value) ?? []
    }

    func moveResult(by offset: Int) {
        guard !results.isEmpty else { return }
        selectedResult = max(0, min(results.count - 1, selectedResult + offset))
    }

    var selectedDestination: SettingsDestination? {
        results.indices.contains(selectedResult) ? results[selectedResult].id : nil
    }

    func openResult() {
        if let id = selectedDestination { show(id.page, anchor: id.anchor) }
    }

    func cancelSearch() {
        updateSearch("")
        if searchField?.currentEditor() != nil { window?.makeFirstResponder(nil) }
    }

    func dictionariesChanged(_ urls: [URL]) {
        AppPreferences.setDictionaryLocations(urls, in: preferences.defaults)
        DictionaryPopoverView.reusable = nil
        refresh()
    }
}
