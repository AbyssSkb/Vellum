import SwiftUI

struct AIConnectionStatusRow: View {
    @Environment(\.appUILanguage) private var language
    let status: AIConnectionStatus
    let isBusy: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if isBusy {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(language.text(.loading))
            } else {
                Image(systemName: status.systemImage)
                    .foregroundStyle(Color(nsColor: status.color))
                    .accessibilityHidden(true)
            }

            Text(status.text(language: language))
                .font(.system(size: 12.5, weight: status.isIdle ? .regular : .medium))
                .foregroundStyle(status.isIdle ? VellumColors.mutedColor : VellumColors.foregroundColor)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
