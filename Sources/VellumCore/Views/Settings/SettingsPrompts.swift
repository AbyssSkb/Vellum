import Combine
import Foundation

/// Markdown owns only the template. Requests continue to read the last valid value
/// from the profile's existing defaults key, independently of its target language.
@MainActor
final class SettingsPrompts: ObservableObject {
    private enum Problem: Equatable {
        case removed, invalid, conflict, file(String)

        init(_ error: Error) {
            switch error {
            case SettingsFile.Failure.conflict: self = .conflict
            case let error as CocoaError where error.code == .fileReadInapplicableStringEncoding: self = .invalid
            default: self = .file(error.localizedDescription)
            }
        }

        func message(_ language: AppUILanguage) -> String {
            switch self {
            case .removed: language.text(.promptFileRemoved)
            case .invalid: language.text(.promptFileInvalid)
            case .conflict: language.text(.promptFileConflict)
            case .file(let reason): reason
            }
        }
    }

    private struct Snapshot {
        let source: String?
        let problem: Problem?
    }

    private let defaults: UserDefaults
    private let explanation: SettingsFile
    private let conversation: SettingsFile
    private static let trim = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}"))
    @Published private var snapshots: [AIPromptProfile: Snapshot] = [:]
    var onChange: (() -> Void)?

    init(directory: URL, defaults: UserDefaults) {
        self.defaults = defaults
        let prompts = directory.appending(component: "prompts", directoryHint: .isDirectory)
        explanation = SettingsFile(url: prompts.appending(component: "explanation.md", directoryHint: .notDirectory))
        conversation = SettingsFile(url: prompts.appending(component: "conversation.md", directoryHint: .notDirectory))
        // Watch even when the directory doesn't exist yet. SettingsFile coalesces
        // writes and reinstalls its watches after an editor replaces the inode.
        for profile in [AIPromptProfile.explanation, .conversation] {
            file(for: profile).observe { [weak self] in
                guard let self, self.load(profile) else { return }
                self.onChange?()
            }
        }
        reload()
    }

    var issue: String? { issue(for: .explanation) ?? issue(for: .conversation) }

    func issue(for profile: AIPromptProfile) -> String? {
        snapshots[profile]?.problem.map { message($0, for: profile) }
    }

    func url(for profile: AIPromptProfile) -> URL { file(for: profile).url }

    /// Compare the bytes the editor opened, not canonically equivalent Swift strings.
    func source(for profile: AIPromptProfile) -> String? { snapshots[profile]?.source }

    func hasChanged(_ profile: AIPromptProfile, since original: String?) -> Bool {
        !sameBytes(source(for: profile), original)
    }

    static func validTemplate(_ source: String) -> String? {
        let template = source.trimmingCharacters(in: trim)
        return template.isEmpty || template.utf8.contains(0) ? nil : template
    }

    func reload() {
        let first = load(.explanation)
        let second = load(.conversation)
        if first || second { onChange?() }
    }

    func prepareForEditing(_ profile: AIPromptProfile) throws -> URL {
        if load(profile, createIfMissing: true) { onChange?() }
        // A readable but empty template can be opened to repair it. Never replace
        // unreadable data with the cached value just to launch the editor.
        if source(for: profile) == nil, let issue = issue(for: profile) { throw SettingsIssue(message: issue) }
        return url(for: profile)
    }

    func save(_ text: String, for profile: AIPromptProfile, replacing original: String?) throws {
        guard Self.validTemplate(text) != nil else {
            throw SettingsIssue(message: message(.invalid, for: profile))
        }
        try replace(profile, with: text, replacing: original)
    }

    func reset(_ profile: AIPromptProfile, replacing original: String?) throws {
        try replace(profile, with: original == nil ? nil : profile.defaultTemplate, replacing: original)
    }

    private func replace(_ profile: AIPromptProfile, with text: String?, replacing original: String?) throws {
        let file = file(for: profile)
        do {
            if let text {
                try file.write(text, replacing: original)
            } else {
                // Resetting a legacy preference must not overwrite a newly created file.
                guard try file.read() == nil else { throw SettingsFile.Failure.conflict }
            }
        } catch {
            // Refresh the visible template after a race, but keep the failed
            // operation visible even if a watcher already delivered the new bytes.
            let failure = Problem(error)
            let refreshed = load(profile)
            let reported = snapshots[profile]?.problem == nil
                && update(profile, source: source(for: profile), problem: failure)
            if refreshed || reported { onChange?() }
            throw SettingsIssue(message: message(failure, for: profile))
        }
        if update(profile, source: text, reset: text == nil) { onChange?() }
    }

    private func file(for profile: AIPromptProfile) -> SettingsFile {
        profile == .explanation ? explanation : conversation
    }

    private func message(_ problem: Problem, for profile: AIPromptProfile) -> String {
        "prompts/\(url(for: profile).lastPathComponent): \(problem.message(.saved(in: defaults)))"
    }

    private func load(_ profile: AIPromptProfile, createIfMissing: Bool = false) -> Bool {
        let file = file(for: profile)
        do {
            if let text = try file.read() { return update(profile, source: text) }
            guard createIfMissing else {
                guard snapshots[profile] != nil else { return false }
                return update(profile, source: nil, problem: .removed)
            }
            let legacy = defaults.string(forKey: profile.promptTemplateKey)
            let text = legacy.flatMap { Self.validTemplate($0) == nil ? nil : $0 } ?? profile.defaultTemplate
            try file.write(text, replacing: nil)
            return update(profile, source: text)
        } catch {
            return update(profile, source: nil, problem: Problem(error))
        }
    }

    private func update(_ profile: AIPromptProfile, source: String?, problem: Problem? = nil, reset: Bool = false) -> Bool {
        var problem = problem
        let template = source.flatMap { Self.validTemplate($0) }
        if source != nil && template == nil { problem = .invalid }

        var changed = false
        if problem == nil, template != nil || reset {
            let key = profile.promptTemplateKey
            let value = template == profile.defaultTemplate ? nil : template
            if !sameBytes(defaults.string(forKey: key), value) {
                defaults.set(value, forKey: key)
                changed = true
            }
        }
        let previous = snapshots[profile]
        guard changed || previous?.problem != problem || !sameBytes(previous?.source, source) else { return false }
        snapshots[profile] = source == nil && problem == nil ? nil : Snapshot(source: source, problem: problem)
        return true
    }

    private func sameBytes(_ left: String?, _ right: String?) -> Bool {
        guard let left, let right else { return left == nil && right == nil }
        return left.utf8.elementsEqual(right.utf8)
    }
}
