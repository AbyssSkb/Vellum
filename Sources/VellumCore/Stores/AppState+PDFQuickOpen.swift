@preconcurrency import AppKit

extension AppState {
    public func showPDFQuickOpen() {
        guard presentedReaderList != .quickOpen, NSApp?.modalWindow == nil,
              readerWindow?.attachedSheet == nil else { return }
        if let readerWindow, !readerWindow.isKeyWindow { readerWindow.makeKeyAndOrderFront(nil) }
        captureActiveReaderSnapshot()
        presentReaderList(.quickOpen)
    }

    func openPDFQuickOpenResult(_ url: URL) {
        guard !pdfQuickOpenSearch.isSearching,
              pdfQuickOpenSearch.results.contains(url) else { return }
        dismissReaderList(.quickOpen) {
            openPDFs([url], mode: defaultOpenMode)
        }
    }
}
