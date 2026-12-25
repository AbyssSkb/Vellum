enum SettingOption: String, CaseIterable, Hashable, Identifiable, Sendable {
    case editor, terminal, theme, language, restore
    case logContent = "logcontent"
    case openMode = "openmode"
    case zoom
    case doubleClick = "doubleclick"
    case highlight
    case dictionaryAutoplay = "dict.autoplay"
    case dictionaryAccent = "dict.accent"
    case aiAutoplay = "ai.autoplay"
    case aiAccent = "ai.accent"
    case updates
    case provider = "ai.provider"
    case explanationProvider = "explain.provider"
    case conversationProvider = "chat.provider"
    case explanationModel = "explain.model"
    case conversationModel = "chat.model"
    case explanationLanguage = "explain.language"
    case conversationLanguage = "chat.language"
    case explanationEffort = "explain.reasoning"
    case conversationEffort = "chat.reasoning"

    var id: Self { self }

    var page: SettingsPage {
        switch self {
        case .language, .restore: .general
        case .theme: .appearance
        case .editor, .terminal, .logContent: .advanced
        case .openMode, .zoom, .doubleClick, .highlight: .reading
        case .dictionaryAutoplay, .dictionaryAccent: .dictionary
        case .provider: .aiProviders
        case .aiAutoplay, .aiAccent, .explanationProvider, .explanationModel, .explanationLanguage, .explanationEffort:
            .aiExplanation
        case .conversationProvider, .conversationModel, .conversationLanguage, .conversationEffort: .aiConversation
        case .updates: .about
        }
    }

    var isBoolean: Bool {
        switch self {
        case .restore, .logContent, .dictionaryAutoplay, .aiAutoplay, .updates: true
        default: false
        }
    }

    var usesNativeTool: Bool {
        switch self {
        case .provider, .explanationProvider, .conversationProvider, .explanationModel, .conversationModel,
             .explanationLanguage, .conversationLanguage, .explanationEffort, .conversationEffort: true
        default: false
        }
    }

    func title(_ language: AppUILanguage) -> String {
        let key: AppText = switch self {
        case .editor: .configEditor
        case .terminal: .configTerminal
        case .theme: .configTheme
        case .language: .appLanguage
        case .restore: .restorePreviousTabs
        case .logContent: .logAIRequestContent
        case .openMode: .defaultOpenMode
        case .zoom: .openFileZoom
        case .doubleClick: .doubleClickAction
        case .highlight: .defaultHighlight
        case .dictionaryAutoplay: .dictionaryAutoPronunciation
        case .dictionaryAccent: .dictionaryPronunciationAccent
        case .aiAutoplay: .aiExplanationAutoPronunciation
        case .aiAccent: .aiExplanationPronunciationAccent
        case .updates: .automaticallyCheck
        case .provider, .explanationProvider, .conversationProvider: .provider
        case .explanationModel, .conversationModel: .model
        case .explanationLanguage, .conversationLanguage: .promptTargetLanguage
        case .explanationEffort, .conversationEffort: .reasoningDepth
        }
        return language.text(key)
    }

    func subtitle(_ language: AppUILanguage) -> String {
        switch self {
        case .theme: language.text(.themeChoiceHint)
        case .zoom: language.text(.openFileZoomSubtitle)
        case .restore: language.text(.restorePreviousTabsSubtitle)
        case .logContent: language.text(.logAIRequestContentSubtitle)
        case .openMode: language.text(.defaultOpenModeSubtitle)
        case .highlight: language.text(.defaultHighlightSubtitle)
        case .dictionaryAutoplay: language.text(.dictionaryAutoPronunciationSubtitle)
        case .aiAutoplay: language.text(.aiExplanationAutoPronunciationSubtitle)
        case .aiAccent: language.text(.settingAccentUsage)
        case .updates: language.text(.automaticallyCheckSubtitle)
        case .provider: language.text(.settingProviderUsage)
        default: ""
        }
    }
}

struct SettingChoice: Equatable, Sendable {
    let value: String
    let title: String
}
