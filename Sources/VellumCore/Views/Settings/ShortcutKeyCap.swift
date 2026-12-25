import SwiftUI

struct ShortcutKeyCaps: View {
    let keys: [String]
    @Environment(\.appUILanguage) private var language

    var body: some View {
        KeyCapLayout {
            ForEach(keys, id: \.self) { key in
                ShortcutKeyCap(text: Self.label(key, language: language))
            }
        }
    }

    nonisolated static func label(_ key: String, language: AppUILanguage) -> String {
        switch key {
        case "Hold Tab": language.text(.shortcutHoldTab)
        case "Release Tab": language.text(.shortcutReleaseTab)
        default:
            key.contains(" ") ? key
                .replacingOccurrences(of: "Cmd ", with: "⌘")
                .replacingOccurrences(of: "Ctrl ", with: "⌃")
                .replacingOccurrences(of: "Option ", with: "⌥")
                .replacingOccurrences(of: "Shift ", with: "⇧") : key
        }
    }
}

// Wrap between whole shortcuts so even a long list of aliases keeps the action column aligned.
private struct KeyCapLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(subviews, width: proposal.width ?? .infinity)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = layout(subviews, width: bounds.width, origin: bounds.origin)
    }

    private func layout(_ subviews: Subviews, width: CGFloat, origin: CGPoint? = nil) -> CGSize {
        var size = CGSize.zero
        var x: CGFloat = 0
        var y: CGFloat = 0
        for view in subviews {
            let cap = view.sizeThatFits(.unspecified)
            if x > 0, x + cap.width > width {
                x = 0
                y = size.height + 5
            }
            if let origin {
                view.place(at: CGPoint(x: origin.x + x, y: origin.y + y), proposal: .unspecified)
            }
            size.width = max(size.width, x + cap.width)
            size.height = max(size.height, y + cap.height)
            x += cap.width + 5
        }
        return size
    }
}

struct ShortcutKeyCap: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .lineLimit(1)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(VellumColors.foregroundColor)
            .padding(.horizontal, 7)
            .frame(minWidth: 22, minHeight: 22)
            .background(VellumColors.panelColor, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(VellumColors.borderColor.opacity(0.65), lineWidth: 1)
            )
    }
}
