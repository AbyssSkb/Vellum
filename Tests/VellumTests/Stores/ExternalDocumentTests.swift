import AppKit
import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("External documents")
struct ExternalDocumentTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)

    @Test
    func notebooksArePrivateToTheBundleAndCanonicalPDFPath() throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let production = ExternalDocuments.defaultDirectory(bundleID: "com.abyssskb.vellum")
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        #expect(production == support.appendingPathComponent("Vellum/Notes", isDirectory: true))
        #expect(ExternalDocuments.defaultDirectory(bundleID: "com.abyssskb.vellum.preview") != production)
        #expect(ExternalDocuments.defaultDirectory(bundleID: nil) != production)

        let folder = root.appendingPathComponent("notes", isDirectory: true)
        let documents = ExternalDocuments(directory: folder)
        let pdf = root.appendingPathComponent("one/paper.pdf")
        let first = try documents.notebook(for: pdf)
        try first.write("# 读书笔记", replacing: "")
        let second = try documents.notebook(for: root.appendingPathComponent("two/paper.pdf"))
        #expect(try second.read() == "")
        #expect(try ExternalDocuments(directory: folder).notebook(for: pdf).read() == "# 读书笔记")
        #expect(!FileManager.default.fileExists(atPath: pdf.deletingLastPathComponent().path))
    }

    @Test
    func readOnlyViewerFollowsReplacementsAndRecovery() async throws {
        _ = NSApplication.shared
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try ExternalDocuments(directory: root).notebook(for: root.appendingPathComponent("paper.pdf"))
        try file.write("# One", replacing: "")
        let controller = ReadingNotesWindowController(document: PDFDocument(), name: "paper.pdf", file: file) {}
        defer { controller.close() }
        let text = controller.textView
        #expect(!text.isEditable && text.isSelectable)
        #expect(text.string == "# One")
        text.setSelectedRange(NSRange(location: 2, length: 3))
        try Data("# One\nTwo".utf8).write(to: file.url, options: .atomic)
        try await waitForTestCondition("Show the saved notebook") { text.string == "# One\nTwo" }
        #expect(text.selectedRange() == NSRange(location: 2, length: 3))
        try Data([0xff]).write(to: file.url, options: .atomic)
        try await waitForTestCondition("Report invalid UTF-8") { text.string == AppUILanguage.saved().text(.noteReadFailed) }
        try Data("恢复".utf8).write(to: file.url, options: .atomic)
        try await waitForTestCondition("Show a repaired notebook") { text.string == "恢复" }
    }

    @Test
    func selectionTargetsOnlyOneVisibleHighlightOrFirstSelectedGroupMember() throws {
        let document = try makeTextPDF(pages: [[("Alpha", NSPoint(x: 60, y: 650)), ("Beta", NSPoint(x: 60, y: 520))]])
        let view = VellumPDFView()
        view.document = document
        let page = try #require(document.page(at: 0))
        let first = try #require(page.selection(for: NSRect(x: 50, y: 630, width: 130, height: 60)))
        let second = try #require(page.selection(for: NSRect(x: 50, y: 500, width: 130, height: 60)))
        view.setCurrentSelection(first, animate: false)
        #expect(view.selectedHighlightNoteTarget == nil)
        #expect(page.annotations.isEmpty)
        let lower = try #require(view.annotations.addHighlightAnnotations(for: second, color: .yellow).first)
        let upper = try #require(view.annotations.addHighlightAnnotations(for: first, color: .yellow).first)
        #expect(view.selectedHighlightNoteTarget === upper)
        first.add(second)
        view.setCurrentSelection(first, animate: false)
        #expect(view.selectedHighlightNoteTarget == nil)
        HighlightAnnotationMetadata.setGroupID("group", for: upper)
        HighlightAnnotationMetadata.setGroupID("group", for: lower)
        #expect(view.selectedHighlightNoteTarget === upper)
        upper.shouldDisplay = false
        #expect(view.selectedHighlightNoteTarget === lower)
    }

    @Test
    func savesFollowOriginalTabAndPreserveLegacyAIAnswerAndMetadata() async throws {
        let fixture = try Fixture(root: root)
        defer { fixture.cleanup() }
        let draft = try fixture.prepare()
        #expect(try draft.file.read() == "")
        #expect(fixture.mark.contents == AIExplanationAnnotation.encode("Original answer"))
        #expect(!fixture.persistence.hasUnsavedChanges)
        let other = PDFDocument()
        _ = fixture.state.tabStore.openInNewTabs([PDFTab(url: root.appendingPathComponent("other.pdf"), document: other)])
        fixture.state.externalDocuments.beginOpening(draft)
        fixture.state.releaseReclaimableMemory()
        #expect(fixture.tab.document === fixture.document)
        try Data("First".utf8).write(to: draft.file.url, options: .atomic)
        fixture.state.externalDocuments.observe(draft, in: fixture.state)
        fixture.state.externalDocuments.finishOpening(draft)
        fixture.state.releaseReclaimableMemory()
        #expect(fixture.tab.document === fixture.document)
        #expect(fixture.mark.contents == "First")
        try Data("Again".utf8).write(to: draft.file.url, options: .atomic)
        try await waitForTestCondition("Import an atomic save on a background tab") { fixture.mark.contents == "Again" }
        let handle = try FileHandle(forWritingTo: draft.file.url)
        try handle.write(contentsOf: Data("Final".utf8))
        try handle.close()
        try await waitForTestCondition("Import an in-place save on the replacement inode") { fixture.mark.contents == "Final" }
        fixture.persistence.flush()
        let disk = try #require(PDFDocument(url: fixture.url))
        let page = try #require(disk.page(at: 0))
        let saved = try #require(page.annotations.first(where: { $0.type == "Highlight" }))
        #expect(saved.contents == "Final")
        #expect(AIExplanationAnnotation.answer(in: saved) == "Original answer")
        #expect(saved.userName == "Reviewer")
        #expect(HighlightAnnotationMetadata.groupID(for: saved) == "group")
        #expect(fixture.state.selectedTab?.document === other)
    }

    @Test
    func undoRestoresTheLegacyAnswerAndNeverOverwritesANewerDraft() throws {
        let f = try Fixture(root: root)
        defer { f.cleanup() }
        let view = VellumPDFView()
        view.document = f.document
        let manager = try #require(view.annotationUndoManager)
        let before = try #require(view.highlightListItems().first)
        let draft = try f.prepare()
        f.state.externalDocuments.observe(draft, in: f.state)
        try draft.file.write("My review", replacing: "")
        f.state.externalDocuments.flush(for: f.document, in: f.state)
        #expect(view.highlightListItems().first?.note == "My review")
        #expect(view.highlightListItems().first?.id == before.id)
        f.persistence.flush()
        manager.undo()
        f.persistence.flush()
        #expect(f.mark.contents == AIExplanationAnnotation.encode("Original answer"))
        #expect(AIExplanationAnnotation.note(in: f.mark).isEmpty)
        #expect(view.highlightListItems().first?.explanation == "Original answer")
        #expect(try draft.file.read() == "My review")
        let persisted = try #require(PDFDocument(url: f.url)?.page(at: 0)?.annotations.first)
        #expect(persisted.contents == AIExplanationAnnotation.encode("Original answer"))
        #expect(AIExplanationAnnotation.answer(in: persisted) == "Original answer")

        try draft.file.write("Still editing", replacing: "My review")
        f.state.externalDocuments.flush(for: f.document, in: f.state)
        #expect(AIExplanationAnnotation.note(in: f.mark).isEmpty)
        manager.redo()
        f.persistence.flush()
        #expect(PDFDocument(url: f.url)?.page(at: 0)?.annotations.first?.contents == "My review")
        #expect(try draft.file.read() == "Still editing")
    }

    @Test
    func divergentDraftAndConcurrentPDFEditsRequireFreshConsentAndANewSave() throws {
        let f = try Fixture(root: root)
        defer { f.cleanup() }
        let draft = try f.prepare()
        f.state.externalDocuments.observe(draft, in: f.state)
        f.mark.contents = "Independent PDF edit"
        try draft.file.write("External draft", replacing: "")
        f.state.externalDocuments.flush(for: f.document, in: f.state)
        #expect(f.mark.contents == "Independent PDF edit")
        #expect(!f.persistence.hasUnsavedChanges)
        let declined = try f.state.externalDocuments.prepareDraft(for: f.mark, at: f.url) { false }
        #expect(declined == nil)
        #expect(try draft.file.read() == "External draft")
        let accepted = try #require(try f.state.externalDocuments.prepareDraft(for: f.mark, at: f.url) { true })
        f.state.externalDocuments.observe(accepted, in: f.state)
        #expect(f.mark.contents == "Independent PDF edit")
        try Data([0xff]).write(to: accepted.file.url, options: .atomic)
        f.state.externalDocuments.flush(for: f.document, in: f.state)
        #expect(f.mark.contents == "Independent PDF edit")
        try Data("Reconciled".utf8).write(to: accepted.file.url, options: .atomic)
        f.state.closeTab(f.tab.id)
        #expect(f.mark.contents == "Reconciled")
        #expect(PDFDocument(url: f.url)?.page(at: 0)?.annotations.first?.contents == "Reconciled")
        try accepted.file.write("After closure", replacing: "Reconciled")
        f.state.externalDocuments.flush(for: f.document, in: f.state)
        #expect(f.mark.contents == "Reconciled")
    }

    @Test(arguments: [false, true])
    func replacementNeverInheritsAnOpenEditorsTarget(replaceDocument: Bool) throws {
        let f = try Fixture(root: root)
        defer { f.cleanup() }
        let draft = try f.prepare()
        f.state.externalDocuments.observe(draft, in: f.state)
        if replaceDocument {
            let replacement = try #require(PDFDocumentLoader().tab(for: f.url)?.document)
            f.state.tabStore.replaceDocument(for: f.tab.id, with: replacement)
        } else {
            let page = try #require(f.mark.page)
            page.removeAnnotation(f.mark)
            page.addAnnotation(PDFAnnotation(bounds: f.mark.bounds, forType: .highlight, withProperties: nil))
        }
        try draft.file.write("Unapplied draft", replacing: "")
        f.state.externalDocuments.flush(for: f.document, in: f.state)
        #expect(!f.persistence.hasUnsavedChanges)
        #expect(f.mark.contents == AIExplanationAnnotation.encode("Original answer"))
        #expect(f.state.selectedTab?.document?.page(at: 0)?.annotations.first?.contents != "Unapplied draft")
        #expect(try draft.file.read() == "Unapplied draft")
    }

    @Test
    func aLiteralNoteCanUseTheAIEnvelopePrefixWithoutBecomingAnAnswer() throws {
        let f = try Fixture(root: root)
        defer { f.cleanup() }
        let draft = try f.prepare()
        let literal = AIExplanationAnnotation.encode("Quoted answer")
        try draft.file.write(literal, replacing: "")
        f.state.externalDocuments.observe(draft, in: f.state)
        f.persistence.flush()
        let reopened = try #require(PDFDocument(url: f.url))
        let mark = try #require(reopened.page(at: 0)?.annotations.first)
        #expect(AIExplanationAnnotation.answer(in: mark) == "Original answer")
        #expect(AIExplanationAnnotation.note(in: mark) == literal)
        AIExplanationAnnotation.save("New answer", in: mark)
        #expect(mark.contents == literal)
    }

    @MainActor
    private struct Fixture {
        let root: URL
        let url: URL
        let preferences: TestPreferences
        let state: AppState
        let tab: PDFTab
        let document: PDFDocument
        let mark: PDFAnnotation
        let persistence: PDFAnnotationPersistence

        init(root: URL) throws {
            self.root = root
            url = root.appendingPathComponent("paper.pdf")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let source = try makeTextPDF(pages: [[("Original", NSPoint(x: 60, y: 650))]])
            let page = try #require(source.page(at: 0))
            let annotation = PDFAnnotation(bounds: NSRect(x: 60, y: 650, width: 100, height: 20), forType: .highlight, withProperties: nil)
            annotation.contents = AIExplanationAnnotation.encode("Original answer")
            annotation.userName = "Reviewer"
            HighlightAnnotationMetadata.setGroupID("group", for: annotation)
            page.addAnnotation(annotation)
            try #require(source.write(to: url))
            tab = try #require(PDFDocumentLoader().tab(for: url))
            document = try #require(tab.document)
            mark = try #require(document.page(at: 0)?.annotations.first)
            persistence = try #require(PDFAnnotationPersistence.existing(for: document))
            preferences = try TestPreferences()
            state = makeTestAppState(defaults: preferences.defaults)
            state.externalDocuments = ExternalDocuments(directory: root.appendingPathComponent("notes", isDirectory: true))
            _ = state.tabStore.openInNewTabs([tab])
        }

        func prepare() throws -> ExternalDocuments.Draft {
            try #require(try state.externalDocuments.prepareDraft(for: mark, at: url) { false })
        }

        func cleanup() {
            persistence.flush()
            state.finishClosingReaders()
            preferences.cleanup()
            try? FileManager.default.removeItem(at: root)
        }
    }
}
