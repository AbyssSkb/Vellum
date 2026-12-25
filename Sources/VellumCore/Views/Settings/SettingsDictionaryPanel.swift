import SwiftUI

struct SettingsDictionaryPanel: View {
    @ObservedObject var navigation: SettingsNavigation
    @Environment(\.appUILanguage) private var language

    var body: some View {
        let files = AppPreferences.dictionaryLocations(in: navigation.preferences.defaults)
        VStack(alignment: .leading, spacing: 26) {
            SettingsSection(language.text(.dictionaryFile)) {
                SettingsFormRow(files.isEmpty ? language.text(.dictionaryNotAdded) : language.text(.localDictionary),
                                subtitle: language.text(.dictionaryFileSubtitle)) {
                    Button(action: navigation.chooseDictionaries) {
                        Label(language.text(.dictionaryAdd), systemImage: "plus")
                    }
                    .buttonStyle(SettingsButtonStyle(primary: true)).fixedSize()
                }
                ForEach(files, id: \.self) { url in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: url.lastPathComponent).fontWeight(.medium)
                            Text(verbatim: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 12)).foregroundStyle(VellumColors.mutedColor)
                        }
                        .lineLimit(1).truncationMode(.middle).help(url.path)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 5) {
                            action("arrow.up", .dictionaryMoveUp) { move(url, by: -1) }.disabled(files.first == url)
                            action("arrow.down", .dictionaryMoveDown) { move(url, by: 1) }.disabled(files.last == url)
                            action("key", .dictionaryPasscode) { navigation.editPasscode(url) }
                            action("minus", .dictionaryRemove, destructive: true) { navigation.removeDictionary(url) }
                        }.fixedSize()
                    }
                    .padding(.vertical, 11)
                }
            }
            .settingsAnchor(.dictionaries)
            SettingsSection(language.text(.aiExplanationPronunciation)) {
                SettingsOptionRow(.dictionaryAutoplay, navigation: navigation)
                SettingsOptionRow(.dictionaryAccent, navigation: navigation)
            }
        }
    }

    private func move(_ url: URL, by offset: Int) {
        if navigation.preferences.moveDictionary(url, by: offset) { navigation.refresh() }
    }

    private func action(_ icon: String, _ title: AppText, destructive: Bool = false,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) { Image(systemName: icon).font(.system(size: 12, weight: .medium)) }
            .buttonStyle(SettingsButtonStyle(destructive: destructive))
            .accessibilityLabel(language.text(title)).help(language.text(title))
    }
}
