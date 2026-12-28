@preconcurrency import PDFKit

extension VellumPDFView {
    // Convert corners, not a rotated NSRect with potentially signed extents.
    func readingRegion(_ viewport: CGRect, on page: PDFPage) -> CGRect {
        let a = convert(CGPoint(x: viewport.minX, y: viewport.minY), to: page)
        let b = convert(CGPoint(x: viewport.maxX, y: viewport.maxY), to: page)
        return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            .intersection(page.bounds(for: displayBox))
    }
}

// A snapshot has no PDFKit objects. Reference crops and reading order live in
// page space; only on-screen carets need the rotated display projection.
@MainActor
final class PageLayout {
    struct Line {
        let bounds: CGRect
        let text: String
        var fontSize: CGFloat = 0
        var characters: [VisualLineCharacter] = []
    }

    let index: Int
    let box: PDFDisplayBox
    let bounds: CGRect
    let geometry: PDFPageDisplayGeometry
    let rotation: Int
    let characterCount: Int
    let text: NSString
    let rows: [Line]
    lazy var lines = Self.readingOrder(rows, depth: 0)
    lazy var readingLines = lines.map { line in
        VisualLine(pageIndex: index, startOffset: line.characters.lazy.map(\.sourceIndex).min() ?? 0,
                   endOffset: (line.characters.lazy.map(\.sourceIndex).max() ?? 0) + 1,
                   midY: line.bounds.midY, characters: line.characters)
    }
    lazy var paragraphs = paragraphRanges()
    lazy var tokens = readingTokens()
    lazy var paragraphWords: [Token?] = {
        var cursor = 0
        return paragraphs.map { paragraph in
            while cursor < tokens.count, tokens[cursor].firstLine < paragraph.upperBound {
                let token = tokens[cursor]
                cursor += 1
                if token.kind == .word && paragraph.contains(token.firstLine) { return token }
            }
            return nil
        }
    }()
    lazy var hasColumns = zip(rows, rows.dropFirst()).contains { first, second in
        abs(first.bounds.midY - second.bounds.midY) < max(2, min(first.bounds.height, second.bounds.height) * 0.6)
    } || zip(rows, lines).contains { $0.characters.first?.sourceIndex != $1.characters.first?.sourceIndex }
    private var projection: (start: Int, lines: [VisualLine])?
    private lazy var lineByOffset: [Int] = {
        var result = Array(repeating: -1, count: text.length)
        for (i, line) in lines.enumerated() {
            for character in line.characters { result[character.sourceIndex] = i }
        }
        return result
    }()

    init(page: PDFPage, index: Int, box: PDFDisplayBox, text: NSString) {
        self.index = index
        self.box = box
        self.text = text
        bounds = page.bounds(for: box)
        geometry = PDFPageDisplayGeometry(page: page, box: box)
        rotation = page.rotation
        characterCount = page.numberOfCharacters
        rows = Self.extract(on: page, text: text, count: characterCount, crop: bounds)
    }

    func visualLines(pageStart: Int) -> [VisualLine] {
        if let projection, projection.start == pageStart { return projection.lines }
        let value: [VisualLine]
        if rotation % 360 == 0 {
            if pageStart == 0, geometry.pageToDisplay.isIdentity { return readingLines }
            value = readingLines.map { line in
                VisualLine(pageIndex: index, startOffset: pageStart + line.startOffset,
                           endOffset: pageStart + line.endOffset, midY: line.midY - bounds.minY,
                           characters: line.characters.map { $0.projected(by: geometry, pageStart: pageStart) })
            }
        } else {
            // j/k and ^/$ follow horizontal *display* lines even when text
            // flows vertically on screen. Word and paragraph order does not.
            let chars = rows.flatMap { $0.characters.map { $0.projected(by: geometry, pageStart: pageStart) } }
            value = VisualLineGeometry.lines(for: chars, onPageAt: index)
        }
        projection = (pageStart, value)
        return value
    }

    // A gutter is a repeated left edge with text opposite it, not just a
    // large indent. Spanning titles/footers delimit independent column bands.
    private static func readingOrder(_ rows: [Line], depth: Int) -> [Line] {
        guard rows.count >= 3, depth < 6 else { return rows }
        let extent = rows.reduce(CGRect.null) { $0.union($1.bounds) }
        let sorted = rows.sorted { $0.bounds.minX < $1.bounds.minX }
        var bestGap: CGFloat = 0
        var cut: CGFloat?
        for (lhs, rhs) in zip(sorted, sorted.dropFirst()) {
            let gap = rhs.bounds.minX - lhs.bounds.minX
            guard gap > max(bestGap, extent.width * 0.16, min(lhs.bounds.height, rhs.bounds.height) * 2) else { continue }
            let x = rhs.bounds.minX - max(4, rhs.bounds.height * 0.4)
            guard lhs.bounds.minX < x else { continue }
            bestGap = gap
            cut = x
        }
        guard let cut else { return rows }
        var output: [Line] = []
        var start = 0
        func appendBand(through end: Int) {
            let band = rows[start..<end]
            guard band.count >= 3 else { output.append(contentsOf: band); return }
            let left = band.filter { $0.bounds.maxX <= cut }
            let right = band.filter { $0.bounds.minX >= cut }
            guard let lt = left.first, let lb = left.last, let rt = right.first, let rb = right.last,
                  lt.bounds.maxY >= rb.bounds.minY, rt.bounds.maxY >= lb.bounds.minY else {
                output.append(contentsOf: band)
                return
            }
            output.append(contentsOf: readingOrder(left, depth: depth + 1))
            output.append(contentsOf: readingOrder(right, depth: depth + 1))
        }
        for i in rows.indices where rows[i].bounds.minX < cut && rows[i].bounds.maxX > cut {
            appendBand(through: i)
            output.append(rows[i])
            start = i + 1
        }
        appendBand(through: rows.count)
        return output
    }

    func lines(in region: CGRect) -> [Line] {
        lines.filter { $0.bounds.intersects(region) }
    }

    func lineIndex(at offset: Int) -> Int? {
        guard lineByOffset.indices.contains(offset), lineByOffset[offset] >= 0 else { return nil }
        return lineByOffset[offset]
    }

    func characterBounds(at offset: Int) -> CGRect? {
        guard let index = lineIndex(at: offset) else { return nil }
        return lines[index].characters.first { $0.sourceIndex == offset }?.bounds
    }

    func insertionLine(_ offset: Int) -> Int? {
        lineIndex(at: offset) ?? lineIndex(at: offset - 1)
    }

    func precedes(_ first: Int, _ second: Int) -> Bool {
        guard let lhs = insertionLine(first), let rhs = insertionLine(second), lhs != rhs else { return first < second }
        return lhs < rhs
    }

    func characterOffset(from offset: Int, direction: Int) -> Int {
        guard hasColumns, let line = insertionLine(offset) else { return offset + direction }
        if direction > 0, offset == readingLines[line].endOffset {
            return line + 1 < lines.count ? readingLines[line + 1].startOffset + 1 : characterCount
        }
        if direction < 0, offset == readingLines[line].startOffset {
            return line > 0 ? readingLines[line - 1].endOffset - 1 : 0
        }
        return offset + direction
    }

    enum Motion { case backward, forward, end }

    func wordOffset(from offset: Int, motion: Motion) -> Int? {
        // Without geometric information, preserve native logical text
        // navigation (including punctuation and whitespace).
        if lines.isEmpty, text.length > 0 {
            switch motion {
            case .forward:
                let next = TextWordNavigator.wordForwardOffset(from: offset, in: text)
                return next < text.length ? next : nil
            case .backward:
                return offset > 0 ? TextWordNavigator.wordBackwardOffset(from: offset, in: text) : nil
            case .end:
                return offset < text.length ? TextWordNavigator.wordEndOffset(from: offset, in: text) : nil
            }
        }
        let line = insertionLine(offset) ?? (offset <= 0 ? -1 : lines.count)
        // Binary search in reading order; a punctuation run remains a Vim
        // word, but the two halves of a wrapped word are one motion.
        var low = 0, high = tokens.count
        while low < high {
            let mid = (low + high) / 2
            let token = tokens[mid]
            let position = motion == .end ? (token.lastLine, token.end) : (token.firstLine, token.start)
            let before = motion == .backward ? position < (line, offset) : position <= (line, offset)
            if before { low = mid + 1 } else { high = mid }
        }
        if motion == .backward { return low > 0 ? tokens[low - 1].start : nil }
        guard low < tokens.count else { return nil }
        return motion == .end ? tokens[low].end : tokens[low].start
    }

    func readingRanges(from start: Int?, to end: Int?) -> [NSRange] {
        guard !lines.isEmpty else { return [] }
        let first = start.flatMap(insertionLine) ?? 0
        let last = end.flatMap(insertionLine) ?? (lines.count - 1)
        guard first <= last else { return [] }
        return ranges(lines: first..<(last + 1), from: start, to: end)
    }

    func paragraph(containing line: Int) -> Range<Int>? {
        paragraphs.first { $0.contains(line) }
    }

    private func paragraphRanges() -> [Range<Int>] {
        guard !lines.isEmpty else { return [] }
        var result: [Range<Int>] = []
        var start = 0
        for i in lines.indices.dropFirst() {
            let previous = lines[i - 1], next = lines[i]
            let height = max(1, min(previous.bounds.height, next.bounds.height))
            let step = previous.bounds.midY - next.bounds.midY
            let indent = next.bounds.minX - previous.bounds.minX
            let size = min(previous.fontSize, next.fontSize)
            let styleChange = size > 0 && max(previous.fontSize, next.fontSize) > size * 1.18
            let item = next.text.range(of: #"^\s*(?:[•●▪]|\(?\d{1,3}[.)])\s+"#, options: .regularExpression) != nil
            if step < height * 0.55 || step > max(12, height * 1.65) || styleChange || item
                || indent > max(3, height * 0.4) || indent < -height * 2 {
                result.append(start..<i)
                start = i
            }
        }
        result.append(start..<lines.count)
        return result
    }

    struct Token {
        let kind: VimTextCharacterClass
        let firstLine: Int
        var lastLine: Int
        let start: Int
        var end: Int
    }

    private func readingTokens() -> [Token] {
        var result: [Token] = []
        for (i, line) in lines.enumerated() {
            var cursor = 0
            while cursor < line.characters.count {
                let start = line.characters[cursor].sourceIndex
                let kind = TextWordNavigator.characterClass(at: start, in: text)
                cursor += 1
                if kind == .whitespace { continue }
                var end = start + 1
                while cursor < line.characters.count, line.characters[cursor].sourceIndex == end,
                      TextWordNavigator.characterClass(at: end, in: text) == kind {
                    end += 1
                    cursor += 1
                }
                if kind == .word, i > 0, line.characters.first?.sourceIndex == start,
                   result.count >= 2, let hyphen = result.last,
                   hyphen.lastLine == i - 1, hyphen.end == hyphen.start + 1,
                   VellumPDFView.isHyphen(text.character(at: hyphen.start)),
                   result[result.count - 2].kind == .word, result[result.count - 2].end == hyphen.start,
                   canWrap(from: lines[i - 1], to: line) {
                    result.removeLast()
                    result[result.count - 1].lastLine = i
                    result[result.count - 1].end = end
                } else {
                    result.append(Token(kind: kind, firstLine: i, lastLine: i, start: start, end: end))
                }
            }
        }
        return result
    }

    func canWrap(from first: Line, to second: Line) -> Bool {
        let step = first.bounds.midY - second.bounds.midY
        let height = max(first.bounds.height, second.bounds.height)
        return step > 0.5 * height && step <= max(30, 2.2 * height)
            && abs(first.bounds.minX - second.bounds.minX) <= max(24, 2 * height)
    }

    func word(at offset: Int, line: Int) -> Token? {
        var nearest: Token?
        var distance = Int.max
        for token in tokens where token.kind == .word && token.firstLine <= line && token.lastLine >= line {
            let before = line == token.firstLine ? token.start - offset : 0
            let after = line == token.lastLine ? offset - token.end + 1 : 0
            let gap = max(before, after, 0)
            if gap == 0 { return token }
            if gap < distance { distance = gap; nearest = token }
        }
        return nearest
    }

    // A selection may cross interleaved native ranges. Only bridge a gap
    // containing whitespace, never intervening text from another column.
    func ranges(lines interval: Range<Int>, from start: Int? = nil, to end: Int? = nil) -> [NSRange] {
        var ranges: [NSRange] = []
        for i in interval {
            let characters = lines[i].characters
            let lower = i == interval.lowerBound ? start : nil
            let upper = i == interval.upperBound - 1 ? end : nil
            for char in characters {
                let offset = char.sourceIndex
                if let lower, offset < lower { continue }
                if let upper, offset >= upper { continue }
                if let last = ranges.last, offset >= NSMaxRange(last) {
                    let gap = offset - NSMaxRange(last)
                    if gap == 0 || (gap <= 32 && text.substring(with: NSRange(location: NSMaxRange(last), length: gap))
                        .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                        ranges[ranges.count - 1].length += gap + 1
                        continue
                    }
                }
                ranges.append(NSRange(location: offset, length: 1))
            }
        }
        return ranges
    }

    func ranges(for token: Token) -> [NSRange] {
        if token.firstLine == token.lastLine { return [NSRange(location: token.start, length: token.end - token.start)] }
        return ranges(lines: token.firstLine..<(token.lastLine + 1), from: token.start, to: token.end)
    }

    func selection(for ranges: [NSRange], on page: PDFPage) -> PDFSelection? {
        guard let first = ranges.first, let selection = page.selection(for: first) else { return nil }
        for range in ranges.dropFirst() {
            guard let fragment = page.selection(for: range) else { return nil }
            selection.add(fragment)
        }
        return selection
    }
}

extension VisualLineCharacter {
    var bounds: CGRect {
        CGRect(x: minX, y: centerY - height / 2, width: maxX - minX, height: height)
    }

    fileprivate func projected(by geometry: PDFPageDisplayGeometry, pageStart: Int) -> Self {
        let rect = geometry.rect(forPageRect: bounds)
        return Self(sourceIndex: pageStart + sourceIndex, minX: rect.minX, centerX: rect.midX,
                    maxX: rect.maxX, centerY: rect.midY, height: rect.height)
    }
}
