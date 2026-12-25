import Foundation

@MainActor
final class SettingsPreferences {
    let defaults: UserDefaults
    weak var configuration: SettingsConfiguration?

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    private var defaultProviderID: String {
        AIProviderPreset.presets.first?.id ?? AIProviderPreset.customID
    }

    private func provider(_ profile: AIConfigurationProfile) -> AIProviderPreset {
        AIProviderPreset.preset(for: defaults.string(forKey: profile.providerIDKey) ?? defaultProviderID)
    }

    private var inheritedProviderID: String {
        let id = defaults.string(forKey: AISettingsKeys.providerID)
            ?? defaults.string(forKey: AISettingsKeys.conversationProviderID) ?? defaultProviderID
        return AIProviderPreset.preset(for: id).id
    }

    private func legacyModel(for providerID: String) -> String? {
        guard AIConfiguration.legacyOwner(defaults: defaults) == providerID else { return nil }
        return defaults.string(forKey: AISettingsKeys.model)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    // Model and reasoning settings belong to the provider selected for this specific profile.
    private func storage(_ option: SettingOption) -> (key: String, initial: String) {
        switch option {
        case .editor: return (AppPreferenceKeys.editor, ExternalEditor.system.rawValue)
        case .terminal: return (AppPreferenceKeys.terminal, ExternalTerminal.kitty.rawValue)
        case .theme: return (AppPreferenceKeys.theme, "default")
        case .language: return (AppPreferenceKeys.appLanguage, AppUILanguage.systemDefault() == .english ? "en" : "zh")
        case .restore: return (AppPreferenceKeys.restorePreviousTabs, "false")
        case .logContent: return (AppPreferenceKeys.logAIRequestContent, "false")
        case .openMode: return (AppPreferenceKeys.defaultPDFOpenMode, "current")
        case .zoom: return (AppPreferenceKeys.openFileZoomBehavior, "width")
        case .doubleClick: return (AppPreferenceKeys.doubleClickAction, DoubleClickActionPreference.none.rawValue)
        case .highlight: return (AppPreferenceKeys.defaultHighlightColor, HighlightColor.yellow.rawValue)
        case .dictionaryAutoplay: return (AppPreferenceKeys.dictionaryAutoPronunciationEnabled, "true")
        case .dictionaryAccent: return (AppPreferenceKeys.dictionaryPronunciationAccent, AIPronunciationAccentPreference.american.rawValue)
        case .aiAutoplay: return (AppPreferenceKeys.aiExplanationAutoPronunciationEnabled, "false")
        case .aiAccent: return (AppPreferenceKeys.aiExplanationAutoPronunciationAccent, AIPronunciationAccentPreference.american.rawValue)
        case .updates: return (AppPreferenceKeys.automaticallyCheckForUpdates, "true")
        case .provider: return (AISettingsKeys.providerSettingsSelectionID, inheritedProviderID)
        case .explanationProvider: return (AISettingsKeys.providerID, defaultProviderID)
        case .conversationProvider: return (AISettingsKeys.conversationProviderID, defaultProviderID)
        case .explanationLanguage: return (AIPromptProfile.explanation.targetLanguageKey, AIPromptSettings.defaultTargetLanguage)
        case .conversationLanguage: return (AIPromptProfile.conversation.targetLanguageKey, AIPromptSettings.defaultTargetLanguage)
        case .explanationModel, .conversationModel:
            let profile: AIConfigurationProfile = option == .explanationModel ? .explanation : .conversation
            let preset = provider(profile)
            return (profile.modelKey(for: preset.id), preset.defaultModel)
        case .explanationEffort, .conversationEffort:
            let profile: AIConfigurationProfile = option == .explanationEffort ? .explanation : .conversation
            return (profile.reasoningEffortKey(for: provider(profile).id), profile.defaultCodexReasoningEffort)
        }
    }

    func value(_ option: SettingOption) -> String {
        switch option {
        case .editor, .terminal, .theme:
            let field = storage(option)
            return defaults.string(forKey: field.key) ?? field.initial
        case .language: return AppUILanguage.saved(in: defaults) == .english ? "en" : "zh"
        case .restore: return String(AppPreferences.restoresPreviousTabs(in: defaults))
        case .logContent: return String(AppPreferences.logsAIRequestContent(in: defaults))
        case .openMode: return DefaultPDFOpenModePreference.saved(in: defaults) == .currentTab ? "current" : "newtab"
        case .zoom: return OpenFileZoomPreference.saved(in: defaults) == .fitWidth ? "width" : "page"
        case .doubleClick: return AppPreferences.doubleClickAction(in: defaults).rawValue
        case .highlight:
            let raw = defaults.string(forKey: AppPreferenceKeys.defaultHighlightColor) ?? ""
            return (HighlightColor(rawValue: raw) ?? .yellow).rawValue
        case .dictionaryAutoplay: return String(AppPreferences.automaticallyPronouncesDictionary(in: defaults))
        case .dictionaryAccent: return AppPreferences.dictionaryPronunciationAccent(in: defaults).rawValue
        case .aiAutoplay: return String(AppPreferences.automaticallyPronouncesAIExplanation(in: defaults))
        case .aiAccent: return AppPreferences.aiExplanationAutoPronunciationAccent(in: defaults).rawValue
        case .updates: return String(AppPreferences.automaticallyChecksForUpdates(in: defaults))
        case .provider:
            return AIProviderPreset.preset(for: defaults.string(forKey: AISettingsKeys.providerSettingsSelectionID) ?? inheritedProviderID).id
        case .explanationProvider: return provider(.explanation).id
        case .conversationProvider: return provider(.conversation).id
        case .explanationModel, .conversationModel:
            let field = storage(option)
            if let saved = defaults.string(forKey: field.key) {
                return saved.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if option == .explanationModel, let legacy = legacyModel(for: provider(.explanation).id) { return legacy }
            return field.initial
        case .explanationLanguage, .conversationLanguage, .explanationEffort, .conversationEffort:
            let field = storage(option)
            return defaults.string(forKey: field.key)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? field.initial
        }
    }

    func defaultValue(_ option: SettingOption) -> String { storage(option).initial }

    func isAvailable(_ option: SettingOption) -> Bool {
        switch option {
        case .explanationEffort: provider(.explanation).format.usesCodexExecutable
        case .conversationEffort: provider(.conversation).format.usesCodexExecutable
        default: true
        }
    }

    func set(_ option: SettingOption, value: String, supportedReasoningEfforts: [String]? = nil) throws {
        precondition(option.usesNativeTool)
        guard isAvailable(option) else { throw error(.settingRequiresCodex) }
        let candidate = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.contains(where: \.isNewline) else { throw error(.settingInvalidValue(option.rawValue)) }
        switch option {
        case .explanationModel, .conversationModel:
            if candidate.isEmpty && !provider(option == .explanationModel ? .explanation : .conversation).format.usesCodexExecutable {
                throw error(.aiMissingModel)
            }
        case .explanationLanguage, .conversationLanguage:
            guard !candidate.isEmpty else { throw error(.settingNeedsLanguage) }
        case .conversationEffort, .explanationEffort:
            let supported = supportedReasoningEfforts ?? Self.reasoningEfforts
            guard !candidate.isEmpty, supported.contains(candidate) else { throw error(.settingInvalidValue(option.rawValue)) }
        default:
            guard choices(option, language: .english).contains(where: { $0.value == candidate }) else {
                throw error(.settingInvalidValue(option.rawValue))
            }
        }
        // An explicit provider selection can pin an inherited value.
        switch option {
        case .provider, .explanationProvider, .conversationProvider: break
        default: guard candidate != self.value(option) else { return }
        }
        write(option, stored: candidate)
    }

    private func storedValue(_ option: SettingOption, _ candidate: String) -> Any {
        switch option {
        case .language: (candidate == "en" ? AppUILanguage.english : .chinese).rawValue
        case .openMode: (candidate == "current" ? DefaultPDFOpenModePreference.currentTab : .newTabs).rawValue
        case .zoom: (candidate == "width" ? OpenFileZoomPreference.fitWidth : .fitPage).rawValue
        default: option.isBoolean ? (candidate == "true") as Any : candidate
        }
    }

    /// A file is a complete snapshot. A UI edit without a file changes only the supplied values.
    func applyConfiguration(_ values: [SettingOption: String], resetOmitted: Bool = true) {
        var changedColor: String?
        for option in SettingsTemplate.options where resetOmitted || values[option] != nil {
            let field = storage(option)
            let candidate = values[option] ?? field.initial
            guard value(option) != candidate else { continue }
            defaults.set(storedValue(option, candidate), forKey: field.key)
            if option == .highlight { changedColor = candidate }
        }
        if let changedColor {
            NotificationCenter.default.post(name: VellumAppNotification.highlightColorPreferenceChanged,
                                            object: nil, userInfo: ["color": changedColor])
        }
    }

    private func write(_ option: SettingOption, stored: String) {
        let field = storage(option)
        if option == .explanationProvider || option == .conversationProvider {
            let profile: AIConfigurationProfile = option == .explanationProvider ? .explanation : .conversation
            let preset = AIProviderPreset.preset(for: stored)
            if profile == .explanation, defaults.string(forKey: AISettingsKeys.legacyKeyOwner) == nil,
               provider(profile).id != preset.id {
                // A global credential may be the only legacy value. Pin its original owner
                // before changing the ID, without even checking whether a credential exists.
                defaults.set(provider(profile).id, forKey: AISettingsKeys.legacyKeyOwner)
            }
            defaults.set(preset.format.rawValue, forKey: profile.providerFormatKey)
        }
        defaults.set(stored, forKey: field.key)
    }

    @discardableResult
    func moveDictionary(_ url: URL, by offset: Int) -> Bool {
        var locations = AppPreferences.dictionaryLocations(in: defaults)
        guard let index = locations.firstIndex(of: url), offset != 0,
              offset >= -index, offset < locations.count - index else { return false }
        locations.remove(at: index)
        locations.insert(url, at: index + offset)
        AppPreferences.setDictionaryLocations(locations, in: defaults)
        DictionaryPopoverView.reusable = nil
        return true
    }
}
