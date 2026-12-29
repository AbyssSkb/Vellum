import AppKit
import PDFKit
import Testing
@testable import VellumCore

@Suite("PDF annotation persistence")
@MainActor
struct PDFAnnotationPersistenceTests {
    @Test
    func saveCapturesIndependentHighlightValuesWithoutCopyingAnnotationObjects() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let page = try #require(fixture.document.page(at: 0))
        let bounds = NSRect(x: 20, y: 40, width: 80, height: 12)
        let annotation = CaptureCountingAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
        annotation.contents = "Captured note"
        annotation.userName = "Captured author"
        annotation.color = .cyan
        annotation.quadrilateralPoints = HighlightGeometry.quadrilateralPoints(for: bounds)
        annotation.shouldDisplay = true
        annotation.shouldPrint = true
        HighlightAnnotationMetadata.setGroupID("captured-group", for: annotation)
        page.addAnnotation(annotation)

        fixture.persistence.save(fixture.document) {}

        // Object copying is the measured slow path for documents with many highlights.
        #expect(annotation.copyCalls == 0)
        annotation.contents = "Changed after capture"
        annotation.userName = "Changed author"
        annotation.color = .magenta
        annotation.bounds = NSRect(x: 100, y: 200, width: 90, height: 20)
        annotation.quadrilateralPoints = HighlightGeometry.quadrilateralPoints(for: annotation.bounds)
        annotation.shouldDisplay = false
        annotation.shouldPrint = false
        HighlightAnnotationMetadata.setGroupID("changed-group", for: annotation)
        fixture.persistence.flush()

        let saved = try #require(PDFDocument(url: fixture.url)?.page(at: 0)?.annotations.first)
        #expect(saved.contents == "Captured note")
        #expect(saved.userName == "Captured author")
        #expect(HighlightGeometry.colorsMatch(saved.color, .cyan))
        #expect(saved.bounds == bounds)
        #expect(saved.quadrilateralPoints == HighlightGeometry.quadrilateralPoints(for: bounds))
        #expect(saved.shouldDisplay)
        #expect(saved.shouldPrint)
        #expect(HighlightAnnotationMetadata.groupID(for: saved) == "captured-group")
        #expect(fixture.persistence.failure == nil)
        #expect(!fixture.persistence.hasUnsavedChanges)
    }

    @Test(arguments: [false, true])
    func serialSavesKeepLatestAnnotationAndMetadata(explicitQuadrilaterals: Bool) throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let page = try #require(fixture.document.page(at: 0))
        let annotation = PDFAnnotation(bounds: NSRect(x: 20, y: 40, width: 80, height: 12), forType: .highlight, withProperties: nil)
        if explicitQuadrilaterals {
            annotation.quadrilateralPoints = HighlightGeometry.quadrilateralPoints(for: annotation.bounds)
        }
        annotation.contents = AIExplanationAnnotation.encode("First explanation")
        annotation.userName = "Original author"
        HighlightAnnotationMetadata.setGroupID("highlight-group", for: annotation)
        page.addAnnotation(annotation)

        fixture.persistence.save(fixture.document) {}
        annotation.contents = AIExplanationAnnotation.encode("Latest explanation")
        fixture.persistence.save(fixture.document) {}
        fixture.persistence.flush()

        let saved = try #require(PDFDocument(url: fixture.url)?.page(at: 0)?.annotations.first)
        #expect(AIExplanationAnnotation.decode(saved.contents) == "Latest explanation")
        #expect(saved.userName == "Original author")
        #expect(saved.bounds == annotation.bounds)
        #expect(saved.quadrilateralPoints == annotation.quadrilateralPoints)
        #expect(HighlightAnnotationMetadata.groupID(for: saved) == "highlight-group")
        #expect(!fixture.persistence.hasUnsavedChanges)
        #expect(fixture.persistence.failure == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path) == ["original.pdf"])
    }

    @Test
    func burstSavesCaptureOnlyChangedPagesAndKeepTheLatestEditOnEach() throws {
        let fixture = try makeTrackedFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let document = fixture.document
        let first = try #require(document.page(at: 0)?.annotations.first)
        let untouched = try #require(document.page(at: 1)?.annotations.first)
        let lastPage = try #require(document.page(at: 2))
        let deleted = try #require(lastPage.annotations.first)
        document.pageReads.removeAll()

        untouched.contents = "Not part of this edit"
        first.contents = "Initial note"
        fixture.persistence.save(document, changedPages: [0]) {}
        lastPage.removeAnnotation(deleted)
        fixture.persistence.save(document, changedPages: [2]) {}
        AIExplanationAnnotation.save("Later answer", in: first)
        fixture.persistence.save(document, changedPages: [0]) {}
        first.contents = "Mutated after capture"
        #expect(fixture.persistence.hasUnprotectedChanges)
        fixture.persistence.flush()

        #expect(Set(document.pageReads) == [0, 2])
        let saved = try #require(PDFDocument(url: fixture.url))
        let savedFirst = try #require(saved.page(at: 0)?.annotations.first)
        #expect(savedFirst.contents == "Initial note")
        #expect(AIExplanationAnnotation.answer(in: savedFirst) == "Later answer")
        #expect(saved.page(at: 1)?.annotations.first?.contents == "Original 1")
        #expect(saved.page(at: 2)?.annotations.isEmpty == true)
        #expect(!fixture.persistence.hasUnsavedChanges)
    }

    @Test(arguments: [false, true])
    func missingPageNeverCommitsAPartialSnapshotOrDropsOtherEdits(explicitRetry: Bool) async throws {
        let fixture = try makeTrackedFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let document = fixture.document
        let original = try Data(contentsOf: fixture.url)
        for index in 0..<3 {
            let highlight = try #require(document.page(at: index)?.annotations.first)
            highlight.contents = "Edited \(index)"
        }
        document.unavailablePage = 1
        fixture.persistence.save(document, changedPages: [0, 1]) {
            Issue.record("An obsolete failure should not prompt for recovery")
        }
        fixture.persistence.flush()
        #expect(fixture.persistence.failure == .unreadable)
        #expect(fixture.persistence.hasUnprotectedChanges)
        #expect(try Data(contentsOf: fixture.url) == original)

        document.pageReads.removeAll()
        if explicitRetry {
            fixture.persistence.save(document, changedPages: [2]) {}
            fixture.persistence.flush()
            #expect(fixture.persistence.hasUnprotectedChanges)
            document.unavailablePage = nil
            fixture.persistence.retry(document)
        } else {
            document.unavailablePage = nil
            fixture.persistence.save(document, changedPages: [2]) {}
            fixture.persistence.flush()
        }
        await nextTestMainQueueTurn()
        #expect(!document.pageReads.contains(0))
        #expect(!fixture.persistence.hasUnsavedChanges)
        #expect(fixture.persistence.failure == nil)
        let saved = try #require(PDFDocument(url: fixture.url))
        for index in 0..<3 {
            #expect(saved.page(at: index)?.annotations.first?.contents == "Edited \(index)")
        }
    }

    @Test(arguments: [false, true])
    func automaticSavesRecoverTheEntireFailedBatchAndOnlyReportTheLatestFailure(encrypted: Bool) async throws {
        let fixture = try makeTrackedFixture(encrypted: encrypted)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let document = fixture.document
        let first = try #require(document.page(at: 0)?.annotations.first)
        let second = try #require(document.page(at: 1)?.annotations.first)
        let last = try #require(document.page(at: 2)?.annotations.first)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: fixture.url.path)
        var reported = false
        first.contents = "First page"
        fixture.persistence.save(document, changedPages: [0]) {
            Issue.record("Only the current revision should present recovery")
        }
        second.contents = "Second page"
        fixture.persistence.save(document, changedPages: [1]) { reported = true }
        try await waitForTestCondition("Automatic save failure reported") { reported }
        #expect(fixture.persistence.hasUnprotectedChanges)
        #expect(document.serializations == (encrypted ? 1 : 0))

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fixture.url.path)
        last.contents = "Third page"
        fixture.persistence.save(document, changedPages: [2]) {}
        first.contents = "Updated first page"
        fixture.persistence.save(document, changedPages: [0]) {}
        try await waitForTestCondition("Automatic save recovered") { !fixture.persistence.hasUnsavedChanges }
        #expect(document.serializations == (encrypted ? 2 : 0))
        let saved = try #require(PDFDocument(url: fixture.url))
        if encrypted { try #require(saved.unlock(withPassword: "reader")) }
        #expect(saved.page(at: 0)?.annotations.first?.contents == "Updated first page")
        #expect(saved.page(at: 1)?.annotations.first?.contents == "Second page")
        #expect(saved.page(at: 2)?.annotations.first?.contents == "Third page")
    }

    @Test
    func closingEncryptedDocumentDrainsOneSerializationAndRetryPreservesAllEdits() throws {
        let fixture = try makeTrackedFixture(encrypted: true)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let document = fixture.document
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let tab = PDFTab(url: fixture.url, document: document)
        _ = appState.tabStore.openInNewTabs([tab])
        for index in 0..<3 {
            let highlight = try #require(document.page(at: index)?.annotations.first)
            highlight.contents = "Edited \(index)"
            fixture.persistence.save(document, changedPages: [index]) {}
        }
        #expect(document.serializations == 0)
        #expect(fixture.persistence.hasUnprotectedChanges)
        document.failSerialization = true
        fixture.persistence.isPresentingRecovery = true
        #expect(!appState.prepareToCloseTab(tab.id))
        #expect(fixture.persistence.failure == .unreadable)
        #expect(document.serializations == 1)
        document.failSerialization = false
        fixture.persistence.retry(document)
        #expect(appState.prepareToCloseTab(tab.id))
        #expect(document.serializations == 2)
        let saved = try #require(PDFDocument(url: fixture.url))
        #expect(saved.isLocked)
        try #require(saved.unlock(withPassword: "reader"))
        for index in 0..<3 {
            #expect(saved.page(at: index)?.annotations.first?.contents == "Edited \(index)")
        }
    }

    @Test
    func flushIncludesEditsDeliveredDuringEncryptedSerialization() throws {
        let fixture = try makeTrackedFixture(encrypted: true)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let document = fixture.document
        let first = try #require(document.page(at: 0)?.annotations.first)
        let second = try #require(document.page(at: 1)?.annotations.first)
        first.contents = "Before serialization"
        fixture.persistence.save(document, changedPages: [0]) {}
        document.afterSerialization = {
            second.contents = "During serialization"
            fixture.persistence.save(document, changedPages: [1]) {}
        }
        fixture.persistence.flush()

        #expect(!fixture.persistence.hasUnsavedChanges)
        let saved = try #require(PDFDocument(url: fixture.url))
        try #require(saved.unlock(withPassword: "reader"))
        #expect(saved.page(at: 0)?.annotations.first?.contents == "Before serialization")
        #expect(saved.page(at: 1)?.annotations.first?.contents == "During serialization")
    }

    @Test
    func repeatedPageEditsPreserveTheHighlightPopupWithoutDuplicatingIt() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try linkedHighlightPDF().write(to: url)
        let document = try #require(PDFDocumentLoader().tab(for: url)?.document)
        let persistence = try #require(PDFAnnotationPersistence.existing(for: document))
        let page = try #require(document.page(at: 0))
        let highlight = try #require(page.annotations.first { $0.type == "Highlight" })
        let bounds = try #require(highlight.popup).bounds

        for text in ["Original note", "Edited note"] {
            highlight.contents = text
            persistence.save(document, changedPages: [0]) {}
            persistence.flush()
            #expect(!persistence.hasUnsavedChanges)
            let saved = try #require(PDFDocument(url: url))
            let savedPage = try #require(saved.page(at: 0))
            let annotations = savedPage.annotations
            #expect(annotations.filter { $0.type == "Popup" }.count == 1)
            try checkPopupReferences(in: savedPage)
            let parent = try #require(annotations.first(where: { $0.type == "Highlight" }))
            #expect(parent.contents == text)
            let savedPopup = try #require(parent.popup)
            #expect(savedPopup === annotations.first(where: { $0.type == "Popup" }))
            #expect(savedPopup.bounds == bounds)
            #expect((savedPopup.value(forAnnotationKey: .open) as? NSNumber)?.boolValue == true)
            #expect(HighlightGeometry.colorsMatch(savedPopup.color, .magenta))
        }

        let reader = VellumPDFView()
        reader.document = document
        let engine = AnnotationEngine.shared(for: document, reader: reader)
        engine.edit(on: [page]) { $0.remove(highlight, from: page) }
        persistence.flush()
        let reopened = try #require(PDFDocument(url: url))
        #expect(reopened.page(at: 0)?.annotations.isEmpty == true)

        engine.undoManager.undo()
        persistence.flush()
        #expect(!persistence.hasUnsavedChanges, "Popup undo save: \(String(describing: persistence.failure))")
        #expect(page.annotations.contains { $0 === highlight })
        let restored = try #require(PDFDocument(url: url))
        let restoredPage = try #require(restored.page(at: 0))
        try checkPopupReferences(in: restoredPage)
        #expect(restoredPage.annotations.count == 2)
        let parent = try #require(restoredPage.annotations.first { $0.type == "Highlight" })
        #expect(parent.popup === restoredPage.annotations.first { $0.type == "Popup" })
        #expect(parent.contents == "Edited note")
        #expect(parent.popup?.bounds == bounds)
        #expect((parent.popup?.value(forAnnotationKey: .open) as? NSNumber)?.boolValue == true)
        #expect(HighlightGeometry.colorsMatch(parent.popup?.color, .magenta))
        engine.undoManager.redo()
        persistence.flush()
        #expect(PDFDocument(url: url)?.page(at: 0)?.annotations.isEmpty == true)
    }

    @Test
    func popupUndoKeepsOtherSavedPagesAcrossRecoveryAndRetry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("original.pdf")
        try linkedHighlightPDF(extraPage: true).write(to: url)
        let document = try #require(PDFDocumentLoader().tab(for: url)?.document)
        let persistence = try #require(PDFAnnotationPersistence.existing(for: document))
        let page = try #require(document.page(at: 0))
        let mark = try #require(page.annotations.first { $0.type == "Highlight" })
        let other = try #require(document.page(at: 1))
        let unrelated = PDFAnnotation(bounds: mark.bounds, forType: .highlight, withProperties: nil)
        unrelated.contents = "Already saved on another page"
        other.addAnnotation(unrelated)
        mark.contents = "Saved before deletion"
        persistence.save(document, changedPages: [0, 1]) {}
        persistence.flush()
        try #require(!persistence.hasUnsavedChanges)

        let engine = AnnotationEngine.shared(for: document)
        engine.edit(on: [page]) { $0.remove(mark, from: page) }
        persistence.flush()
        try #require(PDFDocument(url: url)?.page(at: 0)?.annotations.isEmpty == true)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        engine.undoManager.undo()
        persistence.flush()
        try #require(persistence.hasUnprotectedChanges)
        let copy = directory.appendingPathComponent("recovered.pdf")
        try persistence.saveCopy(document, to: copy)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        persistence.retry(document)
        #expect(!persistence.hasUnsavedChanges, "Popup retry: \(String(describing: persistence.failure))")
        for savedURL in [copy, url] {
            let saved = try #require(PDFDocument(url: savedURL))
            let restored = try #require(saved.page(at: 0))
            try checkPopupReferences(in: restored)
            #expect(restored.annotations.first { $0.type == "Highlight" }?.contents == "Saved before deletion")
            #expect(saved.page(at: 1)?.annotations.first?.contents == "Already saved on another page")
        }
    }

    @Test
    func indexReusesUnaffectedPagesAcrossEditsHistoryAndUndo() async throws {
        let fixture = try makeTrackedFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let document = fixture.document
        let reader = VellumPDFView()
        reader.document = document
        let original = await reader.loadHighlightItems()
        try #require(original.count == 3)
        let page = try #require(document.page(at: 1))
        let mark = try #require(page.annotations.first)
        document.pageReads.removeAll()
        let cached = await reader.loadHighlightItems()
        #expect(cached.map(\.id) == original.map(\.id))
        #expect(document.pageReads.isEmpty)
        let engine = AnnotationEngine.shared(for: document, reader: reader)
        engine.edit(on: [page]) { edit in
            edit.update(mark) {
                mark.color = HighlightColor.pink.annotationColor
                AIExplanationAnnotation.save("New answer", in: mark)
            }
        }
        let updated = await reader.loadHighlightItems()
        #expect(updated.map(\.id) == original.map(\.id))
        #expect(updated[1].note == "Original 1")
        #expect(updated[1].colors == [.pink])
        #expect(updated[1].explanation == "New answer")
        #expect(updated[1].searchableText.contains("New answer"))
        #expect(Set(document.pageReads) == [1])
        document.pageReads.removeAll()
        let history = await reader.aiExplanationHistoryItems()
        #expect(history.map(\.explanation) == ["New answer"])
        #expect(document.pageReads.isEmpty)

        engine.undoManager.undo()
        let restored = await reader.loadHighlightItems()
        #expect(restored.map(\.id) == original.map(\.id))
        #expect(restored[1].explanation.isEmpty)
        #expect(restored[1].note == "Original 1")
        #expect(Set(document.pageReads) == [1])
        let empty = await reader.aiExplanationHistoryItems()
        #expect(empty.isEmpty)
        fixture.persistence.flush()
    }

    @Test
    func recoveryCopyKeepsPopupLinksWhenQuartzRebuildsThePage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = try #require(PDFDocument(data: linkedHighlightPDF()))
        let page = try #require(original.page(at: 0))
        let highlight = try #require(page.annotations.first { $0.type == "Highlight" })
        let popup = try #require(highlight.popup)
        let text = #"Notes (with \escaped parentheses), /Popup 37 0 R and /Parent 88 0 R."#
        // Inserting into a new document exercises the full Quartz writer even
        // on systems that can update a file-backed page without rebuilding it.
        let rebuilt = PDFDocument()
        rebuilt.insert(page, at: 0)
        highlight.contents = text
        let persistence = PDFAnnotationPersistence(url: directory.appendingPathComponent("missing.pdf"))
        persistence.save(rebuilt, changedPages: [0]) {}
        persistence.flush()
        try #require(persistence.hasUnprotectedChanges)
        let copy = directory.appendingPathComponent("recovered.pdf")
        try persistence.saveCopy(rebuilt, to: copy)

        let saved = try #require(PDFDocument(url: copy))
        let savedPage = try #require(saved.page(at: 0))
        try checkPopupReferences(in: savedPage)
        let annotations = savedPage.annotations
        #expect(annotations.count == 2)
        let parent = try #require(annotations.first { $0.type == "Highlight" })
        #expect(parent.contents == text)
        #expect(parent.popup?.bounds == popup.bounds)
        #expect(parent.popup === annotations.first { $0.type == "Popup" })
        #expect(!persistence.hasUnprotectedChanges)
    }

    // Check the file itself: a reader can synthesize a popup even if the writer
    // left a different, orphaned popup in the page's annotation array.
    private func checkPopupReferences(in page: PDFPage) throws {
        let ref = try #require(page.pageRef)
        defer { withExtendedLifetime(ref) {} }
        let dictionary = try #require(ref.dictionary)
        var array: CGPDFArrayRef?
        try #require(CGPDFDictionaryGetArray(dictionary, "Annots", &array))
        let objects = try #require(array)
        var highlight: CGPDFDictionaryRef?
        var popup: CGPDFDictionaryRef?
        for index in 0..<CGPDFArrayGetCount(objects) {
            var object: CGPDFDictionaryRef?
            try #require(CGPDFArrayGetDictionary(objects, index, &object))
            let annotation = try #require(object)
            var subtype: UnsafePointer<CChar>?
            try #require(CGPDFDictionaryGetName(annotation, "Subtype", &subtype))
            switch String(cString: try #require(subtype)) {
            case "Highlight": highlight = annotation
            case "Popup": popup = annotation
            default: break
            }
        }
        let owner = try #require(highlight)
        let note = try #require(popup)
        var forward: CGPDFDictionaryRef?
        var reverse: CGPDFDictionaryRef?
        #expect(CGPDFDictionaryGetDictionary(owner, "Popup", &forward))
        #expect(CGPDFDictionaryGetDictionary(note, "Parent", &reverse))
        #expect(forward == note)
        #expect(reverse == owner)
    }

    // Author a real two-way reference: PDFKit's new-page writer creates two
    // distinct popup objects instead of sharing the one in the page's Annots.
    private func linkedHighlightPDF(extraPage: Bool = false) -> Data {
        var objects = [
            "/Type /Catalog /Pages 2 0 R",
            extraPage ? "/Type /Pages /Count 2 /Kids [3 0 R 6 0 R]" : "/Type /Pages /Count 1 /Kids [3 0 R]",
            "/Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Annots [4 0 R 5 0 R] /Resources << >>",
            "/Type /Annot /Subtype /Highlight /Rect [30 60 120 74] /C [1 0 1] /Contents (Note) "
                + "/QuadPoints [30 74 120 74 30 60 120 60] /Popup 5 0 R /NM (thirdparty1)",
            "/Type /Annot /Subtype /Popup /Rect [125 234 345 374] /Parent 4 0 R /Open true /C [1 0 1]"
        ]
        if extraPage { objects.append("/Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << >>") }
        var pdf = "%PDF-1.4\n"
        var offsets = ""
        for (index, object) in objects.enumerated() {
            offsets += String(format: "%010d 00000 n \n", pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n<< \(object) >>\nendobj\n"
        }
        let start = pdf.utf8.count
        let size = objects.count + 1
        pdf += "xref\n0 \(size)\n0000000000 65535 f \n\(offsets)"
        pdf += "trailer\n<< /Size \(size) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        return Data(pdf.utf8)
    }

    @Test
    func independentPageSaveOutlivesItsReaderWithoutRetainingTheDocument() async throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        weak var released: PDFDocument?
        try autoreleasepool {
            let document = try #require(PDFDocumentLoader().tab(for: fixture.url)?.document)
            released = document
            addHighlight(to: document, text: "Detached edit")
            let persistence = try #require(PDFAnnotationPersistence.existing(for: document))
            persistence.save(document, changedPages: [0]) {}
        }
        #expect(released == nil)
        try await waitForTestCondition("Independent writer replaced the original") {
            autoreleasepool { fixture.persistence.hasFileChanged(at: fixture.url) }
        }
        let saved = try #require(PDFDocument(url: fixture.url))
        #expect(saved.page(at: 0)?.annotations.first?.contents == "Detached edit")
    }

    @Test
    func onlyExternalReplacementInvalidatesASuccessfullySavedDocument() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        addHighlight(to: fixture.document, text: "Saved version")
        fixture.persistence.save(fixture.document, changedPages: [0]) {}
        fixture.persistence.flush()
        #expect(!fixture.persistence.hasFileChanged(at: fixture.url))
        try Data("Replacement".utf8).write(to: fixture.url, options: .atomic)
        #expect(fixture.persistence.hasFileChanged(at: fixture.url))
        #expect(fixture.document.page(at: 0)?.annotations.first?.contents == "Saved version")
    }

    @Test
    func externalReplacementIsNeverOverwritten() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        addHighlight(to: fixture.document, text: "Unsaved local note")
        let external = makeDocument()
        external.documentAttributes = [PDFDocumentAttribute.titleAttribute: "External version"]
        #expect(external.write(to: fixture.url))
        let externalData = try Data(contentsOf: fixture.url)

        fixture.persistence.save(fixture.document) {}
        fixture.persistence.flush()

        #expect(fixture.persistence.failure == .fileChanged)
        #expect(fixture.persistence.hasUnprotectedChanges)
        #expect(try Data(contentsOf: fixture.url) == externalData)
    }

    @Test(arguments: [false, true])
    func inPlaceAnnotationEditWithRestoredModificationDateIsPreserved(atCommit: Bool) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("original.pdf")
        let staged = directory.appendingPathComponent("staged.pdf")
        let source = makeDocument()
        addHighlight(to: source, text: "First comment")
        var original = try #require(source.dataRepresentation())
        let note = try #require(source.page(at: 0)?.annotations.first)
        note.contents = "Other comment"
        var external = try #require(source.dataRepresentation())
        // PDFKit may encode the xref differently. Trailing whitespace keeps both PDFs valid.
        let size = max(original.count, external.count)
        original.append(Data(repeating: 0x20, count: size - original.count))
        external.append(Data(repeating: 0x20, count: size - external.count))
        try original.write(to: url)
        let modifiedAt = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: url.path)
        let before = try FileManager.default.attributesOfItem(atPath: url.path)
        let document = try #require(PDFDocumentLoader().tab(for: url)?.document)
        let persistence = try #require(PDFAnnotationPersistence.existing(for: document))
        let local = try #require(document.page(at: 0)?.annotations.first)
        #expect(local.contents == "First comment")
        local.contents = "Local comment"
        let expected = try PDFAnnotationPersistence.FileSignature(url: url)
        if atCommit { try #require(document.write(to: staged)) }

        let file = try FileHandle(forWritingTo: url)
        try file.write(contentsOf: external)
        try file.close()
        try FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: url.path)
        let after = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(after[.systemFileNumber] as? NSNumber == before[.systemFileNumber] as? NSNumber)
        #expect(after[.size] as? NSNumber == before[.size] as? NSNumber)
        #expect(after[.modificationDate] as? Date == before[.modificationDate] as? Date)

        if atCommit {
            // The save already staged its output and checked the path. Verify the displaced file.
            #expect(throws: PDFAnnotationPersistence.SaveError.fileChanged) {
                try PDFAnnotationPersistence.commit(staged, to: url, replacing: expected)
            }
            #expect(PDFDocument(url: staged)?.page(at: 0)?.annotations.first?.contents == "Local comment")
        } else {
            #expect(persistence.hasFileChanged(at: url))
            persistence.save(document) {}
            persistence.flush()
            #expect(persistence.failure == .fileChanged)
            #expect(persistence.hasUnprotectedChanges)
        }
        #expect(try Data(contentsOf: url) == external)
        #expect(PDFDocument(url: url)?.page(at: 0)?.annotations.first?.contents == "Other comment")
    }

    @Test(arguments: [false, true])
    func externalVersionAppearingAtCommitIsPreserved(previouslyExisted: Bool) throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let url = fixture.directory.appendingPathComponent("destination.pdf")
        if previouslyExisted { try Data("original".utf8).write(to: url) }
        let expected = previouslyExisted ? try PDFAnnotationPersistence.FileSignature(url: url) : nil
        let staged = fixture.directory.appendingPathComponent("staged.pdf")
        try Data("local".utf8).write(to: staged)
        let external = Data("external".utf8)
        try external.write(to: url, options: .atomic)

        #expect(throws: PDFAnnotationPersistence.SaveError.fileChanged) {
            try PDFAnnotationPersistence.commit(staged, to: url, replacing: expected)
        }
        #expect(try Data(contentsOf: url) == external)
        #expect(try Data(contentsOf: staged) == Data("local".utf8))
    }

    @Test
    func failedWriteKeepsOriginalAndRetrySavesPendingChanges() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let originalData = try Data(contentsOf: fixture.url)
        addHighlight(to: fixture.document, text: "Pending note")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: fixture.url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fixture.url.path) }

        fixture.persistence.save(fixture.document) {}
        fixture.persistence.flush()

        #expect(fixture.persistence.failure != nil)
        #expect(fixture.persistence.hasUnprotectedChanges)
        #expect(try Data(contentsOf: fixture.url) == originalData)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.directory.path) == ["original.pdf"])

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fixture.url.path)
        fixture.persistence.retry(fixture.document)
        #expect(!fixture.persistence.hasUnsavedChanges)
        #expect(PDFDocument(url: fixture.url)?.page(at: 0)?.annotations.first?.contents == "Pending note")
    }

    @Test
    func recoveryCopyProtectsOnlyTheCopiedRevision() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        addHighlight(to: fixture.document, text: "Local note")
        let external = makeDocument()
        external.documentAttributes = [PDFDocumentAttribute.titleAttribute: "External version"]
        #expect(external.write(to: fixture.url))
        let externalData = try Data(contentsOf: fixture.url)
        fixture.persistence.save(fixture.document) {}
        fixture.persistence.flush()
        let copyURL = fixture.directory.appendingPathComponent("recovered.pdf")

        try fixture.persistence.saveCopy(fixture.document, to: copyURL)

        #expect(PDFDocument(url: copyURL)?.page(at: 0)?.annotations.first?.contents == "Local note")
        #expect(fixture.document.documentURL == fixture.url)
        #expect(try Data(contentsOf: fixture.url) == externalData)
        #expect(!fixture.persistence.hasUnprotectedChanges)
        #expect(fixture.persistence.hasUnsavedChanges)

        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let tab = PDFTab(url: fixture.url, document: fixture.document)
        _ = appState.tabStore.openInNewTabs([tab])
        #expect(appState.prepareToCloseTab(tab.id))

        addHighlight(to: fixture.document, text: "Another note")
        fixture.persistence.save(fixture.document) {}
        fixture.persistence.flush()
        #expect(fixture.persistence.hasUnprotectedChanges)
        #expect(fixture.persistence.failure == .fileChanged)
    }

    @Test(arguments: [false, true])
    func highlightSavesPreserveForeignAnnotationsAndDocumentSecurity(encrypted: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vellum-preserve-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("annotations.pdf")
        try await Task.detached(priority: .utility) {
            let fixtureDocument = PDFDocument()
            let page = PDFPage()
            page.setBounds(NSRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
            fixtureDocument.insert(page, at: 0)
            let lastPage = PDFPage()
            lastPage.setBounds(NSRect(x: 0, y: 0, width: 400, height: 600), for: .mediaBox)
            fixtureDocument.insert(lastPage, at: 1)
            let outlineRoot = PDFOutline()
            let outline = PDFOutline()
            outline.label = "Second page"
            let outlineDestination = PDFDestination(page: lastPage, at: NSPoint(x: 21, y: 34))
            outlineDestination.zoom = 1.5
            outline.destination = outlineDestination
            outlineRoot.insertChild(outline, at: 0)
            fixtureDocument.outlineRoot = outlineRoot
            let internalLink = PDFAnnotation(bounds: NSRect(x: 30, y: 60, width: 100, height: 14), forType: .link, withProperties: nil)
            internalLink.action = PDFActionGoTo(destination: PDFDestination(page: page, at: .zero))
            lastPage.addAnnotation(internalLink)
            let originalHighlight = PDFAnnotation(bounds: NSRect(x: 20, y: 40, width: 80, height: 12), forType: .highlight, withProperties: nil)
            originalHighlight.contents = "Saved highlight"
            originalHighlight.userName = "Saved author"
            originalHighlight.color = .yellow
            page.addAnnotation(originalHighlight)
            let externalNote = PDFAnnotation(bounds: NSRect(x: 30, y: 80, width: 24, height: 24), forType: .text, withProperties: nil)
            externalNote.contents = "External note"
            externalNote.userName = "External author"
            externalNote.color = .magenta
            page.addAnnotation(externalNote)
            if let popup = externalNote.popup {
                popup.bounds = NSRect(x: 123, y: 234, width: 301, height: 201)
                popup.setBoolean(true, forAnnotationKey: .open)
                popup.color = .magenta
                externalNote.popup = popup
            }
            let secondNote = PDFAnnotation(bounds: NSRect(x: 150, y: 80, width: 24, height: 24), forType: .text, withProperties: nil)
            secondNote.contents = "Second external note"
            secondNote.userName = "Second external author"
            secondNote.color = .cyan
            page.addAnnotation(secondNote)
            if let popup = secondNote.popup {
                popup.bounds = NSRect(x: 173, y: 334, width: 211, height: 171)
                popup.setBoolean(false, forAnnotationKey: .open)
                popup.color = .cyan
                secondNote.popup = popup
            }
            let link = PDFAnnotation(bounds: NSRect(x: 30, y: 120, width: 100, height: 14), forType: .link, withProperties: nil)
            link.action = PDFActionURL(url: URL(string: "https://example.com/foreign")!)
            page.addAnnotation(link)
            let didWrite = encrypted
                ? fixtureDocument.write(to: url, withOptions: [
                    .ownerPasswordOption: "owner",
                    .userPasswordOption: "reader",
                    .accessPermissionsOption: NSNumber(value: 1 << 6)
                ])
                : fixtureDocument.write(to: url)
            guard didWrite else { throw CocoaError(.fileWriteUnknown) }
        }.value
        let document = try #require(PDFDocumentLoader().tab(for: url)?.document)
        #expect(document.isEncrypted == encrypted)
        #expect(document.isLocked == encrypted)
        if encrypted {
            #expect(document.unlock(withPassword: "reader"))
            #expect(document.allowsCommenting)
            #expect(!document.allowsDocumentAssembly)
        }
        #expect(document.outlineRoot?.child(at: 0)?.destination?.page === document.page(at: 1))
        #expect((document.page(at: 1)?.annotations.first?.action as? PDFActionGoTo)?.destination.page === document.page(at: 0))
        let originalPermissions = document.accessPermissions
        let foreignAnnotations = foreignAnnotationState(document)
        #expect(foreignAnnotations.map(\.type) == ["Text", "Popup", "Text", "Popup", "Link"])
        let sourcePopups = try #require(document.page(at: 0)?.annotations.filter { $0.type == "Popup" })
        #expect(sourcePopups.count == 2)
        #expect(HighlightGeometry.colorsMatch(sourcePopups[0].color, .magenta))
        #expect(HighlightGeometry.colorsMatch(sourcePopups[1].color, .cyan))
        let persistence = try #require(PDFAnnotationPersistence.existing(for: document))
        let editedHighlight = try #require(document.page(at: 0)?.annotations.first(where: { $0.type == "Highlight" }))
        editedHighlight.userName = "Current author"
        editedHighlight.color = .cyan
        addHighlight(to: document, text: "Added highlight")

        for text in ["Current highlight", "Latest highlight", nil] {
            editedHighlight.contents = text
            if let text { AIExplanationAnnotation.save("Explanation: \(text)", in: editedHighlight) }
            if text == nil {
                let page = try #require(document.page(at: 0))
                for highlight in page.annotations where highlight.type == "Highlight" { page.removeAnnotation(highlight) }
            }
            persistence.save(document) {}
            await Task.detached(priority: .utility) { persistence.flush() }.value

            #expect(!persistence.hasUnsavedChanges)
            #expect(persistence.failure == nil)
            let reopened = try #require(PDFDocument(url: url))
            #expect(reopened.isEncrypted == encrypted)
            #expect(reopened.isLocked == encrypted)
            if encrypted {
                #expect(reopened.unlock(withPassword: "reader"))
                #expect(reopened.allowsCommenting)
                #expect(!reopened.allowsDocumentAssembly)
            }
            #expect(reopened.accessPermissions == originalPermissions)
            #expect(foreignAnnotationState(reopened) == foreignAnnotations)
            #expect(reopened.pageCount == 2)
            #expect(reopened.page(at: 0)?.bounds(for: .mediaBox) == NSRect(x: 0, y: 0, width: 612, height: 792))
            #expect(reopened.page(at: 1)?.bounds(for: .mediaBox) == NSRect(x: 0, y: 0, width: 400, height: 600))
            #expect(reopened.outlineRoot?.child(at: 0)?.destination?.page === reopened.page(at: 1))
            #expect(reopened.outlineRoot?.child(at: 0)?.destination?.point == NSPoint(x: 21, y: 34))
            #expect(reopened.outlineRoot?.child(at: 0)?.destination?.zoom == 1.5)
            #expect((reopened.page(at: 1)?.annotations.first?.action as? PDFActionGoTo)?.destination.page === reopened.page(at: 0))
            let highlights = try #require(reopened.page(at: 0)?.annotations.filter { $0.type == "Highlight" })
            guard let text else {
                #expect(highlights.isEmpty)
                continue
            }
            #expect(highlights.count == 2)
            let savedHighlight = try #require(highlights.first(where: { $0.contents == text }))
            #expect(savedHighlight.userName == "Current author")
            #expect(AIExplanationAnnotation.answer(in: savedHighlight) == "Explanation: \(text)")
            #expect(HighlightGeometry.colorsMatch(savedHighlight.color, .cyan))
            #expect(highlights.contains { $0.contents == "Added highlight" })
        }
    }

    @Test
    func terminationPreflightKeepsEarlierReadersAliveUntilCommitted() throws {
        let first = try makeFixture(), second = try makeFixture()
        defer {
            try? FileManager.default.removeItem(at: first.directory)
            try? FileManager.default.removeItem(at: second.directory)
        }
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let state = makeTestAppState(defaults: preferences.defaults)
        _ = state.tabStore.openInNewTabs([PDFTab(url: first.url, document: first.document), PDFTab(url: second.url, document: second.document)])
        var closed: [URL] = []
        first.persistence.onPrepareToClose = { closed.append(first.url) }
        second.persistence.onPrepareToClose = { closed.append(second.url) }
        defer { first.persistence.onPrepareToClose = nil; second.persistence.onPrepareToClose = nil }
        try Data("external".utf8).write(to: second.url)
        second.persistence.save(second.document) {}
        second.persistence.isPresentingRecovery = true
        #expect(!state.prepareToTerminate())
        #expect(closed.isEmpty)
        try second.persistence.saveCopy(second.document, to: second.directory.appendingPathComponent("copy.pdf"))
        #expect(state.prepareToTerminate())
        #expect(closed.isEmpty)
        state.finishClosingReaders()
        #expect(closed == [first.url, second.url])
    }

    @Test
    func terminationRechecksDocumentsEditedDuringAnotherRecovery() throws {
        let first = try makeFixture()
        let second = try makeFixture()
        defer {
            try? FileManager.default.removeItem(at: first.directory)
            try? FileManager.default.removeItem(at: second.directory)
        }
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let firstTab = PDFTab(url: first.url, document: first.document)
        let secondTab = PDFTab(url: second.url, document: second.document)
        _ = appState.tabStore.openInNewTabs([firstTab, secondTab])
        var firstChecks = 0

        let canTerminate = appState.prepareToTerminate { id in
            if id == firstTab.id {
                firstChecks += 1
                return firstChecks == 1
            }
            // A later tab's recovery modal can deliver an earlier document's AI completion.
            let external = makeDocument()
            external.documentAttributes = [PDFDocumentAttribute.titleAttribute: "External edit"]
            #expect(external.write(to: first.url))
            addHighlight(to: first.document, text: "Late AI result")
            first.persistence.save(first.document) {}
            return true
        }

        #expect(!canTerminate)
        #expect(firstChecks == 2)
        first.persistence.flush()
        #expect(first.persistence.hasUnprotectedChanges)
        #expect(first.persistence.failure == .fileChanged)
    }

    @Test
    func closingWaitsForPendingSuccessfulSave() throws {
        let fixture = try makeFixture()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        addHighlight(to: fixture.document, text: "Saved before close")
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let tab = PDFTab(url: fixture.url, document: fixture.document)
        _ = appState.tabStore.openInNewTabs([tab])
        fixture.persistence.save(fixture.document) {}

        #expect(appState.prepareToCloseTab(tab.id))
        #expect(PDFDocument(url: fixture.url)?.page(at: 0)?.annotations.first?.contents == "Saved before close")
        #expect(!fixture.persistence.hasUnsavedChanges)
    }

    private struct ForeignAnnotationState: Equatable {
        let type: String?
        let bounds: NSRect
        let contents: String?
        let author: String?
        let color: [CGFloat]?
        let popupIsOpen: Bool?
        let linkURL: URL?
    }

    private func foreignAnnotationState(_ document: PDFDocument) -> [ForeignAnnotationState] {
        document.page(at: 0)?.annotations.filter { $0.type != "Highlight" }.map { annotation in
            let color = annotation.color.usingColorSpace(.deviceRGB)
            return ForeignAnnotationState(
                type: annotation.type,
                bounds: annotation.bounds,
                contents: annotation.contents,
                author: annotation.userName,
                color: color.map { [$0.redComponent, $0.greenComponent, $0.blueComponent, $0.alphaComponent] },
                popupIsOpen: annotation.type == "Popup" ? (annotation.value(forAnnotationKey: .open) as? NSNumber)?.boolValue : nil,
                linkURL: (annotation.action as? PDFActionURL)?.url
            )
        } ?? []
    }

    private func makeTrackedFixture(
        encrypted: Bool = false
    ) throws -> (directory: URL, url: URL, document: TrackedAnnotationDocument, persistence: PDFAnnotationPersistence) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("original.pdf")
        let source = PDFDocument()
        for index in 0..<3 {
            let page = PDFPage()
            page.setBounds(NSRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
            source.insert(page, at: index)
            let highlight = PDFAnnotation(bounds: NSRect(x: 20, y: 40, width: 80, height: 12), forType: .highlight, withProperties: nil)
            highlight.contents = "Original \(index)"
            page.addAnnotation(highlight)
        }
        if encrypted {
            try #require(source.write(to: url, withOptions: [.ownerPasswordOption: "owner", .userPasswordOption: "reader"]))
        } else {
            try #require(source.write(to: url))
        }
        let document = try #require(TrackedAnnotationDocument(url: url))
        if encrypted { try #require(document.unlock(withPassword: "reader")) }
        let persistence = PDFAnnotationPersistence(url: url)
        PDFAnnotationPersistence.register(document, state: persistence)
        return (directory, url, document, persistence)
    }

    private func makeFixture() throws -> (directory: URL, url: URL, document: PDFDocument, persistence: PDFAnnotationPersistence) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("vellum-annotations-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("original.pdf")
        #expect(makeDocument().write(to: url))
        let document = try #require(PDFDocumentLoader().tab(for: url)?.document)
        let persistence = try #require(PDFAnnotationPersistence.existing(for: document))
        return (directory, url, document, persistence)
    }

    private func makeDocument() -> PDFDocument {
        let document = PDFDocument()
        let page = PDFPage()
        page.setBounds(NSRect(x: 0, y: 0, width: 612, height: 792), for: .mediaBox)
        document.insert(page, at: 0)
        return document
    }

    private func addHighlight(to document: PDFDocument, text: String) {
        let note = PDFAnnotation(bounds: NSRect(x: 30, y: 60, width: 100, height: 14), forType: .highlight, withProperties: nil)
        note.contents = text
        document.page(at: 0)?.addAnnotation(note)
    }
}

private final class TrackedAnnotationDocument: PDFDocument {
    var pageReads: [Int] = []
    var unavailablePage: Int?
    var serializations = 0
    var failSerialization = false
    var afterSerialization: (@MainActor () -> Void)?

    override func page(at index: Int) -> PDFPage? {
        pageReads.append(index)
        return index == unavailablePage ? nil : super.page(at: index)
    }

    override func dataRepresentation() -> Data? {
        serializations += 1
        let result = failSerialization ? nil : super.dataRepresentation()
        if let afterSerialization {
            self.afterSerialization = nil
            MainActor.assumeIsolated { afterSerialization() }
        }
        return result
    }
}

private final class CaptureCountingAnnotation: PDFAnnotation {
    var copyCalls = 0

    override func copy(with zone: NSZone? = nil) -> Any {
        copyCalls += 1
        return super.copy(with: zone)
    }
}
