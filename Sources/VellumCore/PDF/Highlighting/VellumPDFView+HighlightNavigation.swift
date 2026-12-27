@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    var annotationUndoManager: AnnotationUndoManager? {
        guard let document, !document.isLocked else { return nil }
        return AnnotationEngine.shared(for: document).undoManager
    }

    func releaseAnnotationIndex() {
        annotations.pendingNavigation?.cancel()
        annotations.pendingNavigation = nil
        guard let document = document ?? parkedDocument else { return }
        AnnotationEngine.existing(for: document)?.releaseIndex()
    }

    var highlightIndex: AnnotationIndex? {
        guard let document, !document.isLocked else { return nil }
        return AnnotationEngine.shared(for: document, reader: self).highlightIndex(in: document, displayBox: displayBox)
    }

    func highlightListItems() -> [HighlightListItem] {
        guard let index = highlightIndex else { return [] }
        index.reconcile(currentPage)
        return index.items()
    }

    func loadHighlightItems() async -> [HighlightListItem] {
        guard let index = highlightIndex else { return [] }
        return await index.load { [weak self, weak document] in
            guard let self, let document else { return false }
            return self.document === document && self.displayBox == index.displayBox && document.pageCount == index.pageCount
        }
    }

    var selectedHighlightNoteTarget: PDFAnnotation? {
        guard let document, let currentSelection else { return nil }
        return annotations.noteTarget(for: currentSelection, in: document, displayBox: displayBox)
    }

    func vimSelectHighlight(_ item: HighlightListItem) {
        guard let document, let marks = item.resolve(in: document),
              let annotation = marks.first, let page = annotation.page else { return }
        annotations.pendingNavigation?.cancel()
        annotations.pendingNavigation = nil
        finishPendingPositionRestore()
        cancelWordJump()
        endAIInteraction()
        searchController?.markReaderNavigated()
        invalidatePendingViewportNavigation()
        recordJumpSource()
        stopScrollAnimation()
        stopZoomState()
        selectionController.navigation = nil
        let selection = annotations.selectionForHighlights(marks)
        let horizontalOrigin = horizontalOriginIfVisible(selection?.bounds(for: page) ?? annotation.bounds, on: page)
        setCurrentSelection(selection, animate: false)
        if let selection {
            go(to: selection)
        } else {
            go(to: annotation.bounds, on: page)
        }
        restoreHorizontalOrigin(horizontalOrigin)
        let generation = viewport.generation
        annotations.navigationAnchor = .init(annotation: annotation, generation: generation)
        DispatchQueue.main.async { [weak self, weak document, weak annotation, weak page] in
            guard let self, let document, let annotation, let page,
                  self.document === document, self.viewport.generation == generation,
                  annotation.page === page, page.annotations.contains(where: { $0 === annotation }) else { return }
            if let selection { self.go(to: selection) } else { self.go(to: annotation.bounds, on: page) }
            self.restoreHorizontalOrigin(horizontalOrigin)
            self.scheduleReadingPositionReport(userNavigated: true)
        }
        focus()
    }

    func vimNavigateHighlight(_ direction: Int) {
        annotations.pendingNavigation?.cancel()
        annotations.pendingNavigation = nil
        guard let index = highlightIndex else { return }
        if index.advance() {
            navigateHighlight(direction, in: index)
            return
        }
        let generation = viewport.generation
        let responder = window?.firstResponder.map(ObjectIdentifier.init)
        let selected = currentSelection.map(ObjectIdentifier.init)
        let focus = appState?.readingFocusGeneration
        annotations.pendingNavigation = Task { [weak self, weak document, weak window] in
            let current = { @MainActor [weak self, weak document, weak window] in
                guard let self, let document else { return false }
                return self.document === document && self.displayBox == index.displayBox && document.pageCount == index.pageCount
                    && self.viewport.generation == generation && self.window === window
                    && (NSApp?.keyWindow == nil || window?.isKeyWindow == true)
                    && self.currentSelection.map(ObjectIdentifier.init) == selected
                    && window?.firstResponder.map(ObjectIdentifier.init) == responder
                    && window?.attachedSheet == nil && NSApp?.modalWindow == nil
                    && self.appState?.readingFocusGeneration == focus && self.appState?.canFocusReaderContent != false
                    && (self.appState == nil || self.appState?.activeReaderController === self)
            }
            _ = await index.load(while: current)
            guard !Task.isCancelled, current(), let self, self.highlightIndex === index else { return }
            self.annotations.pendingNavigation = nil
            self.navigateHighlight(direction, in: index)
        }
    }

    private func navigateHighlight(_ direction: Int, in index: AnnotationIndex) {
        let items = index.items()
        guard !items.isEmpty, let document else {
            showNotification(AppUILanguage.saved().text(.noHighlightsInFile), kind: .warning)
            return
        }
        var current: Int?
        if let selection = currentSelection {
            let selected = annotations.highlightedAnnotations(intersecting: selection).compactMap { index.row(for: $0) }
            current = direction > 0 ? selected.max() : selected.min()
        } else if let anchor = annotations.navigationAnchor, anchor.generation == viewport.generation,
                  let annotation = anchor.annotation {
            current = index.row(for: annotation)
        }
        let target: Int
        if let current {
            target = (current + (direction > 0 ? 1 : items.count - 1)) % items.count
        } else if let destination = readingDestination(), let page = destination.page {
            let pageIndex = document.index(for: page)
            let geometry = PDFPageDisplayGeometry(page: page, box: displayBox)
            let point = geometry.point(forPagePoint: destination.point)
            // Binary search by page only: a tall first line can have a lower
            // midpoint than another row ordered after it on the same page.
            var lower = 0, upper = items.count
            while lower < upper {
                let mid = lower + (upper - lower) / 2
                if items[mid].locations[0].pageIndex < pageIndex { lower = mid + 1 } else { upper = mid }
            }
            while lower < items.count {
                let location = items[lower].locations[0]
                if location.pageIndex != pageIndex || geometry.rect(forPageRect: location.members[0].bounds).midY < point.y { break }
                lower += 1
            }
            target = (lower + (direction > 0 ? 0 : items.count - 1)) % items.count
        } else {
            target = direction > 0 ? 0 : items.count - 1
        }
        vimSelectHighlight(items[target])
    }
}
