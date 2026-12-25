import SwiftUI

struct SettingsButtonStyle: PrimitiveButtonStyle {
    var primary = false
    var destructive = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Button(configuration)
            .buttonStyle(Appearance(primary: primary, destructive: destructive))
            .focusable(enabled, interactions: .edit).focusEffectDisabled()
            .onKeyPress(keys: [.return, .space]) { _ in
                guard enabled else { return .ignored }
                configuration.trigger()
                return .handled
            }
    }

    private struct Appearance: ButtonStyle {
        let primary: Bool
        let destructive: Bool

        func makeBody(configuration: Configuration) -> some View {
            Content(configuration: configuration, primary: primary, destructive: destructive)
        }
    }

    private struct Content: View {
        let configuration: ButtonStyleConfiguration
        let primary: Bool
        let destructive: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @State private var hovered = false

        var body: some View {
            let hot = hovered || focused || configuration.isPressed
            let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            configuration.label
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(destructive ? VellumColors.redColor : VellumColors.foregroundColor)
                .padding(.horizontal, 10)
                .frame(minWidth: 30, minHeight: 30)
                .contentShape(Rectangle())
                .background(hot || primary ? VellumColors.panelElevatedColor : VellumColors.panelColor, in: shape)
                .overlay(shape.strokeBorder(hot || primary ? (destructive ? VellumColors.redColor : VellumColors.blueColor).opacity(hot ? 0.85 : 0.45) : VellumColors.borderColor))
                .opacity(!enabled ? 0.45 : configuration.isPressed ? 0.72 : 1)
                .onHover { hovered = $0 }
        }
    }
}

struct SettingsPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Content(configuration: configuration)
    }

    private struct Content: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isEnabled) private var enabled
        @Environment(\.isFocused) private var focused
        @State private var hovered = false

        var body: some View {
            let active = enabled && (hovered || focused || configuration.isPressed)
            configuration.label
                .contentShape(Rectangle())
                .background(active ? VellumColors.panelElevatedColor : .clear, in: RoundedRectangle(cornerRadius: 5))
                .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.75 : 1)
                .onHover { hovered = $0 }
        }
    }
}

extension View {
    func settingsColumn(maxWidth: CGFloat = 960) -> some View {
        frame(maxWidth: maxWidth).frame(maxWidth: .infinity)
    }

    func settingsInputChrome(isFocused: Bool) -> some View {
        let border = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return textFieldStyle(.plain)
            .font(.system(size: 13))
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(VellumColors.panelColor, in: border)
            .overlay(border.strokeBorder(isFocused ? VellumColors.blueColor : VellumColors.borderColor))
            .focusEffectDisabled()
    }
}

