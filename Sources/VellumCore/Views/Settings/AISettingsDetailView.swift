import SwiftUI

enum AISettingsConfigurationPage: String, CaseIterable, Identifiable {
    case explanation
    case conversation

    var id: String { rawValue }

    var profile: AIConfigurationProfile {
        switch self {
        case .explanation:
            return .explanation
        case .conversation:
            return .conversation
        }
    }

    var promptProfile: AIPromptProfile {
        switch self {
        case .explanation:
            return .explanation
        case .conversation:
            return .conversation
        }
    }

    func title(language: AppUILanguage) -> String {
        switch self {
        case .explanation:
            return language.text(.aiExplanation)
        case .conversation:
            return language.text(.aiConversation)
        }
    }

    func subtitle(language: AppUILanguage) -> String {
        switch self {
        case .explanation:
            return language.text(.aiExplanationHeaderSubtitle)
        case .conversation:
            return language.text(.aiConversationHeaderSubtitle)
        }
    }
}

struct AIProviderSettingsDetailView: View {
    @Environment(\.appUILanguage) var language
    @State var providerID = "openai"
    @State var baseURL = ""
    @State var apiKey = ""
    @StateObject var validation = AISettingsValidation()

    var body: some View {
        SettingsPageBody {
            header
        } content: {
            SettingsPanel(title: language.text(.provider)) {
                ProviderChoiceGroup(selection: providerID) { id in
                    guard id != providerID else { return }
                    loadProviderSettings(for: id)
                    UserDefaults.standard.set(providerID, forKey: AISettingsKeys.providerSettingsSelectionID)
                }
            }
            if selectedPreset.format.usesCodexExecutable {
                codexSection
            } else {
                endpointSection
            }
            validationSection
        }
        .toast(validation.notification)
        .onAppear {
            loadProviderSelection()
        }
        .onDisappear {
            validation.invalidate()
        }
    }

    var isBusy: Bool {
        validation.isTesting || validation.isFetchingModels
    }

    var selectedPreset: AIProviderPreset {
        AIProviderPreset.preset(for: providerID)
    }

    private var header: some View {
        SettingsHeader(
            title: language.text(.aiProviders),
            subtitle: language.text(.aiProvidersHeaderSubtitle), systemImage: SettingsPage.aiProviders.systemImage
        )
    }

    private var endpointSection: some View {
        SettingsPanel(title: language.text(.endpoint)) {
            VStack(alignment: .leading, spacing: 14) {
                LabeledSettingsField(id: "base-url", title: language.text(.baseURL)) {
                    StyledTextField(
                        text: baseURLBinding,
                        placeholder: selectedPreset.baseURL,
                        systemImage: "link"
                    )
                }

                LabeledSettingsField(id: "api-key", title: language.text(.apiKey)) {
                    StyledSecureField(
                        text: credentialBinding,
                        placeholder: selectedPreset.id == "anthropic" ? "sk-ant-..." : "sk-..."
                    )
                }
            }
        }
    }

    private var codexSection: some View {
        SettingsPanel(title: language.text(.codex)) {
            VStack(alignment: .leading, spacing: 14) {
                LabeledSettingsField(id: "executable", title: language.text(.executable)) {
                    StyledTextField(
                        text: baseURLBinding,
                        placeholder: selectedPreset.baseURL,
                        systemImage: "terminal"
                    )
                }

                LabeledSettingsField(id: "profile", title: language.text(.profile)) {
                    StyledTextField(
                        text: credentialBinding,
                        placeholder: language.text(.useDefaultProfile),
                        systemImage: "person.crop.circle"
                    )
                }
            }
        }
    }

    private var validationSection: some View {
        SettingsPanel(title: language.text(.validation)) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button {
                        testConnection()
                    } label: {
                        Label(validation.isTesting ? language.text(.testing) : connectionTestTitle, systemImage: connectionTestIcon)
                    }
                    .buttonStyle(SettingsActionButtonStyle())
                    .settingsControl("test-connection", action: testConnection)
                    .disabled(isBusy)

                    Button {
                        fetchModels()
                    } label: {
                        Label(validation.isFetchingModels ? language.text(.fetching) : language.text(.fetchModels), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SettingsActionButtonStyle())
                    .settingsControl("fetch-models", action: fetchModels)
                    .disabled(isBusy)
                }
                .settingsRow("validation")
                Text(modelsSummary)
                    .font(.system(size: 12))
                    .foregroundStyle(VellumColors.mutedColor)
                    .fixedSize(horizontal: false, vertical: true)

                if validation.status.isIdle || isBusy {
                    AIConnectionStatusRow(status: validation.status, isBusy: isBusy)
                }

                if !validation.availableModels.isEmpty {
                    ModelPreviewGrid(models: validation.availableModels)
                }

                ConnectionDiagnostics(preset: selectedPreset, address: baseURL,
                                      codexProfile: selectedPreset.format.usesCodexExecutable ? apiKey : "")
            }
        }
    }

    var modelsSummary: String {
        if validation.isFetchingModels {
            return language.text(.fetchingModelsFrom(selectedPreset.name))
        }

        if validation.availableModels.isEmpty {
            return language.text(.providerModelsHint)
        }

        return language.text(.modelsLoaded(validation.availableModels.count))
    }

    var connectionTestTitle: String {
        selectedPreset.format.usesCodexExecutable ? language.text(.testCodex) : language.text(.testEndpoint)
    }

    var connectionTestIcon: String {
        selectedPreset.format.usesCodexExecutable ? "terminal" : "point.3.connected.trianglepath.dotted"
    }

    func currentConfiguration(requireModel: Bool) throws -> AIConfiguration {
        try AIConfiguration(
            baseURLString: baseURL,
            model: selectedPreset.defaultModel,
            apiKey: apiKey,
            providerFormat: selectedPreset.format,
            requireModel: requireModel
        )
    }

    private func loadProviderSelection() {
        let defaults = UserDefaults.standard
        let id = defaults.string(forKey: AISettingsKeys.providerSettingsSelectionID)
            ?? defaults.string(forKey: AISettingsKeys.providerID)
            ?? defaults.string(forKey: AISettingsKeys.conversationProviderID)
            ?? AIProviderPreset.presets.first?.id
            ?? AIProviderPreset.customID
        loadProviderSettings(for: id)
    }

    private func loadProviderSettings(for id: String) {
        let preset = AIProviderPreset.preset(for: id)
        let defaults = UserDefaults.standard
        validation.invalidate()
        providerID = preset.id
        apiKey = ""
        do {
            (baseURL, apiKey) = try AIConfiguration.connection(for: preset)
        } catch {
            baseURL = defaults.string(forKey: AISettingsKeys.baseURLKey(for: preset.id)) ?? preset.baseURL
            reportCredentialFailure(error)
        }
    }

    private var baseURLBinding: Binding<String> {
        Binding(get: { baseURL }, set: { value in
            let preset = selectedPreset
            do {
                let origin = AIProviderEndpoint(baseURL)?.origin
                try AIConfiguration.setBaseURL(value, for: preset)
                baseURL = value
                validation.invalidate()
                let endpoint = AIProviderEndpoint(value)
                guard !preset.format.usesCodexExecutable, origin != endpoint?.origin else { return }
                apiKey = ""
                if endpoint != nil { apiKey = try AIConfiguration.connection(for: preset).credential }
            } catch { reportCredentialFailure(error) }
        })
    }

    private var credentialBinding: Binding<String> {
        Binding(get: { apiKey }, set: { value in
            do {
                try AIConfiguration.setCredential(value, for: selectedPreset, address: baseURL)
                apiKey = value
                validation.invalidate()
            } catch { reportCredentialFailure(error) }
        })
    }

    private func reportCredentialFailure(_ error: Error) {
        validation.finish(validation.begin(), status: .failure(error.localizedDescription))
    }
}

struct AISettingsDetailView: View {
    @Environment(\.appUILanguage) var language
    @AppStorage(AppPreferenceKeys.aiExplanationAutoPronunciationEnabled) private var autoPronunciationEnabled = false
    @AppStorage(AppPreferenceKeys.aiExplanationAutoPronunciationAccent) private var autoPronunciationAccent = AIPronunciationAccentPreference.american.rawValue
    let page: AISettingsConfigurationPage
    @State var providerID = "openai"
    @State var model = ""
    @State var reasoningEffort = ""
    @StateObject var validation = AISettingsValidation()
    @State var targetLanguage = AIPromptSettings.defaultTargetLanguage
    @State var promptTemplate = AIPromptSettings.defaultTemplate
    @State private var providerAddress = ""
    @State private var codexProfile = ""
    @State private var isVariableReferenceExpanded = false
    @State private var isDiagnosticsExpanded = false

    var body: some View {
        SettingsPageBody {
            header
        } content: {
            modelSection
            validationSection
            if page == .explanation {
                pronunciationSection
            }
            promptSection
        }
        .toast(validation.notification)
        .onAppear {
            loadSettingsForCurrentPage()
            loadPromptSettings()
        }
        .onChange(of: page) { _, _ in
            loadSettingsForCurrentPage()
            loadPromptSettings()
        }
        .onDisappear {
            validation.invalidate()
        }
    }

    var isBusy: Bool {
        validation.isTesting || validation.isFetchingModels
    }

    var selectedPreset: AIProviderPreset {
        AIProviderPreset.preset(for: providerID)
    }

    var trimmedModelText: String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? language.text(.notSet) : trimmed
    }

    private var header: some View {
        SettingsHeader(
            title: page.title(language: language),
            subtitle: page.subtitle(language: language),
            systemImage: (page == .explanation ? SettingsPage.aiExplanation : .aiConversation).systemImage
        )
    }

    private var modelFieldTitle: String {
        selectedPreset.format.usesCodexExecutable ? language.text(.modelOverride) : language.text(.currentModel)
    }

    private var modelFieldPlaceholder: String {
        if selectedPreset.format.usesCodexExecutable {
            return language.text(.useCodexDefault)
        }
        return selectedPreset.defaultModel
    }

    private var modelSection: some View {
        SettingsPanel(title: language.text(.providerAndModelGroup)) {
            VStack(alignment: .leading, spacing: 14) {
                ProviderChoiceGroup(selection: providerID) { id in
                    guard id != providerID else { return }
                    loadProviderSelection(for: id)
                    saveUsageSettings()
                }
                VellumDivider(axis: .horizontal)
                LabeledSettingsField(id: "model", title: modelFieldTitle) {
                    StyledTextField(
                        text: modelBinding,
                        placeholder: modelFieldPlaceholder,
                        systemImage: "cube"
                    )
                }

                if !validation.availableModels.isEmpty {
                    ModelChoiceGrid(models: validation.availableModels, selection: modelBinding)
                }

                HStack(spacing: 10) {
                    Button {
                        fetchModels()
                    } label: {
                        Label(validation.isFetchingModels ? language.text(.fetching) : language.text(.fetchModels), systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SettingsActionButtonStyle())
                    .settingsControl("fetch-models", action: fetchModels)
                    .disabled(isBusy)

                    Text(modelsSummary)
                        .font(.system(size: 12))
                        .foregroundStyle(VellumColors.mutedColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer()
                }
                .settingsRow("fetch-models")

                if selectedPreset.format.usesCodexExecutable {
                    reasoningEffortField
                }
            }
        }
    }

    private var reasoningEffortField: some View {
        LabeledSettingsField(id: "reasoning", title: language.text(.reasoningDepth), fullWidth: true) {
            VStack(alignment: .leading, spacing: 8) {
                SettingsChoiceGrid(minimumWidth: 100) {
                    ForEach(reasoningEffortChoices, id: \.self) { effort in
                        Button {
                            selectReasoningEffort(effort)
                        } label: {
                            HStack(spacing: 6) {
                                Text(language.text(.reasoningEffortValue(effort)))
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                if reasoningEffort == effort {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(VellumColors.blueColor)
                                }
                            }
                        }
                        .buttonStyle(SettingsActionButtonStyle())
                        .settingsControl("reasoning-\(effort)", isSelected: reasoningEffort == effort, action: { selectReasoningEffort(effort) })
                        .overlay {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(reasoningEffort == effort ? VellumColors.borderColor.opacity(0.65) : .clear, lineWidth: 1)
                                .allowsHitTesting(false)
                        }
                        .disabled(knownModelReasoningEfforts.map { !$0.contains(effort) } ?? false)
                    }
                }

                if let unsupportedReasoningEffort {
                    Text(language.text(.reasoningEffortUnsupported(unsupportedReasoningEffort)))
                        .font(.system(size: 12))
                        .foregroundStyle(VellumColors.redColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var knownModelReasoningEfforts: [String]? {
        guard let configuration = displayedCodexConfiguration else { return nil }
        return validation.codexSettings?.model(for: configuration)?.supportedReasoningEfforts
    }

    private var reasoningEffortChoices: [String] {
        let models = validation.codexSettings?.models ?? []
        var choices = knownModelReasoningEfforts ?? models.reduce(models.first?.supportedReasoningEfforts ?? []) { efforts, model in
            efforts.filter { model.supportedReasoningEfforts.contains($0) }
        }
        for effort in [page.profile.defaultCodexReasoningEffort, reasoningEffort] where !effort.isEmpty && !choices.contains(effort) {
            choices.append(effort)
        }
        return choices
    }

    private var unsupportedReasoningEffort: String? {
        guard let configuration = displayedCodexConfiguration else { return nil }
        return validation.unsupportedReasoningEffort(configuration: configuration)
    }

    private var promptSection: some View {
        SettingsPanel(title: language.text(.prompt)) {
            VStack(alignment: .leading, spacing: 14) {
                LabeledSettingsField(id: "target-language", title: language.text(.promptTargetLanguage)) {
                    StyledTextField(
                        text: promptBinding($targetLanguage),
                        placeholder: AIPromptSettings.defaultTargetLanguage,
                        systemImage: "globe"
                    )
                }

                LabeledSettingsField(id: "prompt-template", title: language.text(.promptTemplate), fullWidth: true) {
                    StyledPromptEditor(text: promptBinding($promptTemplate))
                }

                DisclosureGroup(language.text(.promptVariables), isExpanded: $isVariableReferenceExpanded) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 168), spacing: 12)], spacing: 4) {
                        ForEach(AIPromptSettings.variableDescriptions) { variable in
                            PromptVariableChip(variable: variable)
                        }
                    }
                    .padding(.top, 6)
                }
                .font(.system(size: 12))
                .foregroundStyle(VellumColors.mutedColor)
                .tint(VellumColors.mutedColor)
                .settingsControl("prompt-variables", action: { isVariableReferenceExpanded.toggle() })
                .settingsRow("prompt-variables")

                HStack(spacing: 10) {
                    Button {
                        resetPromptSettings()
                    } label: {
                        Label(language.text(.promptReset), systemImage: "arrow.counterclockwise")
                    }
                    .buttonStyle(SettingsActionButtonStyle())
                    .settingsControl("reset-prompt", action: resetPromptSettings)

                    Text(language.text(.promptVariablesHint))
                        .font(.system(size: 12))
                        .foregroundStyle(VellumColors.mutedColor)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer()
                }
                .settingsRow("reset-prompt")
            }
        }
    }

    private var pronunciationSection: some View {
        SettingsPanel(title: language.text(.aiExplanationPronunciation)) {
            VStack(spacing: 0) {
                GeneralToggleRow(
                    id: "auto-pronunciation",
                    title: language.text(.aiExplanationAutoPronunciation),
                    subtitle: language.text(.aiExplanationAutoPronunciationSubtitle),
                    isOn: $autoPronunciationEnabled
                )

                if autoPronunciationEnabled {
                    VellumDivider(axis: .horizontal)
                    GeneralOptionRow(
                        id: "pronunciation-accent",
                        title: language.text(.aiExplanationPronunciationAccent)
                    ) {
                        AIPronunciationAccentSegmentedControl(
                            selection: $autoPronunciationAccent,
                            language: language
                        )
                    }
                }
            }
        }
    }

    private var validationSection: some View {
        SettingsPanel(title: language.text(.validation)) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Button {
                        testFunction()
                    } label: {
                        Label(validation.isTesting ? language.text(.testing) : language.text(.testModel), systemImage: "sparkles")
                    }
                    .buttonStyle(SettingsPrimaryButtonStyle())
                    .settingsControl("test-function", action: testFunction)
                    .disabled(isBusy || unsupportedReasoningEffort != nil)

                    Spacer()
                }
                .settingsRow("validation")

                if validation.isTesting {
                    AIConnectionStatusRow(status: validation.status, isBusy: validation.isTesting)
                }

                DisclosureGroup(language.text(.diagnostics), isExpanded: $isDiagnosticsExpanded) {
                    ConnectionDiagnostics(preset: selectedPreset, address: providerAddress,
                                          codexProfile: codexProfile, selectedModel: trimmedModelText)
                        .padding(.top, 8)
                }
                .font(.system(size: 12))
                .foregroundStyle(VellumColors.mutedColor)
                .tint(VellumColors.mutedColor)
                .padding(.top, 2)
                .settingsControl("diagnostics", action: { isDiagnosticsExpanded.toggle() })
                .settingsRow("diagnostics")
            }
        }
    }

    var modelsSummary: String {
        if validation.isFetchingModels {
            return language.text(.fetchingModelsFrom(selectedPreset.name))
        }

        if validation.availableModels.isEmpty {
            return selectedPreset.format.usesCodexExecutable
                ? language.text(.modelOverrideHint)
                : language.text(.modelChoicesHint)
        }

        return language.text(.modelsLoaded(validation.availableModels.count))
    }

    private var displayedCodexConfiguration: AIConfiguration? {
        guard selectedPreset.format.usesCodexExecutable else { return nil }
        return try? AIConfiguration(baseURLString: providerAddress, model: model, apiKey: codexProfile,
                                    providerFormat: .codexCLI, reasoningEffort: page.profile.codexReasoningEffort(reasoningEffort),
                                    requireModel: false)
    }

    func currentConfiguration(requireModel: Bool) throws -> AIConfiguration {
        let (baseURL, apiKey) = try AIConfiguration.connection(for: selectedPreset)

        return try AIConfiguration(
            baseURLString: baseURL,
            model: model,
            apiKey: apiKey,
            providerFormat: selectedPreset.format,
            reasoningEffort: selectedPreset.format.usesCodexExecutable ? page.profile.codexReasoningEffort(reasoningEffort) : reasoningEffort.nilIfEmpty,
            requireModel: requireModel
        )
    }

    private func loadSettingsForCurrentPage() {
        let defaults = UserDefaults.standard
        let id = defaults.string(forKey: page.profile.providerIDKey)
            ?? AIProviderPreset.presets.first?.id
            ?? AIProviderPreset.customID
        loadProviderSelection(for: id)
    }

    private func loadProviderSelection(for id: String) {
        let preset = AIProviderPreset.preset(for: id)
        let defaults = UserDefaults.standard
        validation.invalidate()
        do { try AIConfiguration.migrateLegacyProviderSettings(for: preset, defaults: defaults) }
        catch { validation.finish(validation.begin(), status: .failure(error.localizedDescription)) }
        providerID = preset.id
        providerAddress = defaults.string(forKey: AISettingsKeys.baseURLKey(for: preset.id)) ?? preset.baseURL
        codexProfile = preset.format.usesCodexExecutable ? defaults.string(forKey: AISettingsKeys.apiKeyKey(for: preset.id)) ?? "" : ""
        model = defaults.string(forKey: page.profile.modelKey(for: preset.id)) ?? preset.defaultModel
        let savedEffort = defaults.string(forKey: page.profile.reasoningEffortKey(for: preset.id))
        reasoningEffort = preset.format.usesCodexExecutable ? page.profile.codexReasoningEffort(savedEffort) : savedEffort ?? ""
    }

    private var modelBinding: Binding<String> {
        Binding(get: { model }, set: { value in
            guard model != value else { return }
            model = value
            saveUsageSettings()
            validation.invalidate(clearModels: false)
        })
    }

    private func selectReasoningEffort(_ effort: String) {
        guard effort != reasoningEffort else { return }
        reasoningEffort = effort
        saveUsageSettings()
        validation.invalidate(clearModels: false)
    }

    private func promptBinding(_ field: Binding<String>) -> Binding<String> {
        Binding(get: { field.wrappedValue }, set: { value in
            guard field.wrappedValue != value else { return }
            field.wrappedValue = value
            savePromptSettings()
        })
    }

    private func saveUsageSettings() {
        let preset = selectedPreset
        let defaults = UserDefaults.standard
        let profile = page.profile
        defaults.set(preset.id, forKey: profile.providerIDKey)
        defaults.set(preset.format.rawValue, forKey: profile.providerFormatKey)
        defaults.set(model, forKey: profile.modelKey(for: preset.id))
        if let effort = reasoningEffort.nilIfEmpty {
            defaults.set(effort, forKey: profile.reasoningEffortKey(for: preset.id))
        } else {
            defaults.removeObject(forKey: profile.reasoningEffortKey(for: preset.id))
        }
    }

    private func loadPromptSettings() {
        let configuration = AIPromptSettings.current(profile: page.promptProfile)
        targetLanguage = configuration.targetLanguage
        promptTemplate = configuration.template
    }

    private func savePromptSettings() {
        AIPromptSettings.save(
            AIPromptConfiguration(
                targetLanguage: targetLanguage,
                template: promptTemplate
            ),
            profile: page.promptProfile
        )
    }

    private func resetPromptSettings() {
        AIPromptSettings.reset(profile: page.promptProfile)
        targetLanguage = AIPromptSettings.defaultTargetLanguage
        promptTemplate = page.promptProfile.defaultTemplate
    }
}

private struct AIPronunciationAccentSegmentedControl: View {
    @Binding var selection: String
    let language: AppUILanguage

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AIPronunciationAccentPreference.allCases) { option in
                GeneralSegmentButton(
                    id: "accent-\(option.rawValue)",
                    title: option.title(language: language),
                    systemImage: option.systemImage,
                    isSelected: selection == option.rawValue
                ) {
                    selection = option.rawValue
                }
            }
        }
        .padding(3)
        .background(VellumColors.backgroundDeepColor.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct ConnectionDiagnostics: View {
    let preset: AIProviderPreset
    let address: String
    let codexProfile: String
    var selectedModel: String?
    @Environment(\.appUILanguage) private var language

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
            if preset.format.usesCodexExecutable {
                row(.command, address.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? preset.baseURL)
                row(.profile, codexProfile.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? language.text(.defaultStatus))
            } else {
                let baseURL = AIProviderEndpoint(address)?.url
                row(.diagnosticsRequest, baseURL.map {
                    AIProviderEndpoint.route(preset.format == .anthropicMessages ? .messages : .chatCompletions, from: $0).absoluteString
                } ?? language.text(.aiInvalidBaseURL))
                row(.diagnosticsModels, baseURL.map { AIProviderEndpoint.route(.models, from: $0).absoluteString }
                    ?? language.text(.aiInvalidBaseURL))
            }
            if let selectedModel { row(.selected, selectedModel) }
        }
    }

    private func row(_ label: AppText, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(language.text(label))
                .font(.system(size: 11))
                .foregroundStyle(VellumColors.mutedColor)
            Text(verbatim: value)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(VellumColors.foregroundColor)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
    }
}

private struct LabeledSettingsField<Content: View>: View {
    let id: String
    let title: String
    var fullWidth = false
    @ViewBuilder let content: Content

    var body: some View {
        let layout = fullWidth
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
            : AnyLayout(SettingsOptionBand(expandingField: true))
        layout {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(VellumColors.foregroundColor)

            content
        }
        .settingsRow(id)
    }
}

private struct StyledTextField: View {
    @EnvironmentObject private var navigation: SettingsNavigation
    @Binding var text: String
    let placeholder: String
    let systemImage: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: systemImage)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(navigation.focusedControlID == systemImage ? VellumColors.blueColor : VellumColors.mutedColor)
                .frame(width: 16)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(VellumColors.foregroundColor)
                .textSelection(.enabled)
                .settingsField(systemImage, focused: $isFocused)
        }
        .settingsInputChrome(isFocused: navigation.focusedControlID == systemImage)
    }
}

private struct StyledSecureField: View {
    @EnvironmentObject private var navigation: SettingsNavigation
    @Binding var text: String
    let placeholder: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "key.fill")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(navigation.focusedControlID == "api-key" ? VellumColors.blueColor : VellumColors.mutedColor)
                .frame(width: 16)

            SecureField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(VellumColors.foregroundColor)
                .settingsField("api-key", focused: $isFocused)
        }
        .settingsInputChrome(isFocused: navigation.focusedControlID == "api-key")
    }
}

private struct StyledPromptEditor: View {
    @EnvironmentObject private var navigation: SettingsNavigation
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 12.5, design: .monospaced))
            .foregroundStyle(VellumColors.foregroundColor)
            .scrollContentBackground(.hidden)
            .background(Color.clear)
            .settingsField("prompt-template", focused: $isFocused)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(height: 260)
            .background(VellumColors.panelColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(navigation.focusedControlID == "prompt-template" ? VellumColors.blueColor.opacity(0.8) : VellumColors.borderColor.opacity(0.45), lineWidth: 1)
            }
    }
}

private struct PromptVariableChip: View {
    let variable: AIPromptVariableDescription
    @Environment(\.appUILanguage) private var language

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("{{\(variable.name)}}")
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(VellumColors.foregroundColor)
                .lineLimit(1)

            Text(language.description(of: variable))
                .font(.system(size: 12))
                .foregroundStyle(VellumColors.mutedColor)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: 48, alignment: .topLeading)
    }
}

private extension View {
    func settingsInputChrome(isFocused: Bool) -> some View {
        self
            .padding(.horizontal, 11)
            .frame(height: 34)
            .background(VellumColors.panelColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(isFocused ? VellumColors.blueColor.opacity(0.8) : VellumColors.borderColor.opacity(0.45), lineWidth: 1)
            }
    }
}

// Every interactive choice stays mounted, including options below the visible page.
// All cells in a group share the same height, so layout doesn't depend on scroll position.
private struct SettingsChoiceGrid: Layout {
    let minimumWidth: CGFloat
    private let gap: CGFloat = 6

    private func metrics(width: CGFloat, count: Int) -> (columns: Int, cellWidth: CGFloat) {
        let columns = max(1, Int(min(CGFloat(count), (width + gap) / (minimumWidth + gap))))
        return (columns, max(0, (width - CGFloat(columns - 1) * gap) / CGFloat(columns)))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? minimumWidth
        let (columns, cellWidth) = metrics(width: width, count: subviews.count)
        let height = subviews[0].sizeThatFits(.init(width: cellWidth, height: nil)).height
        let rows = (subviews.count + columns - 1) / columns
        return CGSize(width: width, height: CGFloat(rows) * height + CGFloat(rows - 1) * gap)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let (columns, cellWidth) = metrics(width: bounds.width, count: subviews.count)
        let rows = (subviews.count + columns - 1) / columns
        let height = (bounds.height - CGFloat(rows - 1) * gap) / CGFloat(rows)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index % columns) * (cellWidth + gap),
                                      y: bounds.minY + CGFloat(index / columns) * (height + gap)),
                          proposal: .init(width: cellWidth, height: height))
        }
    }
}

private struct ProviderChoiceGroup: View {
    let selection: String
    let select: (String) -> Void

    var body: some View {
        SettingsChoiceGrid(minimumWidth: 111) {
            ForEach(AIProviderPreset.presets) { preset in
                ProviderPresetRow(preset: preset, isSelected: preset.id == selection) {
                    select(preset.id)
                }
            }
        }
        .settingsRow("providers")
    }
}

private struct ProviderPresetRow: View {
    @Environment(\.appUILanguage) private var language
    let preset: AIProviderPreset
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(preset.name)
                    .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? VellumColors.foregroundColor : VellumColors.mutedColor)
                    .lineLimit(1)
                Spacer(minLength: 0)

                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(VellumColors.blueColor)
                    .frame(width: 16)
                    .opacity(isSelected ? 1 : 0)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 31)
            .background(
                isSelected ? VellumColors.selectionColor.opacity(0.65) : (isHovered ? VellumColors.panelColor : .clear),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(preset.localizedSummary(language: language))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .settingsControl("provider-\(preset.id)", isSelected: isSelected, action: action)
        .onHover { isHovered = $0 }
    }
}

private extension AIProviderPreset {
    func localizedSummary(language: AppUILanguage) -> String {
        switch language {
        case .english:
            return summary
        case .chinese:
            switch id {
            case "openai":
                return "OpenAI 官方 API。"
            case "deepseek":
                return "DeepSeek API。"
            case "siliconflow":
                return "硅基流动 API。"
            case "anthropic":
                return "Claude 官方 API。"
            case "codex-cli":
                return "本地 Codex。"
            default:
                return "任意 OpenAI 兼容端点。"
            }
        }
    }
}

struct ModelChoiceGrid: View {
    let models: [String]
    @Binding var selection: String
    @State private var hoveredModel: String?

    var body: some View {
        SettingsChoiceGrid(minimumWidth: 168) {
            ForEach(models, id: \.self) { model in
                Button {
                    selection = model
                } label: {
                    HStack(spacing: 8) {
                        Text(model)
                            .font(.system(size: 11.5, weight: selection == model ? .medium : .regular, design: .monospaced))
                            .foregroundStyle(VellumColors.foregroundColor)
                            .lineLimit(1)

                        Spacer(minLength: 0)

                        if selection == model {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(VellumColors.blueColor)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 30)
                    .background(selection == model || hoveredModel == model ? VellumColors.panelElevatedColor : VellumColors.panelColor)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(VellumColors.borderColor.opacity(selection == model || hoveredModel == model ? 0.85 : 0.55), lineWidth: 1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(model)
                .accessibilityAddTraits(selection == model ? .isSelected : [])
                .settingsControl("model-\(model)", isSelected: selection == model, action: { selection = model })
                .onHover { hoveredModel = $0 ? model : nil }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsRow("model-choices")
    }
}

private struct ModelPreviewGrid: View {
    let models: [String]

    private let columns = [
        GridItem(.adaptive(minimum: 180), spacing: 8)
    ]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            ForEach(models, id: \.self) { model in
                Text(model)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(VellumColors.foregroundColor)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 30)
                    .background(VellumColors.panelColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(VellumColors.borderColor.opacity(0.45), lineWidth: 1)
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingsActionButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .regular))
            .foregroundStyle(VellumColors.foregroundColor)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(
                configuration.isPressed
                ? VellumColors.selectionColor.opacity(0.72)
                : (isHovered ? VellumColors.panelColor : VellumColors.panelColor.opacity(0.35)),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(VellumColors.borderColor.opacity(isHovered ? 0.8 : 0.4), lineWidth: 1)
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

private struct SettingsPrimaryButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(VellumColors.backgroundDeepColor)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(
                configuration.isPressed
                ? VellumColors.foregroundColor.opacity(0.8)
                : VellumColors.foregroundColor.opacity(isHovered ? 1 : 0.92),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
