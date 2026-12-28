import Foundation

@MainActor
struct SettingsTemplate {
    let preferences: SettingsPreferences
    private static let groups: [SettingsPage] = [.general, .reading, .appearance, .dictionary, .aiExplanation, .advanced, .about]
    static let options = SettingOption.allCases.filter { $0.filePreferenceKey != nil }

    func make(bindings: ReaderKeyBindings) -> String {
        let language = AppUILanguage.saved(in: preferences.defaults)
        var lines = ["# vim: set filetype=conf foldmethod=marker:", "# " + language.text(.configEditorHint)]
        for group in Self.groups {
            lines += ["", heading(group, language)]
            for option in Self.options where option.page == group {
                lines.append("")
                lines += comments(option, language)
                let name = option.rawValue.padding(toLength: 16, withPad: " ", startingAt: 0)
                lines.append(name + preferences.value(option))
            }
            lines += ["", "#: }}}"]
        }
        lines += ["", "#: " + language.text(.configMappings) + " {{{", "",
                  "# " + language.text(.configMapHint), "# map q x", "# map W gg", "# map Z none"]
        for (key, target) in bindings.mappings.sorted(by: { $0.key < $1.key }) {
            lines.append("map \(key) \(target)")
        }
        lines += ["", "#: }}}"]
        return lines.joined(separator: "\n") + "\n"
    }

    private func heading(_ group: SettingsPage, _ language: AppUILanguage) -> String {
        "#: " + group.title(language: language) + " {{{"
    }

    private func comments(_ option: SettingOption, _ language: AppUILanguage) -> [String] {
        var lines = ["# " + option.title(language)]
        if option == .theme {
            lines.append("# " + language.text(.configThemeHint))
        } else if option == .logContent || option == .updates {
            lines.append("# " + option.subtitle(language))
        }
        let choices = preferences.choices(option, language: language).map { $0.configHint(for: option, language: language) }
        lines.append("# " + choices.joined(separator: "    "))
        return lines
    }
}

extension SettingChoice {
    func configHint(for option: SettingOption, language: AppUILanguage) -> String {
        if option == .doubleClick, value == "ai" { return value + " " + language.text(.aiExplanation) }
        if option == .highlight, language == .english { return value }
        return value.caseInsensitiveCompare(title) == .orderedSame ? value : value + " " + title
    }
}
