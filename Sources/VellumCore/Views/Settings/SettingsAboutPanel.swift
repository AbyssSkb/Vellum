import SwiftUI

struct SettingsAboutPanel: View {
    @ObservedObject var navigation: SettingsNavigation
    @Environment(\.appUILanguage) private var language
    @State private var notes: [AppReleaseNotesSection] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            SettingsSection(language.text(.updates)) {
                SettingsOptionRow(.updates, navigation: navigation)
                SettingsFormRow(language.text(.currentVersion)) {
                    HStack(spacing: 14) {
                        Text(verbatim: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                             ?? language.text(.developmentBuild)).foregroundStyle(VellumColors.mutedColor)
                        Button(language.text(.checkNow)) {
                            NotificationCenter.default.post(name: VellumAppNotification.checkForUpdatesRequested, object: nil)
                        }
                        .buttonStyle(SettingsButtonStyle(primary: true))
                    }.fixedSize()
                }
                .settingsAnchor(.checkUpdates)
            }
            SettingsSection(language.text(.currentReleaseNotes)) {
                VStack(alignment: .leading, spacing: 12) {
                    if notes.isEmpty {
                        Text(language.text(.localReleaseNotesUnavailable)).foregroundStyle(VellumColors.mutedColor)
                    }
                    ForEach(notes.indices, id: \.self) { index in
                        let section = notes[index]
                        if let version = section.version { Text(verbatim: version).fontWeight(.medium) }
                        ForEach(section.notes.indices, id: \.self) { line in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text(verbatim: "•").foregroundStyle(VellumColors.mutedColor)
                                Text(verbatim: section.notes[line]).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .lineSpacing(3).textSelection(.enabled).padding(.top, 10)
            }
            .settingsAnchor(.releaseNotes)
        }
        .onAppear { notes = AppBundledReleaseNotes.sections() }
    }
}
