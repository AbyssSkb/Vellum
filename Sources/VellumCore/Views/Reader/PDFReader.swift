@preconcurrency import AppKit
import PDFKit
import SwiftUI

struct PDFReader: NSViewRepresentable {
    @EnvironmentObject private var appState: AppState
    let tabID: PDFTab.ID
    let document: PDFDocument
    let snapshot: ReaderSnapshot?
    let isActive: Bool

    func makeNSView(context: Context) -> PDFReaderContainer {
        let view = VellumPDFView()
        let container = PDFReaderContainer(reader: view)
        view.backgroundColor = VellumColors.panel
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.displaysPageBreaks = true
        var pageBreakMargins = view.pageBreakMargins
        pageBreakMargins.left = 0
        pageBreakMargins.right = 0
        view.pageBreakMargins = pageBreakMargins
        bindTab(to: view)
        appState.setActiveReaderController(view, for: tabID)
        if isActive, !appState.isOutlineVisible {
            view.restoreFocusOnActivation()
        }
        return container
    }

    func updateNSView(_ container: PDFReaderContainer, context: Context) {
        let view = container.reader
        bindTab(to: view)
        if !isActive {
            view.suspendInactiveTab()
        }
        let becameActive = isActive && appState.activeReaderController !== view
        appState.setActiveReaderController(view, for: tabID)
        if becameActive {
            appState.focusActivatedReaderSoon(view)
        }
    }

    private func bindTab(to view: VellumPDFView) {
        view.appState = appState
        view.saveBeforeDismantle = { [weak appState, weak view, weak document, tabID] in
            guard view?.pendingActivationSnapshot == nil,
                  let snapshot = view?.snapshot() else { return }
            // Publishing during SwiftUI teardown can re-enter its view graph.
            DispatchQueue.main.async { [weak appState, weak document] in
                guard let appState, let document,
                      appState.tabs.contains(where: { $0.id == tabID && $0.document === document }) else { return }
                appState.saveSnapshot(snapshot, for: tabID)
            }
        }
        view.displayDocument(document, restoring: snapshot, isActive: isActive)
    }

    static func dismantleNSView(_ container: PDFReaderContainer, coordinator: ()) {
        container.reader.prepareForDismantle()
    }
}
