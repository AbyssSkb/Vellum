@preconcurrency import AppKit

extension AppState {
    public func showPDFQuickOpen() {
        guard presentedReaderList != .quickOpen, NSApp?.modalWindow == nil,
              readerWindow?.attachedSheet == nil else { return }
        if let readerWindow, !readerWindow.isKeyWindow { readerWindow.makeKeyAndOrderFront(nil) }
        saveActiveReaderState()
        presentReaderList(.quickOpen)
    }

    func openPDFQuickOpenResult(_ url: URL) {
        guard !pdfQuickOpenSearch.isSearching,
              pdfQuickOpenSearch.results.contains(url) else { return }
        dismissReaderList(.quickOpen) {
            switch AppPreferences.defaultPDFOpenMode() {
            case .currentTab:
                openInCurrentTab(url: url)
            case .newTabs:
                openInNewTabs(urls: [url])
            }
        }
    }
}
