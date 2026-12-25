import Foundation
import Testing
@testable import VellumCore

@Suite("Prompt Markdown files")
@MainActor
struct SettingsPromptFileTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    private var explanation: URL { root.appendingPathComponent("prompts/explanation.md", isDirectory: false) }
    private var conversation: URL { root.appendingPathComponent("prompts/conversation.md", isDirectory: false) }

    private func cleanup(_ test: TestPreferences) {
        try? FileManager.default.removeItem(at: root)
        test.cleanup()
    }

    @Test
    func firstOpenMigratesOnlyTheChosenTemplateWithoutRenderingOrExportingOtherPreferences() throws {
        let test = try TestPreferences()
        defer { cleanup(test) }
        let legacy = "  Explain {{selectedText}} in {{targetLanguage}}.\r\n"
        let defaults = test.defaults
        defaults.set(legacy, forKey: AIPromptProfile.explanation.promptTemplateKey)
        defaults.set("Italian", forKey: AIPromptProfile.explanation.targetLanguageKey)
        defaults.set("private-key", forKey: AISettingsKeys.apiKey)
        let prompts = SettingsPrompts(directory: root, defaults: defaults)
        prompts.reload()
        #expect(prompts.issue == nil)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        #expect(defaults.string(forKey: AIPromptProfile.explanation.promptTemplateKey) == legacy)

        #expect(try prompts.prepareForEditing(.explanation) == explanation)
        #expect(try Data(contentsOf: explanation) == Data(legacy.utf8))
        #expect(!FileManager.default.fileExists(atPath: conversation.path))
        #expect(try prompts.prepareForEditing(.conversation) == conversation)
        #expect(try String(contentsOf: conversation, encoding: .utf8) == AIPromptProfile.conversation.defaultTemplate)
        #expect(AIPromptSettings.current(defaults: defaults).targetLanguage == "Italian")
    }

    @Test
    func inAppEditsSaveOnlyTheRawTemplateAndRejectInvalidDraftsBeforeWriting() throws {
        let test = try TestPreferences()
        defer { cleanup(test) }
        let defaults = test.defaults
        defaults.set("Italian", forKey: AIPromptProfile.conversation.targetLanguageKey)
        defaults.set("private-key", forKey: AISettingsKeys.apiKey)
        let prompts = SettingsPrompts(directory: root, defaults: defaults)
        let text = "  {{targetLanguage}} · {{selectedText}}\r\n"
        var changes = 0
        prompts.onChange = { changes += 1 }
        try prompts.save(text, for: .conversation, replacing: nil)
        #expect(try Data(contentsOf: conversation) == Data(text.utf8))
        #expect(!FileManager.default.fileExists(atPath: explanation.path))
        let active = AIPromptSettings.current(profile: .conversation, defaults: defaults)
        #expect(AISettingsPromptPreview.render(active, profile: .conversation) == "Italian · refraction")
        for invalid in [" \n\u{feff}", "private-draft\0text"] {
            #expect(throws: SettingsIssue.self) { try prompts.save(invalid, for: .conversation, replacing: text) }
        }
        prompts.reload()
        #expect(changes == 1)
        #expect(prompts.issue == nil)
        #expect(try Data(contentsOf: conversation) == Data(text.utf8))
        #expect(AIPromptSettings.current(profile: .conversation, defaults: defaults) == active)
    }

    @Test
    func savingADraftProtectsConcurrentCreationUnicodeEditsAndDeletion() throws {
        let test = try TestPreferences()
        defer { cleanup(test) }
        let prompts = SettingsPrompts(directory: root, defaults: test.defaults)
        let initial = "café\n"
        let changed = "cafe\u{301}\n"
        try SettingsFile(url: explanation).write(initial, replacing: nil)
        #expect(throws: SettingsIssue.self) { try prompts.save("draft", for: .explanation, replacing: nil) }
        #expect(try Data(contentsOf: explanation) == Data(initial.utf8))
        #expect(prompts.hasChanged(.explanation, since: nil))
        try Data(changed.utf8).write(to: explanation, options: .atomic)
        prompts.reload()
        #expect(prompts.hasChanged(.explanation, since: initial))
        #expect(throws: SettingsIssue.self) { try prompts.save("draft", for: .explanation, replacing: initial) }
        #expect(try Data(contentsOf: explanation) == Data(changed.utf8))
        try prompts.save("updated", for: .explanation, replacing: prompts.source(for: .explanation))
        #expect(prompts.issue == nil)
        #expect(AIPromptSettings.current(defaults: test.defaults).template == "updated")
        try FileManager.default.removeItem(at: explanation)
        #expect(throws: SettingsIssue.self) { try prompts.save("draft", for: .explanation, replacing: "updated") }
        #expect(!FileManager.default.fileExists(atPath: explanation.path))
        #expect(AIPromptSettings.current(defaults: test.defaults).template == "updated")
    }

    @Test
    func startupAndReloadApplyValidProfilesIndependentlyAndDoNotRewriteFiles() throws {
        let test = try TestPreferences()
        defer { cleanup(test) }
        let defaults = test.defaults
        let previous = AIPromptConfiguration(targetLanguage: "French", template: "Previous chat")
        AIPromptSettings.save(previous, profile: .conversation, defaults: defaults)
        let source = "\u{feff}# Explain\r\n\r\n{{selectedText}}\r\n"
        try SettingsFile(url: explanation).write(source, replacing: nil)
        try SettingsFile(url: conversation).write("private\0text", replacing: nil)
        let prompts = SettingsPrompts(directory: root, defaults: defaults)
        #expect(AIPromptSettings.current(defaults: defaults).template == "# Explain\r\n\r\n{{selectedText}}")
        #expect(AIPromptSettings.current(profile: .conversation, defaults: defaults) == previous)
        #expect(prompts.issue(for: .explanation) == nil)
        #expect(prompts.issue?.contains("conversation.md") == true)
        #expect(prompts.issue?.contains("private") == false)
        #expect(try Data(contentsOf: explanation) == Data(source.utf8))

        var changes = 0
        prompts.onChange = { changes += 1 }
        prompts.reload()
        #expect(changes == 0)
        try Data("\n".utf8).write(to: explanation, options: .atomic)
        try Data("Chat {{selectedText}}".utf8).write(to: conversation, options: .atomic)
        prompts.reload()
        #expect(changes == 1)
        #expect(prompts.issue?.contains("explanation.md") == true)
        #expect(prompts.issue(for: .conversation) == nil)
        #expect(AIPromptSettings.current(defaults: defaults).template == "# Explain\r\n\r\n{{selectedText}}")
        let chat = AIPromptSettings.current(profile: .conversation, defaults: defaults)
        #expect(chat.targetLanguage == "French")
        #expect(AISettingsPromptPreview.render(chat, profile: .conversation) == "Chat refraction")
        #expect(try prompts.prepareForEditing(.explanation) == explanation)
        #expect(try Data(contentsOf: explanation) == Data("\n".utf8))
    }

    @Test
    func watchesFirstCreationAtomicSavesInvalidEditsAndDeletionWithoutDiscardingTheLastGoodPrompt() async throws {
        let test = try TestPreferences()
        defer { cleanup(test) }
        let prompts = SettingsPrompts(directory: root, defaults: test.defaults)
        var changes = 0
        prompts.onChange = { changes += 1 }
        try SettingsFile(url: conversation).write("First", replacing: nil)
        try await waitForTestCondition("Detect creation of the prompts directory and file") {
            AIPromptSettings.current(profile: .conversation, defaults: test.defaults).template == "First"
        }
        try Data("intermediate".utf8).write(to: conversation, options: .atomic)
        try Data("Latest".utf8).write(to: conversation, options: .atomic)
        try await waitForTestCondition("Apply the latest atomic save") {
            AIPromptSettings.current(profile: .conversation, defaults: test.defaults).template == "Latest"
        }
        #expect(changes == 2)
        try Data([0xff, 0xfe]).write(to: conversation, options: .atomic)
        try await waitForTestCondition("Reject malformed UTF-8") { prompts.issue != nil }
        #expect(changes == 3)
        #expect(throws: SettingsIssue.self) { try prompts.prepareForEditing(.conversation) }
        #expect(try Data(contentsOf: conversation) == Data([0xff, 0xfe]))
        #expect(AIPromptSettings.current(profile: .conversation, defaults: test.defaults).template == "Latest")
        let invalid = prompts.issue
        try FileManager.default.removeItem(at: conversation)
        try await waitForTestCondition("Report deletion instead of recreating the file") {
            prompts.issue != nil && prompts.issue != invalid
        }
        #expect(changes == 4)
        #expect(!FileManager.default.fileExists(atPath: conversation.path))
        #expect(AIPromptSettings.current(profile: .conversation, defaults: test.defaults).template == "Latest")
        let reopened = try prompts.prepareForEditing(.conversation)
        #expect(try String(contentsOf: reopened, encoding: .utf8) == "Latest")
        #expect(prompts.issue == nil)
        #expect(AIPromptSettings.current(defaults: test.defaults) == .default)
    }

    @Test
    func resetProtectsEditsMadeWhileConfirmingAndPreservesLanguageAndOtherProfiles() throws {
        let test = try TestPreferences()
        defer { cleanup(test) }
        let chat = AIPromptConfiguration(targetLanguage: "French", template: "Chat only")
        AIPromptSettings.save(chat, profile: .conversation, defaults: test.defaults)
        test.defaults.set("Italian", forKey: AIPromptProfile.explanation.targetLanguageKey)
        try SettingsFile(url: explanation).write("café\n", replacing: nil)
        let prompts = SettingsPrompts(directory: root, defaults: test.defaults)
        let original = prompts.source(for: .explanation)
        let changed = "cafe\u{301}\n"
        try Data(changed.utf8).write(to: explanation, options: .atomic)
        prompts.reload()
        var changes = 0
        prompts.onChange = { changes += 1 }
        #expect(throws: SettingsIssue.self) { try prompts.reset(.explanation, replacing: original) }
        #expect(prompts.issue?.contains("explanation.md") == true)
        #expect(changes == 1)
        #expect(try Data(contentsOf: explanation).elementsEqual(changed.utf8))
        #expect(AIPromptSettings.current(defaults: test.defaults).template.utf8.elementsEqual("cafe\u{301}".utf8))

        try prompts.reset(.explanation, replacing: prompts.source(for: .explanation))
        #expect(prompts.issue == nil)
        #expect(try String(contentsOf: explanation, encoding: .utf8) == AIPromptProfile.explanation.defaultTemplate)
        #expect(AIPromptSettings.current(defaults: test.defaults).targetLanguage == "Italian")
        #expect(AIPromptSettings.current(defaults: test.defaults).template == AIPromptProfile.explanation.defaultTemplate)
        #expect(AIPromptSettings.current(profile: .conversation, defaults: test.defaults) == chat)
        try prompts.reset(.conversation, replacing: nil)
        #expect(!FileManager.default.fileExists(atPath: conversation.path))
        #expect(AIPromptSettings.current(profile: .conversation, defaults: test.defaults).template == AIPromptProfile.conversation.defaultTemplate)
        #expect(AIPromptSettings.current(profile: .conversation, defaults: test.defaults).targetLanguage == "French")
    }
}
