import SwiftUI

struct OutlineSidebar: View {
    @Environment(\.appUILanguage) private var language
    @EnvironmentObject private var appState: AppState
    let tab: PDFTab?

    var body: some View {
        VStack(spacing: 0) {
            if let tab, let document = tab.document {
                let items = appState.outlineCache.items(for: document, language: language)
                OutlineSidebarHeader(pageCount: document.pageCount)
                VellumDivider(axis: .horizontal)
                    .opacity(0.5)

                ZStack {
                    PDFOutlineView(
                        items: items,
                        tabID: tab.id,
                        documentID: ObjectIdentifier(document),
                        focusGeneration: appState.readingFocusGeneration,
                        appState: appState,
                        language: language
                    )
                    .onChange(of: VellumColors.theme) {
                        guard let outline = appState.activeOutlineView else { return }
                        (outline.delegate as? PDFOutlineView.Coordinator)?.refreshRowAppearance(in: outline)
                    }
                    if items.isEmpty {
                        OutlinePlaceholder(text: language.text(.noContents))
                            .allowsHitTesting(false)
                    }
                }
            } else {
                OutlineSidebarHeader()
                VellumDivider(axis: .horizontal)
                    .opacity(0.5)
                OutlinePlaceholder(text: language.text(.noDocument))
            }
        }
        .background {
            ZStack {
                SidebarVisualEffectBackground()
                VellumColors.backgroundDeepColor.opacity(0.97)
            }
        }
    }
}

struct OutlineSidebarHeader: View {
    @Environment(\.appUILanguage) private var language
    var pageCount: Int = 0

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "list.bullet")
                .font(.system(size: 11, weight: .regular))
                .foregroundStyle(VellumColors.mutedColor)
                .accessibilityHidden(true)

            Text(language.text(.contents))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(VellumColors.foregroundColor)

            Spacer(minLength: 8)
            if pageCount > 0 {
                Text(language.text(.outlinePageCount(pageCount)))
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(VellumColors.mutedColor)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }
}

struct OutlinePlaceholder: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(VellumColors.mutedColor)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
