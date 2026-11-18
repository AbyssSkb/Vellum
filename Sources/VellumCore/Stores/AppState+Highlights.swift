extension AppState {
    func showHighlights() {
        guard hasOpenTabs, let reader = activeReaderController else { return }
        highlightItems = reader.highlightListItems()
        guard !highlightItems.isEmpty else {
            showNotification(AppUILanguage.saved().text(.noHighlightsInFile), kind: .warning)
            return
        }
        presentReaderList(.highlights)
    }

    func openHighlight(_ item: HighlightListItem) {
        guard highlightItems.contains(where: { $0.id == item.id }) else { return }
        dismissReaderList(.highlights, restoreFocus: false) {
            focusReaderContent()
            activeReaderController?.vimSelectHighlight(item)
        }
    }
}
