@preconcurrency import AppKit
import PDFKit
import UniformTypeIdentifiers

extension AppState {
    func showHighlights() {
        guard hasOpenTabs, activeReaderController != nil else { return }
        presentReaderList(.highlights)
    }

    func openHighlight(_ candidate: HighlightListItem) {
        guard !isLoadingAnnotations, let item = highlightItems.first(where: { $0.id == candidate.id }) else { return }
        dismissReaderList(.highlights, restoreFocus: false) {
            focusReaderContent()
            activeReaderController?.vimSelectHighlight(item)
        }
    }

    func exportHighlights(_ items: [HighlightListItem], language: AppUILanguage) {
        guard presentedReaderList == .highlights, !isLoadingAnnotations, !items.isEmpty,
              let tab = selectedTab, let document = tab.document,
              let window = readerWindow, window.attachedSheet == nil else { return }
        guard document.allowsCopying else {
            showNotification(language.text(.highlightExportRestricted), kind: .warning)
            return
        }
        let title = tab.url == nil ? language.text(.untitled) : tab.title
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = "\(title) – \(language.text(.highlights)).md"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task {
                do {
                    try await HighlightMarkdown.write(items, title: title, language: language, to: url)
                    self?.showNotification(language.text(.highlightsExported(items.count)), kind: .success)
                } catch {
                    self?.showNotification(language.text(.highlightExportFailed(error.localizedDescription)), kind: .error)
                }
            }
        }
    }
}
