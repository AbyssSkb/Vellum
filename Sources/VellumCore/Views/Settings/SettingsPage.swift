import Foundation

public enum SettingsPage: String, CaseIterable, Identifiable, Sendable {
    case general, reading, appearance, shortcuts, dictionary, aiProviders, aiExplanation, aiConversation, advanced, about

    public var id: String { rawValue }

    static let sidebar: [Self] = [.general, .reading, .appearance, .shortcuts, .dictionary, .aiProviders, .advanced, .about]
    static let aiPages: [Self] = [.aiProviders, .aiExplanation, .aiConversation]

    var category: Self { Self.aiPages.contains(self) ? .aiProviders : self }

    func categoryTitle(_ language: AppUILanguage) -> String {
        category == .aiProviders ? language.text(.settingsAssistant) : title(language: language)
    }

    func title(language: AppUILanguage) -> String {
        let key: AppText = switch self {
        case .general: .general
        case .reading: .reading
        case .appearance: .settingsAppearance
        case .shortcuts: .shortcuts
        case .dictionary: .dictionaryTitle
        case .aiProviders: .aiProviders
        case .aiExplanation: .aiExplanation
        case .aiConversation: .aiConversation
        case .advanced: .settingsAdvanced
        case .about: .aboutVellum
        }
        return language.text(key)
    }

    var systemImage: String {
        switch self {
        case .general: "gearshape"
        case .reading: "book"
        case .appearance: "circle.lefthalf.filled"
        case .shortcuts: "keyboard"
        case .dictionary: "character.book.closed"
        case .aiProviders, .aiExplanation, .aiConversation: "sparkles"
        case .advanced: "slider.horizontal.3"
        case .about: "info.circle"
        }
    }

    func summary(_ language: AppUILanguage) -> String {
        switch self {
        case .general: language.text(.generalHeaderSubtitle)
        case .reading: language.text(.readingHeaderSubtitle)
        case .appearance: language.text(.appearanceHeaderSubtitle)
        case .dictionary: language.text(.dictionaryHeaderSubtitle)
        case .aiProviders, .aiExplanation, .aiConversation: language.text(.aiHeaderSubtitle)
        case .shortcuts: language.text(.shortcutsHeaderSubtitle)
        case .advanced: language.text(.advancedHeaderSubtitle)
        case .about: language.text(.aboutAndUpdates)
        }
    }
}

enum SettingsAnchor: Hashable {
    case option(SettingOption), ai(SettingsAIDetail), shortcuts(ShortcutGroup.Context)
    case shortcut(ShortcutGroup.Context, String)
    case palette, mappings, dictionaries, files, prompts, logs, checkUpdates, releaseNotes
}

struct SettingsDestination: Hashable {
    let page: SettingsPage
    let anchor: SettingsAnchor?
}
