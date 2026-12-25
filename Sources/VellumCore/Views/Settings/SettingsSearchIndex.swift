import Foundation

/// Index localized public labels, never arbitrary user values, private file paths,
/// connection details, prompts or log entries. Matching never runs the selected action.
struct SettingsSearchIndex {
    struct Result: Identifiable {
        let id: SettingsDestination
        let title: String
        let subtitle: String
    }

    private struct Entry {
        let result: Result
        let names: [String]
        let terms: String
        let shortcut: ShortcutItem?
    }
    private let entries: [Entry]

    @MainActor
    init(preferences: SettingsPreferences, language: AppUILanguage, bundle: Bundle = .main) {
        let languages = [language, language == .english ? AppUILanguage.chinese : .english]
        var entries: [Entry] = []
        func add(_ page: SettingsPage, _ anchor: SettingsAnchor?, names: [String],
                 terms: [String] = [], shortcut: ShortcutItem? = nil, subtitle: String? = nil) {
            let result = Result(id: SettingsDestination(page: page, anchor: anchor), title: names[0],
                                subtitle: subtitle ?? (anchor == nil ? "" : page.title(language: language)))
            entries.append(Entry(result: result, names: names.map { $0.lowercased() },
                                 terms: terms.joined(separator: " ").lowercased(), shortcut: shortcut))
        }
        func action(_ page: SettingsPage, _ anchor: SettingsAnchor, _ title: AppText, _ other: [AppText] = []) {
            add(page, anchor, names: languages.map { $0.text(title) },
                terms: languages.flatMap { language in other.map { language.text($0) } })
        }
        for page in SettingsPage.allCases {
            var names = languages.map { page.categoryTitle($0) }
            if SettingsPage.aiPages.contains(page) {
                names = languages.map { page.title(language: $0) } + (page == .aiProviders ? names : [])
            }
            add(page, nil, names: names)
        }
        for option in SettingOption.allCases where preferences.isAvailable(option) {
            let names = languages.map { option.title($0) } + [option.rawValue]
            var terms = languages.map { option.subtitle($0) }
            for locale in languages where !option.isBoolean {
                for choice in preferences.choices(option, language: locale) {
                    terms.append(choice.title)
                    if locale == .english { terms.append(choice.value) }
                }
            }
            add(option.page, .option(option), names: names, terms: terms)
        }
        add(.appearance, .palette, names: languages.map { $0.text(.themeColors) },
            terms: languages.flatMap { language in SettingsTheme.Key.allCases.map { language.paletteName($0) } })
        action(.dictionary, .dictionaries, .dictionaryFile, [.dictionaryAdd, .dictionaryRemove, .dictionaryPasscode,
                                                             .dictionaryMoveUp, .dictionaryMoveDown, .dictionaryFileSubtitle])
        action(.advanced, .files, .configFiles, [.configEdit, .configReload, .configReveal, .configEditTheme, .configFileHint])
        action(.advanced, .prompts, .promptFiles, [.aiPromptTitle, .configExternal])
        action(.advanced, .logs, .aiRequestLogs, [.openLog, .clearLog, .aiRequestLogsSubtitle])
        action(.about, .checkUpdates, .checkForUpdatesMenu, [.checkNow, .updates])
        let notes = AppBundledReleaseNotes.sections(bundle: bundle)
        add(.about, .releaseNotes, names: languages.map { $0.text(.currentReleaseNotes) }, terms: notes.flatMap(\.notes))
        for page in SettingsPage.aiPages {
            let target = AISettingsTarget(page: page, preferences: preferences)
            let fields: [SettingsAIDetail] = page == .aiProviders ? [.address, .credential] : [.prompt]
            for field in fields + [.test, .models, .diagnostics] {
                add(page, .ai(field), names: languages.map { target.title(for: field, language: $0) })
            }
        }
        let bindings = preferences.configuration?.keyBindings ?? ReaderKeyBindings()
        add(.shortcuts, .mappings, names: languages.map { $0.text(.configMappings) },
            terms: bindings.mappings.map { "map \($0.key) \($0.value)" })
        let groups = languages.map { ShortcutCatalog.groups(language: $0, bindings: bindings) }
        for (primary, alternate) in zip(groups[0], groups[1]) {
            add(.shortcuts, .shortcuts(primary.id), names: [primary.title, alternate.title])
            for (item, translation) in zip(primary.items, alternate.items) {
                let keys = item.keys.map { ShortcutKeyCaps.label($0, language: language) }
                var details = [item.action, translation.action, item.context ?? "", translation.context ?? ""]
                for key in item.keys where key.contains(" ") {
                    details.append(key)
                    details.append(ShortcutKeyCaps.label(key, language: .chinese))
                }
                add(.shortcuts, .shortcut(primary.id, item.id), names: [item.action],
                    terms: details, shortcut: item, subtitle: primary.title + " · " + keys.joined(separator: "  "))
            }
        }
        self.entries = entries
    }

    func matches(_ query: String) -> [Result] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return [] }
        let term = key.lowercased()
        var exact: [Result] = [], names: [Result] = [], details: [Result] = []
        for entry in entries {
            if let shortcut = entry.shortcut {
                if shortcut.matchesKey(key) { exact.append(entry.result) }
                else if entry.terms.contains(term) { details.append(entry.result) }
            } else if entry.names.contains(term) {
                exact.append(entry.result)
            } else if entry.names.contains(where: { $0.contains(term) }) {
                names.append(entry.result)
            } else if entry.terms.contains(term) {
                details.append(entry.result)
            }
        }
        return exact + names + details
    }
}
