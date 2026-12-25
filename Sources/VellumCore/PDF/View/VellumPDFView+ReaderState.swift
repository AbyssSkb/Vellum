@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func readingDestination() -> PDFDestination? {
        guard let document, let snapshot = snapshot(), let page = document.page(at: snapshot.pageIndex) else { return nil }
        return PDFDestination(page: page, at: snapshot.pointOnPage)
    }

    func readingPositionChanged(from previous: PDFDestination?) -> Bool {
        guard let previous, let current = readingDestination() else { return false }
        return current.page !== previous.page || abs(current.point.x - previous.point.x) > 0.5
            || abs(current.point.y - previous.point.y) > 0.5
    }

    func pinReadingSection(at destination: PDFDestination) {
        pendingReadingNavigation = false
        appState?.updateOutlineReadingPosition(destination, from: self, userNavigated: true, pinSection: true)
        scheduleReadingPositionReport()
    }

    func scheduleReadingPositionReport(userNavigated: Bool = false) {
        guard let document else { return }
        pendingReadingNavigation = pendingReadingNavigation || userNavigated
        readingPositionReportWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self, weak document] in
            MainActor.assumeIsolated {
                guard let self, let document, self.document === document,
                      !self.isPageOverviewActive, self.finishingPageOverviewGeneration == nil,
                      self.pendingRestoreAction == nil,
                      let destination = self.readingDestination() else { return }
                let userNavigated = self.pendingReadingNavigation
                self.pendingReadingNavigation = false
                self.appState?.updateOutlineReadingPosition(destination, from: self, userNavigated: userNavigated)
            }
        }
        readingPositionReportWorkItem = workItem
        DispatchQueue.main.async(execute: workItem)
    }

    func snapshot() -> ReaderSnapshot? {
        guard let document else { return nil }

        if let scrollView = pdfScrollView {
            let clipView = scrollView.contentView
            let visibleCenter = NSPoint(x: clipView.bounds.midX, y: clipView.bounds.midY)
            let pointInPDFView = convert(visibleCenter, from: clipView)

            if let page = page(for: pointInPDFView, nearest: true) {
                return ReaderSnapshot(
                    pageIndex: document.index(for: page),
                    pointOnPage: convert(pointInPDFView, to: page),
                    scrollOrigin: clipView.bounds.origin,
                    scaleFactor: scaleFactor,
                    autoScales: autoScales
                )
            }
        }

        guard let destination = currentDestination,
              let page = destination.page else { return nil }

        return ReaderSnapshot(
            pageIndex: document.index(for: page),
            pointOnPage: destination.point,
            scrollOrigin: nil,
            scaleFactor: scaleFactor,
            autoScales: autoScales
        )
    }

    func restore(_ snapshot: ReaderSnapshot?, previousLayout: ViewportLayout? = nil) {
        if let scrollView = pdfScrollView {
            PDFNativeScrollBoundsConstraint.cancel(in: scrollView)
        }
        pendingReadingNavigation = false
        viewportNavigationGeneration += 1
        let generation = viewportNavigationGeneration
        pendingRestoreAction = nil
        stopScrollAnimation()
        stopZoomState()

        if snapshot == .initial {
            pendingRestoreAction = .initial(generation: generation)
            restoreInitialDocumentPosition(generation: generation)
            return
        }

        guard let snapshot, let document, let page = document.page(at: snapshot.pageIndex) else {
            _ = applyWidthFitScaleNow()
            scheduleReadingPositionReport()
            return
        }

        pendingRestoreAction = .snapshot(snapshot: snapshot, page: page, previousLayout: previousLayout, generation: generation)
        restoreSnapshotPosition(snapshot, page: page, previousLayout: previousLayout, generation: generation)
    }

    func restoreSnapshotPosition(
        _ snapshot: ReaderSnapshot,
        page: PDFPage,
        previousLayout: ViewportLayout?,
        generation: Int,
        attemptsRemaining: Int = 30,
        stablePasses: Int = 0,
        lastViewportSize: NSSize? = nil
    ) {
        guard generation == viewportNavigationGeneration else { return }

        let viewportSize = applySnapshotPosition(snapshot, page: page, previousLayout: previousLayout)

        let nextStablePasses: Int
        if let viewportSize,
           let lastViewportSize,
           isSameViewportSize(viewportSize, lastViewportSize) {
            nextStablePasses = stablePasses + 1
        } else {
            nextStablePasses = 0
        }

        guard attemptsRemaining > 0, nextStablePasses < 2 else {
            clearPendingRestoreAction(generation: generation)
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            self?.restoreSnapshotPosition(
                snapshot,
                page: page,
                previousLayout: previousLayout,
                generation: generation,
                attemptsRemaining: attemptsRemaining - 1,
                stablePasses: nextStablePasses,
                lastViewportSize: viewportSize
            )
        }
    }

    func restoreInitialDocumentPosition(
        generation: Int,
        attemptsRemaining: Int = 30,
        stablePasses: Int = 0,
        lastViewportSize: NSSize? = nil
    ) {
        guard generation == viewportNavigationGeneration else { return }

        let appliedPosition = applyInitialDocumentPositionOnce()
        let viewportSize = appliedPosition.viewportSize
        let didApplyZoom = appliedPosition.didApplyZoom

        let nextStablePasses: Int
        if didApplyZoom,
           let viewportSize,
           let lastViewportSize,
           isSameViewportSize(viewportSize, lastViewportSize) {
            nextStablePasses = stablePasses + 1
        } else {
            nextStablePasses = 0
        }

        guard attemptsRemaining > 0, (!didApplyZoom || nextStablePasses < 2) else {
            clearPendingRestoreAction(generation: generation)
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in
            self?.restoreInitialDocumentPosition(
                generation: generation,
                attemptsRemaining: attemptsRemaining - 1,
                stablePasses: nextStablePasses,
                lastViewportSize: viewportSize
            )
        }
    }

    func beginInteractionAtReadingPosition(cancelNativeScroll: Bool = true) {
        // Applying a pending restore already interrupts native scrolling and invalidates its retries.
        if !finishPendingPositionRestore() {
            invalidatePendingViewportNavigation(cancelNativeScroll: cancelNativeScroll)
        }
    }

    @discardableResult
    func finishPendingPositionRestore() -> Bool {
        guard let pendingRestoreAction,
              pendingRestoreAction.generation == viewportNavigationGeneration else { return false }

        switch pendingRestoreAction {
        case .initial:
            _ = applyInitialDocumentPositionOnce()
        case .snapshot(let snapshot, let page, let previousLayout, _):
            _ = applySnapshotPosition(snapshot, page: page, previousLayout: previousLayout)
        }

        invalidatePendingViewportNavigation()
        return true
    }

    func invalidatePendingViewportNavigation(cancelNativeScroll: Bool = true) {
        if cancelNativeScroll, let scrollView = pdfScrollView {
            PDFNativeScrollBoundsConstraint.cancel(in: scrollView)
        }
        viewportNavigationGeneration += 1
        pendingRestoreAction = nil
        for overlay in subviews.compactMap({ $0 as? PageOverviewOverlayView }) where overlay.dismissed {
            overlay.dismiss(animated: false)
        }
    }

    func stopViewportMovement() {
        invalidatePendingViewportNavigation()
        stopScrollAnimation()
        stopZoomState()
    }

    func clearPendingRestoreAction(generation: Int) {
        guard pendingRestoreAction?.generation == generation else { return }
        pendingRestoreAction = nil
        scheduleReadingPositionReport()
    }

    @discardableResult
    func applySnapshotPosition(_ snapshot: ReaderSnapshot, page: PDFPage, previousLayout: ViewportLayout?) -> NSSize? {
        let viewportSize = fitViewportSize()
        let resized = if let previousLayout, let viewportSize {
            !isSameViewportSize(previousLayout.size, viewportSize)
        } else { false }
        autoScales = false
        if snapshot.autoScales || (resized && previousLayout?.fitsWidth == true) {
            _ = applyWidthFitScaleNow(for: page)
        } else {
            scaleFactor = snapshot.scaleFactor
            layoutDocumentView()
            needsDisplay = true
        }

        let destination = PDFDestination(page: page, at: snapshot.pointOnPage)
        if resized {
            centerBothAxes(on: destination, pageEdge: previousLayout?.edge)
        } else {
            go(to: destination)
            restoreScrollOrigin(snapshot.scrollOrigin)
        }
        return viewportSize
    }

    func applyInitialDocumentPositionOnce() -> (viewportSize: NSSize?, didApplyZoom: Bool) {
        let viewportSize = fitViewportSize()
        let didApplyZoom = applyInitialZoomBehavior(for: document?.page(at: 0))
        if didApplyZoom {
            goToFirstPage(nil)
            scrollToDocumentEdge(.top)
        }
        return (viewportSize, didApplyZoom)
    }

    @discardableResult
    func applyInitialZoomBehavior(for page: PDFPage?) -> Bool {
        switch AppPreferences.openFileZoomBehavior() {
        case .fitWidth:
            return applyWidthFitScaleNow(for: page)
        case .fitPage:
            guard let page,
                  let fitScale = pageFitScale(for: page) else { return false }
            autoScales = false
            scaleFactor = fitScale
            layoutDocumentView()
            needsDisplay = true
            return true
        }
    }

    func recordJumpSource(_ source: ReaderSnapshot? = nil) {
        guard let current = source ?? snapshot() else { return }

        if let last = jumpBackStack.last, isSameJumpLocation(last, current) {
            jumpForwardStack.removeAll()
            return
        }

        jumpBackStack.append(current)
        jumpForwardStack.removeAll()
        trimJumpStacks()
    }

    func trimJumpStacks() {
        if jumpBackStack.count > 100 {
            jumpBackStack.removeFirst(jumpBackStack.count - 100)
        }

        if jumpForwardStack.count > 100 {
            jumpForwardStack.removeFirst(jumpForwardStack.count - 100)
        }
    }

    func isSameJumpLocation(_ lhs: ReaderSnapshot, _ rhs: ReaderSnapshot) -> Bool {
        lhs.pageIndex == rhs.pageIndex
            && abs(lhs.pointOnPage.x - rhs.pointOnPage.x) < 2
            && abs(lhs.pointOnPage.y - rhs.pointOnPage.y) < 2
    }

    func restoreScrollOrigin(_ origin: NSPoint?) {
        guard let origin, let scrollView = pdfScrollView else { return }
        stopScrollAnimation()

        let clipView = scrollView.contentView
        let restoredBounds = clipView.constrainBoundsRect(NSRect(origin: origin, size: clipView.bounds.size))
        clipView.scroll(to: restoredBounds.origin)
        scrollView.reflectScrolledClipView(clipView)
    }

    func persistAnnotationsIfPossible(on pages: Set<PDFPage>) {
        guard let document, let persistence = PDFAnnotationPersistence.state(for: document) else { return }
        var changedPages = IndexSet()
        for page in pages where page.document === document {
            changedPages.insert(document.index(for: page))
        }
        guard !changedPages.isEmpty else { return }
        persistence.save(document, changedPages: changedPages) { [weak appState, weak document] in
            guard let document else { return }
            appState?.resolveAnnotationFailure(for: document)
        }
    }

    @discardableResult
    func removeHighlightAnnotations(on page: PDFPage, intersecting selectionBounds: [NSRect]) -> Bool {
        let highlights = highlightAnnotationsToRemove(on: page, intersecting: selectionBounds)

        for annotation in highlights {
            if let popup = annotation.popup { page.removeAnnotation(popup) }
            page.removeAnnotation(annotation)
        }

        return !highlights.isEmpty
    }

    func highlightAnnotationsToRemove(on page: PDFPage, intersecting selectionBounds: [NSRect]) -> [PDFAnnotation] {
        // Proximity, color and equal explanations are display hints, not ownership.
        let hits = highlightAnnotations(on: page, intersecting: selectionBounds)
        let groups = Set(hits.compactMap { HighlightAnnotationMetadata.groupID(for: $0)?.nilIfEmpty })
        guard !groups.isEmpty else { return hits }
        let hitIDs = Set(hits.map(ObjectIdentifier.init))
        return page.annotations.filter { annotation in
            guard annotation.type == "Highlight" else { return false }
            if hitIDs.contains(ObjectIdentifier(annotation)) { return true }
            guard let group = HighlightAnnotationMetadata.groupID(for: annotation) else { return false }
            return groups.contains(group)
        }
    }

    func highlightGroupAnnotations(for seed: PDFAnnotation, on page: PDFPage) -> [PDFAnnotation] {
        if let groupID = HighlightAnnotationMetadata.groupID(for: seed) {
            return page.annotations.filter { annotation in
                annotation.type == "Highlight"
                    && HighlightAnnotationMetadata.groupID(for: annotation) == groupID
            }
        }

        if let explanation = AIExplanationAnnotation.answer(in: seed) {
            return explanationAnnotations(matching: explanation, on: page)
        }

        return legacyConnectedHighlightGroup(for: seed, on: page)
    }

    func legacyConnectedHighlightGroup(for seed: PDFAnnotation, on page: PDFPage) -> [PDFAnnotation] {
        let candidates = page.annotations.filter { annotation in
            annotation.type == "Highlight"
                && HighlightAnnotationMetadata.groupID(for: annotation) == nil
                && AIExplanationAnnotation.answer(in: annotation) == nil
                && HighlightGeometry.colorsMatch(annotation.color, seed.color)
        }
        var result: [PDFAnnotation] = []
        var queue: [PDFAnnotation] = [seed]
        var seen = Set<ObjectIdentifier>()

        while let annotation = queue.popLast() {
            let identifier = ObjectIdentifier(annotation)
            guard seen.insert(identifier).inserted else { continue }
            result.append(annotation)

            for candidate in candidates where !seen.contains(ObjectIdentifier(candidate)) {
                if HighlightGeometry.annotationsAreConnected(annotation, candidate) {
                    queue.append(candidate)
                }
            }
        }

        return result
    }

    func highlightedAnnotations(intersecting selection: PDFSelection) -> [PDFAnnotation] {
        let selectionsByPage = highlightSelectionBoundsByPage(for: selection)
        var seen = Set<ObjectIdentifier>()
        var annotations: [PDFAnnotation] = []

        for pageSelection in selectionsByPage {
            for annotation in highlightAnnotations(on: pageSelection.page, intersecting: pageSelection.bounds) {
                let identifier = ObjectIdentifier(annotation)
                guard seen.insert(identifier).inserted else { continue }
                annotations.append(annotation)
            }
        }

        return annotations
    }

    func highlightAnnotations(on page: PDFPage, intersecting selectionBounds: [NSRect]) -> [PDFAnnotation] {
        guard !selectionBounds.isEmpty else { return [] }

        return page.annotations.filter { annotation in
            annotation.type == "Highlight"
                && HighlightGeometry.regions(for: annotation).contains { highlightBounds in
                    selectionBounds.contains { selectedBounds in
                        HighlightGeometry.matches(annotationBounds: highlightBounds, selectionBounds: selectedBounds)
                    }
                }
        }
    }

    struct PageSelectionBounds {
        var page: PDFPage
        var bounds: [NSRect]
    }

    func highlightSelectionBoundsByPage(for selection: PDFSelection) -> [PageSelectionBounds] {
        let lineSelections = selection.selectionsByLine()
        let selections = lineSelections.isEmpty ? [selection] : lineSelections
        var result: [PageSelectionBounds] = []

        for lineSelection in selections {
            for page in lineSelection.pages {
                guard let bounds = HighlightGeometry.tightBounds(for: lineSelection, on: page) else { continue }

                if let index = result.firstIndex(where: { $0.page === page }) {
                    result[index].bounds.append(bounds)
                } else {
                    result.append(PageSelectionBounds(page: page, bounds: [bounds]))
                }
            }
        }

        return result
    }
}
