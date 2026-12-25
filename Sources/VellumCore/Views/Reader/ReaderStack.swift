import SwiftUI

struct EmptyReaderLayout {
    let scale: CGFloat
    var inset: CGFloat { 8 * scale }

    init(size: CGSize) {
        scale = min(max(min(size.width / 900, size.height / 650), 0.9), 1.2)
    }
}

struct ReaderStack: View {
    @EnvironmentObject private var appState: AppState
    let emptyScale: CGFloat

    var body: some View {
        let canvasColor = VellumColors.panel
        ZStack {
            if appState.tabs.isEmpty {
                EmptyReader(scale: emptyScale)
            } else {
                ForEach(appState.tabs) { tab in
                    let isSelected = tab.id == appState.selectedTabID

                    if let document = tab.document {
                        PDFReader(
                            tabID: tab.id,
                            document: document,
                            snapshot: tab.snapshot,
                            isActive: isSelected,
                            canvasColor: canvasColor
                        )
                        .opacity(isSelected ? 1 : 0)
                        .allowsHitTesting(isSelected)
                        .accessibilityHidden(!isSelected)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EmptyReader: View {
    @Environment(\.appUILanguage) private var language
    @EnvironmentObject private var appState: AppState
    @State private var isOpenHovered = false
    let scale: CGFloat

    var body: some View {
        VStack(spacing: 22) {
            VStack(spacing: 12) {
                EmptyReaderPaper()
                    .frame(width: 64, height: 72)
                    .accessibilityHidden(true)
                Text(verbatim: "Vellum")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(VellumColors.foregroundColor)
            }

            Button {
                appState.openPanel(mode: AppPreferences.defaultPDFOpenMode())
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "folder")
                        .accessibilityHidden(true)
                    Text(language.text(.openPDF))
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(VellumColors.foregroundColor)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(isOpenHovered ? VellumColors.selectionColor : VellumColors.panelElevatedColor,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(isOpenHovered ? VellumColors.blueColor.opacity(0.55)
                                      : VellumColors.borderColor, lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 7))
            }
            .buttonStyle(.plain)
            .onHover { isOpenHovered = $0 }
        }
        // Follow native window resizing without a second animation trailing its frame.
        .scaleEffect(scale)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(KeyboardCapture(appState: appState))
    }
}

private struct EmptyReaderPaper: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3)
                .fill(VellumColors.backgroundColor)
                .overlay {
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(VellumColors.borderColor)
                }
                .rotationEffect(.degrees(-9))
                .offset(x: -5, y: -2)

            RoundedRectangle(cornerRadius: 3)
                .fill(VellumColors.panelElevatedColor)
                .overlay {
                    RoundedRectangle(cornerRadius: 3)
                        .strokeBorder(VellumColors.mutedColor.opacity(0.7))
                }
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 0) {
                        Rectangle().fill(VellumColors.blueColor).frame(width: 10, height: 2)
                        Rectangle().fill(VellumColors.foregroundColor).frame(width: 25, height: 3)
                            .padding(.top, 6)
                        VStack(alignment: .leading, spacing: 4) {
                            Rectangle().frame(width: 27, height: 1)
                            Rectangle().frame(width: 27, height: 1)
                            Rectangle().frame(width: 18, height: 1)
                        }
                        .foregroundStyle(VellumColors.mutedColor)
                        .padding(.top, 10)
                    }
                    .padding(8)
                }
                .offset(x: 3, y: 2)
        }
        .frame(width: 45, height: 59)
    }
}
