@preconcurrency import AppKit
import PDFKit
import SwiftUI

struct ReaderHost: NSViewRepresentable {
    @EnvironmentObject private var appState: AppState
    let tabID: PDFTab.ID
    let buffer: DocumentBuffer
    let snapshot: ReaderSnapshot?
    let isActive: Bool
    var canvasColor = VellumColors.panel

    func makeNSView(context: Context) -> PDFReaderContainer {
        PDFReaderContainer()
    }

    private func makeReader(frame: NSRect) -> VellumPDFView {
        let view = VellumPDFView(frame: frame)
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.displaysPageBreaks = true
        var pageBreakMargins = view.pageBreakMargins
        pageBreakMargins.left = 0
        pageBreakMargins.right = 0
        view.pageBreakMargins = pageBreakMargins
        view.appState = appState
        return view
    }

    func updateNSView(_ container: PDFReaderContainer, context: Context) {
        guard let document = buffer.document else {
            container.discardReader()
            return
        }
        guard isActive else {
            guard let view = container.reader else { return }
            if container.isSelected {
                container.isSelected = false
                view.suspendInactiveTab()
            }
            guard view.owns(document) else {
                container.discardReader()
                return
            }
            if appState.documentPool.warm != tabID, view.searchController?.isSearchPending != true {
                view.parkRenderingIfPossible()
            }
            return
        }

        let view = container.reader ?? makeReader(frame: container.bounds)
        if view.backgroundColor != canvasColor { view.backgroundColor = canvasColor }
        container.isSelected = true
        container.attach(view)
        if view.document !== document {
            bindTab(document, to: view)
        }
        if appState.activeReaderController !== view {
            appState.setActiveReaderController(view, for: tabID)
            appState.focusActivatedReaderSoon(view)
        }
    }

    private func bindTab(_ document: PDFDocument, to view: VellumPDFView) {
        view.displayDocument(document, restoring: snapshot, session: buffer.session)
        view.saveBeforeDismantle = { [weak appState, weak view, weak document, tabID] in
            guard let document, view?.document === document, let snapshot = view?.snapshot() else { return }
            // Publishing during SwiftUI teardown can re-enter its view graph.
            DispatchQueue.main.async { [weak appState, weak document] in
                guard let appState, let document,
                      appState.tabs.contains(where: { $0.id == tabID && $0.document === document }) else { return }
                appState.saveSnapshot(snapshot, for: tabID)
            }
        }
    }

    static func dismantleNSView(_ container: PDFReaderContainer, coordinator: ()) {
        container.discardReader()
    }
}
