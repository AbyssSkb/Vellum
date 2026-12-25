import SwiftUI

enum SettingsAIDetail: Hashable {
    case field(SettingOption)
    case address, credential, test, models, diagnostics, prompt
}

/// The connection being configured is independent of both usage profiles.
@MainActor
struct AISettingsTarget {
    let page: SettingsPage
    let preferences: SettingsPreferences
    let profile: AIConfigurationProfile?
    let providerOption: SettingOption
    let preset: AIProviderPreset

    init(page: SettingsPage, preferences: SettingsPreferences) {
        self.page = page
        self.preferences = preferences
        switch page {
        case .aiProviders: profile = nil; providerOption = .provider
        case .aiExplanation: profile = .explanation; providerOption = .explanationProvider
        case .aiConversation: profile = .conversation; providerOption = .conversationProvider
        default: preconditionFailure("Expected an AI settings page")
        }
        preset = AIProviderPreset.preset(for: preferences.value(providerOption))
    }

    var modelOption: SettingOption? {
        profile.map { $0 == .explanation ? .explanationModel : .conversationModel }
    }

    var effortOption: SettingOption? {
        profile.map { $0 == .explanation ? .explanationEffort : .conversationEffort }
    }

    var isCodex: Bool { preset.format.usesCodexExecutable }
    var address: String { AIConfiguration.storedAddress(for: preset, defaults: preferences.defaults) }

    fileprivate func credentialSummary(_ language: AppUILanguage) -> String {
        guard isCodex else { return language.text(.aiKeyHint) }
        let saved = preferences.defaults.string(forKey: AISettingsKeys.apiKeyKey(for: preset.id))
        return saved?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? language.text(.defaultStatus)
    }

    /// The URL editor alone shows the complete stored address. An old, invalid
    /// URL may contain embedded credentials; even a valid one can have a token in its query.
    func displayAddress(_ language: AppUILanguage, route: AIProviderEndpoint.Route? = nil) -> String {
        if isCodex { return address }
        guard let endpoint = AIProviderEndpoint(address) else { return language.text(.aiInvalidBaseURL) }
        let url = route.map { AIProviderEndpoint.route($0, from: endpoint.url) } ?? endpoint.url
        return String(url.absoluteString.prefix { $0 != "?" && $0 != "#" })
    }

    func configuration(fetchingModels: Bool) throws -> AIConfiguration {
        if let profile {
            return try AIConfiguration.current(
                profile: profile, requireModel: !fetchingModels && !isCodex, defaults: preferences.defaults
            )
        }
        let (address, key) = try AIConfiguration.connection(for: preset, defaults: preferences.defaults)
        return try AIConfiguration(baseURLString: address, model: preset.defaultModel, apiKey: key,
                                   providerFormat: preset.format, requireModel: false)
    }

    func title(for detail: SettingsAIDetail, language: AppUILanguage) -> String {
        switch detail {
        case .field(let option): option.title(language)
        case .address: language.text(isCodex ? .executable : .baseURL)
        case .credential: language.text(isCodex ? .profile : .apiKey)
        case .models: language.text(.fetchModels)
        case .test: language.text(profile != nil ? .testModel : (isCodex ? .testCodex : .testEndpoint))
        case .diagnostics: language.text(.diagnostics)
        case .prompt: language.text(.aiPromptTitle)
        }
    }
}

/// Lives only in the explicitly presented credential sheet. Capture the origin
/// with the key so a concurrent change of server cannot rebind the draft.
struct AISettingsCredentialDraft {
    private let preset: AIProviderPreset
    private let defaults: UserDefaults
    private let credentials: any ProviderCredentialStore
    let address: String
    var value: String

    @MainActor
    init(target: AISettingsTarget, credentials: any ProviderCredentialStore = KeychainProviderCredentials.shared) throws {
        preset = target.preset
        defaults = target.preferences.defaults
        self.credentials = credentials
        (address, value) = try AIConfiguration.connection(for: preset, defaults: defaults, credentials: credentials)
    }

    func save() throws {
        try AIConfiguration.setCredential(value.trimmingCharacters(in: .whitespacesAndNewlines),
                                          for: preset, address: address, defaults: defaults, credentials: credentials)
    }
}

struct AISettingsConnectionRow: View {
    let target: AISettingsTarget
    let navigation: SettingsNavigation
    let field: SettingsAIDetail
    @Environment(\.appUILanguage) private var language
    @State private var editing = false

    var body: some View {
        let title = target.title(for: field, language: language)
        let subtitle = field == .address ? target.displayAddress(language) : target.credentialSummary(language)
        SettingsFormRow(title, subtitle: subtitle) {
            Button(language.text(.aiEdit)) { editing = true }
                .buttonStyle(SettingsButtonStyle())
                .accessibilityLabel(title)
                .sheet(isPresented: $editing) {
                    AISettingsConnectionEditor(target: target, navigation: navigation, field: field)
                }
        }
        .settingsAnchor(.ai(field))
    }
}

private struct AISettingsConnectionEditor: View {
    let target: AISettingsTarget
    let navigation: SettingsNavigation
    let field: SettingsAIDetail
    @Environment(\.appUILanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var address = ""
    @State private var credential: AISettingsCredentialDraft?
    @State private var errorMessage: String?

    var body: some View {
        let title = target.title(for: field, language: language)
        AISettingsSheet(title: title, subtitle: target.preferences.display(.provider, language: language)) {
            Group {
                if field == .address {
                    TextField(target.isCodex ? title : target.preset.baseURL, text: $address)
                } else if let draft = Binding($credential) {
                    if target.isCodex {
                        TextField(language.text(.useDefaultProfile), text: draft.value)
                    } else {
                        SecureField(title, text: draft.value).privacySensitive()
                    }
                }
            }
            .accessibilityLabel(title)
            .focused($focused)
            .settingsInputChrome(isFocused: focused)
            .onAppear { focused = true }
            if !target.isCodex {
                if field == .address {
                    Text(language.text(.aiAddressHint)).foregroundStyle(VellumColors.mutedColor)
                } else if let credential, let origin = AIProviderEndpoint(credential.address)?.origin {
                    Text(language.text(.aiKeyOrigin(origin))).foregroundStyle(VellumColors.mutedColor)
                }
            }
            if let errorMessage {
                AIConnectionStatusRow(status: .failure(errorMessage), isBusy: false)
            }
            HStack {
                if field == .address {
                    Button(language.text(.aiUseDefault)) { address = target.preset.baseURL }
                        .buttonStyle(SettingsButtonStyle())
                }
                Spacer()
                AISettingsSheetActions(label: field == .credential && credential == nil ? .aiEditorRetry : .settingsApply,
                                       action: apply)
            }
        }
        .onAppear {
            if field == .credential { loadCredential() } else { address = target.address }
        }
        .onDisappear { credential = nil; address = "" }
    }

    private func loadCredential() {
        do {
            credential = try AISettingsCredentialDraft(target: target)
            errorMessage = nil
        } catch { display(error) }
    }

    private func apply() {
        do {
            if field == .credential {
                guard let credential else { loadCredential(); return }
                try credential.save()
            } else {
                let value = address.trimmingCharacters(in: .whitespacesAndNewlines)
                if target.isCodex {
                    guard !value.isEmpty else { throw AIExplanationError.missingCodexExecutable }
                } else {
                    guard AIProviderEndpoint(value) != nil else { throw AIExplanationError.invalidBaseURL }
                }
                try AIConfiguration.setBaseURL(value, for: target.preset, defaults: target.preferences.defaults)
            }
            navigation.session.invalidate()
            navigation.refresh()
            dismiss()
        } catch {
            display(error)
            focused = true
        }
    }

    private func display(_ error: Error) {
        errorMessage = (error as? AIExplanationError)?.message(language: language) ?? error.localizedDescription
    }
}

struct AISettingsDiagnostics: View {
    let target: AISettingsTarget
    @Environment(\.appUILanguage) private var language

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 12) {
            row(.provider, target.preferences.display(target.providerOption, language: language))
            if target.isCodex {
                row(.command, target.address)
                row(.profile, target.credentialSummary(language))
            } else {
                let request: AIProviderEndpoint.Route = target.preset.format == .anthropicMessages ? .messages : .chatCompletions
                row(.diagnosticsRequest, target.displayAddress(language, route: request))
                row(.diagnosticsModels, target.displayAddress(language, route: .models))
            }
            if let model = target.modelOption {
                row(.model, target.preferences.display(model, language: language))
            }
            if target.isCodex, let effort = target.effortOption {
                row(.reasoningDepth, target.preferences.display(effort, language: language))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ label: AppText, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(language.text(label)).foregroundStyle(VellumColors.mutedColor)
            Text(verbatim: value)
                .font(.system(size: 12.5, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
    }
}

struct AISettingsSheet<Content: View>: View {
    let title: String
    let subtitle: String
    var width: CGFloat = 460
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 17, weight: .medium)).accessibilityAddTraits(.isHeader)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(VellumColors.mutedColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content()
        }
        .font(.system(size: 13))
        .foregroundStyle(VellumColors.foregroundColor)
        .padding(22)
        .frame(width: width, alignment: .leading)
        .background(VellumColors.backgroundColor)
        .preferredColorScheme(.dark)
    }
}

struct AISettingsSheetActions: View {
    @Environment(\.appUILanguage) private var language
    @Environment(\.dismiss) private var dismiss
    var label: AppText = .settingsApply
    var enabled = true
    let action: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button(language.text(.cancel)) { dismiss() }
                .buttonStyle(SettingsButtonStyle())
                .keyboardShortcut(.cancelAction)
            Button(language.text(label), action: action)
                .buttonStyle(SettingsButtonStyle(primary: true))
                .keyboardShortcut(.defaultAction)
                .disabled(!enabled)
        }
        .fixedSize()
    }
}
