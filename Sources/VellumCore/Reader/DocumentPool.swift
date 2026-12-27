import Foundation

@MainActor
final class DocumentPool {
    private var active: PDFTab.ID?
    private(set) var warm: PDFTab.ID?

    func selectionChanged(in state: AppState) {
        if active != state.selectedTabID {
            warm = active
            active = state.selectedTabID
        }
        reclaim(in: state)
    }

    func memoryPressure(in state: AppState) {
        warm = nil
        reclaim(in: state)
    }

    private func reclaim(in state: AppState) {
        var released = false
        for tab in state.tabs where tab.id != state.selectedTabID && tab.id != warm {
            guard let url = tab.url, tab.document != nil else { continue }
            if tab.buffer.cool(at: url, protecting: state.externalDocuments) { released = true }
        }
        // Buffers are shared references. A pressure warning can release an
        // attachment without changing the selected tab or its saved snapshot.
        if released { state.objectWillChange.send() }
    }
}
