import Foundation

@MainActor
struct SettingsPreferences {
    let defaults: UserDefaults

    init(defaults: UserDefaults) {
        AppPreferences.importPreviousSettings(in: defaults)
        self.defaults = defaults
    }

    func value(_ option: SettingOption) -> String {
        switch option {
        case .editor: return defaults.string(forKey: AppPreferenceKeys.editor) ?? ExternalEditor.system.rawValue
        case .terminal: return defaults.string(forKey: AppPreferenceKeys.terminal) ?? ExternalTerminal.kitty.rawValue
        case .theme: return defaults.string(forKey: AppPreferenceKeys.theme) ?? "default"
        case .language: return token(option, for: AppUILanguage.saved(in: defaults).rawValue)
        case .restore: return String(AppPreferences.restoresPreviousTabs(in: defaults))
        case .logContent: return String(AppPreferences.logsAIRequestContent(in: defaults))
        case .openMode: return token(option, for: AppPreferences.defaultPDFOpenMode(in: defaults).rawValue)
        case .zoom: return token(option, for: AppPreferences.openFileZoomBehavior(in: defaults).rawValue)
        case .doubleClick: return AppPreferences.doubleClickAction(in: defaults).rawValue
        case .highlight: return AppPreferences.highlightColor(in: defaults).rawValue
        case .dictionaryAutoplay: return String(AppPreferences.automaticallyPronouncesDictionary(in: defaults))
        case .dictionaryAccent: return AppPreferences.dictionaryPronunciationAccent(in: defaults).rawValue
        case .aiAutoplay: return String(AppPreferences.automaticallyPronouncesAIExplanation(in: defaults))
        case .aiAccent: return AppPreferences.aiExplanationAutoPronunciationAccent(in: defaults).rawValue
        case .updates: return String(AppPreferences.automaticallyChecksForUpdates(in: defaults))
        case .provider:
            let id = defaults.string(forKey: AISettingsKeys.providerSettingsSelectionID)
                ?? defaults.string(forKey: AISettingsKeys.providerID)
                ?? defaults.string(forKey: AISettingsKeys.conversationProviderID) ?? AIProviderPreset.defaultID
            return AIProviderPreset.preset(for: id).id
        case .explanationProvider, .conversationProvider:
            return option.profile.provider(in: defaults).id
        case .explanationModel, .conversationModel:
            return option.profile.model(in: defaults)
        case .explanationEffort, .conversationEffort:
            return option.profile.reasoningEffort(in: defaults) ?? option.profile.defaultCodexReasoningEffort
        case .explanationLanguage, .conversationLanguage:
            return defaults.string(forKey: option.promptProfile.targetLanguageKey)?
                .trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? AIPromptSettings.defaultTargetLanguage
        }
    }

    private func token(_ option: SettingOption, for stored: String) -> String {
        choices(option, language: .english).first { $0.storedValue == stored }?.value ?? stored
    }

    func isAvailable(_ option: SettingOption) -> Bool {
        switch option {
        case .explanationEffort, .conversationEffort: option.profile.provider(in: defaults).format.usesCodexExecutable
        default: true
        }
    }

    func set(_ option: SettingOption, value: String, supportedReasoningEfforts: [String]? = nil) throws {
        guard isAvailable(option) else { throw error(.settingRequiresCodex) }
        let candidate = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.contains(where: \.isNewline) else { throw error(.settingInvalidValue(option.rawValue)) }
        let key: String
        switch option {
        case .explanationModel, .conversationModel:
            let preset = option.profile.provider(in: defaults)
            if candidate.isEmpty && !preset.format.usesCodexExecutable { throw error(.aiMissingModel) }
            key = option.profile.modelKey(for: preset.id)
        case .explanationLanguage, .conversationLanguage:
            guard !candidate.isEmpty else { throw error(.settingNeedsLanguage) }
            key = option.promptProfile.targetLanguageKey
        case .conversationEffort, .explanationEffort:
            let supported = supportedReasoningEfforts ?? Self.reasoningEfforts
            guard !candidate.isEmpty, supported.contains(candidate) else { throw error(.settingInvalidValue(option.rawValue)) }
            key = option.profile.reasoningEffortKey(for: option.profile.provider(in: defaults).id)
        case .provider, .explanationProvider, .conversationProvider:
            guard let preset = AIProviderPreset.presets.first(where: { $0.id == candidate }) else {
                throw error(.settingInvalidValue(option.rawValue))
            }
            // An explicit selection pins the inherited value, even when it is already displayed.
            if option == .provider {
                defaults.set(preset.id, forKey: AISettingsKeys.providerSettingsSelectionID)
            } else {
                option.profile.selectProvider(preset, in: defaults)
            }
            return
        default:
            throw error(.settingInvalidValue(option.rawValue))
        }
        if candidate != self.value(option) { defaults.set(candidate, forKey: key) }
    }

    /// A file is a complete snapshot. Removing a token restores the same default
    /// used by the reader, rather than storing a second copy of that default.
    func applyConfiguration(_ values: [SettingOption: String], resetOmitted: Bool) -> Set<SettingOption> {
        var changed = Set<SettingOption>()
        for option in SettingOption.allCases {
            guard let key = option.filePreferenceKey else { continue }
            if let candidate = values[option] {
                guard value(option) != candidate else { continue }
                if option.isBoolean {
                    defaults.set(candidate == "true", forKey: key)
                } else {
                    let stored = choices(option, language: .english).first { $0.value == candidate }?.storedValue ?? candidate
                    defaults.set(stored, forKey: key)
                }
            } else {
                guard resetOmitted, defaults.object(forKey: key) != nil else { continue }
                defaults.removeObject(forKey: key)
            }
            changed.insert(option)
        }
        return changed
    }
}

extension SettingOption {
    var profile: AIConfigurationProfile { page == .aiConversation ? .conversation : .explanation }
    fileprivate var promptProfile: AIPromptProfile { page == .aiConversation ? .conversation : .explanation }
}
