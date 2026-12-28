import Foundation

/// Retain token and line boundaries in the validated snapshot, not a reformatted copy.
struct SettingsSource {
    let text: String
    private(set) var values: [SettingOption: String] = [:]
    private(set) var bindings = ReaderKeyBindings()
    private var options: [SettingOption: Range<String.Index>] = [:]
    private var mappings: [String: (line: Range<String.Index>, target: Range<String.Index>)] = [:]

    @MainActor
    init(_ text: String, using preferences: SettingsPreferences) throws {
        self.text = text
        let language = AppUILanguage.saved(in: preferences.defaults)
        try Self.forEachEntry(in: text) { number, name, value, line in
            let token = String(value)
            if name == "map" {
                try bindings.add(token, line: number, language: language)
                let key = value.prefix { !$0.isWhitespace }
                let target = value[key.endIndex...].drop(while: \.isWhitespace)
                mappings[String(key)] = (line, target.startIndex..<target.endIndex)
                return
            }
            func failure(_ reason: AppText) -> SettingsIssue {
                SettingsIssue(line: number, message: language.text(.configLineError(number + 1, language.text(reason))))
            }
            guard let option = SettingOption(rawValue: String(name)) else { throw failure(.configUnknownKey) }
            guard values[option] == nil else { throw failure(.configDuplicate(option.rawValue)) }
            if let reason = Self.invalidValue(token, for: option, using: preferences, language: language) {
                throw failure(reason)
            }
            values[option] = token
            options[option] = value.startIndex..<value.endIndex
        }
    }

    @MainActor
    static func invalidValue(_ token: String, for option: SettingOption, using preferences: SettingsPreferences,
                             language: AppUILanguage) -> AppText? {
        guard option.filePreferenceKey != nil else { return .configUnknownKey }
        if option == .theme { return SettingsTheme.validName(token) ? nil : .configInvalidTheme }
        let choices = preferences.choices(option, language: language)
        guard !choices.contains(where: { $0.value == token }) else { return nil }
        let hints = choices.map { $0.configHint(for: option, language: language) }
        return .configExpected(option.rawValue, hints.joined(separator: ", "))
    }

    // Keep ranges in the original string, including a possible UTF-8 BOM. Walk
    // line by line so a mostly blank file doesn't allocate a table of substrings.
    static func forEachEntry(in text: String, visit: (Int, Substring, Substring, Range<String.Index>) throws -> Void) rethrows {
        var remaining = text.first == "\u{feff}" ? text.dropFirst() : text[...]
        var number = 0
        while !remaining.isEmpty {
            let line = remaining.prefix { !$0.isNewline }
            remaining = remaining[line.endIndex...].dropFirst()
            let content = line.drop(while: \.isWhitespace)
            if !content.isEmpty, content.first != "#" {
                let name = content.prefix { !$0.isWhitespace }
                var value = content[name.endIndex...].drop(while: \.isWhitespace)
                while value.last?.isWhitespace == true { value.removeLast() }
                try visit(number, name, value, line.startIndex..<remaining.startIndex)
            }
            number += 1
        }
    }

    func replacing(_ option: SettingOption, with value: String) -> String {
        if let range = options[option] { return text.replacingCharacters(in: range, with: value) }
        return Self.appending("\(option.rawValue) \(value)", to: text)
    }

    func replacingMapping(_ key: String, target: String?) -> String {
        if let range = mappings[key] {
            if let target { return text.replacingCharacters(in: range.target, with: target) }
            return text.replacingCharacters(in: range.line, with: "")
        }
        guard let target else { return text }
        return Self.appending("map \(key) \(target)", to: text)
    }

    static func appending(_ line: String, to text: String) -> String {
        let newline = text.first(where: \.isNewline).map(String.init) ?? "\n"
        let separator = text.isEmpty || text == "\u{feff}" || text.last?.isNewline == true ? "" : newline
        return text + separator + line + newline
    }
}

struct SettingsIssue: LocalizedError {
    var line: Int?
    let message: String
    var errorDescription: String? { message }
}
