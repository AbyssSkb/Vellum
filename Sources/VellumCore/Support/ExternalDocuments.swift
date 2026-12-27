import CryptoKit
import Foundation
import PDFKit

@MainActor
final class ExternalDocuments {
    @MainActor
    final class Draft {
        let file: SettingsFile
        weak var document: PDFDocument?
        weak var annotation: PDFAnnotation?
        private weak var page: PDFPage?
        private let bounds: CGRect
        private let group: String?
        let pageIndex: Int
        var expectedNote: String
        var lastText: String

        init(file: SettingsFile, document: PDFDocument, annotation: PDFAnnotation, pageIndex: Int, note: String, text: String) {
            self.file = file
            self.document = document
            self.annotation = annotation
            page = annotation.page
            bounds = annotation.bounds
            group = HighlightAnnotationMetadata.groupID(for: annotation)
            self.pageIndex = pageIndex
            expectedNote = note
            lastText = text
        }

        func matches(_ candidate: PDFAnnotation) -> Bool {
            guard let page, let document else { return false }
            return annotation === candidate && candidate.type == "Highlight" && candidate.page === page
                && page.document === document && document.index(for: page) == pageIndex
                && candidate.bounds == bounds && HighlightAnnotationMetadata.groupID(for: candidate) == group
                && page.annotations.contains { $0 === candidate }
                && AIExplanationAnnotation.note(in: candidate).utf8.elementsEqual(expectedNote.utf8)
        }
    }

    private let directory: URL
    private var drafts: [URL: Draft] = [:]
    private var launching: [ObjectIdentifier: Draft] = [:]

    func uses(_ document: PDFDocument) -> Bool {
        viewer?.sourceDocument === document
            || drafts.values.contains { $0.document === document }
            || launching.values.contains { $0.document === document }
    }

    func beginOpening(_ draft: Draft) {
        launching[ObjectIdentifier(draft)] = draft
    }

    func finishOpening(_ draft: Draft) {
        launching.removeValue(forKey: ObjectIdentifier(draft))
    }
    private var viewer: ReadingNotesWindowController?

    init(directory: URL = ExternalDocuments.defaultDirectory()) {
        self.directory = directory
    }

    static func defaultDirectory(bundleID: String? = Bundle.main.bundleIdentifier) -> URL {
        let validID = bundleID.flatMap { $0.isEmpty || $0 == "." || $0 == ".." || $0.contains("/") ? nil : $0 }
        let name = validID == "com.abyssskb.vellum" ? "Vellum" : (validID ?? "VellumDebug")
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(component: name, directoryHint: .isDirectory)
            .appending(component: "Notes", directoryHint: .isDirectory)
    }

    // PDFTab.url is already canonical. A path survives Vellum's own atomic PDF
    // replacements and needs neither a scan of the PDF nor access to its folder.
    private func folder(for url: URL) -> URL {
        directory.appending(component: Self.digest(url.path), directoryHint: .isDirectory)
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func notebook(for url: URL) throws -> SettingsFile {
        let file = SettingsFile(url: folder(for: url).appending(component: "reading.md", directoryHint: .notDirectory))
        do {
            if try file.read() == nil { try file.write("", replacing: nil) }
        } catch let error as CocoaError where error.code == .fileReadInapplicableStringEncoding || error.code == .fileReadTooLarge {
            // The viewer reports the problem; the external editor can repair the notebook.
            return file
        }
        return file
    }

    func showNotebook(for document: PDFDocument, at url: URL) throws {
        if viewer?.sourceDocument !== document {
            let file = try notebook(for: url)
            viewer?.close()
            viewer = ReadingNotesWindowController(document: document, name: url.lastPathComponent, file: file) { [weak self] in
                self?.viewer = nil
            }
        }
        viewer?.showWindow(nil)
    }

    func prepareDraft(for annotation: PDFAnnotation, at url: URL, confirm: () -> Bool) throws -> Draft? {
        guard annotation.type == "Highlight", let page = annotation.page, let document = page.document,
              page.annotations.contains(where: { $0 === annotation }) else { return nil }
        let index = document.index(for: page)
        let name = annotation.value(forAnnotationKey: PDFAnnotationKey(rawValue: "NM")) as? String ?? ""
        let group = HighlightAnnotationMetadata.groupID(for: annotation) ?? ""
        // PDFKit rounds coordinates when serializing. Geometry distinguishes
        // separate lines of a group; it is never used to retarget a live edit.
        let bounds = annotation.bounds
        let position = [bounds.minX, bounds.minY, bounds.width, bounds.height].map { ($0 * 100).rounded() }
        let key = Self.digest("\(name)\u{1f}\(group)\u{1f}\(position)")
        let path = folder(for: url).appending(component: "p\(index + 1)-\(key).md", directoryHint: .notDirectory)
        let file = SettingsFile(url: path)
        let note = AIExplanationAnnotation.note(in: annotation)
        let text: String
        if let saved = try file.read() {
            if let active = drafts[path], active.matches(annotation) {
                return active
            }
            if saved.utf8.elementsEqual(note.utf8) {
                text = saved
            } else {
                // The confirmation runs a nested event loop. Do not import changes
                // made before the user agreed to start a new editing session.
                guard confirm(), let current = try file.read(), annotation.page === page,
                      page.document === document, document.index(for: page) == index, annotation.bounds == bounds,
                      (HighlightAnnotationMetadata.groupID(for: annotation) ?? "") == group,
                      AIExplanationAnnotation.note(in: annotation).utf8.elementsEqual(note.utf8) else { return nil }
                text = current
            }
        } else {
            try file.write(note, replacing: nil)
            text = note
        }
        return Draft(file: file, document: document, annotation: annotation, pageIndex: index, note: note, text: text)
    }

    // Attach only after the launch succeeds, then catch any save made during launch.
    func observe(_ draft: Draft, in state: AppState) {
        guard let document = draft.document, state.tabs.contains(where: { $0.document === document }),
              drafts[draft.file.url] !== draft else { return }
        drafts.updateValue(draft, forKey: draft.file.url)?.file.stopObserving()
        draft.file.observe { [weak self, weak draft, weak state] in
            guard let draft, let state else { return }
            self?.sync(draft, in: state)
        }
        sync(draft, in: state)
    }

    private func sync(_ draft: Draft, in state: AppState) {
        let text: String
        do {
            guard let saved = try draft.file.read(), !saved.utf8.elementsEqual(draft.lastText.utf8) else { return }
            text = saved
        } catch {
            state.showNotification(AppUILanguage.saved().text(.noteReadFailed), kind: .error)
            return
        }
        guard let document = draft.document, state.tabs.contains(where: { $0.document === document }),
              let annotation = draft.annotation, draft.matches(annotation), !document.isLocked,
              document.allowsCommenting, PDFAnnotationPersistence.existing(for: document) != nil else {
            stop(draft)
            state.showNotification(AppUILanguage.saved().text(.highlightNoteConflict), kind: .warning)
            return
        }
        draft.lastText = text
        guard !text.utf8.elementsEqual(draft.expectedNote.utf8) else { return }
        AnnotationEngine.shared(for: document).replaceNote(text, in: annotation, state: state)
        draft.expectedNote = text
    }

    func flush(for document: PDFDocument, in state: AppState) {
        // A save can precede tab closure by less than the file watch debounce.
        for draft in drafts.values where draft.document === document { sync(draft, in: state) }
    }

    func close(for document: PDFDocument) {
        if viewer?.sourceDocument === document { viewer?.close() }
        for draft in drafts.values where draft.document === document { stop(draft) }
    }

    private func stop(_ draft: Draft) {
        draft.file.stopObserving()
        drafts.removeValue(forKey: draft.file.url)
    }
}
