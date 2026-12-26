import SwiftUI

struct AIConnectionStatusRow: View {
    @Environment(\.appUILanguage) private var language
    let status: AIConnectionStatus
    let isBusy: Bool

    var body: some View {
        Group {
            switch status {
            case .idle where !isBusy:
                Label(language.text(.notChecked), systemImage: "circle")
                    .foregroundStyle(VellumColors.mutedColor)
            case .idle:
                ProgressView(language.text(.testing)).controlSize(.small)
            case .working(let text):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
                }
            case .success(let text):
                FeedbackLabel(language.text(.aiCheckPassed), kind: .success).help(text)
            case .failure(let text):
                FeedbackLabel(language.text(.aiCheckFailed), kind: .error).help(text)
            }
        }
        .font(.system(size: 12.5))
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
