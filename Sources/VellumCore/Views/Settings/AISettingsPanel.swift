import SwiftUI

struct AISettingsPanel: View {
    @ObservedObject var navigation: SettingsNavigation
    let page: SettingsPage

    var body: some View {
        let target = AISettingsTarget(page: page, preferences: navigation.preferences)
        AISettingsForm(navigation: navigation, target: target, validation: navigation.session.validation(for: target.preset))
            .id(target.preset.id)
    }
}

private struct AISettingsForm: View {
    @Environment(\.appUILanguage) private var language
    @ObservedObject var navigation: SettingsNavigation
    let target: AISettingsTarget
    @ObservedObject var validation: AISettingsValidation
    @State private var browsing = false
    @State private var editingPrompt = false

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if let profile = target.profile, let model = target.modelOption {
                SettingsSection(language.text(.providerAndModelGroup)) {
                    providerRow
                    AISettingsValueRow(navigation: navigation, target: target, option: model)
                    if target.isCodex, let effort = target.effortOption {
                        effortRow(effort, model: model, profile: profile)
                    }
                }
            } else {
                SettingsSection(language.text(.aiConnectionGroup)) {
                    SettingsOptionRow(.provider, navigation: navigation)
                    AISettingsConnectionRow(target: target, navigation: navigation, field: .address)
                    AISettingsConnectionRow(target: target, navigation: navigation, field: .credential)
                }
            }
            checks
            if let profile = target.profile {
                promptSection(profile == .explanation ? .explanation : .conversation)
                if profile == .explanation {
                    SettingsSection(language.text(.aiExplanationPronunciation)) {
                        SettingsOptionRow(.aiAutoplay, navigation: navigation)
                        SettingsOptionRow(.aiAccent, navigation: navigation)
                    }
                }
            }
        }
        .toast(validation.notification)
        .onDisappear { validation.leaveEditor() }
    }

    private var providerRow: some View {
        let option = target.providerOption
        let title = option.title(language)
        return SettingsFormRow(title, subtitle: language.text(.aiProviderSummary(target.preset.id))) {
            SettingsChoiceMenu(title: title, choices: target.preferences.choices(option, language: language),
                               value: target.preset.id) { navigation.set(option, value: $0) }
        }
        .settingsAnchor(.option(option))
    }

    private func effortRow(_ option: SettingOption, model: SettingOption, profile: AIConfigurationProfile) -> some View {
        let current = target.preferences.value(option)
        let efforts = AISettingsEfforts(snapshot: validation.codexSettings, model: target.preferences.value(model),
                                        current: current, fallback: profile.defaultCodexReasoningEffort,
                                        offline: SettingsPreferences.reasoningEfforts)
        let supported = efforts.supported.map { levels in efforts.choices.filter { levels.contains($0) } } ?? efforts.choices
        let choices = supported.map { SettingChoice(value: $0, title: language.text(.reasoningEffortValue($0))) }
        let title = option.title(language)
        let issue = supported.contains(current) ? nil : language.text(.reasoningEffortUnsupported(current))
        return SettingsFormRow(title, issue: issue) {
            SettingsChoiceMenu(title: title, choices: choices, value: current) { value in
                navigation.set(option, value: value, supportedReasoningEfforts: supported)
            }
            .disabled(choices.isEmpty)
        }
        .settingsAnchor(.option(option))
    }

    private var checks: some View {
        SettingsSection(language.text(.aiChecksGroup)) {
            SettingsFormRow(language.text(.diagnosticsModels),
                            subtitle: language.text(target.profile == nil ? .aiCopyModelHint : .aiPickerHint)) {
                HStack(spacing: 8) {
                    if !validation.availableModels.isEmpty {
                        Button(language.text(.aiBrowseModels)) { browsing = navigation.commitInput() }
                            .buttonStyle(SettingsButtonStyle())
                            .sheet(isPresented: $browsing) {
                                AISettingsPicker(target: target, navigation: navigation, models: validation.availableModels)
                            }
                    }
                    Button(language.text(.fetchModels)) {
                        guard navigation.commitInput() else { return }
                        validation.run(for: target, fetchingModels: true, language: language)
                    }
                    .buttonStyle(SettingsButtonStyle())
                }
                .disabled(validation.isBusy)
            }
            .settingsAnchor(.ai(.models))
            HStack(spacing: 16) {
                AIConnectionStatusRow(status: validation.status, isBusy: validation.isBusy)
                Button(target.title(for: .test, language: language)) {
                    guard navigation.commitInput() else { return }
                    validation.run(for: target, fetchingModels: false, language: language)
                }
                .buttonStyle(SettingsButtonStyle())
                .fixedSize()
                .disabled(validation.isBusy)
            }
            .frame(minHeight: 56)
            .settingsAnchor(.ai(.test))
            DisclosureGroup(language.text(.diagnostics)) {
                VStack(alignment: .leading, spacing: 12) {
                    if let result = validation.notification {
                        FeedbackLabel(result.text, kind: result.kind)
                    }
                    AISettingsDiagnostics(target: target)
                }
                .padding(.vertical, 12)
            }
            .font(.system(size: 13, weight: .medium))
            .tint(VellumColors.mutedColor)
            .padding(.vertical, 10)
            .settingsAnchor(.ai(.diagnostics))
        }
    }

    private func promptSection(_ profile: AIPromptProfile) -> some View {
        let prompts = navigation.configuration.prompts
        return SettingsSection(language.text(.prompt)) {
            AISettingsValueRow(navigation: navigation, target: target,
                               option: profile == .explanation ? .explanationLanguage : .conversationLanguage)
            SettingsFormRow(language.text(.aiPromptTitle), subtitle: language.text(.promptFileHint), issue: prompts.issue(for: profile)) {
                Button(language.text(.aiEdit)) { editingPrompt = navigation.commitInput() }
                    .buttonStyle(SettingsButtonStyle())
                    .accessibilityLabel(language.text(.aiPromptTitle))
                    .sheet(isPresented: $editingPrompt) {
                        AISettingsPromptEditor(configuration: navigation.configuration, profile: profile)
                    }
            }
            .settingsAnchor(.ai(.prompt))
        }
    }
}

private struct AISettingsValueRow: View {
    @Environment(\.appUILanguage) private var language
    @ObservedObject var navigation: SettingsNavigation
    @ObservedObject private var session: AISettingsSession
    let target: AISettingsTarget
    let option: SettingOption
    @FocusState private var focused: Bool

    init(navigation: SettingsNavigation, target: AISettingsTarget, option: SettingOption) {
        self.navigation = navigation
        self.session = navigation.session
        self.target = target
        self.option = option
    }

    private var draft: AISettingsSession.Input? {
        guard let input = session.input, input.option == option, input.target.preset.id == target.preset.id else { return nil }
        return input
    }

    var body: some View {
        let current = target.preferences.value(option)
        let isModel = option == target.modelOption
        let fallback = isModel ? target.preset.defaultModel : AIPromptSettings.defaultTargetLanguage
        let placeholder = fallback.isEmpty ? language.text(.useCodexDefault) : fallback
        let label = isModel ? language.text(.aiEditModelID) : option.title(language)
        let codexModel = isModel && target.isCodex
        SettingsFormRow(codexModel ? language.text(.modelOverride) : option.title(language),
                        subtitle: codexModel ? language.text(.modelOverrideHint) : "", issue: draft?.issue) {
            HStack(spacing: 6) {
                if let draft, draft.text != current, draft.issue == nil {
                    Button(action: commit) {
                        Image(systemName: "checkmark").frame(width: 30, height: 30)
                    }
                    .buttonStyle(SettingsPlainButtonStyle())
                    .accessibilityLabel(language.text(.settingsApply))
                    .help(language.text(.settingsApply))
                } else if current != fallback || draft?.issue != nil {
                    Button {
                        if draft?.issue != nil { session.input = nil }
                        else { navigation.set(option, value: fallback) }
                    } label: {
                        Image(systemName: "arrow.counterclockwise").frame(width: 30, height: 30)
                    }
                    .buttonStyle(SettingsPlainButtonStyle())
                    .accessibilityLabel(language.text(draft?.issue == nil ? .aiUseDefault : .cancel))
                    .help(language.text(draft?.issue == nil ? .aiUseDefault : .cancel))
                }
                TextField(placeholder, text: Binding(get: { draft?.text ?? current }, set: { navigation.edit(option, text: $0, for: target) }))
                    .accessibilityLabel(label)
                    .focused($focused)
                    .settingsInputChrome(isFocused: focused)
                    .frame(width: 194)
                    .onSubmit(commit)
                    .onExitCommand {
                        if draft != nil { session.input = nil }
                        focused = false
                    }
                    .onChange(of: focused) { _, editing in if !editing { commit() } }
            }
        }
        .settingsAnchor(.option(option))
    }

    private func commit() {
        if draft != nil { navigation.commitInput() }
    }
}
