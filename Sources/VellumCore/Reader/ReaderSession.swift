import PDFKit

@MainActor
final class ReaderSession {
    weak var renderer: VellumPDFView?
    var history = NavigationHistory()
    var checkpoint: Checkpoint?

    struct Checkpoint {
        let snapshot: ReaderSnapshot?
        let layout: VellumPDFView.ViewportLayout?
        let selection: SelectionCheckpoint
        var search: SearchSession?
    }

    func reset() {
        renderer = nil
        history = NavigationHistory()
        checkpoint = nil
    }
}
