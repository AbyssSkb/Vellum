@preconcurrency import PDFKit

extension SelectionController {
    // PDFKit may concatenate discontiguous ranges in stream order. Rebuild
    // only from selected UTF-16 slots; never fill a hole with unselected text.
    func copyText(for selection: PDFSelection) -> String? {
        guard let view, let document = view.document else { return selection.string }
        let pages = selection.pages.sorted { document.index(for: $0) < document.index(for: $1) }
        var output = ""
        var previousPage: Int?
        for page in pages {
            guard page.document === document else { return nil }
            let layout = cache.layout(on: page, box: view.displayBox)
            guard let fragment = layout.selectedText(selection, on: page) else { return selection.string }
            let contiguous = previousPage.map { $0 + 1 == layout.index } ?? false
            Self.append(fragment, to: &output, canWrap: contiguous)
            previousPage = layout.index
        }
        return output.isEmpty ? selection.string : output
    }

    fileprivate static func append(_ line: String, to output: inout String, canWrap: Bool) {
        if !output.isEmpty {
            if canWrap, let hyphen = output.last, "-\u{00ad}\u{2010}\u{2011}".contains(hyphen),
               output.dropLast().last?.isLetter == true, line.first?.isLetter == true {
                if hyphen == "\u{00ad}" || (hyphen == "-" && isDiscretionary(output, line)) {
                    output.removeLast()
                }
            } else {
                output.append("\n")
            }
        }
        output += line
    }

    private static let hyphenationLocale = CFLocaleCreate(nil,
        CFLocaleCreateCanonicalLocaleIdentifierFromString(nil, "en_US" as CFString))

    // An ASCII dash is ambiguous. Remove it only at a language-supported
    // hyphenation point in a lower-case continuation. Never modify inline,
    // non-breaking or explicit Unicode hyphens, identifiers or numeric ranges.
    private static func isDiscretionary(_ previous: String, _ next: String) -> Bool {
        guard next.first?.isLowercase == true else { return false }
        let left = previous.dropLast().reversed().prefix(while: { $0.isLetter }).reversed()
        let right = next.prefix(while: { $0.isLetter })
        guard left.count >= 2, right.count >= 2 else { return false }
        let word = String(left) + String(right)
        let split = word.utf16.count - right.utf16.count
        guard let locale = hyphenationLocale else { return false }
        let location = CFStringGetHyphenationLocationBeforeIndex(word as CFString, split + 1,
            CFRange(location: 0, length: word.utf16.count), 0, locale, nil)
        return location == split
    }
}

private extension PageLayout {
    func selectedText(_ selection: PDFSelection, on page: PDFPage) -> String? {
        var selected = IndexSet()
        for i in 0..<selection.numberOfTextRanges(on: page) {
            let range = selection.range(at: i, on: page)
            guard range.location >= 0, range.location < text.length,
                  range.length <= text.length - range.location else { return nil }
            selected.insert(integersIn: range.location..<NSMaxRange(range))
        }
        guard !selected.isEmpty else { return nil }
        var output = ""
        var previous: Int?
        for (i, line) in lines.enumerated() {
            guard let first = line.characters.first(where: { selected.contains($0.sourceIndex) }),
                  let last = line.characters.last(where: { selected.contains($0.sourceIndex) }),
                  first.sourceIndex <= last.sourceIndex else { continue }
            let limits = first.sourceIndex..<(last.sourceIndex + 1)
            let pieces = selected.intersection(IndexSet(integersIn: limits))
            let fragment = pieces.rangeView.map { text.substring(with: NSRange($0)) }.joined(separator: " ")
            let value = fragment.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            selected.subtract(pieces)
            let wrapped = previous == i - 1 && canWrap(from: lines[i - 1], to: line)
            SelectionController.append(value, to: &output, canWrap: wrapped)
            previous = i
        }
        // Missing glyphs (unsupported writing systems, clipped text, etc.)
        // must never turn into silent data loss. Prefer PDFKit's exact string.
        for range in selected.rangeView where !text.substring(with: NSRange(range))
            .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        return output.isEmpty ? nil : output
    }
}
