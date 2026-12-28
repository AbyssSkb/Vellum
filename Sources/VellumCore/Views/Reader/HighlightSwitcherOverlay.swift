import SwiftUI

struct HighlightSwitcherOverlay: View {
    @Environment(\.appUILanguage) private var language
    @EnvironmentObject private var appState: AppState
    @State private var query = ""
    @State private var color: HighlightColor?

    private static let filters: [HighlightColor?] = [nil] + HighlightColor.allCases.map(Optional.some)

    var body: some View {
        let matches = appState.highlightItems.matchingHighlights(query: query, color: color)
        ReaderPicker(.highlights, query: $query, items: matches, id: \.id,
                     isUpdating: appState.isLoadingAnnotations, onCommandDigit: selectFilter,
                     accept: appState.openHighlight) { item, selected in
            HighlightRow(item: item, selected: selected)
        } tools: {
            colorFilter
            Button {
                appState.exportHighlights(matches, language: language)
            } label: {
                ListToolIcon(symbol: "square.and.arrow.up")
            }
            .buttonStyle(.plain)
            .help(language.text(.exportHighlights))
            .accessibilityLabel(language.text(.exportHighlights))
            .keyboardShortcut("e", modifiers: [.command, .shift])
            .disabled(matches.isEmpty || appState.isLoadingAnnotations)
        } preview: { item, accept in
            if let document = appState.selectedTab?.document {
                HighlightContextPreview(document: document, item: item, accept: accept)
            }
        }
    }

    @discardableResult
    private func selectFilter(_ digit: Int) -> Bool {
        guard Self.filters.indices.contains(digit) else { return false }
        let swatch = Self.filters[digit]
        color = color == swatch ? nil : swatch
        return true
    }

    private var colorFilter: some View {
        let current = color?.helpText(language: language) ?? language.text(.allHighlightColors)
        return Menu {
            ForEach(Self.filters.indices, id: \.self) { digit in
                Button {
                    selectFilter(digit)
                } label: {
                    if let swatch = Self.filters[digit] {
                        Label(swatch.helpText(language: language), systemImage: color == swatch ? "checkmark" : "circle.fill")
                            .foregroundStyle(swatch.swatchColor)
                    } else {
                        Text(language.text(.allHighlightColors))
                    }
                }
                .keyboardShortcut(KeyEquivalent(Character(String(digit))), modifiers: .command)
                if digit == 0 { Divider() }
            }
        } label: {
            ListToolIcon(symbol: color == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill",
                         tint: color?.swatchColor)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .help(language.text(.filterHighlightColor))
        .accessibilityLabel(language.text(.filterHighlightColor))
        .accessibilityValue(current)
    }
}

extension Array where Element == HighlightListItem {
    func matchingHighlights(query: String, color: HighlightColor?) -> Self {
        guard let color else { return matchingPickerQuery(query, text: \.searchableText) }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return filter { $0.colors.contains(color) && (term.isEmpty || $0.searchableText.localizedCaseInsensitiveContains(term)) }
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
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                if colors.isEmpty { Circle().fill(VellumColors.mutedColor).frame(width: 6, height: 6) }
                ForEach(colors) { Circle().fill($0.swatchColor).frame(width: 6, height: 6) }
            }
            .accessibilityHidden(true)
            Text(verbatim: title)
                .font(.system(size: 13, weight: selected ? .medium : .regular))
                .foregroundStyle(VellumColors.foregroundColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: pages)
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(VellumColors.mutedColor)
                .layoutPriority(1)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
        .accessibilityValue(colors.map { $0.helpText(language: language) }.joined(separator: ", "))
    }
}
