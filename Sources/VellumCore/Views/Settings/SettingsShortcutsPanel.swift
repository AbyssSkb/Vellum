import SwiftUI

struct SettingsShortcutsPanel: View {
    @ObservedObject var navigation: SettingsNavigation
    @Environment(\.appUILanguage) private var language

    var body: some View {
        let bindings = navigation.configuration.keyBindings
        VStack(alignment: .leading, spacing: 26) {
            ReaderMappings(navigation: navigation)
                .settingsAnchor(.mappings)
            ForEach(ShortcutCatalog.groups(language: language, bindings: bindings)) { group in
                SettingsSection(group.title) {
                    ForEach(group.items) { item in
                        HStack(spacing: 14) {
                            ShortcutKeyCaps(keys: item.keys)
                                .frame(width: 174, alignment: .leading)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.action)
                                    .font(.system(size: 13))
                                    .foregroundStyle(VellumColors.foregroundColor)
                                if let context = item.context {
                                    Text(context)
                                        .font(.system(size: 12))
                                        .foregroundStyle(VellumColors.mutedColor)
                                }
                            }
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.vertical, 7)
                        .accessibilityElement(children: .combine)
                        .settingsAnchor(.shortcut(group.id, item.id))
                    }
                }
                .settingsAnchor(.shortcuts(group.id))
            }
        }
    }
}

private struct ReaderMappings: View {
    @ObservedObject var navigation: SettingsNavigation
    @Environment(\.appUILanguage) private var language
    @State private var source = ""
    @State private var target = ""
    @FocusState private var focused: Bool

    var body: some View {
        let mappings = navigation.configuration.keyBindings.mappings
        let choices = ShortcutCatalog.mappingTargets(language: language)
        let validKey = source.unicodeScalars.count == 1 && source.first?.isNumber == false && source.first?.isWhitespace == false
        let canSave = validKey && !target.isEmpty && mappings[source] != target
        SettingsSection(language.text(.configMappings)) {
            VStack(alignment: .leading, spacing: 10) {
                Text(language.text(.mappingHint))
                    .font(.system(size: 12))
                    .foregroundStyle(source.isEmpty || validKey ? VellumColors.mutedColor : VellumColors.redColor)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    TextField(language.text(.mappingKey), text: $source)
                        .multilineTextAlignment(.center)
                        .autocorrectionDisabled()
                        .focused($focused)
                        .settingsInputChrome(isFocused: focused)
                        .frame(width: 62)
                        .onSubmit { if canSave { addMapping() } }
                    arrow
                    SettingsChoiceMenu(title: language.text(.mappingChooseAction), choices: choices, value: target) {
                        target = $0
                    }
                    Spacer(minLength: 0)
                    Button(language.text(mappings[source] == nil ? .mappingAdd : .mappingReplace), action: addMapping)
                        .buttonStyle(SettingsButtonStyle(primary: true))
                        .disabled(!canSave)
                }
            }
            .padding(.vertical, 8)
            ForEach(mappings.sorted { $0.key < $1.key }, id: \.key) { key, action in
                HStack(spacing: 10) {
                    ShortcutKeyCap(text: key).frame(width: 62)
                    arrow
                    SettingsChoiceMenu(title: "\(language.text(.mappingAction)) · \(key)", choices: choices,
                                       value: action) { value in
                        save(key, target: value)
                    }
                    Spacer(minLength: 0)
                    Button { save(key, target: nil) } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(VellumColors.mutedColor)
                            .frame(width: 32, height: 32)
                    }
                    .buttonStyle(SettingsPlainButtonStyle())
                    .accessibilityLabel(language.text(.mappingRemove(key)))
                    .help(language.text(.mappingRemove(key)))
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var arrow: some View {
        Image(systemName: "arrow.right")
            .font(.system(size: 12))
            .foregroundStyle(VellumColors.mutedColor)
            .accessibilityHidden(true)
    }

    private func addMapping() {
        if save(source, target: target) {
            source = ""
            target = ""
        }
    }

    @discardableResult
    private func save(_ key: String, target: String?) -> Bool {
        do {
            try navigation.configuration.setMapping(key, target: target)
            navigation.message = nil
            navigation.refresh()
            return true
        } catch {
            navigation.message = error.localizedDescription
            return false
        }
    }
}
