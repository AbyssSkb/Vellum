@preconcurrency import AppKit
import Combine
@preconcurrency import PDFKit
import SwiftUI
import Testing
@testable import VellumCore

@Suite("AI request ownership and annotation preservation")
@MainActor
struct AIRequestOwnershipTests {
    @Test(arguments: [false, true])
    func invalidatedRequestDoesNotStart(replace: Bool) async throws {
        let state = AIInteractionState()
        var started: [String] = []
        state.startRequest { _ in started.append("first") }
        let first = try #require(state.requestTask)
        if replace {
            state.startRequest { _ in started.append("replacement") }
        } else {
            state.cancelRequest()
        }
        let replacement = state.requestTask
        await first.value
        await replacement?.value

        #expect(first.isCancelled)
        #expect(started == (replace ? ["replacement"] : []))
        #expect(state.requestTask == nil)
    }

    @Test
    func recoloringKeepsPerLineNotesAuthorsAndUnselectedGroupMembers() throws {
        let fixture = try Fixture()
        let first = fixture.highlight(for: fixture.first, contents: AIExplanationAnnotation.encode("first answer"), author: "First author")
        let second = fixture.highlight(for: fixture.second, contents: "External note", author: "External author")
        let third = fixture.highlight(for: fixture.third, contents: AIExplanationAnnotation.encode("third answer"), author: "Third author")
        let customKey = PDFAnnotationKey(rawValue: "ExternalMetadata")
        second.setValue("keep me", forAnnotationKey: customKey)
        let selection = try #require(fixture.first.copy() as? PDFSelection)
        selection.add(fixture.second)

        let recolored = fixture.view.annotations.addHighlightAnnotations(for: selection, color: .cyan)

        #expect(recolored.contains { $0 === first })
        #expect(recolored.contains { $0 === second })
        #expect(fixture.page.annotations.contains { $0 === third })
        #expect(first.contents == AIExplanationAnnotation.encode("first answer"))
        #expect(first.userName == "First author")
        #expect(second.contents == "External note")
        #expect(second.userName == "External author")
        #expect(second.value(forAnnotationKey: customKey) as? String == "keep me")
        #expect(HighlightGeometry.colorsMatch(first.color, .cyan))
        #expect(HighlightGeometry.colorsMatch(second.color, .cyan))
        #expect(HighlightGeometry.colorsMatch(third.color, .yellow))
    }

    @Test
    func failedExplanationCannotReplaceSavedAnswerWhenHighlighting() throws {
        let fixture = try Fixture()
        let annotation = fixture.highlight(for: fixture.first, contents: AIExplanationAnnotation.encode("saved answer"), author: "Saved author")
        let model = AIExplanationPopoverModel(title: "Failed", text: "request error")
        model.requestStatus = .failed
        fixture.view.overlays.aiInteraction.activeExplanationModel = model
        fixture.view.overlays.aiInteraction.activeSelection = fixture.first

        fixture.view.highlightActiveAISelection()

        #expect(annotation.contents == AIExplanationAnnotation.encode("saved answer"))
        #expect(annotation.userName == "Saved author")
        #expect(fixture.page.annotations.contains { $0 === annotation })
    }

    @Test(arguments: [nil, "Reviewer's note", "Vellum AI Explanation v1 is the heading I reviewed"] as [String?])
    func replacingSavedAnswerPreservesNotesAndMetadata(note: String?) throws {
        let fixture = try Fixture()
        let annotation = fixture.highlight(for: fixture.first, contents: note, author: "Reviewer")
        let editDate = Date(timeIntervalSince1970: 1_700_000_000)
        annotation.modificationDate = editDate
        AIExplanationAnnotation.save("First answer", in: annotation)
        #expect(annotation.contents == (note ?? AIExplanationAnnotation.encode("First answer")))
        #expect(AIExplanationAnnotation.answer(in: annotation) == "First answer")

        AIExplanationAnnotation.save("Replacement", in: annotation)
        let bytes = try #require(fixture.view.document?.dataRepresentation())
        let document = try #require(PDFDocument(data: bytes))
        let saved = try #require(document.page(at: 0)?.annotations.first)
        #expect(saved.contents == (note ?? AIExplanationAnnotation.encode("Replacement")))
        #expect(AIExplanationAnnotation.answer(in: saved) == "Replacement")
        #expect(saved.userName == "Reviewer")
        #expect(saved.modificationDate == editDate)
        #expect(HighlightAnnotationMetadata.groupID(for: saved) == "shared group")
    }

    @Test
    func replacingLegacyDivergentAnswerSynchronizesBothFields() throws {
        let fixture = try Fixture()
        let annotation = fixture.highlight(for: fixture.first, contents: "VimPDF AI Explanation v1\n\nOriginal", author: "Reviewer")
        let key = PDFAnnotationKey(rawValue: "VellumAIAnswer")
        annotation.setValue("Previously revised", forAnnotationKey: key)
        #expect(AIExplanationAnnotation.answer(in: annotation) == "Previously revised")

        AIExplanationAnnotation.save(" Revised again\n", in: annotation)
        let bytes = try #require(fixture.view.document?.dataRepresentation())
        let document = try #require(PDFDocument(data: bytes))
        let saved = try #require(document.page(at: 0)?.annotations.first)
        #expect(saved.contents == AIExplanationAnnotation.encode("Revised again"))
        #expect(saved.value(forAnnotationKey: key) as? String == "Revised again")
        #expect(AIExplanationAnnotation.answer(in: saved) == "Revised again")
    }

    @Test
    func replacedExplanationIgnoresLateChunksSuccessAndCleanup() async throws {
        let fixture = try Fixture()
        let window = fixture.attachWindow()
        defer { fixture.view.endAIInteraction(); window.close() }
        let firstAnnotation = fixture.highlight(for: fixture.first, contents: "first note", author: "First")
        let secondAnnotation = fixture.highlight(for: fixture.second, contents: "second note", author: "Second")
        let firstClient = ControlledAIClient()
        let secondClient = ControlledAIClient()
        let configuration = try Self.configuration()

        fixture.view.startAIExplanation(for: fixture.first, context: Self.context(), configuration: configuration, using: firstClient)
        try await firstClient.waitUntilStarted()
        let firstTask = try #require(fixture.view.overlays.aiInteraction.requestTask)
        let firstModel = try #require(fixture.view.overlays.aiInteraction.activeExplanationModel)
        fixture.view.startAIExplanation(for: fixture.second, context: Self.context(), configuration: configuration, using: secondClient)
        try await secondClient.waitUntilStarted()
        let secondTask = try #require(fixture.view.overlays.aiInteraction.requestTask)
        let secondModel = try #require(fixture.view.overlays.aiInteraction.activeExplanationModel)

        firstClient.emit("late chunk")
        firstClient.complete(.success("late answer"))
        await firstTask.value
        #expect(firstModel.text.isEmpty)
        #expect(firstAnnotation.contents == "first note")
        #expect(secondAnnotation.contents == "second note")
        #expect(fixture.view.overlays.aiInteraction.requestTask == secondTask)

        secondClient.emit("new chunk")
        secondClient.complete(.success("new answer"))
        await secondTask.value
        #expect(secondModel.requestStatus == .completed)
        #expect(secondModel.text == "new answer")
        #expect(firstAnnotation.contents == "first note")
        #expect(secondAnnotation.contents == "second note")
        #expect(AIExplanationAnnotation.answer(in: secondAnnotation) == nil)
        fixture.view.highlightActiveAISelection()
        let data = try #require(fixture.view.document?.dataRepresentation())
        let reopened = try #require(PDFDocument(data: data)?.page(at: 0)?.annotations.first { $0.userName == "Second" })
        #expect(reopened.contents == "second note")
        #expect(AIExplanationAnnotation.answer(in: reopened) == "new answer")
        #expect(fixture.view.overlays.aiInteraction.requestTask == nil)
    }

    @Test
    func replacedConversationIgnoresLateFailureAndKeepsItsMessageTarget() async throws {
        let fixture = try Fixture()
        let window = fixture.attachWindow()
        defer { fixture.view.endAIInteraction(); window.close() }
        let firstModel = AIConversationPopoverModel(context: Self.context())
        let secondModel = AIConversationPopoverModel(context: Self.context())
        let firstClient = ControlledAIClient()
        let secondClient = ControlledAIClient()
        let configuration = try Self.configuration()
        fixture.view.showAIConversationPopover(model: firstModel)
        fixture.view.startAIConversationMessage("old question", model: firstModel, configuration: configuration, using: firstClient)
        try await firstClient.waitUntilStarted()
        let firstTask = try #require(fixture.view.overlays.aiInteraction.requestTask)
        fixture.view.showAIConversationPopover(model: secondModel)
        fixture.view.startAIConversationMessage("new question", model: secondModel, configuration: configuration, using: secondClient)
        try await secondClient.waitUntilStarted()
        let secondTask = try #require(fixture.view.overlays.aiInteraction.requestTask)
        let assistantID = try #require(secondModel.messages.last?.id)

        firstClient.emit("late chunk")
        firstClient.complete(.failure(ControlledAIClient.Failure.synthetic))
        await firstTask.value
        #expect(firstModel.messages.map(\.content) == ["old question"])
        #expect(secondModel.isSending)
        #expect(secondModel.errorMessage == nil)
        #expect(fixture.view.overlays.aiInteraction.requestTask == secondTask)

        secondModel.messages.append(AIConversationMessage(role: .assistant, content: "another message"))
        secondClient.emit("new chunk")
        secondClient.complete(.success("new answer"))
        await secondTask.value
        #expect(secondModel.messages.first { $0.id == assistantID }?.content == "new answer")
        #expect(secondModel.messages.last?.content == "another message")
        #expect(secondModel.requestStatus == .completed)
        #expect(fixture.view.overlays.aiInteraction.requestTask == nil)
    }

    @Test
    func streamingBurstsPublishLocallyAndHistoryReadsTheLatestReply() async throws {
        let fixture = try Fixture()
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        fixture.view.appState = appState
        let model = AIConversationPopoverModel(context: Self.context())
        fixture.view.overlays.aiInteraction.activeConversationModel = model
        let client = ControlledAIClient()
        fixture.view.startAIConversationMessage("Question", model: model, configuration: try Self.configuration(), using: client)
        try await client.waitUntilStarted()
        defer { client.complete(.failure(CancellationError())) }
        let task = try #require(fixture.view.overlays.aiInteraction.requestTask)
        var readerUpdates = 0
        var transcript: [String] = []
        var history: [String] = []
        let readerSubscription = appState.objectWillChange.sink { _ in readerUpdates += 1 }
        let transcriptSubscription = model.$messages.dropFirst().sink { transcript.append($0.last?.content ?? "") }
        let historySubscription = appState.aiConversationUpdates.sink { history.append($0.messages.last?.content ?? "") }
        defer {
            readerSubscription.cancel()
            transcriptSubscription.cancel()
            historySubscription.cancel()
        }

        let text = String(repeating: "word ", count: 100)
        for _ in 0..<100 { client.emit("word ") }
        #expect(appState.aiConversationHistory.first?.messages.map(\.content) == ["Question", text])
        try await waitForTestCondition("A partial reply is visible before completion") { model.messages.last?.content == text }
        #expect(transcript == [text])
        #expect(history.isEmpty)
        #expect(readerUpdates == 0)

        appState.showAIConversationHistory()
        readerUpdates = 0
        client.emit("more")
        client.emit(" text")
        try await waitForTestCondition("An open history list sees new text") { !history.isEmpty }
        #expect(history == [text + "more text"])
        client.emit(" unconfirmed")
        client.complete(.success("Final answer"))
        await task.value
        #expect(transcript.last == "Final answer")
        #expect(history.last == "Final answer")
        #expect(readerUpdates == 0)
        #expect(appState.aiConversationHistory.map(\.id) == [model.historyID])
        #expect(appState.aiConversationHistory.first?.messages.map(\.content) == ["Question", "Final answer"])
    }

    @Test
    func restoringDuringStreamingIncludesUnpublishedTextAndCancelsOnlyTheOldRequest() async throws {
        let fixture = try Fixture()
        let window = fixture.attachWindow()
        defer { fixture.view.endAIInteraction(); window.close() }
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        fixture.view.appState = appState
        appState.activeReaderController = fixture.view
        let model = AIConversationPopoverModel(context: Self.context())
        let client = ControlledAIClient()
        fixture.view.showAIConversationPopover(model: model)
        fixture.view.startAIConversationMessage("Question", model: model, configuration: try Self.configuration(), using: client)
        try await client.waitUntilStarted()
        let task = try #require(fixture.view.overlays.aiInteraction.requestTask)

        appState.showAIConversationHistory()
        client.emit("Still streaming")
        appState.restoreAIConversation(id: model.historyID)
        client.emit(" late chunk")
        client.complete(.success("late answer"))
        await task.value

        let restored = try #require(fixture.view.overlays.aiInteraction.activeConversationModel)
        #expect(task.isCancelled)
        #expect(restored !== model)
        #expect(!restored.isSending)
        #expect(restored.historyID == model.historyID)
        #expect(restored.messages.map(\.content) == ["Question", "Still streaming"])
        #expect(appState.aiConversationHistory.first?.messages == restored.messages)
    }

    @Test(arguments: [false, true])
    func failedConversationSavesPartialTextWithoutAThinkingBubble(partial: Bool) async throws {
        let fixture = try Fixture()
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        fixture.view.appState = appState
        let model = AIConversationPopoverModel(context: Self.context())
        fixture.view.overlays.aiInteraction.activeConversationModel = model
        let client = ControlledAIClient()
        fixture.view.startAIConversationMessage("Question", model: model, configuration: try Self.configuration(), using: client)
        try await client.waitUntilStarted()
        let task = try #require(fixture.view.overlays.aiInteraction.requestTask)
        if partial { client.emit("Unfinished") }
        client.complete(.failure(ControlledAIClient.Failure.synthetic))
        await task.value
        client.emit(" late chunk")

        #expect(model.requestStatus == .failed)
        #expect(!model.isSending)
        #expect(model.errorMessage != nil)
        #expect(model.messages.map(\.content) == (partial ? ["Question", "Unfinished"] : ["Question"]))
        #expect(appState.aiConversationHistory.first?.messages == model.messages)
    }

    @Test
    func cancellationReleasesTheModelWhileTheProviderIsStillSuspended() async throws {
        let fixture = try Fixture()
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        fixture.view.appState = appState
        let client = ControlledAIClient()
        weak var releasedModel: AIConversationPopoverModel?
        do {
            let model = AIConversationPopoverModel(context: Self.context())
            releasedModel = model
            fixture.view.overlays.aiInteraction.activeConversationModel = model
            fixture.view.startAIConversationMessage("Question", model: model, configuration: try Self.configuration(), using: client)
        }
        try await client.waitUntilStarted()
        let task = try #require(fixture.view.overlays.aiInteraction.requestTask)
        client.emit("Partial")
        fixture.view.endAIInteraction()
        #expect(releasedModel == nil)
        client.complete(.success("Late result"))
        await task.value
        #expect(appState.aiConversationHistory.first?.messages.map(\.content) == ["Question", "Partial"])
    }

    @Test(arguments: [false, true])
    func canceledConversationRestoresOnlyMeaningfulMessages(partial: Bool) async throws {
        let fixture = try Fixture()
        let window = fixture.attachWindow()
        defer { fixture.view.endAIInteraction(); window.close() }
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        fixture.view.appState = appState
        let model = AIConversationPopoverModel(context: Self.context())
        let client = ControlledAIClient()
        let configuration = try Self.configuration()
        fixture.view.showAIConversationPopover(model: model)
        fixture.view.startAIConversationMessage("question", model: model, configuration: configuration, using: client)
        try await client.waitUntilStarted()
        let task = try #require(fixture.view.overlays.aiInteraction.requestTask)
        if partial { client.emit("partial answer") }
        fixture.view.endAIInteraction()
        client.complete(.success("late answer"))
        await task.value
        let expected = partial ? ["question", "partial answer"] : ["question"]
        #expect(model.messages.map(\.content) == expected)
        let item = try #require(appState.aiConversationHistory.first)
        #expect(item.messages.map(\.content) == expected)
        fixture.view.restoreAIConversation(item)
        let restored = try #require(fixture.view.overlays.aiInteraction.activeConversationModel)
        let nextClient = ControlledAIClient()
        fixture.view.startAIConversationMessage("next question", model: restored, configuration: configuration, using: nextClient)
        try await nextClient.waitUntilStarted()
        let nextTask = try #require(fixture.view.overlays.aiInteraction.requestTask)
        #expect(nextClient.receivedMessages.map(\.content) == expected + ["next question"])
        nextClient.complete(.success("next answer"))
        await nextTask.value
    }

    @Test
    func conversationReplacesStreamingExplanationWithoutWritingLateAnswer() async throws {
        let fixture = try Fixture()
        let window = fixture.attachWindow()
        defer { fixture.view.endAIInteraction(); window.close() }
        let annotation = fixture.highlight(for: fixture.first, contents: "Original note", author: "Reader")
        let explanation = ControlledAIClient()
        let conversation = ControlledAIClient()
        let configuration = try Self.configuration()
        fixture.view.startAIExplanation(for: fixture.first, context: Self.context(), configuration: configuration, using: explanation)
        try await explanation.waitUntilStarted()
        let oldTask = try #require(fixture.view.overlays.aiInteraction.requestTask)

        let model = AIConversationPopoverModel(context: Self.context())
        fixture.view.showAIConversationPopover(model: model)
        fixture.view.startAIConversationMessage("Question", model: model, configuration: configuration, using: conversation)
        try await conversation.waitUntilStarted()
        let newTask = try #require(fixture.view.overlays.aiInteraction.requestTask)
        explanation.complete(.success("Late answer"))
        await oldTask.value

        #expect(oldTask.isCancelled)
        #expect(annotation.contents == "Original note")
        #expect(fixture.view.overlays.aiInteraction.requestTask == newTask)
        conversation.complete(.success("Current answer"))
        await newTask.value
        #expect(model.messages.last?.content == "Current answer")
    }

    @Test(arguments: [false, true])
    func closingInactiveTabCancelsRequestBeforeDeferredDismantle(conversation: Bool) async throws {
        let fixture = try Fixture()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let closingURL = directory.appendingPathComponent("closing.pdf")
        let otherURL = directory.appendingPathComponent("other.pdf")
        let thirdURL = directory.appendingPathComponent("third.pdf")
        let source = try #require(fixture.view.document)
        try #require(source.write(to: closingURL))
        try #require(source.write(to: otherURL))
        try #require(source.write(to: thirdURL))
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        appState.openInNewTabs(urls: [closingURL, otherURL, thirdURL])
        let closingTab = try #require(appState.tabs.first { $0.url == closingURL })
        appState.selectTab(closingTab.id)
        let document = try #require(closingTab.document)
        let persistence = try #require(PDFAnnotationPersistence.existing(for: document))
        let page = try #require(document.page(at: 0))
        let text = try #require(page.string) as NSString
        let selection = try #require(page.selection(for: text.range(of: "first line")))
        let bounds = try #require(HighlightGeometry.tightBounds(for: selection, on: page))
        let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
        annotation.contents = "Original note"
        page.addAnnotation(annotation)
        persistence.save(document) {}
        persistence.flush()
        try #require(!persistence.hasUnsavedChanges)
        let originalData = try Data(contentsOf: closingURL)

        let window = fixture.attachWindow()
        defer { window.close() }
        let hostingView = NSHostingView(rootView: ReaderStack(emptyScale: 1).environmentObject(appState))
        hostingView.frame = window.contentView!.bounds
        window.contentView = hostingView
        try await waitForTestCondition("Selected reader is mounted") {
            hostingView.layoutSubtreeIfNeeded()
            return (appState.activeReaderController as? VellumPDFView)?.document === document
        }
        let mountedReader = try #require(appState.activeReaderController as? VellumPDFView)
        try #require(persistence.onPrepareToClose != nil)
        let client = ControlledAIClient()
        if conversation {
            let model = AIConversationPopoverModel(context: Self.context())
            mountedReader.showAIConversationPopover(model: model)
            mountedReader.startAIConversationMessage("Question", model: model, configuration: try Self.configuration(), using: client)
        } else {
            mountedReader.startAIExplanation(for: selection, context: Self.context(), configuration: try Self.configuration(), using: client)
        }
        try await client.waitUntilStarted()
        let task = try #require(mountedReader.overlays.aiInteraction.requestTask)
        for tab in appState.tabs where tab.id != closingTab.id {
            appState.selectTab(tab.id)
            try await waitForTestCondition("Switched to another document") {
                hostingView.layoutSubtreeIfNeeded()
                return (appState.activeReaderController as? VellumPDFView)?.document === tab.document
            }
        }
        appState.releaseReclaimableMemory()
        try #require(closingTab.document === document)
        try #require(mountedReader.document === document && !task.isCancelled)
        let explanations = appState.aiExplanationHistory.map(\.id)
        let conversations = appState.aiConversationHistory.map(\.updatedAt)

        appState.closeTab(closingTab.id)

        #expect(!appState.tabs.contains { $0.id == closingTab.id })
        #expect(mountedReader.superview != nil)
        #expect(mountedReader.document == nil)
        #expect(mountedReader.overlays.aiInteraction.requestTask == nil)
        #expect(task.isCancelled)
        client.emit("Late chunk")
        client.complete(.success("Late answer"))
        await task.value
        persistence.flush()
        #expect(annotation.contents == "Original note")
        #expect(!persistence.hasUnsavedChanges)
        #expect(persistence.failure == nil)
        #expect(try Data(contentsOf: closingURL) == originalData)
        #expect(appState.aiExplanationHistory.map(\.id) == explanations)
        #expect(appState.aiConversationHistory.map(\.updatedAt) == conversations)
    }

    private static func configuration() throws -> AIConfiguration {
        try AIConfiguration(baseURLString: "https://synthetic.invalid/v1", model: "synthetic", apiKey: "synthetic")
    }

    private static func context() -> AIExplanationContext {
        AIExplanationContext(selectedText: "selected", currentParagraph: nil, nearbyText: "nearby", fileName: "synthetic.pdf", directoryName: nil, outlineTitle: nil, pageNumbers: [1])
    }

    private struct Fixture {
        let view: VellumPDFView
        let page: PDFPage
        let first: PDFSelection
        let second: PDFSelection
        let third: PDFSelection

        @MainActor
        init() throws {
            _ = NSApplication.shared
            let data = NSMutableData()
            var mediaBox = CGRect(x: 0, y: 0, width: 612, height: 792)
            let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
            let context = try #require(CGContext(consumer: consumer, mediaBox: &mediaBox, nil))
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            for (index, text) in ["first line", "second line", "third line"].enumerated() {
                (text as NSString).draw(at: NSPoint(x: 72, y: 710 - index * 35), withAttributes: [.font: NSFont.systemFont(ofSize: 18)])
            }
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
            context.closePDF()
            let document = try #require(PDFDocument(data: data as Data))
            page = try #require(document.page(at: 0))
            let text = try #require(page.string) as NSString
            first = try #require(page.selection(for: text.range(of: "first line")))
            second = try #require(page.selection(for: text.range(of: "second line")))
            third = try #require(page.selection(for: text.range(of: "third line")))
            view = VellumPDFView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
            view.document = document
        }

        @MainActor
        func highlight(for selection: PDFSelection, contents: String?, author: String) -> PDFAnnotation {
            let bounds = HighlightGeometry.tightBounds(for: selection, on: page)!
            let annotation = PDFAnnotation(bounds: bounds, forType: .highlight, withProperties: nil)
            annotation.color = .yellow
            annotation.quadrilateralPoints = HighlightGeometry.quadrilateralPoints(for: bounds)
            annotation.contents = contents
            annotation.userName = author
            HighlightAnnotationMetadata.setGroupID("shared group", for: annotation)
            page.addAnnotation(annotation)
            return annotation
        }

        @MainActor
        func attachWindow() -> NSWindow {
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            return window
        }
    }
}

@MainActor
private final class ControlledAIClient: AIExplaining {
    enum Failure: Error { case synthetic }
    private var continuation: CheckedContinuation<String, any Error>?
    private var onChunk: (@MainActor (String) -> Void)?
    private(set) var receivedMessages: [AIConversationMessage] = []

    func waitUntilStarted() async throws {
        try await waitForTestCondition("Controlled AI request has started") {
            continuation != nil
        }
    }

    func emit(_ text: String) { onChunk?(text) }

    func complete(_ result: Result<String, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }

    func streamExplanation(context: AIExplanationContext, configuration: AIConfiguration, onChunk: @escaping @MainActor (String) -> Void) async throws -> String {
        self.onChunk = onChunk
        return try await withCheckedThrowingContinuation { continuation = $0 }
    }

    func streamConversation(context: AIExplanationContext, messages: [AIConversationMessage], configuration: AIConfiguration, onChunk: @escaping @MainActor (String) -> Void) async throws -> String {
        receivedMessages = messages
        return try await streamExplanation(context: context, configuration: configuration, onChunk: onChunk)
    }

    func testConnection(configuration: AIConfiguration) async throws -> String { throw Failure.synthetic }
    func testFunction(configuration: AIConfiguration) async throws -> String { throw Failure.synthetic }
    func fetchModels(configuration: AIConfiguration) async throws -> [String] { throw Failure.synthetic }
    func explain(context: AIExplanationContext, configuration: AIConfiguration) async throws -> String { throw Failure.synthetic }
}
