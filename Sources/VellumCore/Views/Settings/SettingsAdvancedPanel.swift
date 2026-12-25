import SwiftUI

struct SettingsAdvancedPanel: View {
    @ObservedObject var navigation: SettingsNavigation
    @Environment(\.appUILanguage) private var language
    @State private var showingLog = false
    @State private var log = ""
    private var configuration: SettingsConfiguration { navigation.configuration }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            SettingsSection(language.text(.editingGroup)) {
                SettingsOptionRow(.editor, navigation: navigation)
                SettingsOptionRow(.terminal, navigation: navigation)
                    .disabled(configuration.editor != .nvim)
            }
            SettingsSection(language.text(.configFiles)) {
                SettingsFormRow(configuration.file.url.lastPathComponent, subtitle: language.text(.configFileHint)) {
                    HStack(spacing: 6) {
                        fileAction("folder", title: .configReveal, action: configuration.reveal)
                            .help((configuration.file.url.path as NSString).abbreviatingWithTildeInPath)
                        fileAction("arrow.clockwise", title: .configReload, action: navigation.reloadConfiguration)
                        Button(language.text(.configEdit)) { configuration.edit() }.buttonStyle(SettingsButtonStyle())
                    }.fixedSize()
                }
                SettingsFormRow(language.text(.configTheme)) {
                    Button(language.text(.configEditTheme)) { configuration.edit(theme: true) }
                        .buttonStyle(SettingsButtonStyle()).fixedSize()
                }
                SettingsFormRow(language.text(.promptFiles)) {
                    HStack(spacing: 6) {
                        promptButton(.explanation, label: .aiExplanation)
                        promptButton(.conversation, label: .aiConversation)
                    }.fixedSize()
                }
                .settingsAnchor(.prompts)
            }
            .settingsAnchor(.files)
            SettingsSection(language.text(.diagnostics)) {
                SettingsFormRow(language.text(.aiRequestLogs), subtitle: language.text(.aiRequestLogsSubtitle)) {
                    HStack(spacing: 6) {
                        Button(language.text(.openLog), action: openLog).buttonStyle(SettingsButtonStyle())
                        Button(language.text(.clearLog), action: clearLog).buttonStyle(SettingsButtonStyle(destructive: true))
                    }.fixedSize()
                }
                .settingsAnchor(.logs)
                SettingsOptionRow(.logContent, navigation: navigation)
            }
        }
        .sheet(isPresented: $showingLog, onDismiss: { log = "" }) {
            SettingsLogSheet(contents: log)
        }
    }

    private func fileAction(_ icon: String, title: AppText, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon) }
            .accessibilityLabel(language.text(title)).help(language.text(title))
            .buttonStyle(SettingsButtonStyle())
    }

    private func promptButton(_ profile: AIPromptProfile, label: AppText) -> some View {
        Button {
            Task {
                do {
                    let url = try configuration.prompts.prepareForEditing(profile)
                    try await configuration.open(url)
                    navigation.message = nil
                } catch { navigation.message = error.localizedDescription }
            }
        } label: {
            Label(language.text(label), systemImage: "arrow.up.forward.square")
        }
        .buttonStyle(SettingsButtonStyle())
        .help(language.text(.configExternal) + " · " + configuration.prompts.url(for: profile).lastPathComponent)
    }

    private func openLog() {
        do {
            log = try AIRequestLogger.shared.contents()
            showingLog = true
        } catch { navigation.message = language.text(.aiLogsFailed(error.localizedDescription)) }
    }

    private func clearLog() {
        guard navigation.confirm(.settingsClearConfirm, action: .clearLog) else { return }
        do {
            try AIRequestLogger.shared.clearLog()
            if let window = navigation.window { VellumToast.show(language.text(.aiLogsCleared), kind: .success, in: window) }
        } catch { navigation.message = language.text(.aiLogsFailed(error.localizedDescription)) }
    }
}

private struct SettingsLogSheet: View {
    let contents: String
    @Environment(\.appUILanguage) private var language
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(language.text(.aiRequestLogs)).font(.system(size: 17, weight: .medium))
            LogText(contents: contents.isEmpty ? language.text(.settingsEmptyLog) : contents)
                .background(VellumColors.panelColor, in: RoundedRectangle(cornerRadius: 6))
            if let error { Text(error).font(.system(size: 12)).foregroundStyle(VellumColors.redColor) }
            HStack {
                Button(language.text(.settingsOpenExternal)) {
                    do { try AIRequestLogger.shared.openLog() }
                    catch { self.error = language.text(.aiLogsFailed(error.localizedDescription)) }
                }
                .buttonStyle(SettingsButtonStyle())
                Spacer()
                Button(language.text(.closeFileFailureDetails)) { dismiss() }
                    .buttonStyle(SettingsButtonStyle(primary: true)).keyboardShortcut(.cancelAction)
            }
        }
        .padding(22).frame(width: 620, height: 440)
        .background(VellumColors.backgroundColor).foregroundStyle(VellumColors.foregroundColor)
    }

    private struct LogText: NSViewRepresentable {
        let contents: String
        func makeNSView(context: Context) -> NSScrollView {
            let scroll = NSTextView.scrollableTextView()
            let text = scroll.documentView as! NSTextView
            scroll.drawsBackground = false
            text.drawsBackground = false
            text.isEditable = false
            text.usesFindBar = true
            text.layoutManager?.allowsNonContiguousLayout = true
            text.textContainerInset = NSSize(width: 10, height: 10)
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            text.textColor = VellumColors.foreground
            text.string = contents
            return scroll
        }
        func updateNSView(_ nsView: NSScrollView, context: Context) {
            (nsView.documentView as? NSTextView)?.textColor = VellumColors.foreground
        }
    }
}
