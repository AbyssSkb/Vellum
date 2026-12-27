struct ShortcutGroup: Identifiable, Sendable {
    enum Context: String, Sendable {
        case settings, files, reading, dictionary, preview, search, view, gallery
        case picker, highlights, explanation, conversation, selection, contents
    }

    let id: Context
    let title: String
    let systemImage: String
    var items: [ShortcutItem]
}

struct ShortcutItem: Identifiable, Sendable {
    // Keep row identity stable when a mapping replaces the first key.
    let id: String
    var keys: [String]
    let action: String
    let context: String?
    var countedMotions: [String]

    init(keys: [String], action: String, context: String?, countedMotions: [String]) {
        id = keys[0]
        self.keys = keys
        self.action = action
        self.context = context
        self.countedMotions = countedMotions
    }

    func matchesKey(_ query: String) -> Bool {
        if keys.contains(query) { return true }
        if query == "Tab" { return keys.contains("Hold Tab") || keys.contains("Release Tab") }
        guard let first = query.first, first.isASCII, first.isNumber, first != "0" else { return false }
        let motion = query.drop(while: { $0.isASCII && $0.isNumber })
        return !motion.isEmpty && (countedMotions.contains(String(motion)) || keys.contains("[num]" + motion))
    }
}
