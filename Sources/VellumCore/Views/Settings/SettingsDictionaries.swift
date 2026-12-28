import AppKit
import UniformTypeIdentifiers

extension SettingsNavigation {
    private func dictionariesChanged(_ urls: [URL]) {
        AppPreferences.setDictionaryLocations(urls, in: preferences.defaults)
        DictionaryPopoverView.reusable = nil
        refresh()
    }

    @discardableResult
    func moveDictionary(_ url: URL, by offset: Int) -> Bool {
        var locations = AppPreferences.dictionaryLocations(in: preferences.defaults)
        guard let index = locations.firstIndex(of: url), offset != 0,
              offset >= -index, offset < locations.count - index else { return false }
        locations.remove(at: index)
        locations.insert(url, at: index + offset)
        dictionariesChanged(locations)
        return true
    }

    func chooseDictionaries() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mdx") ?? .data]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let self else { return }
            let selected = panel.urls
            Task {
                await Self.addDictionaries(selected, to: AppPreferences.dictionaryLocations(in: self.preferences.defaults)) { updated in
                    self.dictionariesChanged(updated)
                } refresh: { location in
                    await DictionaryStore.shared.discardCachedArchive(at: location)
                }
            }
        }
    }

    // Commit additions before suspending: a late cache refresh must not overwrite
    // subsequent edits to the user's dictionary order or membership.
    static func addDictionaries(_ selection: [URL], to locations: [URL], save: ([URL]) -> Void,
                                refresh: @MainActor (URL) async -> Void) async {
        var updated = locations
        var cached: [URL] = []
        for url in selection.lazy.map(\.standardizedFileURL) {
            if updated.contains(url) { cached.append(url) } else { updated.append(url) }
        }
        if updated != locations { save(updated) }
        for url in cached { await refresh(url) }
        if !cached.isEmpty { DictionaryPopoverView.reusable = nil }
    }

    func confirm(_ question: AppText, action: AppText, detail: String = "") -> Bool {
        let alert = NSAlert()
        alert.messageText = language.text(question)
        alert.informativeText = detail
        alert.alertStyle = .warning
        alert.addButton(withTitle: language.text(.cancel))
        alert.addButton(withTitle: language.text(action)).hasDestructiveAction = true
        alert.window.appearance = NSAppearance(named: .darkAqua)
        return alert.runModal() == .alertSecondButtonReturn
    }

    func removeDictionary(_ url: URL) {
        guard confirm(.settingsRemoveConfirm, action: .dictionaryRemove, detail: url.path) else { return }
        var locations = AppPreferences.dictionaryLocations(in: preferences.defaults)
        guard let index = locations.firstIndex(of: url) else { return }
        locations.remove(at: index)
        dictionariesChanged(locations)
        Task { await DictionaryStore.shared.forgetDictionary(at: url) }
    }

    func editPasscode(_ url: URL) {
        let alert = NSAlert()
        alert.messageText = language.text(.dictionaryPasscode)
        alert.informativeText = url.lastPathComponent + "\n" + language.text(.dictionaryPasscodeSubtitle)
        alert.addButton(withTitle: language.text(.dictionaryPasscodeApply))
        alert.addButton(withTitle: language.text(.cancel))
        let userID = NSTextField()
        let passcode = NSSecureTextField()
        userID.placeholderString = language.text(.dictionaryPasscodeUserID)
        userID.setAccessibilityLabel(userID.placeholderString)
        passcode.placeholderString = language.text(.dictionaryPasscodeCode)
        passcode.setAccessibilityLabel(passcode.placeholderString)
        let fields = NSStackView(views: [userID, passcode])
        fields.orientation = .vertical
        fields.alignment = .width
        fields.spacing = 8
        fields.frame = NSRect(x: 0, y: 0, width: 320, height: 54)
        alert.accessoryView = fields
        alert.window.appearance = NSAppearance(named: .darkAqua)
        alert.window.initialFirstResponder = userID
        userID.nextKeyView = passcode
        defer { passcode.stringValue = ""; userID.stringValue = "" }
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let code = passcode.stringValue
        let id = userID.stringValue
        let language = language
        Task { [weak window] in
            do {
                try await DictionaryStore.shared.setPasscode(registrationCode: code, userID: id, at: url)
                DictionaryPopoverView.reusable = nil
                VellumToast.show(language.text(.dictionaryPasscodeSet), kind: .success, in: window)
            } catch {
                VellumToast.show(language.text(.dictionaryPasscodeInvalid), kind: .error, in: window)
            }
        }
    }
}
