import PDFKit

@MainActor
final class SelectionController {
    private(set) weak var view: VellumPDFView?
    let cache = PageLayoutEngine()
    let mouse = MouseSelection()
    var saved: SavedTextSelection?
    var navigation: VimTextSelectionNavigationState? {
        didSet {
            if navigation != nil, !isRestoring { remember() }
            view?.updateSelectionEndpointOverlay()
        }
    }
    private var isRestoring = false

    init(view: VellumPDFView) {
        self.view = view
    }

    func selectionDidChange() {
        guard !isRestoring else { return }
        navigation = nil
        guard let view, let document = view.document, let selection = view.currentSelection,
              !selection.pages.isEmpty, selection.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              selection.pages.allSatisfy({ $0.document === document }) else { return }
        if state(pageStarts: view.textPageStarts(in: document)) == nil { remember() }
    }

    func installSelection(_ selection: PDFSelection, navigation: VimTextSelectionNavigationState) {
        install(selection, navigation: navigation, saved: saved)
        remember()
    }

    private func remember() {
        guard let view, let document = view.document, let selection = view.currentSelection,
              view.hasNavigableTextSelection, !selection.pages.isEmpty,
              selection.pages.allSatisfy({ $0.document === document }),
              let copy = selection.copy() as? PDFSelection else { return }
        saved = SavedTextSelection(document: document, selection: copy, navigationState: navigation)
    }

    func checkpoint() -> SelectionCheckpoint? {
        guard let view else { return nil }
        var current = view.currentSelection
        if let selection = current, selection.pages.isEmpty, selection.string?.isEmpty != false {
            current = nil
        }
        if current == nil, saved == nil { return SelectionCheckpoint(current: nil, saved: nil) }
        guard let document = view.document, saved == nil || saved?.document === document else { return nil }
        let currentItem = current.flatMap {
            SelectionCheckpoint.Item($0, navigation: navigation, in: document)
        }
        let savedItem = saved.flatMap {
            SelectionCheckpoint.Item($0.selection, navigation: $0.navigationState, in: document)
        }
        guard current == nil || currentItem != nil,
              saved == nil || savedItem != nil else { return nil }
        // The previous selection is usually a copy of the current one. Share
        // the range buffers in parked tabs without aliasing the live selections.
        return SelectionCheckpoint(current: currentItem, saved: savedItem == currentItem ? currentItem : savedItem)
    }

    func restore(_ checkpoint: SelectionCheckpoint) {
        guard let document = view?.document else { return }
        let current = checkpoint.current?.selection(in: document)
        let previous = checkpoint.saved?.selection(in: document)
        guard checkpoint.current == nil || current != nil,
              checkpoint.saved == nil || previous != nil else { return }
        let saved = previous.map {
            SavedTextSelection(document: document, selection: $0, navigationState: checkpoint.saved?.navigation)
        }
        install(current, navigation: checkpoint.current?.navigation, saved: saved)
    }

    // PDFKit notifies synchronously. Don't let its inferred forward endpoints
    // replace the restored orientation or overwrite an independent previous selection.
    func install(_ selection: PDFSelection?, navigation: VimTextSelectionNavigationState?, saved: SavedTextSelection?) {
        guard let view else { return }
        isRestoring = true
        defer { isRestoring = false }
        if let selection {
            view.setCurrentSelection(selection, animate: false)
        } else if view.currentSelection != nil {
            view.clearSelection()
        }
        self.navigation = navigation
        self.saved = saved
        view.needsDisplay = true
    }
}
