import SwiftUI

@MainActor
final class AISettingsValidation: ObservableObject {
    @Published var status: AIConnectionStatus = .idle
    @Published private(set) var notification: ToastMessage?
    @Published private(set) var availableModels: [String] = []
    @Published private(set) var codexSettings: CodexSettingsSnapshot?
    @Published private(set) var isTesting = false
    @Published private(set) var isFetchingModels = false
    private var requestID: UUID?
    private var requestTask: Task<Void, Never>?

    func begin(fetchingModels: Bool = false) -> UUID {
        requestTask?.cancel()
        requestTask = nil
        notification = nil
        let id = UUID()
        requestID = id
        isTesting = !fetchingModels
        isFetchingModels = fetchingModels
        return id
    }

    @discardableResult
    func start(
        fetchingModels: Bool = false,
        operation: @escaping @MainActor (UUID) async -> Void
    ) -> UUID {
        let id = begin(fetchingModels: fetchingModels)
        requestTask = Task { @MainActor in
            guard isCurrent(id) else { return }
            await operation(id)
        }
        return id
    }

    func isCurrent(_ id: UUID) -> Bool {
        requestID == id
    }

    func finish(
        _ id: UUID,
        status: AIConnectionStatus,
        models: [String]? = nil,
        codexSettings: CodexSettingsSnapshot? = nil
    ) {
        guard isCurrent(id) else { return }
        requestID = nil
        requestTask = nil
        self.status = status
        switch status {
        case .success(let message):
            notification = ToastMessage(message, kind: .success)
        case .failure(let message):
            notification = ToastMessage(message, kind: .error)
        case .idle, .working:
            notification = nil
        }
        if let models { availableModels = models }
        if let codexSettings { self.codexSettings = codexSettings }
        isTesting = false
        isFetchingModels = false
    }

    var isBusy: Bool { isTesting || isFetchingModels }

    func invalidate(clearModels: Bool = true) {
        if !clearModels && isFetchingModels { return }
        leaveEditor()
        if clearModels {
            availableModels.removeAll()
            codexSettings = nil
        }
    }

    // Leaving the editor cancels even a catalog request, but keeps completed results.
    func leaveEditor() {
        requestTask?.cancel()
        requestTask = nil
        requestID = nil
        status = .idle
        notification = nil
        isTesting = false
        isFetchingModels = false
    }

    func unsupportedReasoningEffort(configuration: AIConfiguration) -> String? {
        guard configuration.providerFormat.usesCodexExecutable,
              let codexSettings,
              let model = codexSettings.model(for: configuration),
              let effort = configuration.reasoningEffort,
              !model.supportedReasoningEfforts.contains(effort) else { return nil }
        return effort
    }
}

@MainActor
final class AISettingsSession: ObservableObject {
    // The active field can disappear before SwiftUI reports loss of focus.
    struct Input {
        let target: AISettingsTarget
        let option: SettingOption
        let text: String
    }
    @Published var input: Input?

    // Both usage profiles share one connection per provider. Only keep model IDs
    // and capabilities across editors, never a configuration or its credentials.
    private var catalogs: [String: AISettingsValidation] = [:]

    func validation(for preset: AIProviderPreset) -> AISettingsValidation {
        if let current = catalogs[preset.id] { return current }
        let validation = AISettingsValidation()
        catalogs[preset.id] = validation
        return validation
    }

    func invalidate() {
        for validation in catalogs.values { validation.invalidate() }
        catalogs.removeAll()
    }
}

extension AISettingsValidation {
    func run(for target: AISettingsTarget, fetchingModels: Bool, language: AppUILanguage) {
        guard !isBusy else { return }
        start(fetchingModels: fetchingModels) { [self] request in
            var key = ""
            do {
                let configuration = try target.configuration(fetchingModels: fetchingModels)
                guard isCurrent(request) else { return }
                if !configuration.providerFormat.usesCodexExecutable { key = configuration.apiKey }
                if fetchingModels {
                    status = .working(language.text(.fetchingModelsFrom(target.preset.name)))
                    let settings = configuration.providerFormat.usesCodexExecutable
                        ? try await CodexAppServerAIExplanationClient().fetchSettings(configuration: configuration)
                        : nil
                    let models = if let settings {
                        settings.models.map(\.id)
                    } else {
                        try await AIExplanationClient.fetchModels(configuration: configuration)
                    }
                    let message = models.isEmpty ? language.text(.connectedNoModels) : language.text(.modelsLoaded(models.count))
                    finish(request, status: .success(message), models: models, codexSettings: settings)
                } else if target.profile == nil {
                    status = .working(language.text(configuration.providerFormat.usesCodexExecutable ? .checkingCodex : .checkingEndpoint))
                    let message = try await AIExplanationClient.testConnection(configuration: configuration)
                    finish(request, status: .success(message))
                } else if let effort = unsupportedReasoningEffort(configuration: configuration) {
                    finish(request, status: .failure(language.text(.reasoningEffortUnsupported(effort))))
                } else {
                    let name = configuration.providerFormat.usesCodexExecutable ? "Codex" : configuration.model
                    status = .working(language.text(.askingTarget(name)))
                    let message = try await AIExplanationClient.testFunction(configuration: configuration)
                    finish(request, status: .success(message))
                }
            } catch {
                let message = (error as? AIExplanationError)?.message(language: language) ?? error.localizedDescription
                // A custom endpoint can echo its Authorization header in an error.
                finish(request, status: .failure(key.isEmpty ? message : message.replacingOccurrences(of: key, with: "•••")))
            }
        }
    }
}
