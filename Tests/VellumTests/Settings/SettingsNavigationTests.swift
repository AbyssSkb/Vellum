@preconcurrency import AppKit
import SwiftUI
import Testing
@testable import VellumCore

@Suite("Settings navigation", .serialized)
@MainActor
struct SettingsNavigationTests {
    @Test
    func sidebarAndControlsBrowseWithoutChangingPreferences() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()

        #expect(try fixture.press("j"))
        #expect(fixture.navigation.page == .reading)
        #expect(try fixture.press("j"))
        #expect(fixture.navigation.page == .dictionary)
        #expect(try fixture.press("k"))
        #expect(fixture.navigation.page == .reading)
        try await fixture.ready()
        #expect(try fixture.press("l"))
        #expect(fixture.navigation.rowID == "toggle-row")
        #expect(fixture.navigation.level == .rows)
        #expect(fixture.navigation.focusedControlID == "toggle")
        #expect(fixture.navigation.focusedRowID == nil)
        #expect(try fixture.press("j"))
        #expect(fixture.navigation.rowID == "choices-row")
        #expect(fixture.navigation.focusedControlID == "first-choice")
        #expect(fixture.navigation.focusedRowID == nil)
        #expect(try fixture.press("k"))
        #expect(fixture.navigation.rowID == "toggle-row")
        #expect(fixture.navigation.focusedControlID == "toggle")
        #expect(fixture.navigation.focusedRowID == nil)
        #expect(!fixture.model.value)
        #expect(fixture.model.actions.isEmpty)
        #expect(try fixture.press("h"))
        #expect(fixture.navigation.isSidebarFocused)
        #expect(try fixture.press("l"))
        #expect(fixture.navigation.focusedControlID == "toggle")
        #expect(try fixture.press("\u{1b}"))
        #expect(fixture.navigation.isSidebarFocused)
        #expect(fixture.navigation.focusedRowID == nil)
        #expect(fixture.navigation.focusedControlID == nil)
    }

    @Test
    func switchesActivateWithOneKeyAndIgnoreRepeatedActivation() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        try fixture.enterRow("toggle-row")
        #expect(fixture.navigation.focusedControlID == "toggle")
        #expect(fixture.navigation.focusedRowID == nil)

        #expect(try fixture.press(" "))
        #expect(fixture.model.value)
        #expect(fixture.navigation.level == .rows)
        #expect(try fixture.press(" ", isRepeat: true))
        #expect(fixture.model.value)
        #expect(try fixture.press("l"))
        #expect(fixture.model.value)
        #expect(try fixture.press("\r"))
        #expect(!fixture.model.value)
        #expect(try fixture.press("\r", isRepeat: true))
        #expect(!fixture.model.value)
        #expect(try fixture.press("j"))
        #expect(fixture.navigation.rowID == "choices-row")
    }

    @Test
    func directionsOnlyMoveChoiceFocusAndActivationChangesTheSelection() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        try fixture.enterRow("choices-row")
        #expect(fixture.navigation.controlID == "first-choice")
        #expect(try fixture.press("l"))
        #expect(fixture.navigation.controlID == "second-choice")
        #expect(fixture.model.choice == 0)
        #expect(try fixture.press("l", isRepeat: true))
        #expect(fixture.navigation.controlID == "second-choice")
        #expect(fixture.model.actions.isEmpty)
        #expect(try fixture.press("h"))
        #expect(fixture.navigation.controlID == "first-choice")
        #expect(fixture.model.choice == 0)
        #expect(try fixture.press("l"))
        #expect(try fixture.press(" "))
        #expect(fixture.model.choice == 1)
        #expect(fixture.model.actions == ["second"])
        #expect(try fixture.press("h"))
        #expect(fixture.model.choice == 1)
        #expect(try fixture.press("\u{1b}"))
        #expect(try fixture.press("l"))
        #expect(fixture.navigation.controlID == "first-choice")
        #expect(fixture.model.choice == 1)
    }

    @Test
    func actionButtonsMoveHorizontallyWithoutExecuting() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        try fixture.enterRow("actions-row")
        #expect(fixture.navigation.controlID == "open-log")
        #expect(try fixture.press("l"))
        #expect(fixture.navigation.controlID == "clear-log")
        #expect(try fixture.press("l"))
        #expect(fixture.navigation.controlID == "clear-log")
        #expect(fixture.model.actions.isEmpty)
        #expect(try fixture.press("h"))
        #expect(fixture.navigation.controlID == "open-log")
        #expect(fixture.model.actions.isEmpty)
        #expect(try fixture.press("\r"))
        #expect(fixture.model.actions == ["open"])
        #expect(try fixture.press("l"))
        #expect(try fixture.press(" "))
        #expect(fixture.model.actions == ["open", "clear"])
        #expect(try fixture.press(" ", isRepeat: true))
        #expect(fixture.model.actions == ["open", "clear"])
        #expect(try fixture.press("j"))
        #expect(fixture.navigation.rowID == "text-row")
    }

    @Test
    func disabledControlsAreSkippedWithoutChangingThePreference() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        try fixture.enterRow("choices-row")
        #expect(fixture.navigation.controlID == "first-choice")

        fixture.model.firstChoiceEnabled = false
        try await waitForTestCondition("Disabling the focused option keeps focus in the same setting") {
            fixture.host.layoutSubtreeIfNeeded()
            return fixture.anchor("first-choice")?.enabled == false
                && fixture.navigation.rowID == "choices-row"
                && fixture.navigation.controlID == "second-choice"
        }
        #expect(fixture.model.actions.isEmpty)
        #expect(fixture.model.choice == 0)
        #expect(try fixture.press("\r"))
        #expect(fixture.model.choice == 1)
        #expect(fixture.model.actions == ["second"])

        fixture.model.secondChoiceEnabled = false
        do {
            try await waitForTestCondition("A setting with no enabled controls keeps focus on its row") {
                fixture.host.layoutSubtreeIfNeeded()
                return fixture.anchor("second-choice")?.enabled == false
                    && fixture.navigation.level == .rows
                    && fixture.navigation.controlID == nil
                    && fixture.navigation.rowID == "choices-row"
                    && fixture.window.firstResponder === fixture.anchor("choices-row")
            }
        } catch {
            print("Disabled choices: level=\(fixture.navigation.level), row=\(fixture.navigation.rowID ?? "nil"), control=\(fixture.navigation.controlID ?? "nil"), responder=\(String(describing: fixture.window.firstResponder)), expectedRow=\(String(describing: fixture.anchor("choices-row"))), firstEnabled=\(String(describing: fixture.anchor("first-choice")?.enabled)), secondEnabled=\(String(describing: fixture.anchor("second-choice")?.enabled))")
            throw error
        }
        #expect(try fixture.press("\r"))
        #expect(fixture.navigation.level == .rows)
        #expect(fixture.navigation.focusedRowID == "choices-row")
        #expect(fixture.navigation.focusedControlID == nil)
        #expect(fixture.model.actions == ["second"])
        #expect(try fixture.press("j"))
        #expect(fixture.navigation.rowID == "actions-row")
    }

    @Test
    func queuedDisabledRecoveryDoesNotOverrideLaterUserNavigation() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        try fixture.enterRow("choices-row")
        let control = try #require(fixture.anchor("first-choice"))
        control.enabled = false
        fixture.navigation.controlBecameUnavailable(control)

        try await fixture.monitoredPress("j") { fixture.navigation.rowID == "actions-row" }
        await nextTestMainQueueTurn()
        #expect(fixture.navigation.rowID == "actions-row")
        #expect(fixture.model.actions.isEmpty)
    }

    @Test
    func clickingAButtonKeepsVerticalNavigationOnControls() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        let toggle = try #require(fixture.anchor("toggle"))
        let bounds = toggle.convert(toggle.bounds, to: nil)
        let point = NSPoint(x: bounds.midX, y: bounds.midY)
        let screen = try #require(NSScreen.screens.first)
        try #require(screen.visibleFrame.contains(fixture.window.convertPoint(toScreen: point)))
        var postedEvents: [String] = []
        var receivedEvents: [String] = []
        let monitor = try #require(NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
            MainActor.assumeIsolated {
                let content = fixture.window.contentView
                let hit = content.flatMap { $0.hitTest($0.convert(event.locationInWindow, from: nil)) }
                let details = "type=\(event.type.rawValue) number=\(event.eventNumber) timestamp=\(event.timestamp) window=\(event.windowNumber) location=\(event.locationInWindow) hit=\(String(describing: hit))"
                receivedEvents.append(details)
                if event.window === fixture.window {
                    if event.locationInWindow != point {
                        print("Settings click location mismatch: active=\(NSApp.isActive) key=\(fixture.window.isKeyWindow) main=\(fixture.window.isMainWindow) frame=\(fixture.window.frame) host=\(fixture.host.frame) toggle=\(bounds) expected=\(point) responder=\(String(describing: fixture.window.firstResponder)) posted=\(postedEvents) received=\(details)")
                    }
                    #expect(event.locationInWindow == point)
                }
            }
            return event
        })
        defer { NSEvent.removeMonitor(monitor) }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type,
                location: NSPoint(x: bounds.midX, y: bounds.midY), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            #expect(event.window === fixture.window)
            postedEvents.append("type=\(event.type.rawValue) number=\(event.eventNumber) timestamp=\(event.timestamp) window=\(event.windowNumber) location=\(event.locationInWindow)")
            NSApp.postEvent(event, atStart: false)
        }
        do {
            try await waitForTestCondition("Clicking a switch focuses and changes that setting", dispatchAppKitEvents: true) {
                fixture.model.value && fixture.navigation.controlID == "toggle"
            }
        } catch {
            print("Settings click: active=\(NSApp.isActive) key=\(fixture.window.isKeyWindow) main=\(fixture.window.isMainWindow) frame=\(fixture.window.frame) host=\(fixture.host.frame) toggle=\(bounds) expected=\(point) responder=\(String(describing: fixture.window.firstResponder)) posted=\(postedEvents) received=\(receivedEvents)")
            throw error
        }
        #expect(try fixture.press("j"))
        #expect(fixture.navigation.rowID == "choices-row")
        #expect(fixture.model.value)
    }

    @Test(arguments: ["text", "secure", "editor"])
    func fieldsHaveOrdinaryFocusBeforeEditingAndEscapeReturnsToTheSameField(_ field: String) async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        try fixture.enterRow("\(field)-row")
        #expect(fixture.navigation.focusedRowID == nil)
        #expect(fixture.navigation.focusedControlID == field)
        #expect(fixture.window.firstResponder === fixture.anchor(field))
        #expect(fixture.navigation.level == .rows)
        #expect(try fixture.press(" "))
        #expect(fixture.window.firstResponder === fixture.anchor(field))
        #expect(fixture.model.text(for: field).isEmpty)
        #expect(try fixture.press(field == "secure" ? "\r" : "i"))
        let editor = try await fixture.readyEditor(field)
        #expect(fixture.navigation.level == .controls)
        #expect(fixture.navigation.focusedRowID == nil)
        #expect(fixture.navigation.focusedControlID == field)

        for key in ["h", "j", "k", "l", "g", "i", " "] {
            let event = try fixture.event(key)
            #expect(!fixture.navigation.handle(event, in: fixture.window))
            editor.keyDown(with: event)
        }
        try await waitForTestCondition("The \(field) binding receives normal text input") {
            fixture.model.text(for: field) == "hjklgi "
        }
        if field == "editor" {
            let event = try fixture.event("\r")
            #expect(!fixture.navigation.handle(event, in: fixture.window))
            editor.keyDown(with: event)
            try await waitForTestCondition("Return adds a line to the multiline editor") {
                fixture.model.editor == "hjklgi \n"
            }
        }
        #expect(try fixture.press("\u{1b}"))
        #expect(fixture.navigation.level == .rows)
        #expect(fixture.navigation.rowID == "\(field)-row")
        #expect(fixture.navigation.focusedRowID == nil)
        #expect(fixture.navigation.focusedControlID == field)
        #expect(fixture.window.firstResponder === fixture.anchor(field))
        if field != "editor" {
            #expect(try fixture.press("j"))
            let next = field == "text" ? "secure" : "editor"
            #expect(fixture.navigation.focusedControlID == next)
            #expect(fixture.window.firstResponder === fixture.anchor(next))
        }
        #expect(try fixture.press("\u{1b}"))
        #expect(fixture.navigation.isSidebarFocused)
    }

    @Test
    func escapeLeavesMarkedTextToTheInputMethod() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        try fixture.enterRow("text-row")
        #expect(try fixture.press("g"))
        #expect(try fixture.press("i"))
        let editor = try await fixture.readyEditor("text")
        editor.setMarkedText("测", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.hasMarkedText())
        #expect(try !fixture.press("g"))
        #expect(try !fixture.press("G", modifiers: .shift))
        #expect(try !fixture.press("\u{1b}"))
        #expect(fixture.window.firstResponder === editor)
        #expect(fixture.navigation.level == .controls)
        editor.unmarkText()
        #expect(try fixture.press("\u{1b}"))
        #expect(fixture.navigation.level == .rows)
        #expect(try fixture.press("g"))
        #expect(fixture.navigation.rowID == "text-row")
    }

    @Test
    func nativeFieldFocusAndTabStayInSyncWithNavigation() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        let field = try #require(fixture.nativeFields.first { !($0 is NSSecureTextField) })
        #expect(fixture.window.makeFirstResponder(field))
        _ = try await fixture.readyEditor("text")
        #expect(fixture.navigation.rowID == "text-row")
        #expect(fixture.navigation.controlID == "text")
        #expect(try !fixture.press("\t"))

        NSApp.postEvent(try fixture.event("\t"), atStart: false)
        _ = try await fixture.readyEditor("secure")
        #expect(fixture.navigation.rowID == "secure-row")
        #expect(fixture.navigation.controlID == "secure")
        #expect(try fixture.press("\u{1b}"))
        #expect(fixture.navigation.rowID == "secure-row")
        #expect(fixture.navigation.level == .rows)
    }

    @Test
    func clickingAnAlreadyEditedFieldKeepsEscapeOnThatField() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        try fixture.enterRow("text-row")
        #expect(try fixture.press("\r"))
        _ = try await fixture.readyEditor("text")
        let field = try #require(fixture.anchor("text"))
        let bounds = field.convert(field.bounds, to: nil)
        for _ in 0..<2 {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(with: type,
                    location: NSPoint(x: bounds.midX, y: bounds.midY), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                NSApp.postEvent(event, atStart: false)
            }
        }
        while let event = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) {
            NSApp.sendEvent(event)
        }
        #expect(fixture.navigation.level == .controls)
        try await fixture.monitoredPress("\u{1b}") {
            fixture.navigation.level == .rows && fixture.navigation.focusedControlID == "text"
                && fixture.window.firstResponder === field
        }
        #expect(!fixture.navigation.isSidebarFocused)
    }

    @Test
    func nativeSidebarTabOrderFollowsThePageSelectedWithVim() async throws {
        let fixture = try AppFixture()
        defer { fixture.close() }
        try await fixture.ready()
        try await fixture.post("j") { fixture.navigation.page == .reading }
        try await fixture.post("j") { fixture.navigation.page == .dictionary }
        try await fixture.post("\t", modifiers: .shift) {
            fixture.navigation.page == .reading && fixture.navigation.isSidebarFocused
        }
        try await fixture.post("\t") {
            fixture.navigation.page == .dictionary && fixture.navigation.isSidebarFocused
        }
        #expect(fixture.preferences.defaults.string(forKey: AppPreferenceKeys.appLanguage) == AppUILanguage.english.rawValue)
        #expect(fixture.preferences.defaults.object(forKey: AppPreferenceKeys.dictionaryPath) == nil)
    }

    @Test
    func dictionaryCredentialsAreReachableWithKeyboard() async throws {
        let fixture = try AppFixture()
        defer { fixture.close() }
        fixture.preferences.defaults.set("/tmp/dictionary.mdx", forKey: AppPreferenceKeys.dictionaryPath)
        try await fixture.ready()
        try await fixture.post("j") { fixture.navigation.page == .reading }
        try await fixture.post("j") { fixture.navigation.page == .dictionary }
        try await waitForTestCondition("Dictionary controls are mounted", dispatchAppKitEvents: true) {
            fixture.host.layoutSubtreeIfNeeded()
            return fixture.anchors.contains { $0.role == .control && $0.id == "dictionary-passcode-/tmp/dictionary.mdx" && $0.enabled }
        }
        try await fixture.post("l") { fixture.navigation.controlID == "choose-dictionary" }
        try await fixture.post("j") {
            fixture.navigation.rowID == "dictionary-/tmp/dictionary.mdx"
                && fixture.navigation.controlID == "dictionary-passcode-/tmp/dictionary.mdx"
        }
        #expect(fixture.anchors.first { $0.role == .control && $0.id == "dictionary-passcode-/tmp/dictionary.mdx" }?.enabled == true)
    }

    @Test
    func dictionaryControlsReorderAndRemoveEntries() async throws {
        let fixture = try AppFixture()
        defer { fixture.close() }
        let first = URL(fileURLWithPath: "/tmp/first.mdx")
        let second = URL(fileURLWithPath: "/tmp/second.mdx")
        AppPreferences.setDictionaryLocations([first, second], in: fixture.preferences.defaults)
        try await fixture.ready()
        try await fixture.post("j") { fixture.navigation.page == .reading }
        try await fixture.post("j") { fixture.navigation.page == .dictionary }
        try await waitForTestCondition("Dictionary rows are mounted", dispatchAppKitEvents: true) {
            fixture.host.layoutSubtreeIfNeeded()
            return fixture.anchors.contains { $0.id == "dictionary-up-\(second.path)" && $0.enabled }
        }
        let move = try #require(fixture.anchors.first { $0.id == "dictionary-up-\(second.path)" }?.action)
        move()
        try await waitForTestCondition("Dictionary order is saved", dispatchAppKitEvents: true) {
            AppPreferences.dictionaryLocations(in: fixture.preferences.defaults) == [second, first]
        }
        let remove = try #require(fixture.anchors.first { $0.id == "dictionary-remove-\(second.path)" }?.action)
        remove()
        #expect(AppPreferences.dictionaryLocations(in: fixture.preferences.defaults) == [first])
    }

    @Test(arguments: [AppUILanguage.english, .chinese])
    func diagnosticContentControlChangesWhatTheLoggerWrites(language: AppUILanguage) async throws {
        let fixture = try AppFixture()
        defer { fixture.close() }
        fixture.preferences.defaults.set(language.rawValue, forKey: AppPreferenceKeys.appLanguage)
        let suite = fixture.preferences.suiteName
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite).appendingPathComponent("test.jsonl")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let logger = AIRequestLogger(logFileURL: url) {
            AppPreferences.logsAIRequestContent(in: UserDefaults(suiteName: suite)!)
        }
        let configuration = try AIConfiguration(
            baseURLString: "/usr/local/bin/codex", model: "local", apiKey: "profile", providerFormat: .codexCLI
        )
        func record(_ text: String) {
            logger.start(operation: "codex.explain", configuration: configuration, prompt: text).record(responseText: text)
        }
        func control() -> SettingsAnchorView? {
            fixture.host.layoutSubtreeIfNeeded()
            return fixture.anchors.first { $0.role == .control && $0.id == "log-ai-request-content" && $0.enabled }
        }
        try await waitForTestCondition("The diagnostics control is mounted") { control()?.action != nil }
        let toggle = try #require(control()?.action)
        record("private-before-opt-in")
        toggle()
        record("included-after-opt-in")
        toggle()
        record("private-after-opt-out")
        let log = try String(contentsOf: url, encoding: .utf8)
        #expect(log.contains("included-after-opt-in"))
        #expect(!log.contains("private-"))
    }

    @Test(arguments: [false, true])
    func dictionaryRefreshKeepsConcurrentRemovalAndReordering(alsoAddingFile: Bool) async throws {
        let preferences = try TestPreferences()
        let reusable = DictionaryPopoverView.reusable
        defer {
            DictionaryPopoverView.reusable = reusable
            preferences.cleanup()
        }
        let first = URL(fileURLWithPath: "/tmp/first.mdx")
        let second = URL(fileURLWithPath: "/tmp/second.mdx")
        let third = URL(fileURLWithPath: "/tmp/third.mdx")
        let fourth = URL(fileURLWithPath: "/tmp/fourth.mdx")
        func save(_ locations: [URL]) {
            AppPreferences.setDictionaryLocations(locations, in: preferences.defaults)
        }
        let initial = [first, second, third]
        save(initial)
        let selected = alsoAddingFile ? [first, fourth] : [first]
        await GeneralSettingsView.addDictionaries(selected, to: initial, save: save) { _ in
            await nextTestMainQueueTurn()
            var latest = AppPreferences.dictionaryLocations(in: preferences.defaults)
            latest.removeAll { $0 == second }
            latest.swapAt(0, 1)
            save(latest)
        }
        let expected = alsoAddingFile ? [third, first, fourth] : [third, first]
        #expect(AppPreferences.dictionaryLocations(in: preferences.defaults) == expected)
    }

    @Test(arguments: [AppUILanguage.english, .chinese])
    func dictionaryCredentialsHaveLocalizedInputLabels(language: AppUILanguage) {
        for text in [AppText.dictionaryPasscode, .dictionaryPasscodeSubtitle,
                     .dictionaryPasscodeUserID, .dictionaryPasscodeCode, .dictionaryPasscodeApply] {
            #expect(!language.text(text).isEmpty)
        }
        #expect(AppUILanguage.english.text(.dictionaryPasscodeCode) != AppUILanguage.chinese.text(.dictionaryPasscodeCode))
    }

    @Test
    func tabFocusActivatesThatOptionInsteadOfThePreviousSelection() async throws {
        let fixture = try AppFixture()
        defer { fixture.close() }
        try await fixture.ready()
        try await fixture.post("l") {
            fixture.navigation.rowID == "app-language"
                && fixture.navigation.controlID == "en"
                && fixture.window.firstResponder !== fixture.anchors.first { $0.id == "app-language" && $0.role == .row }
        }
        #expect(fixture.navigation.focusedControlID == "en")
        #expect(fixture.navigation.focusedRowID == nil)
        try await fixture.post("\t") { fixture.navigation.controlID == "zh-Hans" }
        #expect(fixture.navigation.focusedControlID == "zh-Hans")
        #expect(fixture.navigation.focusedRowID == nil)
        #expect(fixture.preferences.defaults.string(forKey: AppPreferenceKeys.appLanguage) == AppUILanguage.english.rawValue)
        try await fixture.post("\r") {
            fixture.preferences.defaults.string(forKey: AppPreferenceKeys.appLanguage) == AppUILanguage.chinese.rawValue
        }
        try await fixture.post("j") { fixture.navigation.rowID == "restore-previous-tabs" }
    }

    @Test
    func languageDirectionsOnlyMoveFocusAndSpaceActivatesTheFocusedOption() async throws {
        let fixture = try AppFixture()
        defer { fixture.close() }
        try await fixture.ready()
        let navigation = fixture.navigation
        try await fixture.post("l") {
            navigation.level == .rows && navigation.rowID == "app-language" && navigation.controlID == "en"
        }
        #expect(fixture.preferences.defaults.string(forKey: AppPreferenceKeys.appLanguage) == AppUILanguage.english.rawValue)
        try await fixture.post("h") { navigation.isSidebarFocused }
        try await fixture.post("l") { navigation.controlID == "en" }
        try await fixture.post("l") { navigation.controlID == "zh-Hans" }
        #expect(fixture.preferences.defaults.string(forKey: AppPreferenceKeys.appLanguage) == AppUILanguage.english.rawValue)
        try await fixture.post("\u{1b}") { navigation.isSidebarFocused }
        try await fixture.post("l") { navigation.controlID == "zh-Hans" }
        #expect(fixture.preferences.defaults.string(forKey: AppPreferenceKeys.appLanguage) == AppUILanguage.english.rawValue)
        try await fixture.post(" ") {
            fixture.preferences.defaults.string(forKey: AppPreferenceKeys.appLanguage) == AppUILanguage.chinese.rawValue
        }
        try await fixture.post("h") { navigation.controlID == "en" }
        #expect(fixture.preferences.defaults.string(forKey: AppPreferenceKeys.appLanguage) == AppUILanguage.chinese.rawValue)
        try await fixture.post("\r") {
            fixture.preferences.defaults.string(forKey: AppPreferenceKeys.appLanguage) == AppUILanguage.english.rawValue
        }
        try await fixture.post("j") { navigation.rowID == "restore-previous-tabs" }
        #expect(fixture.preferences.defaults.object(forKey: AppPreferenceKeys.restorePreviousTabs) == nil)
    }

    @Test(arguments: [720, 1080])
    func providerPickerBrowsesWrappedOptionsAndSkipsTheEntireGroup(width: Int) async throws {
        let defaults = UserDefaults.standard
        let presets = AIProviderPreset.presets
        let involved = presets.prefix(3)
        let keys = [AISettingsKeys.providerSettingsSelectionID, AISettingsKeys.providerID, AISettingsKeys.providerFormat,
                    AISettingsKeys.baseURL, AISettingsKeys.model, AISettingsKeys.apiKey]
            + involved.flatMap { [AISettingsKeys.baseURLKey(for: $0.id), AISettingsKeys.modelKey(for: $0.id),
                                  AISettingsKeys.apiKeyKey(for: $0.id), AISettingsKeys.conversationBaseURLKey(for: $0.id),
                                  AISettingsKeys.conversationAPIKeyKey(for: $0.id), "AIProvider.\($0.id).originCredentialsMigrated"] }
        let saved = keys.map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in saved { defaults.set(value, forKey: key) } }
        // Do not migrate existing credentials or look up a real account while mounting the app's picker.
        for key in keys { defaults.removeObject(forKey: key) }
        for preset in involved {
            defaults.set(true, forKey: "AIProvider.\(preset.id).originCredentialsMigrated")
            defaults.set("https://settings-navigation.invalid", forKey: AISettingsKeys.baseURLKey(for: preset.id))
        }
        // Show a non-first provider through the fallback; browsing must not persist that fallback.
        defaults.set(presets[1].id, forKey: AISettingsKeys.providerID)
        let fixture = try AppFixture(width: CGFloat(width))
        defer { fixture.close() }
        try await fixture.ready()
        for page in SettingsPage.allCases.dropFirst().prefix(while: { $0 != .aiExplanation }) {
            try await fixture.post("j") { fixture.navigation.page == page }
        }
        try await waitForTestCondition("All provider choices and the selected fallback are mounted", dispatchAppKitEvents: true) {
            fixture.host.layoutSubtreeIfNeeded()
            let anchors = fixture.anchors
            return anchors.contains { $0.id == "provider-\(presets[1].id)" && $0.isSelected == true }
                && presets.allSatisfy { preset in
                    anchors.contains { $0.page == .aiProviders && $0.id == "provider-\(preset.id)" && $0.role == .control }
                }
        }
        let nav = fixture.navigation
        try await fixture.post("\r") { nav.controlID == "provider-\(presets[1].id)" }
        try await fixture.post("h") { nav.controlID == "provider-\(presets[0].id)" }
        for preset in presets.dropFirst() {
            try await fixture.post("l") { nav.controlID == "provider-\(preset.id)" }
        }
        let last = try #require(presets.last)
        try await fixture.post("l") { nav.controlID == "provider-\(last.id)" }
        try await fixture.post("\u{1b}") { nav.isSidebarFocused }
        try await fixture.post("\r") { nav.controlID == "provider-\(last.id)" }
        try await fixture.post("j") { nav.rowID == "base-url" }
        try await fixture.post("k") { nav.controlID == "provider-\(presets[1].id)" }
        #expect(defaults.object(forKey: AISettingsKeys.providerSettingsSelectionID) == nil)
        try await fixture.post("l") { nav.controlID == "provider-\(presets[2].id)" }
        try await fixture.post(" ") { defaults.string(forKey: AISettingsKeys.providerSettingsSelectionID) == presets[2].id }

        // The profile reuses the picker, but its next setting is the model editor, not an endpoint.
        try await fixture.post("\u{1b}") { nav.isSidebarFocused }
        try await fixture.post("j") { nav.page == .aiExplanation }
        try await waitForTestCondition("The AI Explanation provider and model settings are mounted", dispatchAppKitEvents: true) {
            fixture.host.layoutSubtreeIfNeeded()
            return fixture.anchors.contains { $0.page == .aiExplanation && $0.id == "model" && $0.role == .row }
        }
        try await fixture.post("l") { nav.controlID == "provider-\(presets[1].id)" }
        try await fixture.post("l") { nav.controlID == "provider-\(presets[2].id)" }
        try await fixture.post("j") { nav.rowID == "model" && nav.level == .rows }
        try await fixture.post("i") { nav.level == .controls && (fixture.window.firstResponder as? NSTextView)?.isEditable == true }
        try await fixture.post("\u{1b}") { nav.rowID == "model" && nav.level == .rows }
        try await fixture.post("k") { nav.controlID == "provider-\(presets[1].id)" }
        #expect(defaults.string(forKey: AISettingsKeys.providerID) == presets[1].id)
        #expect(defaults.object(forKey: AISettingsKeys.modelKey(for: presets[1].id)) == nil)
        try await fixture.post("\u{1b}") { nav.isSidebarFocused }
        try await fixture.post("k") { nav.page == .aiProviders }
        try await fixture.post("\r") { nav.controlID == "provider-\(presets[2].id)" }
    }

    @Test
    func movingUpFromTheTopOfReleaseNotesReturnsToThePreviousSetting() async throws {
        let fixture = try AppFixture()
        defer { fixture.close() }
        try await fixture.ready()
        try await fixture.post("G", modifiers: .shift) { fixture.navigation.page == .about }
        try await waitForTestCondition("About settings are mounted before browsing their targets", dispatchAppKitEvents: true) {
            fixture.host.layoutSubtreeIfNeeded()
            return fixture.anchors.contains { $0.page == .about && $0.id == "automatic-updates" && $0.role == .row }
        }
        try await fixture.post("l") { fixture.navigation.controlID == "automatic-updates" }
        try await fixture.post("j") { fixture.navigation.controlID == "check-now" }
        try await fixture.post("j") { fixture.navigation.rowID == "release-notes" }
        let notes = try #require(fixture.anchors.first { $0.id == "release-notes" && $0.role == .reading })
        let scroll = try #require(notes.enclosingScrollView)
        try await fixture.post("g") { fixture.navigation.level == .reading }
        try await fixture.post("g") {
            let visible = scroll.documentVisibleRect
            guard let doc = scroll.documentView else { return false }
            return doc.isFlipped ? visible.minY <= 1 : visible.maxY >= doc.bounds.maxY - 1
        }

        try await fixture.post("k") { fixture.navigation.focusedControlID == "check-now" }
    }

    @Test
    func firstAndLastUseTheFocusedPaneAndCancelInterruptedPrefixes() async throws {
        let fixture = try AppFixture()
        defer { fixture.close() }
        try await fixture.ready()
        let nav = fixture.navigation
        try await fixture.post("G", modifiers: .shift) { nav.page == .about }
        try await fixture.post("g") { nav.page == .about }
        try await fixture.post("k") { nav.page == .shortcuts }
        try await fixture.post("g") { nav.page == .shortcuts }
        try await fixture.post("g") { nav.page == .general }
        try await fixture.post("l") { nav.rowID == "app-language" }
        try await fixture.post("G", modifiers: .shift) { nav.controlID == "open-log" }
        try await fixture.post("g") { nav.rowID == "ai-request-logs" }
        try await fixture.post("g") { nav.controlID == "en" }
        #expect(fixture.preferences.defaults.object(forKey: AppPreferenceKeys.restorePreviousTabs) == nil)
    }

    @Test
    func shortcutsScrollToBothDocumentEndsWithoutLosingReadingFocus() async throws {
        let fixture = try AppFixture()
        defer { fixture.close() }
        try await fixture.ready()
        let nav = fixture.navigation
        try await fixture.post("G", modifiers: .shift) { nav.page == .about }
        try await fixture.post("k") { nav.page == .shortcuts }
        try await fixture.post("l") { nav.level == .reading }
        let reading = try #require(fixture.anchors.first { $0.role == .reading && $0.page == .shortcuts })
        let scroll = try #require(reading.enclosingScrollView)
        let doc = try #require(scroll.documentView)
        try #require(doc.bounds.height > scroll.documentVisibleRect.height)
        try await fixture.post("G", modifiers: .shift) {
            doc.isFlipped ? scroll.documentVisibleRect.maxY >= doc.bounds.maxY - 1 : scroll.documentVisibleRect.minY <= 1
        }
        let end = scroll.documentVisibleRect.minY
        try await fixture.post("k") { abs(scroll.documentVisibleRect.minY - end) > 1 }
        try await fixture.post("g") { nav.level == .reading }
        try await fixture.post("g") {
            doc.isFlipped ? scroll.documentVisibleRect.minY <= 1 : scroll.documentVisibleRect.maxY >= doc.bounds.maxY - 1
        }
        #expect(nav.level == .reading)
        try await fixture.post("\u{1b}") { nav.isSidebarFocused }
    }

    @MainActor
    private final class AppFixture {
        let preferences: TestPreferences
        let navigation = SettingsNavigation()
        let window: NSWindow
        let host: NSHostingView<AnyView>

        init(width: CGFloat = 900) throws {
            preferences = try TestPreferences()
            preferences.defaults.set(AppUILanguage.english.rawValue, forKey: AppPreferenceKeys.appLanguage)
            _ = NSApplication.shared
            NSApp.setActivationPolicy(.accessory)
            window = NSWindow(contentRect: NSRect(x: 60, y: 60, width: width, height: 640),
                styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            host = NSHostingView(rootView: AnyView(SettingsRootView(navigation: navigation)
                .defaultAppStorage(preferences.defaults)))
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        var anchors: [SettingsAnchorView] {
            func collect(in view: NSView) -> [SettingsAnchorView] {
                if let anchor = view as? SettingsAnchorView { return [anchor] }
                return view.subviews.flatMap { collect(in: $0) }
            }
            return collect(in: host)
        }

        func ready() async throws {
            try await waitForTestCondition("The actual settings sidebar is mounted in its key window", dispatchAppKitEvents: true) {
                self.host.layoutSubtreeIfNeeded()
                return self.window.isKeyWindow && self.anchors.filter { $0.role == .sidebar }.count == SettingsPage.allCases.count
            }
            navigation.focusSidebar()
            try await waitForTestCondition("General has native keyboard focus", dispatchAppKitEvents: true) {
                self.window.firstResponder != nil && self.window.firstResponder !== self.navigation.keyboardView
            }
        }

        func post(_ key: String, modifiers: NSEvent.ModifierFlags = [], until condition: () -> Bool) async throws {
            let codes: [String: UInt16] = ["h": 4, "j": 38, "k": 40, "l": 37, "g": 5, "G": 5, "i": 34, " ": 49, "\t": 48, "\r": 36, "\u{1b}": 53]
            let previousPage = navigation.page
            let previousResponder = String(describing: window.firstResponder)
            let characters = key == "\t" && modifiers.contains(.shift) ? "\u{19}" : key
            let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: codes[key] ?? 0))
            NSApp.postEvent(event, atStart: false)
            while let event = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
            do {
                try await waitForTestCondition("The actual settings window handles \(key.debugDescription), modifiers=\(modifiers.rawValue)", dispatchAppKitEvents: true, condition)
            } catch {
                let responder = window.firstResponder as? NSView
                print("Settings event \(key.debugDescription), modifiers=\(modifiers.rawValue): page \(previousPage.rawValue) -> \(navigation.page.rawValue), level=\(navigation.level), row=\(navigation.rowID ?? "nil"), control=\(navigation.controlID ?? "nil"), key=\(window.isKeyWindow), responder \(previousResponder) -> \(String(describing: responder))")
                throw error
            }
        }

        func close() {
            host.rootView = AnyView(EmptyView())
            window.makeFirstResponder(nil)
            window.contentView = nil
            window.close()
            preferences.cleanup()
        }
    }

    @Test
    func eventsFromAnotherWindowOrWithCommandModifiersRemainNative() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        #expect(try !fixture.press("j", modifiers: .command))
        #expect(try !fixture.press("j", modifiers: .shift))
        #expect(fixture.navigation.page == .general)

        let other = NSWindow(contentRect: NSRect(x: 30, y: 30, width: 200, height: 150), styleMask: .titled, backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        defer { other.close() }
        let otherEvent = try fixture.event("j", window: other)
        #expect(!fixture.navigation.handle(otherEvent, in: fixture.window))
        other.makeKeyAndOrderFront(nil)
        try await waitForTestCondition("The other window takes keyboard focus", dispatchAppKitEvents: true) { other.isKeyWindow }
        #expect(try !fixture.press("j"))
        fixture.window.close()
        #expect(try !fixture.press("j"))
        #expect(fixture.navigation.page == .general)
    }

    @Test
    func reopeningTheSettingsWindowDoesNotCompleteAnOldPrefix() async throws {
        let fixture = Fixture()
        defer { fixture.close() }
        try await fixture.ready()
        #expect(try fixture.press("j"))
        #expect(try fixture.press("g"))
        fixture.window.close()
        fixture.window.makeKeyAndOrderFront(nil)
        try await waitForTestCondition("The reopened settings window is key", dispatchAppKitEvents: true) {
            fixture.window.isKeyWindow
        }
        #expect(try fixture.press("g"))
        #expect(fixture.navigation.page == .reading)
        #expect(try fixture.press("g"))
        #expect(fixture.navigation.page == .general)
    }

    @Test
    func readingRegionRespondsToTheWindowMonitorAndMouseFocus() async throws {
        let fixture = Fixture(readingOnly: true)
        defer { fixture.close() }
        try await fixture.ready()
        let notes = try #require(fixture.anchor("notes-row"))
        let scroll = try #require(notes.enclosingScrollView)
        #expect(scroll.documentView!.bounds.height > scroll.contentView.bounds.height)

        try await fixture.monitoredPress("l") { fixture.navigation.level == .reading }
        #expect(fixture.navigation.focusedRowID == "notes-row")
        #expect(fixture.navigation.focusedControlID == nil)
        let originalY = scroll.documentVisibleRect.minY
        try await fixture.monitoredPress("j") {
            abs(scroll.documentVisibleRect.minY - originalY) > 2
        }
        #expect(fixture.navigation.level == .reading)
        try await fixture.monitoredPress("\u{1b}") { fixture.navigation.isSidebarFocused }
        let readingPosition = scroll.documentVisibleRect.minY
        #expect(try fixture.press("g"))

        let visible = notes.convert(notes.bounds, to: nil)
            .intersection(scroll.contentView.convert(scroll.contentView.bounds, to: nil))
        #expect(!visible.isEmpty)
        let location = NSPoint(x: visible.midX, y: visible.midY)
        // Queue the complete click so native mouse tracking never waits for a release.
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: fixture.window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            NSApp.postEvent(event, atStart: false)
        }
        try await waitForTestCondition("Clicking notes restores their reading focus", dispatchAppKitEvents: true) {
            fixture.navigation.level == .reading && fixture.navigation.rowID == "notes-row"
        }
        #expect(try fixture.press("g"))
        #expect(abs(scroll.documentVisibleRect.minY - readingPosition) <= 1)
        #expect(!fixture.model.value)
        #expect(fixture.model.actions.isEmpty)
    }

    @Test
    func selectedModelOffscreenIsReachableWithoutActivatingEarlierModels() async throws {
        let models = (0..<64).map { "choice-\($0)" }
        let fixture = Fixture(models: models)
        defer { fixture.close() }
        fixture.model.text = models[61]
        try await fixture.ready()
        try await fixture.monitoredPress("l") { fixture.navigation.controlID == "model-choice-61" }
        try await fixture.monitoredPress("l") { fixture.navigation.controlID == "model-choice-62" }
        try await fixture.monitoredPress("l") { fixture.navigation.controlID == "model-choice-63" }
        let last = try #require(fixture.anchor("model-choice-63"))
        let scroll = try #require(last.enclosingScrollView)
        let rect = last.convert(last.bounds, to: scroll.documentView)
        #expect(scroll.documentVisibleRect.intersects(rect))
        #expect(fixture.model.text == models[61])
        try await fixture.monitoredPress("j") { fixture.navigation.controlID == "after-models" }
        try await fixture.monitoredPress("k") { fixture.navigation.controlID == "model-choice-61" }
        try await fixture.monitoredPress("h") { fixture.navigation.controlID == "model-choice-60" }
        try await fixture.monitoredPress(" ") { fixture.model.text == models[60] }
    }

    @MainActor
    private final class Model: ObservableObject {
        @Published var value = false
        @Published var choice = 0
        @Published var actions: [String] = []
        @Published var firstChoiceEnabled = true
        @Published var secondChoiceEnabled = true
        @Published var text = ""
        @Published var secure = ""
        @Published var editor = ""

        func text(for id: String) -> String {
            switch id {
            case "secure": secure
            case "editor": editor
            default: text
            }
        }
    }

    @MainActor
    private struct Content: View {
        @ObservedObject var model: Model
        @FocusState private var textFocused: Bool
        @FocusState private var secureFocused: Bool
        @FocusState private var editorFocused: Bool

        var body: some View {
            VStack(spacing: 18) {
                HStack {
                    Text("Automatic pronunciation")
                    Spacer()
                    Button("Toggle") { model.value.toggle() }
                        .settingsControl("toggle") { model.value.toggle() }
                }
                .padding(8)
                .settingsRow("toggle-row")

                HStack {
                    Text("Accent")
                    Spacer()
                    Button("First") { model.choice = 0; model.actions.append("first") }
                        .settingsControl("first-choice", isSelected: model.choice == 0) { model.choice = 0; model.actions.append("first") }
                        .disabled(!model.firstChoiceEnabled)
                    Button("Second") { model.choice = 1; model.actions.append("second") }
                        .settingsControl("second-choice", isSelected: model.choice == 1) { model.choice = 1; model.actions.append("second") }
                        .disabled(!model.secondChoiceEnabled)
                }
                .padding(8)
                .settingsRow("choices-row")

                HStack {
                    Text("Diagnostics")
                    Spacer()
                    Button("Open") { model.actions.append("open") }
                        .settingsControl("open-log") { model.actions.append("open") }
                    Button("Clear") { model.actions.append("clear") }
                        .settingsControl("clear-log") { model.actions.append("clear") }
                }
                .padding(8)
                .settingsRow("actions-row")

                TextField("Endpoint", text: $model.text)
                    .settingsField("text", focused: $textFocused)
                    .padding(8)
                    .settingsRow("text-row")
                SecureField("API key", text: $model.secure)
                    .settingsField("secure", focused: $secureFocused)
                    .padding(8)
                    .settingsRow("secure-row")
                TextEditor(text: $model.editor)
                    .settingsField("editor", focused: $editorFocused)
                    .frame(height: 100)
                    .padding(8)
                    .settingsRow("editor-row")
            }
            .buttonStyle(.plain)
            .padding(20)
        }
    }

    private struct ReadingContent: View {
        var body: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(0..<60) { index in
                        Text("Release note \(index): a readable description of the current version.")
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .settingsReadingArea("notes-row")
            }
        }
    }

    private struct ModelGridContent: View {
        @ObservedObject var model: Model
        let models: [String]

        var body: some View {
            ScrollView {
                VStack {
                    ModelChoiceGrid(models: models, selection: $model.text)
                    Button("After models") { model.actions.append("after") }
                        .settingsControl("after-models") { model.actions.append("after") }
                        .settingsRow("after-models")
                }
                .padding(20)
            }
        }
    }

    @MainActor
    private final class FixtureWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }

    @MainActor
    private final class Fixture {
        let model = Model()
        let navigation = SettingsNavigation()
        let window: NSWindow
        let host: NSHostingView<AnyView>
        private let readingOnly: Bool
        private let modelGrid: Bool

        init(readingOnly: Bool = false, models: [String] = []) {
            self.readingOnly = readingOnly
            modelGrid = !models.isEmpty
            _ = NSApplication.shared
            // The command-line test host must opt in before it can own a key window.
            NSApp.setActivationPolicy(.accessory)
            let screenFrame = NSScreen.screens.first?.frame ?? .zero
            window = FixtureWindow(contentRect: NSRect(x: screenFrame.minX, y: screenFrame.maxY - 640, width: 620, height: 640), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let content = readingOnly ? AnyView(ReadingContent())
                : modelGrid ? AnyView(ModelGridContent(model: model, models: models)) : AnyView(Content(model: model))
            host = NSHostingView(rootView: AnyView(content
                .environmentObject(navigation)
                .settingsKeyboardNavigation(navigation)))
            window.contentView = host
            window.setFrameTopLeftPoint(NSPoint(x: screenFrame.minX, y: screenFrame.maxY))
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }

        func ready() async throws {
            do {
                try await waitForTestCondition("Settings controls are mounted in an active key window", dispatchAppKitEvents: true) {
                    self.host.layoutSubtreeIfNeeded()
                    let mounted = self.modelGrid ? self.anchor("model-choices") != nil : self.readingOnly
                        ? self.anchor("notes-row")?.page == self.navigation.page
                        : self.anchor("editor-row")?.page == self.navigation.page && self.nativeFields.count >= 2
                    return NSApp.isActive && self.window.isKeyWindow && mounted
                }
            } catch {
                let mountedAnchors = descendants(of: SettingsAnchorView.self, in: host).map { "\($0.id):\($0.page.rawValue)" }
                print("Settings fixture: key=\(window.isKeyWindow), visible=\(window.isVisible), active=\(NSApp.isActive), anchors=\(mountedAnchors), fields=\(nativeFields.count), responder=\(String(describing: window.firstResponder))")
                throw error
            }
            navigation.focusSidebar()
            await nextTestMainQueueTurn()
            let screen = try #require(NSScreen.screens.first)
            try #require(window.frame.minX == screen.frame.minX && window.frame.maxY == screen.frame.maxY)
        }

        func anchor(_ id: String) -> SettingsAnchorView? {
            descendants(of: SettingsAnchorView.self, in: host).first { $0.id == id }
        }

        var nativeFields: [NSTextField] {
            descendants(of: NSTextField.self, in: host).filter(\.isEditable)
        }

        func enterRow(_ id: String) throws {
            navigation.focusSidebar()
            #expect(try press("l"))
            for _ in 0..<8 where navigation.rowID != id { #expect(try press("j")) }
            #expect(navigation.rowID == id)
        }

        func readyEditor(_ id: String) async throws -> NSTextView {
            do {
                try await waitForTestCondition("The \(id) field becomes the native text editor", dispatchAppKitEvents: true) {
                    self.host.layoutSubtreeIfNeeded()
                    return self.navigation.controlID == id && (self.window.firstResponder as? NSTextView)?.isEditable == true
                }
            } catch {
                let editors = nativeFields.map { "\(type(of: $0)): \($0.placeholderString ?? ""), editing=\($0.currentEditor() === window.firstResponder)" }
                print("Settings editor \(id): responder=\(String(describing: window.firstResponder)), control=\(navigation.controlID ?? "nil"), row=\(navigation.rowID ?? "nil"), fields=\(editors)")
                throw error
            }
            return try #require(window.firstResponder as? NSTextView)
        }

        func monitoredPress(_ key: String, until condition: () -> Bool) async throws {
            NSApp.postEvent(try event(key), atStart: false)
            try await waitForTestCondition("The settings window monitor handles \(key.debugDescription)", dispatchAppKitEvents: true, condition)
        }

        @discardableResult
        func press(_ key: String, isRepeat: Bool = false, modifiers: NSEvent.ModifierFlags = []) throws -> Bool {
            navigation.handle(try event(key, isRepeat: isRepeat, modifiers: modifiers), in: window)
        }

        func event(_ key: String, isRepeat: Bool = false, modifiers: NSEvent.ModifierFlags = [], window target: NSWindow? = nil) throws -> NSEvent {
            let codes: [String: UInt16] = ["h": 4, "j": 38, "k": 40, "l": 37, "g": 5, "G": 5, "i": 34, " ": 49, "\r": 36, "\t": 48, "\u{1b}": 53]
            return try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                windowNumber: (target ?? window).windowNumber, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: isRepeat, keyCode: codes[key] ?? 0))
        }

        private func descendants<T: NSView>(of type: T.Type, in view: NSView) -> [T] {
            (view as? T).map { [$0] } ?? view.subviews.flatMap { descendants(of: type, in: $0) }
        }

        func close() {
            host.rootView = AnyView(EmptyView())
            window.makeFirstResponder(nil)
            window.contentView = nil
            window.close()
        }
    }
}
