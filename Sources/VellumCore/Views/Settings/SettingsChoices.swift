import Foundation

struct SettingsValueError: LocalizedError {
    let errorDescription: String?
}

extension SettingsPreferences {
    static let reasoningEfforts = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"]

    // The controls and configuration file share the same bilingual catalog.
    private struct Catalog {
        let editors: [SettingChoice]
        let terminals = ExternalTerminal.allCases.map { SettingChoice(value: $0.rawValue, title: $0.rawValue) }
        let themes: [SettingChoice]
        let booleans: [SettingChoice]
        let languages: [SettingChoice]
        let openModes: [SettingChoice]
        let zooms: [SettingChoice]
        let actions: [SettingChoice]
        let colors: [SettingChoice]
        let accents: [SettingChoice]
        let providers: [SettingChoice]
        let efforts: [SettingChoice]

        @MainActor
        init(_ language: AppUILanguage) {
            editors = ExternalEditor.allCases.map { editor in
                let name = switch editor {
                case .system: language.text(.configSystem)
                case .nvim: "Neovim"
                case .code: "VS Code"
                case .zed: "Zed"
                case .textedit: "TextEdit"
                }
                return SettingChoice(value: editor.rawValue, title: name)
            }
            themes = [SettingChoice(value: "default", title: language.text(.configDefault)),
                      SettingChoice(value: "custom", title: language.text(.themeCustom))]
            booleans = [SettingChoice(value: "false", title: language.text(.settingDisabled)),
                        SettingChoice(value: "true", title: language.text(.settingEnabled))]
            languages = AppUILanguage.allCases.map {
                SettingChoice(value: $0 == .english ? "en" : "zh", title: $0.displayName, storedValue: $0.rawValue)
            }
            openModes = PDFOpenMode.allCases.map {
                SettingChoice(value: $0 == .currentTab ? "current" : "newtab",
                              title: $0.title(language: language), storedValue: $0.rawValue)
            }
            zooms = OpenFileZoomPreference.allCases.map {
                SettingChoice(value: $0 == .fitWidth ? "width" : "page",
                              title: $0.title(language: language), storedValue: $0.rawValue)
            }
            actions = DoubleClickActionPreference.allCases.map {
                SettingChoice(value: $0.rawValue, title: $0.title(language: language))
            }
            colors = HighlightColor.allCases.map {
                SettingChoice(value: $0.rawValue, title: $0.helpText(language: language))
            }
            accents = PronunciationAccent.allCases.map {
                SettingChoice(value: $0.rawValue, title: $0.title(language: language))
            }
            providers = AIProviderPreset.presets.map {
                SettingChoice(value: $0.id, title: $0.id == AIProviderPreset.customID ? language.text(.settingCustomProvider) : $0.name)
            }
            efforts = SettingsPreferences.reasoningEfforts.map {
                SettingChoice(value: $0, title: language.text(.reasoningEffortValue($0)))
            }
        }
    }

    private static let english = Catalog(.english)
    private static let chinese = Catalog(.chinese)

    func choices(_ option: SettingOption, language: AppUILanguage) -> [SettingChoice] {
        let catalog = language == .english ? Self.english : Self.chinese
        switch option {
        case .editor: return catalog.editors
        case .terminal: return catalog.terminals
        case .theme: return catalog.themes
        case .restore, .logContent, .updates, .dictionaryAutoplay, .aiAutoplay: return catalog.booleans
        case .language: return catalog.languages
        case .openMode: return catalog.openModes
        case .zoom: return catalog.zooms
        case .doubleClick: return catalog.actions
        case .highlight: return catalog.colors
        case .dictionaryAccent, .aiAccent: return catalog.accents
        case .provider, .explanationProvider, .conversationProvider: return catalog.providers
        case .explanationEffort, .conversationEffort: return catalog.efforts
        case .explanationModel, .conversationModel, .explanationLanguage, .conversationLanguage: return []
        }
    }

    func display(_ option: SettingOption, language: AppUILanguage) -> String {
        let current = value(option)
        if current.isEmpty {
            let usesCodexDefault = (option == .conversationModel || option == .explanationModel)
                && option.profile.provider(in: defaults).format.usesCodexExecutable
            return language.text(usesCodexDefault ? .useCodexDefault : .notSet)
        }
        return choices(option, language: language).first { $0.value == current }?.title ?? current
    }

    func error(_ key: AppText) -> SettingsValueError {
        SettingsValueError(errorDescription: AppUILanguage.saved(in: defaults).text(key))
    }
}
