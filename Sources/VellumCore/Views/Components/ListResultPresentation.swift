import SwiftUI

struct ListResultLabel: View {
    let title: String
    let detail: String
    let isSelected: Bool
    var detailTruncation: Text.TruncationMode = .tail

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: title)
                .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                .foregroundStyle(VellumColors.foregroundColor)
            Text(verbatim: detail)
                .font(.system(size: 12))
                .foregroundStyle(VellumColors.mutedColor)
                .truncationMode(detailTruncation)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ListResultAppearance: ViewModifier {
    let isSelected: Bool
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .background(isSelected ? VellumColors.selectionColor : isHovered ? VellumColors.panelElevatedColor.opacity(0.5) : .clear,
                        in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .overlay(alignment: .leading) {
                if isSelected {
                    Capsule().fill(VellumColors.blueColor)
                        .frame(width: 2, height: 16)
                        .padding(.leading, 4)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

struct ListMatchCount: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.system(size: 12).monospacedDigit())
            .foregroundStyle(VellumColors.mutedColor)
    }
}
