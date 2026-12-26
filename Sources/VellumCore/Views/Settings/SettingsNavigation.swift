import AppKit
import Combine

@MainActor
public final class SettingsNavigation: ObservableObject {
    let configuration: SettingsConfiguration
    var preferences: SettingsPreferences { configuration.preferences }
    let session = AISettingsSession()
    weak var searchField: ListSearchTextField?
    var window: NSWindow? { configuration.settingsWindow }
    @Published private(set) var language: AppUILanguage
    @Published private(set) var page = SettingsPage.general
    @Published private(set) var destination: SettingsAnchor?
    @Published private(set) var revealToken = 0
    @Published private(set) var query = ""
    @Published private(set) var results: [SettingsSearchIndex.Result] = []
    @Published private(set) var selectedResult = 0
    private var searchIndex: SettingsSearchIndex?
    private var changes: AnyCancellable?

    public convenience init() { self.init(configuration: .shared) }

    init(configuration: SettingsConfiguration) {
        self.configuration = configuration
        language = AppUILanguage.saved(in: configuration.preferences.defaults)
        changes = configuration.changes.sink { [weak self] in self?.refresh() }
    }

    public func prepareToShow(page: SettingsPage?) {
        configuration.reload()
        configuration.prompts.reload()
        if let page { show(page) }
    }

    public func windowClosing() {
        commitInput()
        session.invalidate()
        configuration.settingsWindow = nil
    }

    func show(_ page: SettingsPage, anchor: SettingsAnchor? = nil) {
        if !commitInput() { session.input = nil }
        if !query.isEmpty { cancelSearch() }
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
        if let input = session.input {
            // Return can write the submitted string back through the field binding.
            if input.option == option, input.target.preset.id == target.preset.id, input.text == text { return }
            if input.option != option { commitInput() }
        }
        session.input = AISettingsSession.Input(target: target, option: option, text: text)
    }

    @discardableResult
    func commitInput() -> Bool {
        guard let input = session.input else { return true }
        guard preferences.value(input.target.providerOption) == input.target.preset.id else {
            session.input = nil
            return false
        }
        guard input.issue == nil else { return false }
        do {
            try apply(input.option, value: input.text)
            return true
        } catch {
            session.input?.issue = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func set(_ option: SettingOption, value: String, supportedReasoningEfforts: [String]? = nil) -> Bool {
        if session.input?.option != option, session.input?.issue == nil { commitInput() }
        return perform { try apply(option, value: value, supportedReasoningEfforts: supportedReasoningEfforts) }
    }

    func apply(_ option: SettingOption, value: String, supportedReasoningEfforts: [String]? = nil) throws {
        guard option.usesNativeTool else {
            try configuration.set(option, value: value)
            return
        }
        try preferences.set(option, value: value, supportedReasoningEfforts: supportedReasoningEfforts)
        if session.input?.option == option { session.input = nil }
        switch option {
        case .provider, .explanationProvider, .conversationProvider:
            session.invalidate()
        case .conversationModel, .explanationModel, .explanationEffort, .conversationEffort:
            let target = AISettingsTarget(page: option.page, preferences: preferences)
            session.validation(for: target.preset).invalidate(clearModels: false)
        default: break
        }
        refresh()
    }

    @discardableResult
    func perform(_ operation: () throws -> Void) -> Bool {
        do {
            try operation()
            return true
        } catch {
            let reason = error.localizedDescription
            if reason != configuration.diagnostic {
                VellumToast.show(reason, kind: .error, in: window)
            }
            return false
        }
    }

    func editFile(_ prepare: () throws -> URL) {
        perform { open(try prepare(), using: configuration.editor) }
    }

    private func open(_ url: URL, using editor: ExternalEditor) {
        guard let window else { return }
        let terminal = configuration.terminal
        let language = language
        Task { [weak self, weak window] in
            do {
                try await ExternalEditorService.open(url, editor: editor, terminal: terminal, language: language)
            } catch {
                guard let self, let window, window === self.window else { return }
                // The system handler already tries TextEdit. Other editors can offer it
                // explicitly without interrupting the user or changing their preference.
                if editor == .system || editor == .textedit {
                    VellumToast.show(error.localizedDescription, kind: .error, in: window)
                } else {
                    VellumToast.show(error.localizedDescription, kind: .error, in: window,
                                     actionTitle: self.language.text(.configOpenTextEdit)) { [weak self] in
                        self?.open(url, using: .textedit)
                    }
                }
            }
        }
    }

    func reloadConfiguration() {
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
