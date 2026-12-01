@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func vimGoToFirstPage() {
        let previous = readingDestination()
        let generation = beginPageJump()
        goToFirstPage(nil)
        scrollToDocumentEdge(.top)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.viewportNavigationGeneration == generation else { return }
            self.scrollToDocumentEdge(.top)
            self.scheduleReadingPositionReport(userNavigated: self.readingPositionChanged(from: previous))
        }
    }

    func vimGoToLastPage() {
        let previous = readingDestination()
        let generation = beginPageJump()
        goToLastPage(nil)
        scrollToDocumentEdge(.bottom)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.viewportNavigationGeneration == generation else { return }
            self.scrollToDocumentEdge(.bottom)
            self.scheduleReadingPositionReport(userNavigated: self.readingPositionChanged(from: previous))
        }
    }

    func vimGoToPage(_ pageNumber: Int) {
        guard let document, document.pageCount > 0 else { return }

        let pageCount = document.pageCount
        let pageIndex = min(max(pageNumber, 1), pageCount) - 1
        guard let page = document.page(at: pageIndex) else { return }
        let previous = readingDestination()

        let generation = beginPageJump()

        let destination = topDestination(for: page)
        go(to: destination)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.viewportNavigationGeneration == generation else { return }
            self.go(to: destination)
            self.scheduleReadingPositionReport(userNavigated: self.readingPositionChanged(from: previous))
            if pageNumber < 1 || pageNumber > pageCount {
                self.showNotification(AppUILanguage.saved().text(.pageNumberOutOfRange(pageCount)), kind: .warning)
            }
        }
    }

    func vimGoToDestination(_ destination: PDFDestination) {
        navigateToDestination(destination, pinSection: false)
    }

    func navigateToDestination(_ destination: PDFDestination, pinSection: Bool) {
        pendingReadingNavigation = false
        let horizontalOrigin = currentHorizontalOrigin()

        let generation = beginPageJump()

        go(to: destination)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.viewportNavigationGeneration == generation else { return }
            self.go(to: destination)
            self.restoreHorizontalOrigin(horizontalOrigin)

            DispatchQueue.main.async { [weak self] in
                guard let self, self.viewportNavigationGeneration == generation else { return }
                self.restoreHorizontalOrigin(horizontalOrigin)
                if pinSection {
                    self.pinReadingSection(at: destination)
                } else {
                    self.scheduleReadingPositionReport()
                }
            }
        }
    }

    private func beginPageJump() -> Int {
        searchController?.markReaderNavigated()
        invalidatePendingViewportNavigation()
        let generation = viewportNavigationGeneration
        recordJumpSource()
        stopScrollAnimation()
        stopZoomState()
        return generation
    }

    func vimJumpBack() {
        guard let targetSnapshot = jumpBackStack.popLast() else {
            showNotification(AppUILanguage.saved().text(.noEarlierReadingPosition), kind: .warning)
            return
        }

        searchController?.markReaderNavigated()
        invalidatePendingViewportNavigation()
        let current = snapshot()
        if let current {
            jumpForwardStack.append(current)
            trimJumpStacks()
        }

        restore(targetSnapshot)
        scheduleReadingPositionReport(userNavigated: current.map { !isSameJumpLocation($0, targetSnapshot) } ?? true)
    }

    func vimJumpForward() {
        guard let targetSnapshot = jumpForwardStack.popLast() else {
            showNotification(AppUILanguage.saved().text(.noLaterReadingPosition), kind: .warning)
            return
        }

        searchController?.markReaderNavigated()
        invalidatePendingViewportNavigation()
        let current = snapshot()
        if let current {
            jumpBackStack.append(current)
            trimJumpStacks()
        }

        restore(targetSnapshot)
        scheduleReadingPositionReport(userNavigated: current.map { !isSameJumpLocation($0, targetSnapshot) } ?? true)
    }
}
