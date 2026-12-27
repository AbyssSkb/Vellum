@preconcurrency import PDFKit

extension VellumPDFView {
    func vimSelectInnerWord() {
        selectionController.selectObject(paragraph: false)
    }

    func vimSelectInnerParagraph() {
        selectionController.selectObject(paragraph: true)
    }

    func vimMoveByParagraph(_ delta: Int) {
        selectionController.moveByParagraph(delta)
    }
}

extension SelectionController {
    private struct Location {
        let layout: PageLayout
        let line: Int
        let offset: Int
    }

    private func location(in view: VellumPDFView, document: PDFDocument) -> Location? {
        if let selection = view.currentSelection, view.hasNavigableTextSelection {
            let starts = view.textPageStarts(in: document)
            guard let state = state(pageStarts: starts) else { return nil }
            let offset = state.extentOffset - (state.isForward ? 1 : 0)
            guard let index = view.pageIndex(containing: offset, pageStarts: starts),
                  let page = document.page(at: index), selection.pages.contains(where: { $0 === page }) else { return nil }
            let layout = cache.layout(on: page, box: view.displayBox)
            let local = offset - starts[index]
            // PDFKit sometimes includes a trailing newline in a word range.
            guard let line = layout.lineIndex(at: local) ?? layout.lineIndex(at: local + (state.isForward ? -1 : 1)) else { return nil }
            return Location(layout: layout, line: line, offset: local)
        }
        if let hit = view.searchController?.activeSearchSelection, let page = hit.pages.first,
           page.document === document, hit.numberOfTextRanges(on: page) > 0 {
            let layout = cache.layout(on: page, box: view.displayBox)
            let offset = hit.range(at: 0, on: page).location
            guard let line = layout.lineIndex(at: offset) else { return nil }
            return Location(layout: layout, line: line, offset: offset)
        }
        let viewport = view.wordJumpViewport
        var pages = view.visiblePages.sorted { document.index(for: $0) < document.index(for: $1) }
        if pages.isEmpty, let page = view.currentPage ?? view.readingDestination()?.page ?? document.page(at: 0) {
            pages = [page]
        }
        for page in pages {
            let visible = viewport.isEmpty ? page.bounds(for: view.displayBox) : view.readingRegion(viewport, on: page)
            guard !visible.isEmpty else { continue }
            let layout = cache.layout(on: page, box: view.displayBox)
            for (i, line) in layout.lines.enumerated() where visible.intersects(line.bounds) {
                if let character = line.characters.first(where: {
                    visible.intersects($0.bounds) && TextWordNavigator.characterClass(at: $0.sourceIndex, in: layout.text) == .word
                }) {
                    return Location(layout: layout, line: i, offset: character.sourceIndex)
                }
            }
        }
        return nil
    }

    fileprivate func selectObject(paragraph: Bool) {
        guard let view, let document = view.document else { return }
        view.finishPendingPositionRestore()
        guard let source = location(in: view, document: document) else { return }
        let layout = source.layout
        let ranges: [NSRange]
        if paragraph, let interval = layout.paragraph(containing: source.line) {
            ranges = layout.ranges(lines: interval)
        } else if !paragraph, let word = layout.word(at: source.offset, line: source.line) {
            ranges = layout.ranges(for: word)
        } else { return }
        select(ranges, in: layout, jump: false)
    }

    fileprivate func moveByParagraph(_ delta: Int) {
        guard delta != 0, let view, let document = view.document else { return }
        view.finishPendingPositionRestore()
        let source = location(in: view, document: document)
        let direction = delta > 0 ? 1 : -1
        var remaining = min(delta.magnitude, UInt(VimInputController.maximumRepeatCount))
        let position = source == nil ? view.snapshot() : nil
        var pageIndex = source?.layout.index ?? position?.pageIndex ?? view.currentPage.map { document.index(for: $0) } ?? 0
        var target: (layout: PageLayout, word: PageLayout.Token)?
        while remaining > 0, (0..<document.pageCount).contains(pageIndex) {
            autoreleasepool {
                guard let page = document.page(at: pageIndex) else { return }
                let layout = cache.layout(on: page, box: view.displayBox)
                var index = direction > 0 ? 0 : layout.paragraphs.count - 1
                if let source, source.layout.index == pageIndex,
                   let current = layout.paragraphs.firstIndex(where: { $0.contains(source.line) }) {
                    index = current + direction
                } else if let position, position.pageIndex == pageIndex {
                    // In blank space start on the requested side of the viewport,
                    // not at the opposite end of a partly visible page.
                    while layout.paragraphs.indices.contains(index) {
                        let line = layout.lines[layout.paragraphs[index].lowerBound]
                        if direction > 0 ? line.bounds.midY < position.pointOnPage.y : line.bounds.midY > position.pointOnPage.y { break }
                        index += direction
                    }
                }
                while remaining > 0, layout.paragraphs.indices.contains(index) {
                    if let word = layout.paragraphWords[index] {
                        target = (layout, word)
                        remaining -= 1
                    }
                    index += direction
                }
            }
            pageIndex += direction
        }
        guard let target else { return }
        select(target.layout.ranges(for: target.word), in: target.layout, jump: true)
    }

    private func select(_ ranges: [NSRange], in layout: PageLayout, jump: Bool) {
        guard let view, let document = view.document, let page = document.page(at: layout.index),
              let selection = layout.selection(for: ranges, on: page),
              selection.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              let first = ranges.first, let last = ranges.last else { return }
        view.beginInteractionAtReadingPosition()
        view.stopScrollAnimation()
        view.stopZoomState()
        let previous = view.readingDestination()
        if jump { view.recordJumpSource() }
        view.searchController?.hideMatchesAfterTextAction()
        view.searchController?.markReaderNavigated()
        let pages = layout.index..<(layout.index + 1)
        let starts = cache.pageStarts(in: document, pages: pages)
        let start = first.location, end = NSMaxRange(last)
        let state = VimTextSelectionNavigationState(
            anchorOffset: start, extentOffset: end, preferredX: nil,
            anchorCaret: view.textCaret(atInsertionOffset: start, preferTrailingEdge: false, pageStarts: starts),
            extentCaret: view.textCaret(atInsertionOffset: end, preferTrailingEdge: true, pageStarts: starts),
            indexedPages: pages, readingForward: true
        )
        installSelection(selection, navigation: state)
        if let caret = jump ? state.anchorCaret : state.extentCaret { view.scrollTextCaretToVisible(caret) }
        view.scheduleReadingPositionReport(userNavigated: view.readingPositionChanged(from: previous))
    }
}
