@preconcurrency import AppKit
import PDFKit

final class SavedTextSelection {
    weak var document: PDFDocument?
    let selection: PDFSelection
    let navigationState: VimTextSelectionNavigationState?

    init(document: PDFDocument, selection: PDFSelection, navigationState: VimTextSelectionNavigationState?) {
        self.document = document
        self.selection = selection
        self.navigationState = navigationState
    }
}

extension VellumPDFView {
    func vimRestoreTextSelection() {
        selectionController.restorePrevious()
    }
}

extension SelectionController {
    func restorePrevious() {
        guard let view else { return }
        guard let document = view.document, let saved,
              saved.document === document, !saved.selection.pages.isEmpty,
              saved.selection.pages.allSatisfy({ $0.document === document }) else {
            self.saved = nil
            view.showNotification(AppUILanguage.saved().text(.noPreviousTextSelection), kind: .warning)
            return
        }

        view.beginInteractionAtReadingPosition()
        view.stopScrollAnimation()
        view.stopZoomState()
        let previous = view.readingDestination()
        view.searchController?.hideMatches()
        install(
            saved.selection.copy() as? PDFSelection ?? saved.selection,
            navigation: saved.navigationState, saved: saved
        )

        if let caret = saved.navigationState?.extentCaret {
            view.scrollTextCaretToVisible(caret)
        } else {
            let pageStarts = view.textPageStarts(in: document)
            if let state = saved.navigationState {
                view.scrollTextSelectionEndpointToVisible(
                    anchorOffset: state.anchorOffset,
                    extentOffset: state.extentOffset,
                    pageStarts: pageStarts
                )
            } else if let range = view.currentSelectionCharacterRange(pageStarts: pageStarts) {
                view.scrollTextSelectionEndpointToVisible(
                    anchorOffset: range.start,
                    extentOffset: range.end,
                    pageStarts: pageStarts
                )
            }
        }
        view.focus()
        view.scheduleReadingPositionReport(userNavigated: view.readingPositionChanged(from: previous))
    }
}
