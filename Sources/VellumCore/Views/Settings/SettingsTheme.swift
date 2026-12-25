@preconcurrency import AppKit

struct SettingsTheme: Equatable, Sendable {
    // Keep the file format, template order and fallback colors together. PDF
    // annotation colors deliberately have no entry in the editable palette.
    enum Key: Int, CaseIterable {
        case background, backgroundDeep, panel, panelElevated, selection, border, foreground, muted, blue

        var definition: (name: String, rgb: Int) {
            switch self {
            case .background: ("background", 0x141820)
            case .backgroundDeep: ("backgroundDeep", 0x0E1015)
            case .panel: ("panel", 0x1D222C)
            case .panelElevated: ("panelElevated", 0x262D38)
            case .selection: ("selection", 0x232B36)
            case .border: ("border", 0x303743)
            case .foreground: ("foreground", 0xE5E8EF)
            case .muted: ("muted", 0xA1AAB9)
            case .blue: ("blue", 0xA3AEC4)
            }
        }
    }

    static let standard = SettingsTheme(colors: Key.allCases.map { VellumColors.color($0.definition.rgb) })
    private var colors: [NSColor]

    subscript(_ key: Key) -> NSColor { colors[key.rawValue] }

    static var template: String {
        Key.allCases.map { key in
            let (name, rgb) = key.definition
            return name + String(format: " #%06X\n", rgb)
        }.joined()
    }

    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 64 && name.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_")
        }
    }

    static func parse(_ text: String, language: AppUILanguage) throws -> SettingsTheme {
        try Document(text, language: language).theme
    }

    struct Document {
        let text: String
        private(set) var theme = SettingsTheme.standard
        private var ranges: [Key: Range<String.Index>] = [:]

        init(_ text: String, language: AppUILanguage) throws {
            self.text = text
            try SettingsSource.forEachEntry(in: text) { index, name, value, _ in
                func failure(_ reason: AppText) -> SettingsIssue {
                    SettingsIssue(line: index, message: language.text(.configLineError(index + 1, language.text(reason))))
                }
                guard let key = Key.allCases.first(where: { $0.definition.name == name }) else {
                    throw failure(.themeUnknownColor(Key.allCases.map { $0.definition.name }.joined(separator: ", ")))
                }
                guard ranges[key] == nil else { throw failure(.configDuplicate(key.definition.name)) }
                let hex = value.dropFirst()
                guard value.first == "#", hex.utf8.count == 6, hex.allSatisfy(\.isHexDigit),
                      let rgb = Int(hex, radix: 16) else {
                    throw failure(.themeExpectedColor(key.definition.name))
                }
                theme.colors[key.rawValue] = VellumColors.color(rgb)
                ranges[key] = value.startIndex..<value.endIndex
            }
        }

        func replacing(_ key: Key, with hex: String) -> String {
            if let range = ranges[key] { return text.replacingCharacters(in: range, with: hex) }
            return SettingsSource.appending("\(key.definition.name) \(hex)", to: text)
        }

        func resettingColors() -> String {
            // Omitted keys already inherit the standard palette.
            var result = ""
            result.reserveCapacity(text.utf8.count)
            var start = text.startIndex
            for (key, range) in ranges.sorted(by: { $0.value.lowerBound < $1.value.lowerBound }) {
                result += text[start..<range.lowerBound]
                result += String(format: "#%06X", key.definition.rgb)
                start = range.upperBound
            }
            result += text[start...]
            return result
        }
    }

    @MainActor
    func apply() {
        VellumColors.apply(self)
    }
}
