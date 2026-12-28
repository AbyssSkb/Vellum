import SwiftUI

struct ListCloseButton: View {
    @Environment(\.appUILanguage) private var language
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ListToolIcon(symbol: "xmark", size: 10)
        }
        .buttonStyle(.plain)
        .help(language.text(.cancel))
        .accessibilityLabel(language.text(.cancel))
    }
}

struct ListToolIcon: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false
    let symbol: String
    var size: CGFloat = 14
    var tint: Color?

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size, weight: .medium))
            .foregroundStyle(tint ?? (isHovered ? VellumColors.foregroundColor : VellumColors.mutedColor))
            .frame(width: 32, height: 28)
            .background(isHovered && isEnabled ? VellumColors.panelElevatedColor : .clear,
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
