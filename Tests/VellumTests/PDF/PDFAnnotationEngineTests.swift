@preconcurrency import AppKit
@preconcurrency import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("PDF annotation engine")
struct PDFAnnotationEngineTests {
    @Test
    func groupedGesturesAreDistinctAndPersistInBothDirections() throws {
        let source = try makeTextPDF(pages: [
            [("alpha", NSPoint(x: 72, y: 650))], [("beta", NSPoint(x: 72, y: 650))]
        ])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try #require(source.write(to: url))
        let document = try #require(PDFDocumentLoader().tab(for: url)?.document)
        let persistence = try #require(PDFAnnotationPersistence.existing(for: document))
        let view = VellumPDFView()
        view.document = document
        let manager = try #require(view.annotationUndoManager)
        let selection = try #require(document.page(at: 0)?.selection(for: NSRange(location: 0, length: 5)))
        selection.add(try #require(document.page(at: 1)?.selection(for: NSRange(location: 0, length: 4))))
        view.setCurrentSelection(selection, animate: false)
        view.vimHighlightSelection(color: HighlightColor.yellow.annotationColor)
        let original = try #require(view.highlightListItems().first)
        #expect(original.pageNumbers == [1, 2])
        #expect(original.colors == [.yellow])
        view.setCurrentSelection(selection, animate: false)
        view.vimHighlightSelection(color: HighlightColor.green.annotationColor)
        #expect(view.highlightListItems().first?.colors == [.green])
        view.setCurrentSelection(selection, animate: false)
        try #require(view.vimDeleteHighlightsForSelection())
        persistence.flush()
        #expect(view.highlightListItems().isEmpty)

        func diskMarks() throws -> [PDFAnnotation] {
            persistence.flush()
            try #require(!persistence.hasUnsavedChanges)
            let saved = try #require(PDFDocument(url: url))
            return (0..<saved.pageCount).flatMap { saved.page(at: $0)?.annotations ?? [] }
        }
        view.releaseAnnotationIndex()
        manager.undo()
        let restored = try diskMarks()
        #expect(restored.count == 2)
        #expect(restored.allSatisfy { HighlightGeometry.colorsMatch($0.color, HighlightColor.green.annotationColor) })
        #expect(view.highlightListItems().first?.id == original.id)
        manager.undo()
        #expect(view.highlightListItems().first?.colors == [.yellow])
        manager.undo()
        #expect(try diskMarks().isEmpty)
        #expect(!manager.canUndo)
        manager.redo()
        manager.redo()
        #expect(view.highlightListItems().first?.colors == [.green])
        #expect(try diskMarks().count == 2)
        manager.redo()
        #expect(try diskMarks().isEmpty)
        #expect(!manager.canRedo)
    }

    @Test
    func everySwatchFiltersTheSameMarkAfterReopeningThePDF() async throws {
        let colors = HighlightColor.allCases
        let document = try makeTextPDF(pages: colors.map { [($0.rawValue, NSPoint(x: 72, y: 650))] })
        let view = VellumPDFView()
        view.document = document
        for (index, color) in colors.enumerated() {
            let selection = try #require(document.page(at: index)?.selection(
                for: NSRange(location: 0, length: color.rawValue.utf16.count)
            ))
            view.setCurrentSelection(selection, animate: false)
            view.vimHighlightSelection(color: color.annotationColor)
        }
        let data = try #require(document.dataRepresentation())
        view.document = try #require(PDFDocument(data: data))
        let items = await view.loadHighlightItems()
        for (index, color) in colors.enumerated() {
            let matches = items.matchingHighlights(query: "", color: color)
            #expect(matches.map(\.pageNumbers) == [[index + 1]])
            #expect(matches.map(\.text) == [color.rawValue])
        }
    }

    @Test
    func savingAnAnswerAndRecoloringAreOneGesturePreservingForeignFields() throws {
        let document = try makeTextPDF(pages: [[("alpha", NSPoint(x: 80, y: 640))]])
        let view = VellumPDFView()
        view.document = document
        let page = try #require(document.page(at: 0))
        let selection = try #require(page.selection(for: NSRange(location: 0, length: 5)))
        let bounds = try #require(HighlightGeometry.tightBounds(for: selection, on: page))
        let mark = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
        mark.color = .magenta
        mark.contents = "do not replace"
        mark.userName = "Reviewer"
        let foreign = PDFAnnotationKey(rawValue: "Foreign")
        mark.setValue("keep", forAnnotationKey: foreign)
        page.addAnnotation(mark)
        let model = AIExplanationPopoverModel(title: "Selection", text: "Saved AI response")
        model.requestStatus = .completed
        view.overlays.aiInteraction.activeExplanationModel = model
        view.overlays.aiInteraction.activeSelection = selection
        view.highlightActiveAISelection()
        let manager = try #require(view.annotationUndoManager)
        #expect(view.highlightListItems().first?.explanation == "Saved AI response")
        #expect(view.highlightListItems().first?.note == "do not replace")
        manager.undo()
        #expect(!manager.canUndo)
        #expect(AIExplanationAnnotation.answer(in: mark) == nil)
        #expect(HighlightGeometry.colorsMatch(mark.color, .magenta))
        #expect(mark.contents == "do not replace")
        #expect(mark.userName == "Reviewer")
        #expect(mark.value(forAnnotationKey: foreign) as? String == "keep")
        manager.redo()
        #expect(AIExplanationAnnotation.answer(in: mark) == "Saved AI response")
        #expect(mark.contents == "do not replace")
        #expect(page.annotations.first === mark)
    }

    @Test(arguments: [true, false])
    func changedTargetAbortsTheWholeGesture(replaced: Bool) throws {
        let document = try makeTextPDF(pages: [
            [("alpha", NSPoint(x: 72, y: 650))], [("beta", NSPoint(x: 72, y: 650))]
        ])
        let view = VellumPDFView()
        view.document = document
        let first = try #require(document.page(at: 0))
        let second = try #require(document.page(at: 1))
        let selection = try #require(first.selection(for: NSRange(location: 0, length: 5)))
        selection.add(try #require(second.selection(for: NSRange(location: 0, length: 4))))
        view.setCurrentSelection(selection, animate: false)
        view.vimHighlightSelection(color: .yellow)
        let original = try #require(second.annotations.first)
        if replaced {
            second.removeAnnotation(original)
            second.addAnnotation(PDFAnnotation(bounds: original.bounds, forType: .highlight, withProperties: nil))
        }
        second.annotations.first?.contents = "Independent edit"
        let manager = try #require(view.annotationUndoManager)
        manager.undo()
        #expect(first.annotations.count == 1)
        #expect(second.annotations.first?.contents == "Independent edit")
        #expect(!manager.canRedo)
        #expect(!manager.canUndo)
    }

    @Test
    func replacingTheDocumentDoesNotTransferOrReplayItsUndoStack() throws {
        let document = try makeTextPDF(pages: [[("alpha", NSPoint(x: 72, y: 650))]])
        let replacement = try makeTextPDF(pages: [[("alpha", NSPoint(x: 72, y: 650))]])
        let reader = VellumPDFView()
        reader.document = document
        let selection = try #require(document.page(at: 0)?.selection(for: NSRange(location: 0, length: 5)))
        reader.setCurrentSelection(selection, animate: false)
        reader.vimHighlightSelection(color: .yellow)
        let old = try #require(reader.annotationUndoManager)
        try #require(old.canUndo)
        reader.document = replacement
        let current = try #require(reader.annotationUndoManager)
        #expect(current !== old)
        #expect(!current.canUndo)
        old.undo()
        reader.annotations.addHighlightAnnotations(for: selection, color: .magenta, in: reader)
        #expect(HighlightGeometry.colorsMatch(document.page(at: 0)?.annotations.first?.color, .yellow))
        #expect(replacement.page(at: 0)?.annotations.isEmpty == true)
    }

    @Test
    func retainedRowsAndUndoManagerDoNotKeepAttachmentAlive() throws {
        weak var released: PDFDocument?
        weak var releasedPage: PDFPage?
        let (items, manager) = try autoreleasepool { () throws -> ([HighlightListItem], UndoManager) in
            let document = try makeTextPDF(pages: [[("alpha", NSPoint(x: 72, y: 650))]])
            let page = try #require(document.page(at: 0))
            released = document
            releasedPage = page
            let selection = try #require(page.selection(for: NSRange(location: 0, length: 5)))
            let controller = AnnotationController()
            controller.addHighlightAnnotations(for: selection, color: .yellow)
            let engine = AnnotationEngine.shared(for: document)
            let items = engine.highlightIndex(in: document, displayBox: .cropBox).items()
            engine.undoManager.undo()
            return (items, engine.undoManager)
        }
        #expect(released == nil)
        #expect(releasedPage == nil)
        #expect(items.first?.text == "alpha")
        withExtendedLifetime(manager) {}
    }

    @Test
    func rotatedPageOrdersByDisplayedPositionAndDoesNotMixLegacyAndTaggedAnswers() throws {
        let document = PDFDocument()
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 600, height: 800), for: .mediaBox)
        page.rotation = 90
        document.insert(page, at: 0)
        let boxes = [
            CGRect(x: 300, y: 640, width: 80, height: 16),
            CGRect(x: 140, y: 500, width: 60, height: 16),
            CGRect(x: 80, y: 440, width: 60, height: 16)
        ]
        for (i, rect) in boxes.enumerated() {
            let mark = PDFAnnotation(bounds: rect, forType: .highlight, withProperties: nil)
            mark.color = i == 0 ? .magenta : (i == 1 ? HighlightColor.cyan : .pink).annotationColor
            if i > 0 { HighlightAnnotationMetadata.setGroupID("tag", for: mark) }
            mark.contents = "Note \(i)"
            AIExplanationAnnotation.save("Same answer", in: mark)
            page.addAnnotation(mark)
        }
        let reader = VellumPDFView()
        reader.document = document
        let items = reader.highlightListItems()
        try #require(items.count == 2)
        #expect(items[0].bounds == boxes[1].union(boxes[2]))
        #expect(items[0].colors == [.cyan, .pink])
        #expect(items[0].note == "Note 2\n\nNote 1")
        #expect(items[0].explanation == "Same answer")
        #expect(items[1].note == "Note 0")
        #expect(items[1].colors.isEmpty)
    }

    @Test
    func cancelledColdLoadDoesNotPublishPartialRowsOrLoseLaterEdits() async throws {
        let document = PDFDocument()
        for i in 0..<32 {
            let page = PDFPage()
            document.insert(page, at: i)
            let mark = PDFAnnotation(bounds: CGRect(x: 20, y: 25, width: 40, height: 12), forType: .highlight, withProperties: nil)
            mark.contents = "note \(i)"
            page.addAnnotation(mark)
        }
        let engine = AnnotationEngine.shared(for: document)
        let index = engine.highlightIndex(in: document, displayBox: .cropBox)
        var current = true
        let partial = await index.load {
            defer { current = false }
            return current
        }
        #expect(partial.isEmpty)
        let page = try #require(document.page(at: 0))
        let mark = try #require(page.annotations.first)
        engine.edit(on: [page]) { edit in edit.update(mark) { mark.contents = "updated" } }
        let complete = await index.load { true }
        #expect(complete.map(\.note) == ["updated"] + (1..<32).map { "note \($0)" })
        AnnotationEngine.detach(from: document)
        #expect(!engine.undoManager.canUndo)
        #expect(index.items().isEmpty)
    }
}
