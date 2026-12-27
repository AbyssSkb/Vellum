struct ReaderKeyBindings: Equatable, Sendable {
    static let disabled = "none"
    private(set) var mappings: [String: String] = [:]

    mutating func add(_ value: String, line: Int, language: AppUILanguage) throws {
        func failure(_ reason: AppText) -> SettingsIssue {
            SettingsIssue(line: line, message: language.text(.configLineError(line + 1, language.text(reason))))
        }

        let parts = value.split(maxSplits: 2, whereSeparator: \.isWhitespace)
        guard parts.count == 2, parts[0].unicodeScalars.count == 1,
              let character = parts[0].first, !character.isNumber,
              character.isLetter || character.isPunctuation || character.isSymbol,
              let scalar = parts[0].unicodeScalars.first, !scalar.properties.isDefaultIgnorableCodePoint else {
            throw failure(.configInvalidMap)
        }
        let source = String(parts[0]), target = String(parts[1])
        guard mappings[source] == nil else { throw failure(.configDuplicate("map \(source)")) }
        guard target == Self.disabled || Self.sequenceCommand(for: target) != nil || Self.isReaderKey(target) else {
            throw failure(.configInvalidMap)
        }
        mappings[source] = target
    }

    static func sequenceCommand(for target: String) -> VimCommand? {
        if target.utf8.count == 3, target.hasPrefix("vi") {
            return VimKeyMap.innerObject(for: String(target.dropFirst(2)))
        }
        guard target.utf8.count == 2, target.first == "g" else { return nil }
        return VimKeyMap.gCommand(for: String(target.dropFirst()))
    }

    private static func isReaderKey(_ key: String) -> Bool {
        guard key.utf8.count == 1, !("1"..."9").contains(key) else { return false }
        return VimKeyMap.isHandledKey(key, hasNavigableTextSelection: true, hasTextActionTarget: true)
    }
}
