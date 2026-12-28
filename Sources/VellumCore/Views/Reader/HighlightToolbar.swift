import SwiftUI

struct HighlightToolbar: View {
    @Environment(\.appUILanguage) private var language
    @Environment(\.colorSchemeContrast) private var contrast
    @EnvironmentObject private var appState: AppState
    @State private var hoveredColor: HighlightColor?

    var body: some View {
        let rim = ToastCapsule.rim(increasedContrast: contrast == .increased)
        HStack(spacing: 2) {
            ForEach(HighlightColor.allCases) { color in
                let isSelected = appState.selectedHighlightColor == color
                let isHovered = hoveredColor == color

                Button {
                    appState.selectHighlightColor(color)
                } label: {
                    ZStack {
                        Circle()
                            .fill(isHovered ? VellumColors.panelElevatedColor : .clear)
                            .frame(width: 26, height: 26)

                        if isSelected {
                            Circle()
                                .strokeBorder(VellumColors.foregroundColor.opacity(0.82), lineWidth: 1)
                                .frame(width: 19, height: 19)
                        }

                        Circle()
                            .fill(color.swatchColor)
                            .frame(width: isSelected ? 12 : 10, height: isSelected ? 12 : 10)
                            .opacity(isSelected || isHovered ? 1 : 0.68)
                    }
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
                    .animation(.easeInOut(duration: 0.12), value: isSelected)
                    .animation(.easeInOut(duration: 0.1), value: isHovered)
                }
                .buttonStyle(.plain)
                .help(color.helpText(language: language))
                .accessibilityLabel(color.helpText(language: language))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityHint(language.text(.selectHighlightColorHint))
                .onHover { hoveredColor = $0 ? color : (hoveredColor == color ? nil : hoveredColor) }
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 34)
        .background(VellumColors.backgroundColor, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Color(nsColor: rim.color), lineWidth: rim.width)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .frame(height: 38)
    }
}
