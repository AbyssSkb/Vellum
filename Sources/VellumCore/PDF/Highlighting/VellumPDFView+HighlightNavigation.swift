@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func highlightListItems() -> [HighlightListItem] {
        guard let document else { return [] }
        return annotations.highlights(in: document, displayBox: displayBox)
    }

    var selectedHighlightNoteTarget: PDFAnnotation? {
        guard let document, let currentSelection else { return nil }
        return annotations.noteTarget(for: currentSelection, in: document, displayBox: displayBox)
    }

    func vimSelectHighlight(_ item: HighlightListItem) {
        guard let document, let annotation = item.annotations.first, let page = annotation.page,
              item.annotations.allSatisfy({ annotation in
                  annotation.type == "Highlight" && annotation.shouldDisplay
                      && annotation.page?.document === document
                      && annotation.page?.annotations.contains(where: { $0 === annotation }) == true
              }) else { return }

        finishPendingPositionRestore()
        cancelWordJump()
        endAIInteraction()
        searchController?.markReaderNavigated()
        invalidatePendingViewportNavigation()
        recordJumpSource()
        stopScrollAnimation()
        stopZoomState()
        selectionController.navigation = nil
        let selection = annotations.selectionForHighlights(item.annotations)
        let horizontalOrigin = horizontalOriginIfVisible(selection?.bounds(for: page) ?? annotation.bounds, on: page)
        setCurrentSelection(selection, animate: false)
        if let selection {
            go(to: selection)
        } else {
            go(to: annotation.bounds, on: page)
        }
        restoreHorizontalOrigin(horizontalOrigin)
        let generation = viewport.generation
        annotations.navigationAnchor = (annotation, generation)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.document === document, self.viewport.generation == generation,
                  annotation.page === page, page.annotations.contains(where: { $0 === annotation }) else { return }
            if let selection { self.go(to: selection) } else { self.go(to: annotation.bounds, on: page) }
            self.restoreHorizontalOrigin(horizontalOrigin)
            self.scheduleReadingPositionReport(userNavigated: true)
        }
        focus()
    }

    func vimNavigateHighlight(_ direction: Int) {
        let items = highlightListItems()
        guard !items.isEmpty, let document else {
            showNotification(AppUILanguage.saved().text(.noHighlightsInFile), kind: .warning)
            return
        }
        let selected = currentSelection.map(annotations.highlightedAnnotations(intersecting:)) ?? []
        let selectedIDs = Set(selected.map(ObjectIdentifier.init))
        let selectedIndexes = items.indices.filter { index in
            items[index].annotations.contains { selectedIDs.contains(ObjectIdentifier($0)) }
        }
        var currentIndex = direction > 0 ? selectedIndexes.last : selectedIndexes.first
        if currentIndex == nil, currentSelection == nil,
           let anchor = annotations.navigationAnchor, anchor.generation == viewport.generation {
            currentIndex = items.firstIndex { $0.annotations.contains { $0 === anchor.annotation } }
        }
        let index: Int
        if let currentIndex {
            index = (currentIndex + (direction > 0 ? 1 : items.count - 1)) % items.count
        } else if let destination = readingDestination(), let page = destination.page {
            let pageIndex = document.index(for: page)
            let geometry = PDFPageDisplayGeometry(page: page, box: displayBox)
            let point = geometry.point(forPagePoint: destination.point)
            let afterPosition = items.indices.filter { index in
                guard let annotation = items[index].annotations.first, let targetPage = annotation.page else { return false }
                let targetIndex = document.index(for: targetPage)
                if targetIndex != pageIndex { return targetIndex > pageIndex }
                return geometry.rect(forPageRect: annotation.bounds).midY < point.y
            }
            if direction > 0 {
                index = afterPosition.first ?? 0
            } else {
                index = afterPosition.first.map { ($0 + items.count - 1) % items.count } ?? items.count - 1
            }
        } else {
            index = direction > 0 ? 0 : items.count - 1
        }
        vimSelectHighlight(items[index])
    }
}
