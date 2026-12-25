import SwiftUI

struct SettingsAppearancePanel: View {
    @ObservedObject var navigation: SettingsNavigation
    @Environment(\.appUILanguage) private var language
    @State private var names: [String] = []
    private var current: String { navigation.preferences.value(.theme) }
    private var builtIn: Bool { current == "default" }

    var body: some View {
        let presets = navigation.preferences.choices(.theme, language: language)
        let extra = names.filter { $0 != "default" && $0 != "custom" }.map { SettingChoice(value: $0, title: $0) }
        let title = language.text(.configTheme)
        VStack(alignment: .leading, spacing: 26) {
            SettingsFormRow(title, subtitle: builtIn ? language.text(.themeChoiceHint) : "") {
                if extra.isEmpty {
                    SettingsSegments(title: title, choices: presets, value: current, select: select).frame(width: 194)
                } else {
                    SettingsChoiceMenu(title: title, choices: presets + extra, value: current, select: select)
                }
            }
            .settingsAnchor(.option(.theme))
            SettingsSection(language.text(.themeColors)) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: 14)], spacing: 0) {
                    ForEach(SettingsTheme.Key.allCases, id: \.self) { key in
                        swatch(key)
                    }
                }
                if !builtIn {
                    HStack {
                        Spacer()
                        Button(language.text(.themeReset)) {
                            guard navigation.confirm(.themeResetConfirmation, action: .themeReset) else { return }
                            do { try navigation.configuration.resetThemeColors() }
                            catch { navigation.message = error.localizedDescription }
                        }
                        .buttonStyle(SettingsButtonStyle())
                        .disabled(navigation.configuration.theme == .standard)
                    }
                    .padding(.top, 12)
                }
            }
            .settingsAnchor(.palette)
        }
        .onChange(of: current, initial: true) { names = navigation.configuration.themeNames() }
    }

    private func select(_ name: String) { navigation.set(.theme, value: name) }

    private func swatch(_ key: SettingsTheme.Key) -> some View {
        let label = language.paletteName(key)
        let color = navigation.configuration.theme[key]
        return HStack(spacing: 9) {
            if builtIn {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color(nsColor: color))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(VellumColors.mutedColor.opacity(0.45)))
                    .frame(width: 44, height: 24).accessibilityHidden(true)
            } else {
                ColorPicker(label, selection: Binding(get: { Color(nsColor: color) }, set: { newColor in
                    do { try navigation.configuration.setThemeColor(key, color: NSColor(newColor)) }
                    catch { navigation.message = error.localizedDescription }
                }), supportsOpacity: false)
                .labelsHidden()
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.system(size: 12, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                Text(verbatim: VellumColors.cssHex(color)).font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(VellumColors.mutedColor).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 66, alignment: .leading)
    }
}
