@preconcurrency import AppKit
import PDFKit
extension VellumPDFView {
    func lineBoundarySelectionCaret(
        from extentCaret: VimTextCaret?,
        fallbackExtentOffset: Int,
        anchorOffset: Int,
        moveToEnd: Bool,
        pageStarts: [Int]
    ) -> VimTextCaret? {
        guard let document, let totalLength = pageStarts.last, totalLength > 0 else { return nil }
        let activeOffset = activeCharacterOffset(
            extentOffset: fallbackExtentOffset,
            anchorOffset: anchorOffset,
            totalLength: totalLength
        )
        let activeCaret = extentCaret ?? textCaret(
            atInsertionOffset: fallbackExtentOffset,
            preferTrailingEdge: fallbackExtentOffset >= anchorOffset,
            pageStarts: pageStarts
        )
        guard let pageIndex = activeCaret?.pageIndex ?? pageIndex(containing: activeOffset, pageStarts: pageStarts),
              let page = document.page(at: pageIndex) else { return nil }
        let lines = textLines(onPageAt: pageIndex, pageStarts: pageStarts)
        guard let lineIndex = lineIndex(for: activeCaret, fallbackOffset: activeOffset, in: lines) else { return nil }
        let line = lines[lineIndex]
        guard let text = selectionController.cache.text(on: page, in: document) else { return nil }
        // PDFKit can insert a space whose bounds span the entire column gutter.
        let segments = VisualLineGeometry.splitVisualLineSegments(line.characters.filter {
            TextWordNavigator.characterClass(at: $0.sourceIndex - pageStarts[pageIndex], in: text) != .whitespace
        })
        let activeX = activeCaret?.point.x ?? characterCenterX(globalOffset: activeOffset, pageStarts: pageStarts)
        let segment = segments.first(where: { $0.contains { $0.sourceIndex == activeOffset } }) ?? segments.min {
            max(($0.first?.minX ?? activeX) - activeX, activeX - ($0.last?.maxX ?? activeX), 0)
                < max(($1.first?.minX ?? activeX) - activeX, activeX - ($1.last?.maxX ?? activeX), 0)
        }
        guard let first = segment?.first, let last = segment?.last,
              let firstSlot = line.characters.firstIndex(where: { $0.sourceIndex == first.sourceIndex }),
              let lastSlot = line.characters.lastIndex(where: { $0.sourceIndex == last.sourceIndex }) else { return nil }
        let slot: Int
        if moveToEnd {
            slot = segments.count > 1 ? lastSlot + 1 : line.characters.count
        } else {
            slot = firstSlot
        }
        return VimTextCaret(
            offset: offsetForSlot(slot, in: line),
            pageIndex: pageIndex,
            slotIndex: slot,
            point: pointForSlot(slot, in: line),
            lineMidY: line.midY
        )
    }

    func verticalSelectionCaret(
        from extentCaret: VimTextCaret?,
        fallbackExtentOffset: Int,
        anchorOffset: Int,
        anchorCaret: VimTextCaret?,
        direction: Int,
        preferredX: CGFloat?,
        pageStarts: [Int]
    ) -> (caret: VimTextCaret, preferredX: CGFloat)? {
        guard let totalLength = pageStarts.last, totalLength > 0 else { return nil }

        let fallbackActiveOffset = activeCharacterOffset(
            extentOffset: fallbackExtentOffset,
            anchorOffset: anchorOffset,
            totalLength: totalLength
        )
        let activeCaret = extentCaret ?? textCaret(
            atInsertionOffset: fallbackExtentOffset,
            preferTrailingEdge: fallbackExtentOffset >= anchorOffset,
            pageStarts: pageStarts
        )
        let pageIndex = activeCaret?.pageIndex
            ?? pageIndex(containing: fallbackActiveOffset, pageStarts: pageStarts)
        guard let pageIndex else { return nil }

        let lines = textLines(onPageAt: pageIndex, pageStarts: pageStarts)
        guard let currentLineIndex = lineIndex(for: activeCaret, fallbackOffset: fallbackActiveOffset, in: lines) else { return nil }

        let currentX = preferredX ?? activeCaret?.point.x ?? caretX(
            near: fallbackActiveOffset,
            in: lines[currentLineIndex],
            selectionIsForward: fallbackExtentOffset >= anchorOffset,
            pageStarts: pageStarts
        )
        let currentLine = lines[currentLineIndex]
        guard let targetLine = targetLine(
            from: currentLine,
            direction: direction,
            pageStarts: pageStarts,
            preferredX: currentX
        ) else { return nil }

        guard var targetCaret = targetCaret(in: targetLine, preferredX: currentX) else { return nil }
        targetCaret = adjustedTargetCaret(
            targetCaret,
            targetLine: targetLine,
            anchorCaret: anchorCaret,
            pageStarts: pageStarts
        )
        return (targetCaret, currentX)
    }

    func lineIndex(for caret: VimTextCaret?, fallbackOffset: Int, in lines: [VisualLine]) -> Int? {
        VisualLineGeometry.lineIndex(for: caret, fallbackOffset: fallbackOffset, in: lines)
    }

    func visualCaretPosition(
        for caret: VimTextCaret,
        pageStarts: [Int]
    ) -> VimTextCaretPosition? {
        let lines = textLines(onPageAt: caret.pageIndex, pageStarts: pageStarts)
        guard let lineIndex = lineIndex(for: caret, fallbackOffset: caret.offset, in: lines) else { return nil }
        let line = lines[lineIndex]
        let slotIndex = min(
            max(closestSlotIndex(to: caret.point.x, in: line, fallbackSlot: caret.slotIndex), 0),
            line.characters.count
        )

        return VimTextCaretPosition(
            pageIndex: caret.pageIndex,
            lineIndex: lineIndex,
            slotIndex: slotIndex
        )
    }

    func compareVisualPosition(_ lhs: VimTextCaretPosition, _ rhs: VimTextCaretPosition) -> Int {
        VisualLineGeometry.compareVisualPosition(lhs, rhs)
    }

    func sameVisualCaret(_ lhs: VimTextCaret?, _ rhs: VimTextCaret?) -> Bool {
        VisualLineGeometry.sameVisualCaret(lhs, rhs)
    }

    func averageCharacterHeight(in line: VisualLine) -> CGFloat {
        VisualLineGeometry.averageCharacterHeight(in: line)
    }

    func distance(from offset: Int, to line: VisualLine) -> Int {
        VisualLineGeometry.distance(from: offset, to: line)
    }

    func activeCharacterOffset(extentOffset: Int, anchorOffset: Int, totalLength: Int) -> Int {
        VisualLineGeometry.activeCharacterOffset(
            extentOffset: extentOffset,
            anchorOffset: anchorOffset,
            totalLength: totalLength
        )
    }

    func pageIndex(containing globalOffset: Int, pageStarts: [Int]) -> Int? {
        VisualLineGeometry.pageIndex(containing: globalOffset, pageStarts: pageStarts)
    }

    func textLines(onPageAt pageIndex: Int, pageStarts: [Int]) -> [VisualLine] {
        guard pageIndex + 1 < pageStarts.count,
              pageStarts[pageIndex + 1] > pageStarts[pageIndex],
              let document, let page = document.page(at: pageIndex) else { return [] }

        return selectionController.cache.visualLines(
            on: page, in: document, pageIndex: pageIndex,
            pageStart: pageStarts[pageIndex], box: displayBox
        ) {
            buildTextLines(onPageAt: pageIndex, pageStarts: pageStarts)
        }
    }

    private func buildTextLines(onPageAt pageIndex: Int, pageStarts: [Int]) -> [VisualLine] {
        guard let document,
              let page = document.page(at: pageIndex) else { return [] }
        let pageStart = pageStarts[pageIndex]
        let pageText = selectionController.cache.text(on: page, in: document)
        let geometry = PDFPageDisplayGeometry(page: page, box: displayBox)
        var characters: [VisualLineCharacter] = []
        for characterIndex in 0..<page.numberOfCharacters {
            guard !isNewlineCharacter(at: characterIndex, in: pageText) else { continue }

            let bounds = geometry.rect(forPageRect: textCharacterBounds(at: characterIndex, on: page))
            guard bounds.width > 0, bounds.height > 0 else { continue }

            characters.append(
                VisualLineCharacter(
                    sourceIndex: pageStart + characterIndex,
                    minX: bounds.minX,
                    centerX: bounds.midX,
                    maxX: bounds.maxX,
                    centerY: bounds.midY,
                    height: bounds.height
                )
            )
        }

        return VisualLineGeometry.lines(for: characters, onPageAt: pageIndex)
    }

    func targetLine(
        from currentLine: VisualLine,
        direction: Int,
        pageStarts: [Int],
        preferredX: CGFloat
    ) -> VisualLine? {
        let currentHeight = averageCharacterHeight(in: currentLine)
        let sameRowThreshold = max(2, currentHeight * 0.7)
        let currentPageLines = textLines(onPageAt: currentLine.pageIndex, pageStarts: pageStarts)

        let samePageCandidates = currentPageLines.filter { candidate in
            if direction > 0 {
                return currentLine.midY - candidate.midY > sameRowThreshold
            }

            return candidate.midY - currentLine.midY > sameRowThreshold
        }

        if let line = bestTargetLine(from: currentLine, candidates: samePageCandidates, preferredX: preferredX) {
            return line
        }

        if direction > 0 {
            for nextPageIndex in (currentLine.pageIndex + 1)..<(pageStarts.count - 1) {
                let lines = textLines(onPageAt: nextPageIndex, pageStarts: pageStarts)
                if let line = edgeLine(in: lines, edge: .top, preferredX: preferredX) {
                    return line
                }
            }
        } else if let first = pageIndex(containing: 0, pageStarts: pageStarts), currentLine.pageIndex > first {
            for previousPageIndex in stride(from: currentLine.pageIndex - 1, through: first, by: -1) {
                let lines = textLines(onPageAt: previousPageIndex, pageStarts: pageStarts)
                if let line = edgeLine(in: lines, edge: .bottom, preferredX: preferredX) {
                    return line
                }
            }
        }

        return nil
    }

    func bestTargetLine(
        from currentLine: VisualLine,
        candidates: [VisualLine],
        preferredX: CGFloat
    ) -> VisualLine? {
        VisualLineGeometry.bestTargetLine(from: currentLine, candidates: candidates, preferredX: preferredX)
    }

    func edgeLine(in lines: [VisualLine], edge: VisualLineGeometry.Edge, preferredX: CGFloat) -> VisualLine? {
        VisualLineGeometry.edgeLine(in: lines, edge: edge, preferredX: preferredX)
    }

    func lineDistanceToX(_ x: CGFloat, _ line: VisualLine) -> CGFloat {
        VisualLineGeometry.lineDistanceToX(x, line)
    }

    func caretX(
        near globalOffset: Int,
        in line: VisualLine,
        selectionIsForward: Bool,
        pageStarts: [Int]
    ) -> CGFloat {
        VisualLineGeometry.caretX(
            near: globalOffset,
            in: line,
            selectionIsForward: selectionIsForward
        ) ?? characterCenterX(globalOffset: globalOffset, pageStarts: pageStarts)
    }

    func targetCaret(
        in line: VisualLine,
        preferredX: CGFloat
    ) -> VimTextCaret? {
        guard document?.page(at: line.pageIndex) != nil else { return nil }

        return VisualLineGeometry.targetCaret(in: line, preferredX: preferredX)
    }

    func adjustedTargetCaret(
        _ caret: VimTextCaret,
        targetLine: VisualLine,
        anchorCaret: VimTextCaret?,
        pageStarts: [Int]
    ) -> VimTextCaret {
        guard let anchorCaret,
              let anchorPosition = visualCaretPosition(for: anchorCaret, pageStarts: pageStarts),
              let targetPosition = visualCaretPosition(for: caret, pageStarts: pageStarts) else {
            return caret
        }

        let comparison = compareVisualPosition(anchorPosition, targetPosition)
        var slotIndex = caret.slotIndex

        if comparison < 0, slotIndex == 0, !targetLine.characters.isEmpty {
            slotIndex = 1
        } else if comparison > 0, slotIndex == targetLine.characters.count, !targetLine.characters.isEmpty {
            slotIndex = max(0, targetLine.characters.count - 1)
        }

        guard slotIndex != caret.slotIndex else { return caret }

        let point = pointForSlot(slotIndex, in: targetLine)
        return VimTextCaret(
            offset: offsetForSlot(slotIndex, in: targetLine),
            pageIndex: targetLine.pageIndex,
            slotIndex: slotIndex,
            point: point,
            lineMidY: targetLine.midY
        )
    }

    func closestSlotIndex(to x: CGFloat, in line: VisualLine, fallbackSlot: Int) -> Int {
        VisualLineGeometry.closestSlotIndex(to: x, in: line, fallbackSlot: fallbackSlot)
    }

    func slotIndex(
        forInsertionOffset insertionOffset: Int,
        preferTrailingEdge: Bool,
        in line: VisualLine
    ) -> Int {
        VisualLineGeometry.slotIndex(
            forInsertionOffset: insertionOffset,
            preferTrailingEdge: preferTrailingEdge,
            in: line
        )
    }

    func pointForSlot(_ slotIndex: Int, in line: VisualLine) -> NSPoint {
        VisualLineGeometry.pointForSlot(slotIndex, in: line)
    }

    func offsetForSlot(_ slotIndex: Int, in line: VisualLine) -> Int {
        VisualLineGeometry.offsetForSlot(slotIndex, in: line)
    }

    func characterCenterX(globalOffset: Int, pageStarts: [Int]) -> CGFloat {
        guard let pageIndex = pageIndex(containing: globalOffset, pageStarts: pageStarts),
              let page = document?.page(at: pageIndex) else { return 0 }

        let localOffset = globalOffset - pageStarts[pageIndex]
        return PDFPageDisplayGeometry(page: page, box: displayBox)
            .rect(forPageRect: textCharacterBounds(at: localOffset, on: page)).midX
    }
}
