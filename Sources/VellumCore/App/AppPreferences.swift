import Foundation

public enum AppPreferenceKeys {
    static let editor = "VellumExternalEditor"
    static let terminal = "VellumExternalTerminal"
    static let theme = "VellumTheme"
    public static let appLanguage = "VellumAppLanguage"
    static let automaticallyCheckForUpdates = "VellumAutomaticallyCheckForUpdates"
    static let defaultPDFOpenMode = "VellumDefaultOpenMode"
    static let defaultHighlightColor = "VellumDefaultHighlightColor"
    static let doubleClickAction = "VellumDoubleClickAction"
    static let dictionaryPaths = "VellumDictionaryPaths"
    static let dictionaryAutoPronunciationEnabled = "VellumDictionaryAutoPronunciationEnabled"
    static let dictionaryPronunciationAccent = "VellumDictionaryPronunciationAccent"
    static let aiExplanationAutoPronunciationEnabled = "VellumAIExplanationAutoPronunciationEnabled"
    static let aiExplanationAutoPronunciationAccent = "VellumAIExplanationAutoPronunciationAccent"
    static let logAIRequestContent = "VellumLogAIRequestContent"
    static let restorePreviousTabs = "VellumRestorePreviousTabs"
    static let outlineWidth = "VellumOutlineWidth"
    static let openFileZoomBehavior = "VellumOpenFileZoomBehavior"
}

enum OpenFileZoomPreference: String, CaseIterable {
    case fitWidth, fitPage

    func title(language: AppUILanguage) -> String {
        language.text(self == .fitWidth ? .fitWidth : .fitPage)
    }
}

enum PronunciationAccent: String, CaseIterable {
    case american, british

    func title(language: AppUILanguage) -> String {
        language.text(self == .american ? .americanEnglish : .britishEnglish)
    }

    var languageCode: String { self == .american ? "en-US" : "en-GB" }
}

enum DoubleClickActionPreference: String, CaseIterable {
    case dictionary, ai, none

    func title(language: AppUILanguage) -> String {
        switch self {
        case .dictionary: language.text(.mappingDictionary)
        case .ai: language.text(.aiExplanation)
        case .none: language.text(.doubleClickNone)
        }
    }
}

public enum AppPreferences {
    // Import before applying the first configuration snapshot. A newer choice,
    // including an explicitly empty dictionary list, always wins.
    static func importPreviousSettings(in defaults: UserDefaults) {
        let translate = "VellumDoubleClickTranslatesSelection"
        if let enabled = defaults.object(forKey: translate) as? Bool {
            if defaults.object(forKey: AppPreferenceKeys.doubleClickAction) == nil {
                let action: DoubleClickActionPreference = enabled ? .ai : .none
                defaults.set(action.rawValue, forKey: AppPreferenceKeys.doubleClickAction)
            }
            defaults.removeObject(forKey: translate)
        }
        let dictionary = "VellumDictionaryPath"
        if let path = defaults.string(forKey: dictionary) {
            if defaults.string(forKey: AppPreferenceKeys.dictionaryPaths)?.isEmpty != false, !path.isEmpty {
                setDictionaryLocations([dictionaryURL(path)], in: defaults)
            }
            defaults.removeObject(forKey: dictionary)
        }
    }

    private static func choice<T: RawRepresentable>(_ key: String, in defaults: UserDefaults, fallback: T) -> T
    where T.RawValue == String {
        defaults.string(forKey: key).flatMap(T.init(rawValue:)) ?? fallback
    }

    public static func automaticallyChecksForUpdates(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: AppPreferenceKeys.automaticallyCheckForUpdates) as? Bool ?? true
    }

    static func doubleClickAction(in defaults: UserDefaults = .standard) -> DoubleClickActionPreference {
        choice(AppPreferenceKeys.doubleClickAction, in: defaults, fallback: .none)
    }

    static func highlightColor(in defaults: UserDefaults) -> HighlightColor {
        choice(AppPreferenceKeys.defaultHighlightColor, in: defaults, fallback: .yellow)
    }

    private static func dictionaryURL(_ path: String) -> URL {
        // Do not ask the filesystem whether an MDX file is a directory. Opening
        // settings must not cause access to a protected document location.
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: false).standardizedFileURL
    }

    static func dictionaryLocations(in defaults: UserDefaults = .standard) -> [URL] {
        guard let json = defaults.string(forKey: AppPreferenceKeys.dictionaryPaths),
              let paths = try? JSONDecoder().decode([String].self, from: Data(json.utf8)) else { return [] }
        var seen = Set<URL>()
        return paths.compactMap { path in
            guard !path.isEmpty else { return nil }
            let url = dictionaryURL(path)
            return seen.insert(url).inserted ? url : nil
        }
    }

    static func setDictionaryLocations(_ locations: [URL], in defaults: UserDefaults = .standard) {
        let paths = locations.map { $0.standardizedFileURL.path }
        let json = String(decoding: try! JSONEncoder().encode(paths), as: UTF8.self)
        defaults.set(json, forKey: AppPreferenceKeys.dictionaryPaths)
    }

    static func automaticallyPronouncesDictionary(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: AppPreferenceKeys.dictionaryAutoPronunciationEnabled) as? Bool ?? true
    }

    static func dictionaryPronunciationAccent(in defaults: UserDefaults = .standard) -> PronunciationAccent {
        choice(AppPreferenceKeys.dictionaryPronunciationAccent, in: defaults, fallback: .american)
    }

    static func automaticallyPronouncesAIExplanation(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: AppPreferenceKeys.aiExplanationAutoPronunciationEnabled) as? Bool ?? false
    }

    static func aiExplanationAutoPronunciationAccent(in defaults: UserDefaults = .standard) -> PronunciationAccent {
        choice(AppPreferenceKeys.aiExplanationAutoPronunciationAccent, in: defaults, fallback: .american)
    }

    static func logsAIRequestContent(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: AppPreferenceKeys.logAIRequestContent) as? Bool ?? false
    }

    static func restoresPreviousTabs(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: AppPreferenceKeys.restorePreviousTabs) as? Bool ?? false
    }

    static func defaultPDFOpenMode(in defaults: UserDefaults) -> PDFOpenMode {
        choice(AppPreferenceKeys.defaultPDFOpenMode, in: defaults, fallback: .currentTab)
    }

    static func openFileZoomBehavior(in defaults: UserDefaults = .standard) -> OpenFileZoomPreference {
        choice(AppPreferenceKeys.openFileZoomBehavior, in: defaults, fallback: .fitWidth)
    }
}
