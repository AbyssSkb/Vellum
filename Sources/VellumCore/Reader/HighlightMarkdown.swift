import Foundation

enum HighlightMarkdown {
    @concurrent
    static func write(_ items: [HighlightListItem], title: String, language: AppUILanguage, to url: URL) async throws {
        var output = "# \(literal(title))\n"
        for item in items {
            let pages = item.pageNumbers.map { language.text(.outlinePage($0)) }
            let colors = HighlightColor.allCases.compactMap { item.colors.contains($0) ? $0.helpText(language: language) : nil }
            output += "\n## \((pages + colors).joined(separator: " · "))\n\n"
            let text = item.text.isEmpty ? language.text(.highlightWithoutText) : item.text
            for line in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                output += "> \(literal(line))\n"
            }
            if !item.note.isEmpty { output += "\n### \(language.text(.highlightNote))\n\n\(item.note)\n" }
            if !item.explanation.isEmpty { output += "\n### \(language.text(.aiSavedExplanation))\n\n\(item.explanation)\n" }
        }
        try output.write(to: url, atomically: true, encoding: .utf8)
    }

    // Notes are authored Markdown; PDF text and filenames are literal quotations.
    private static func literal(_ text: some StringProtocol) -> String {
        var result = ""
        for character in text {
            if character.isNewline {
                result.append(" ")
            } else {
                if "\\`*_{}[]<>#|~".contains(character) { result.append("\\") }
                result.append(character)
            }
        }
        return result
    }
}
