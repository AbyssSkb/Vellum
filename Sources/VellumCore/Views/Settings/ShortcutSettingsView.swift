import SwiftUI

struct ShortcutSettingsView: View {
    @Environment(\.appUILanguage) private var language

    var body: some View {
        SettingsPageBody {
            SettingsHeader(title: language.text(.shortcuts), subtitle: language.text(.shortcutsHeaderSubtitle),
                           systemImage: SettingsPage.shortcuts.systemImage)
            ForEach(ShortcutCatalog.groups(language: language)) { group in
                ShortcutGroupCard(group: group)
            }
        }
        .settingsReadingArea("shortcuts")
    }
}
