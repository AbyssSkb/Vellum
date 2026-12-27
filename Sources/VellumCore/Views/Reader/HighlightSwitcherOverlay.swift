import SwiftUI

struct HighlightSwitcherOverlay: View {
    @Environment(\.appUILanguage) private var language
    @EnvironmentObject private var appState: AppState
    @State private var query = ""
    @State private var color: HighlightColor?

    var body: some View {
        let matches = appState.highlightItems.matchingHighlights(query: query, color: color)
        ReaderPicker(.highlights, query: $query, items: matches, id: \.id,
                     isUpdating: appState.isLoadingAnnotations, accept: appState.openHighlight) { item, selected in
            HighlightRow(item: item, selected: selected)
        } tools: {
            HStack(spacing: 1) {
                HighlightTool(label: language.text(.allHighlightColors), selected: color == nil, action: { color = nil }) {
                    Image(systemName: "circle.grid.2x2").font(.system(size: 14))
                }
                .keyboardShortcut("0", modifiers: .command)
                ForEach(Array(HighlightColor.allCases.enumerated()), id: \.element) { index, swatch in
                    HighlightTool(label: swatch.helpText(language: language), selected: color == swatch,
                                  action: { color = color == swatch ? nil : swatch }) {
                        Circle().fill(swatch.swatchColor).frame(width: 11, height: 11)
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                }
                VellumDivider(axis: .vertical).frame(height: 16).padding(.horizontal, 7)
                HighlightTool(label: language.text(.exportHighlights), action: {
                    appState.exportHighlights(matches, language: language)
                }) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 14))
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])
                .disabled(matches.isEmpty || appState.isLoadingAnnotations)
            }
        } preview: { item, accept in
            if let document = appState.selectedTab?.document {
                HighlightContextPreview(document: document, item: item, accept: accept)
            }
        }
    }
}

extension Array where Element == HighlightListItem {
    func matchingHighlights(query: String, color: HighlightColor?) -> Self {
        guard let color else { return matchingPickerQuery(query, text: \.searchableText) }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return filter { $0.colors.contains(color) && (term.isEmpty || $0.searchableText.localizedCaseInsensitiveContains(term)) }
    }
}

private struct HighlightTool<Label: View>: View {
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false
    let label: String
    var selected = false
    let action: () -> Void
    @ViewBuilder let content: () -> Label

    var body: some View {
        Button(action: action) {
            content()
                .foregroundStyle(selected || hovered ? VellumColors.foregroundColor : VellumColors.mutedColor)
                .frame(width: 28, height: 28)
                .background(selected ? VellumColors.selectionColor : hovered ? VellumColors.panelElevatedColor : .clear,
                            in: RoundedRectangle(cornerRadius: 5))
                .overlay {
                    if selected { RoundedRectangle(cornerRadius: 5).strokeBorder(VellumColors.blueColor.opacity(0.7)) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .onHover { hovered = $0 && isEnabled }
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(label)
    }
}

private struct HighlightRow: View {
    @Environment(\.appUILanguage) private var language
    let item: HighlightListItem
    let selected: Bool

    var body: some View {
        let title = item.text.isEmpty ? language.text(.highlightWithoutText) : item.text.pickerLine
        let colors = HighlightColor.allCases.filter { item.colors.contains($0) }
        let pages = item.pageNumbers.map { language.text(.outlinePage($0)) }.joined(separator: " · ")
        let note = item.note.pickerLine
        let description = note.isEmpty || note == title ? item.explanation.pickerLine : note
        HStack(spacing: 10) {
            VStack(spacing: 0) {
                if colors.isEmpty { VellumColors.mutedColor }
                ForEach(colors) { $0.swatchColor }
            }
            .frame(width: 3, height: 28).clipShape(Capsule())
            ListResultLabel(title: title, detail: description.isEmpty ? pages : "\(pages) · \(description)", isSelected: selected)
            if !item.explanation.isEmpty {
                Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(VellumColors.mutedColor)
            }
        }
        .frame(height: 56)
        .padding(.horizontal, 14)
        .accessibilityElement(children: .combine)
        .accessibilityValue(colors.map { $0.helpText(language: language) }.joined(separator: ", "))
    }
}
