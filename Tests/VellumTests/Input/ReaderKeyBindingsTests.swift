import Testing
@testable import VellumCore

@Suite("Reader key bindings")
struct ReaderKeyBindingsTests {
    @Test
    func sourceKeysAreCaseSensitiveAndDuplicatesKeepTheOriginalMapping() throws {
        var bindings = ReaderKeyBindings()
        try bindings.add("q\tx", line: 0, language: .english)
        try bindings.add("Q gT", line: 1, language: .english)
        try bindings.add("; none", line: 2, language: .english)
        try bindings.add("é 0", line: 3, language: .english)
        do {
            try bindings.add("q G", line: 4, language: .chinese)
            Issue.record("A second binding for q must be rejected")
        } catch let issue as SettingsIssue {
            #expect(issue.line == 4)
            let reason = AppUILanguage.chinese.text(.configDuplicate("map q"))
            #expect(issue.message == AppUILanguage.chinese.text(.configLineError(5, reason)))
        }
        #expect(bindings.mappings == ["q": "x", "Q": "gT", ";": "none", "é": "0"])
    }

    @Test(arguments: [
        "", "q", "q x y", "qq x", "cmd+q x", "0 x", "9 x", "３ x", "\u{1b} x", "\u{f700} x", "\u{200b} x",
        "q 4", "q P", "q S", "q q", "q gx", "q ggn", "q :quit", "q ⌘o", "q \u{1b}", "q Tab"
    ])
    func unsupportedKeysAndArbitraryCommandsAreRejected(value: String) throws {
        var bindings = ReaderKeyBindings()
        do {
            try bindings.add(value, line: 2, language: .english)
            Issue.record("Unexpected mapping: \(value)")
        } catch let issue as SettingsIssue {
            #expect(issue.line == 2)
            let reason = AppUILanguage.english.text(.configInvalidMap)
            #expect(issue.message == AppUILanguage.english.text(.configLineError(3, reason)))
        }
        #expect(bindings.mappings.isEmpty)
    }
}
