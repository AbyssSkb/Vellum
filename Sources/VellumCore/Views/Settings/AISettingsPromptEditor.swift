import SwiftUI

enum AISettingsPromptPreview {
    private static let sample = AIExplanationContext(
        selectedText: "refraction",
        previousParagraph: "Light travels at different speeds in air and water.",
        currentParagraph: "This change in direction is called refraction.",
        nextParagraph: "A straw in a glass of water appears bent at the surface.",
        nearbyText: "Light changes speed and direction as it enters the water.",
        fileName: "Light and Water.pdf", directoryName: "Science", outlineTitle: "Optics", pageNumbers: [12],
        anchoredContext: "This change in direction is called <selected>refraction</selected>."
    )

    static func render(_ configuration: AIPromptConfiguration, profile: AIPromptProfile) -> String {
        switch profile {
        case .explanation: return AIPromptRenderer.render(context: sample, configuration: configuration).combined
        case .conversation: return AIConversationPromptRenderer.systemPrompt(context: sample, configuration: configuration)
        }
    }
}

struct AISettingsPromptEditor: View {
    private let profile: AIPromptProfile
    private let defaults: UserDefaults
    private let targetLanguage: String
    @ObservedObject private var prompts: SettingsPrompts
    @Environment(\.appUILanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var original: String?
    @State private var draft = ""
    @State private var selection: TextSelection?
    @State private var showingPreview = false
    @State private var confirmReset = false
    @State private var confirmReload = false
    @State private var errorMessage: String?

    init(configuration: SettingsConfiguration, profile: AIPromptProfile) {
        self.profile = profile
        defaults = configuration.preferences.defaults
        targetLanguage = configuration.preferences.value(profile == .explanation ? .explanationLanguage : .conversationLanguage)
        prompts = configuration.prompts
    }

    var body: some View {
        let conflict = prompts.hasChanged(profile, since: original)
        AISettingsSheet(title: language.text(.aiPromptTitle),
                        subtitle: language.text(.promptTargetLanguage) + ": " + targetLanguage, width: 600) {
            HStack(spacing: 12) {
                if showingPreview {
                    Text(language.text(.aiOfflineSample)).foregroundStyle(VellumColors.mutedColor)
                } else {
                    variables
                }
                Spacer()
                Button(language.text(showingPreview ? .promptTemplate : .aiPromptPreview)) {
                    showingPreview.toggle()
                    focused = !showingPreview
                }
                .buttonStyle(SettingsButtonStyle())
            }
            editor
            if conflict {
                HStack(spacing: 10) {
                    AIConnectionStatusRow(status: .failure(language.text(.promptFileConflict)), isBusy: false)
                    Button(language.text(.aiPromptReload)) { confirmReload = true }
                        .buttonStyle(SettingsButtonStyle())
                        .fixedSize()
                        .confirmationDialog(language.text(.aiPromptReloadConfirmation), isPresented: $confirmReload,
                                            titleVisibility: .visible) {
                            Button(language.text(.aiPromptReload), role: .destructive, action: reload)
                            Button(language.text(.cancel), role: .cancel) {}
                        }
                }
            } else if let message = errorMessage ?? prompts.issue(for: profile) {
                AIConnectionStatusRow(status: .failure(message), isBusy: false)
            }
            HStack {
                Button(language.text(.promptReset)) { confirmReset = true }
                    .buttonStyle(SettingsButtonStyle(destructive: true))
                    .disabled(conflict)
                    .confirmationDialog(language.text(.aiPromptResetConfirmation), isPresented: $confirmReset,
                                        titleVisibility: .visible) {
                        Button(language.text(.promptReset), role: .destructive) { replaceDraft(profile.defaultTemplate) }
                        Button(language.text(.cancel), role: .cancel) {}
                    }
                Spacer()
                AISettingsSheetActions(enabled: !conflict, action: save)
            }
        }
        .onAppear(perform: reload)
    }

    private var editor: some View {
        let border = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return ZStack(alignment: .topLeading) {
            // Keep the native text view alive across previews for selection, scroll position and undo.
            TextEditor(text: Binding(get: { draft }, set: { draft = $0; errorMessage = nil }), selection: $selection)
                .scrollContentBackground(.hidden)
                .accessibilityLabel(language.text(.promptTemplate))
                .focused($focused)
                .focusEffectDisabled()
                .opacity(showingPreview ? 0 : 1)
                .disabled(showingPreview)
                .accessibilityHidden(showingPreview)
            if showingPreview {
                ScrollView {
                    if let template = SettingsPrompts.validTemplate(draft) {
                        let prompt = AIPromptConfiguration(targetLanguage: targetLanguage, template: template)
                        Text(verbatim: AISettingsPromptPreview.render(prompt, profile: profile))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        AIConnectionStatusRow(status: .failure(language.text(.promptFileInvalid)), isBusy: false)
                    }
                }
            }
        }
        .font(.system(size: 13, design: .monospaced))
        .padding(10)
        .frame(height: 300)
        .background(VellumColors.panelColor, in: border)
        .overlay(border.strokeBorder(focused ? VellumColors.blueColor : VellumColors.borderColor))
    }

    private var variables: some View {
        let choices = AIPromptSettings.variableDescriptions.map { variable in
            let token = "{{\(variable.name)}}"
            return SettingChoice(value: token, title: "\(token)  ·  \(language.description(of: variable))")
        }
        return SettingsChoiceMenu(title: language.text(.promptVariables), choices: choices,
                                  value: "", width: nil, select: insert)
            .help(language.text(.promptVariablesHint))
    }

    private func insert(_ token: String) {
        let range: Range<String.Index>
        if let selection, case .selection(let selected) = selection.indices {
            range = selected
        } else {
            range = draft.endIndex..<draft.endIndex
        }
        let offset = range.lowerBound.utf16Offset(in: draft) + token.utf16.count
        draft.replaceSubrange(range, with: token)
        errorMessage = nil
        selection = TextSelection(insertionPoint: String.Index(utf16Offset: offset, in: draft))
        focused = true
    }

    private func reload() {
        prompts.reload()
        original = prompts.source(for: profile)
        if let original, SettingsPrompts.validTemplate(original) != nil {
            replaceDraft(original)
        } else {
            replaceDraft(AIPromptSettings.current(profile: profile, defaults: defaults).template)
        }
    }

    private func replaceDraft(_ text: String) {
        selection = nil
        draft = text
        showingPreview = false
        errorMessage = nil
        focused = true
    }

    private func save() {
        do {
            if draft.utf8.elementsEqual(profile.defaultTemplate.utf8) {
                try prompts.reset(profile, replacing: original)
            } else {
                try prompts.save(draft, for: profile, replacing: original)
            }
            original = prompts.source(for: profile)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
