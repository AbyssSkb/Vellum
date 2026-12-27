import AppKit
import PDFKit

extension AppState {
    public var canEditReadingNotes: Bool {
        selectedTab?.url?.isFileURL == true && selectedTab?.document != nil
    }

    // PDFKit selection is not a published property. Resolve the actual mark at
    // invocation, not when SwiftUI last evaluated the File menu.
    public var canEditHighlightNote: Bool {
        guard canEditReadingNotes, let document = selectedTab?.document else { return false }
        return !document.isLocked && document.allowsCommenting
    }

    public func editReadingNotes() {
        guard canEditReadingNotes, let url = selectedTab?.url else { return }
        do {
            let notebook = try externalDocuments.notebook(for: url)
            openNote(notebook.url)
        } catch { reportNoteError(error) }
    }

    public func showReadingNotes() {
        guard canEditReadingNotes, let url = selectedTab?.url, let document = selectedTab?.document else { return }
        do {
            try externalDocuments.showNotebook(for: document, at: url)
        } catch { reportNoteError(error) }
    }

    public func editHighlightNote() {
        guard canEditHighlightNote, let tab = selectedTab, let url = tab.url,
              let reader = activeReaderController as? VellumPDFView, reader.document === tab.document,
              let annotation = reader.selectedHighlightNoteTarget else {
            showNotification(AppUILanguage.saved().text(.selectOneHighlight), kind: .warning)
            return
        }
        do {
            guard let draft = try externalDocuments.prepareDraft(for: annotation, at: url, confirm: {
                let language = AppUILanguage.saved()
                let alert = NSAlert()
                alert.messageText = language.text(.highlightDraftDiffers)
                alert.addButton(withTitle: language.text(.cancel))
                alert.addButton(withTitle: language.text(.openNoteDraft))
                return alert.runModal() == .alertSecondButtonReturn
            }) else { return }
            openNote(draft.file.url, draft: draft)
        } catch { reportNoteError(error) }
    }

    private func openNote(_ url: URL, draft: ExternalDocuments.Draft? = nil) {
        guard let configuration else { return }
        if let draft { externalDocuments.beginOpening(draft) }
        Task { [weak self] in
            defer { if let draft { self?.externalDocuments.finishOpening(draft) } }
            do {
                try await configuration.open(url)
                if let self, let draft { self.externalDocuments.observe(draft, in: self) }
            } catch { self?.reportNoteError(error) }
        }
    }

    private func reportNoteError(_ error: Error) {
        showNotification(AppUILanguage.saved().text(.noteOpenFailed(error.localizedDescription)), kind: .error)
    }
}
