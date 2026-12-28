@preconcurrency import PDFKit

@MainActor
enum PDFFigurePreview {
    static func number(for source: PDFReferencePreview.Source) -> String? {
        let identifier = #"[A-Z]?\d+(?:\.\d+)*(?:\s*\([a-z]\))?"#
        guard !source.ranges.isEmpty,
              let pattern = try? NSRegularExpression(pattern: #"(?i)(?:\bfig(?:[-‐‑\x{00AD}]?\s*ure)?s?\.?|图)\s*("#
                + identifier + #"(?:\s*(?:,|and|&|[-–—、及和])\s*"# + identifier + #")*)"#),
              let numbers = try? NSRegularExpression(pattern: "(?i)" + identifier) else { return nil }
        for range in source.ranges {
            if let match = source.match(pattern, at: range, before: 40),
               let number = source.number(in: match, selected: range, pattern: numbers) {
                return number.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
            }
        }
        return nil
    }

    static func preview(number: String, destination: PDFDestination, engine: PageLayoutEngine) -> PDFReferencePreview.Region? {
        let suffix = number.range(of: #"\([a-z]\)$"#, options: [.regularExpression, .caseInsensitive])
        let parent = suffix.map { String(number[..<$0.lowerBound]) } ?? number
        guard let page = destination.page, let pageRef = page.pageRef else { return nil }
        let layout = engine.layout(on: page)
        let crop = layout.bounds
        let lines = layout.rows
        let graphicRegions = PDFGraphicBounds.regions(on: pageRef)
        guard let figure = figureCrop(number: parent, near: destination.point, layout: layout, graphics: graphicRegions) else { return nil }
        let whole = PDFReferencePreview.Region(
            bounds: figure.graphic.union(figure.caption).insetBy(dx: -2, dy: -2).intersection(crop),
            title: .figurePreview(number))
        guard let suffix else { return whole }
        let requested = String(number[suffix]).lowercased()
        let labels = lines.filter {
            whole.bounds.contains($0.bounds) && $0.bounds.minY > figure.caption.maxY
                && $0.text.range(of: #"^\([a-z]\)$"#, options: [.regularExpression, .caseInsensitive]) != nil
        }
        let identities = labels.map { $0.text.lowercased() }
        // shortcut: Shared graphic streams and mixed inline captions retain the whole figure until ownership is known.
        guard labels.count >= 2, Set(identities).count == labels.count,
              let selected = identities.firstIndex(of: requested) else { return whole }
        let graphics = graphicRegions.filter {
            $0.width >= 24 && $0.height >= 24 && figure.graphic.insetBy(dx: -2, dy: -2).contains($0)
        }
        func belongs(_ graphic: CGRect, to label: PageLayout.Line) -> Bool {
            let gap = graphic.minY - label.bounds.maxY
            return label.bounds.midX >= graphic.minX && label.bounds.midX <= graphic.maxX
                && gap >= -2 && gap <= max(36, label.bounds.height * 4)
        }
        let panels = labels.indices.compactMap { index in
            graphics.filter { graphic in
                belongs(graphic, to: labels[index]) && !labels.indices.contains { other in
                    other != index && (belongs(graphic, to: labels[other]) || graphic.intersects(labels[other].bounds))
                }
            }.max { $0.width * $0.height < $1.width * $1.height }
        }
        guard panels.count == labels.count else { return whole }
        for first in panels.indices {
            for second in panels.indices where second > first {
                guard !panels[first].intersects(panels[second]) else { return whole }
            }
        }
        let owned = (panels + labels.map(\.bounds) + figure.parts.map(\.bounds)).map { $0.insetBy(dx: -2, dy: -2) }
        // Unassigned text or small graphics may be a shared legend; keep the complete figure when ownership is unclear.
        guard !lines.contains(where: { line in
            whole.bounds.intersects(line.bounds) && !owned.contains(where: { $0.contains(line.bounds) })
        }), !graphicRegions.contains(where: { graphic in
            whole.bounds.intersects(graphic) && !owned.contains(where: { $0.contains(graphic) })
                && !panels.allSatisfy({ graphic.insetBy(dx: -2, dy: -2).contains($0) })
        }) else { return whole }
        let marker = #"(?i)^(?:(?:figure|fig\.?|图)\s*"# + NSRegularExpression.escapedPattern(for: parent)
            + #"[^\p{L}\d]*?)?(\([a-z]\))\s*\p{L}"#
        guard let pattern = try? NSRegularExpression(pattern: marker),
              let allMarkers = try? NSRegularExpression(pattern: #"(?i)\([a-z]\)"#) else { return whole }
        var starts: [(identity: String, index: Int)] = []
        for (index, part) in figure.parts.enumerated() {
            let text = part.lineIndices.map { lines[$0].text }.joined(separator: " ") as NSString
            let range = NSRange(location: 0, length: text.length)
            guard allMarkers.numberOfMatches(in: text as String, range: range) <= 1 else { return whole }
            if let match = pattern.firstMatch(in: text as String, range: range) {
                starts.append((text.substring(with: match.range(at: 1)).lowercased(), index))
            }
        }
        guard starts.first?.index == 0, starts.count == labels.count,
              Set(starts.map(\.identity)) == Set(identities),
              let captionIndex = starts.firstIndex(where: { $0.identity == requested }) else { return whole }
        let end = captionIndex + 1 < starts.count ? starts[captionIndex + 1].index : figure.parts.count
        let caption = figure.parts[starts[captionIndex].index..<end].reduce(CGRect.null) { $0.union($1.bounds) }
        let body = panels[selected].union(labels[selected].bounds).insetBy(dx: -2, dy: -2).intersection(crop)
        guard !panels.indices.contains(where: { $0 != selected && body.intersects(panels[$0]) }),
              !labels.indices.contains(where: { $0 != selected && body.intersects(labels[$0].bounds) }) else { return whole }
        return PDFReferencePreview.Region(bounds: body, title: whole.title,
            continuations: [(page, caption.insetBy(dx: -2, dy: -2).intersection(crop))])
    }

    private static func figureCrop(number: String, near point: CGPoint, layout: PageLayout, graphics: [CGRect])
        -> (graphic: CGRect, caption: CGRect, parts: [PDFReferenceObjectLayout.Part])? {
        guard let pattern = try? NSRegularExpression(pattern:
                #"(?i)(?:\bfigure|\bfig\.?|图)\s*"#
                + NSRegularExpression.escapedPattern(for: number) + #"(?![\dA-Za-z]|\.\d)"#) else { return nil }
        let lines = layout.rows
        var candidates: [(graphic: CGRect, caption: CGRect, score: CGFloat)] = []
        for line in lines {
            // A caption must start its own segment, not be an inline citation.
            guard pattern.firstMatch(in: line.text, options: .anchored,
                                     range: NSRange(location: 0, length: line.text.utf16.count)) != nil else { continue }
            let firstBounds = line.bounds
            let panels = graphics.filter { graphic in
                let gap = graphic.minY - firstBounds.maxY
                let overlap = max(0, min(graphic.maxX, firstBounds.maxX) - max(graphic.minX, firstBounds.minX))
                return graphic.width >= 24 && graphic.height >= 24
                    && gap >= 0 && gap <= max(36, firstBounds.height * 4)
                    && overlap >= min(graphic.width, firstBounds.width) * 0.5
            }
            let graphic = panels.reduce(CGRect.null) { $0.union($1) }
            let overlap = min(graphic.maxX, firstBounds.maxX) - max(graphic.minX, firstBounds.minX)
            guard !graphic.isNull, graphic.width >= max(24, firstBounds.width * 0.55),
                  overlap >= min(graphic.width, firstBounds.width) * 0.75 else { continue }
            let target = graphic.union(firstBounds)
            let distance = hypot(max(target.minX - point.x, 0, point.x - target.maxX),
                                 max(target.minY - point.y, 0, point.y - target.maxY))
            guard distance <= 40 else { continue }
            candidates.append((graphic, firstBounds, distance + abs(graphic.minY - firstBounds.maxY)))
        }
        guard let best = candidates.min(by: { $0.score < $1.score }) else { return nil }
        let objects = PDFReferenceObjectLayout(lines: lines, rules: [], crop: layout.bounds)
        let parts = objects.caption(startingAt: best.caption, owner: best.graphic)
        let caption = PDFReferenceObjectLayout.Object(parts: parts).bounds
        let graphic = graphicBounds(including: best.graphic, caption: caption, spacing: best.caption.height,
                                    graphics: graphics, lines: lines)
        return (graphic, caption, parts)
    }

    private static func graphicBounds(including initial: CGRect, caption: CGRect, spacing: CGFloat,
                                      graphics: [CGRect], lines: [PageLayout.Line]) -> CGRect {
        let envelope = initial.union(caption).insetBy(dx: -max(12, initial.width * 0.1), dy: 0)
        var bounds = initial
        var added = true
        while added {
            added = false
            for graphic in graphics where !bounds.contains(graphic) {
                let overlap = min(bounds.maxX, graphic.maxX) - max(bounds.minX, graphic.minX)
                let gap = max(graphic.minY - bounds.maxY, bounds.minY - graphic.maxY, 0)
                guard graphic.minY >= caption.maxY, graphic.minX >= envelope.minX, graphic.maxX <= envelope.maxX,
                      overlap >= min(bounds.width, graphic.width) * 0.5, gap <= max(12, spacing * 2) else { continue }
                let lower = min(bounds.maxY, graphic.maxY)
                let upper = max(bounds.minY, graphic.minY)
                let between = CGRect(x: max(bounds.minX, graphic.minX), y: lower,
                                     width: overlap, height: max(0, upper - lower))
                // Detached legends belong with the panels only across uninterrupted whitespace.
                guard !lines.contains(where: { between.height > 0 && $0.bounds.intersects(between) }) else { continue }
                bounds = bounds.union(graphic)
                added = true
            }
        }
        return bounds
    }
}
