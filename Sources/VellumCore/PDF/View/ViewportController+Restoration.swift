@preconcurrency import AppKit
import PDFKit

enum PendingRestoreAction {
    case initial(generation: Int)
    case snapshot(snapshot: ReaderSnapshot, page: PDFPage, previousLayout: VellumPDFView.ViewportLayout? = nil, generation: Int)

    var generation: Int {
        switch self {
        case .initial(let generation),
             .snapshot(_, _, _, let generation):
            return generation
        }
    }
}

extension ViewportController {
    func restore(_ snapshot: ReaderSnapshot?, previousLayout: VellumPDFView.ViewportLayout?, in view: VellumPDFView) {
        if let scrollView = view.pdfScrollView {
            PDFNativeScrollBoundsConstraint.cancel(in: scrollView)
        }
        pendingReadingNavigation = false
        invalidateNavigation()
        view.stopScrollAnimation()
        view.stopZoomState()
        if snapshot == .initial {
            pendingRestore = .initial(generation: generation)
        } else if let snapshot, let page = view.document?.page(at: snapshot.pageIndex) {
            pendingRestore = .snapshot(snapshot: snapshot, page: page, previousLayout: previousLayout, generation: generation)
        } else {
            _ = view.applyWidthFitScaleNow()
            view.scheduleReadingPositionReport()
            return
        }
        settle(in: view, generation: generation)
    }

    @discardableResult
    func finishRestore(in view: VellumPDFView) -> Bool {
        guard let pendingRestore, pendingRestore.generation == generation else { return false }
        _ = apply(pendingRestore, in: view)
        view.invalidatePendingViewportNavigation()
        return true
    }

    // The scroll view and the page geometry settle on different run-loop turns.
    // Retain only the generation in the retry, never the document or its pages.
    private func settle(in view: VellumPDFView, generation: Int, attempts: Int = 30,
                        stablePasses: Int = 0, previousSize: NSSize? = nil) {
        guard self.generation == generation, let pendingRestore else { return }
        let size = apply(pendingRestore, in: view)
        let stable: Int
        if let size, let previousSize, view.isSameViewportSize(size, previousSize) {
            stable = stablePasses + 1
        } else {
            stable = 0
        }
        guard attempts > 0, stable < 2 else {
            guard self.pendingRestore?.generation == generation else { return }
            self.pendingRestore = nil
            view.scheduleReadingPositionReport()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self, weak view] in
            guard let view else { return }
            self?.settle(in: view, generation: generation, attempts: attempts - 1,
                         stablePasses: stable, previousSize: size)
        }
    }

    private func apply(_ action: PendingRestoreAction, in view: VellumPDFView) -> NSSize? {
        switch action {
        case .initial:
            let position = view.applyInitialDocumentPositionOnce()
            return position.didApplyZoom ? position.viewportSize : nil
        case .snapshot(let snapshot, let page, let previousLayout, _):
            return view.applySnapshotPosition(snapshot, page: page, previousLayout: previousLayout)
        }
    }
}
