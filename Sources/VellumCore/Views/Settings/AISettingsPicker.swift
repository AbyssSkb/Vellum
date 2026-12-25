import SwiftUI

struct AISettingsCandidate: Identifiable, Equatable {
    let id: String
    let title: String
    var note = ""

    /// The connection catalog is copy-only. A usage profile can also choose its
    /// current custom model or return to the preset (including automatic Codex).
    static func catalog(_ models: [String], current: String?, preset: AIProviderPreset,
                        language: AppUILanguage) -> [Self] {
        var seen = Set<String>()
        var items: [Self] = []
        if let current {
            for id in [current, preset.defaultModel] where seen.insert(id).inserted {
                guard !id.isEmpty || preset.format.usesCodexExecutable else { continue }
                items.append(Self(id: id, title: id.isEmpty ? language.text(.useCodexDefault) : id,
                                  note: id == preset.defaultModel ? language.text(.defaultStatus) : ""))
            }
        }
        for id in models where !id.isEmpty && seen.insert(id).inserted {
            items.append(Self(id: id, title: id))
        }
        return items
    }

    static func matches(_ choices: [Self], query: String) -> [Self] {
        let needle = query.lowercased().filter { !$0.isWhitespace }
        guard !needle.isEmpty else { return choices }
        return choices.compactMap { choice -> (Self, Int)? in
            if let rank = rank(needle, in: choice.title) { return (choice, rank) }
            if choice.id != choice.title, let rank = rank(needle, in: choice.id) { return (choice, rank) }
            if !choice.note.isEmpty, let rank = rank(needle, in: choice.note) { return (choice, 4 + rank) }
            return nil
        }.sorted { $0.1 < $1.1 }.map(\.0)
    }

    // Prefer literal matches; a non-contiguous match still finds e.g. "dsf" in "deepseek-v4-flash".
    private static func rank(_ needle: String, in value: String) -> Int? {
        let text = value.lowercased()
        if text == needle { return 0 }
        if text.hasPrefix(needle) { return 1 }
        if text.contains(needle) { return 2 }
        var remaining = text[...]
        for character in needle {
            guard let index = remaining.firstIndex(of: character) else { return nil }
            remaining = remaining[remaining.index(after: index)...]
        }
        return 3
    }
}

struct AISettingsEfforts {
    let choices: [String]
    let supported: [String]?

    init(snapshot: CodexSettingsSnapshot?, model: String, current: String, fallback: String, offline: [String]) {
        let models = snapshot?.models ?? []
        supported = model.isEmpty ? nil : models.first { $0.id == model }?.supportedReasoningEfforts
        var values: [String]
        if let supported {
            values = supported
        } else if let first = models.first {
            // When Codex chooses the model, suggest only common levels and the user's defaults.
            values = first.supportedReasoningEfforts.filter { level in
                models.dropFirst().allSatisfy { $0.supportedReasoningEfforts.contains(level) }
            }
        } else {
            values = offline
        }
        for value in [fallback, current] where !value.isEmpty && !values.contains(value) { values.append(value) }
        var seen = Set<String>()
        choices = values.filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

/// Browsing an already loaded catalog never contacts the provider.
struct AISettingsPicker: View {
    let target: AISettingsTarget
    let navigation: SettingsNavigation
    let models: [String]
    @Environment(\.appUILanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @State private var candidates: [AISettingsCandidate] = []
    @State private var matches: [AISettingsCandidate] = []
    @State private var selection: String?
    @State private var query = ""
    @State private var copied: String?
    @State private var errorMessage: String?
    @FocusState private var focused: Bool

    var body: some View {
        let current = target.modelOption.map { target.preferences.value($0) }
        AISettingsSheet(title: language.text(.diagnosticsModels),
                        subtitle: target.preferences.display(target.providerOption, language: language), width: 520) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField(language.text(.search), text: Binding(get: { query }, set: filter))
                    .foregroundStyle(VellumColors.foregroundColor)
                    .focused($focused)
                Text(matches.count.formatted()).monospacedDigit()
            }
            .foregroundStyle(VellumColors.mutedColor)
            .settingsInputChrome(isFocused: focused)
            List(matches, selection: $selection) { choice in
                HStack(spacing: 10) {
                    if target.modelOption != nil {
                        Image(systemName: "checkmark").opacity(current == choice.id ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: choice.title).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if !choice.note.isEmpty {
                        Text(choice.note).foregroundStyle(VellumColors.mutedColor)
                    }
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
                .tag(choice.id)
                .help(choice.title)
                .accessibilityValue(current == choice.id ? language.text(.selected) : "")
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(height: 278)
            .overlay {
                if matches.isEmpty { Text(language.text(.searchNoMatch)).foregroundStyle(VellumColors.mutedColor) }
            }
            if let errorMessage {
                AIConnectionStatusRow(status: .failure(errorMessage), isBusy: false)
            }
            HStack {
                if let copied {
                    Text(language.text(.aiModelCopied(copied)))
                        .lineLimit(1).truncationMode(.middle).foregroundStyle(VellumColors.mutedColor)
                }
                Spacer()
                AISettingsSheetActions(label: target.modelOption == nil ? .aiCopyModelID : .settingsApply,
                                       enabled: selection != nil, action: commit)
            }
        }
        .onAppear {
            candidates = AISettingsCandidate.catalog(models, current: current, preset: target.preset, language: language)
            filter("")
            focused = true
        }
    }

    private func filter(_ value: String) {
        query = value
        matches = AISettingsCandidate.matches(candidates, query: value)
        selection = matches.first?.id
    }

    private func commit() {
        guard let selection else { return }
        if let option = target.modelOption {
            if navigation.set(option, value: selection) {
                dismiss()
            } else {
                errorMessage = navigation.message
            }
        } else {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(selection, forType: .string) { copied = selection }
        }
    }
}
