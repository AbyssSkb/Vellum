import Foundation
import Testing
@testable import VellumCore

@Suite("AI conversation popover model")
@MainActor
struct AIConversationPopoverModelTests {
    @Test
    func emptyPopoverHeightFollowsComposerTextHeight() {
        let model = AIConversationPopoverModel(context: Self.context())
        let measuredTextHeight = AIConversationPopoverMetrics.composerTextMinimumHeight + 42

        let didResize = model.updateComposerTextHeight(measuredTextHeight)

        #expect(didResize)
        #expect(model.composerTextHeight == ceil(measuredTextHeight))
        #expect(model.preferredHeight == model.composerHeight)
    }

    @Test
    func messageHeightRecalculatesWithDynamicComposerHeight() {
        let model = AIConversationPopoverModel(context: Self.context())
        model.messages = [
            AIConversationMessage(role: .user, content: "How should I read this?")
        ]

        _ = model.updateMessageContentHeight(120)
        #expect(model.preferredHeight == 120 + AIConversationPopoverMetrics.dividerHeight + model.composerHeight)

        _ = model.updateComposerTextHeight(92)
        #expect(model.preferredHeight == 120 + AIConversationPopoverMetrics.dividerHeight + model.composerHeight)
    }

    @Test(arguments: [false, true])
    func longDraftReservesSpaceOnlyWhileAnAnswerOrErrorIsPresent(errorOnly: Bool) {
        let model = AIConversationPopoverModel(context: Self.context())
        let limit = AIConversationPopoverMetrics.maximumHeight
        _ = model.updateComposerTextHeight(limit * 4)
        #expect(model.composerHeight == limit)
        #expect(model.preferredHeight == model.composerHeight)

        if errorOnly {
            model.errorMessage = "Unable to send"
        } else {
            model.messages = [AIConversationMessage(role: .assistant, content: "Existing response")]
        }
        #expect(model.preferredHeight > model.composerHeight)
        _ = model.updateMessageContentHeight(limit * 2)
        let transcriptHeight = model.preferredHeight - model.composerHeight - AIConversationPopoverMetrics.dividerHeight
        #expect(transcriptHeight >= limit / 2)

        // A short answer need not leave unused space above the same long draft.
        _ = model.updateMessageContentHeight(55)
        #expect(model.preferredHeight == 55 + AIConversationPopoverMetrics.dividerHeight + model.composerHeight)
        model.messages = []
        model.errorMessage = nil
        #expect(model.preferredHeight == limit)
        #expect(model.preferredHeight == model.composerHeight)
    }

    @Test
    func transcriptScrollRequestOnlyChangesWhenExplicitlyRequested() {
        let model = AIConversationPopoverModel(context: Self.context())
        let initialGeneration = model.transcriptScrollToBottomGeneration

        _ = model.updateComposerTextHeight(92)
        model.draft = "A longer prompt that resizes the composer."
        model.messages = [
            AIConversationMessage(role: .assistant, content: "Existing answer")
        ]
        #expect(model.transcriptScrollToBottomGeneration == initialGeneration)

        model.requestTranscriptScrollToBottom()
        #expect(model.transcriptScrollToBottomGeneration == initialGeneration + 1)
    }

    @Test(arguments: [false, true])
    func draftClearsOnlyAfterSendIsAccepted(accepted: Bool) {
        let model = AIConversationPopoverModel(context: Self.context())
        model.draft = "  Keep this question  "
        var receivedPrompt: String?

        #expect(model.submitDraft { prompt in
            receivedPrompt = prompt
            return accepted
        } == accepted)

        #expect(receivedPrompt == "Keep this question")
        #expect(model.draft == (accepted ? "" : "  Keep this question  "))
        #expect(model.transcriptScrollToBottomGeneration == (accepted ? 1 : 0))
    }

    @Test
    func supersededTurnCannotOverwriteAReopenedConversation() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let appState = makeTestAppState(defaults: preferences.defaults)
        let old = AIConversationPopoverModel(context: Self.context())
        _ = old.beginReply(to: "Question", historyOwner: appState)
        old.appendReply("Partial")

        let saved = try #require(appState.aiConversationHistory.first)
        let current = AIConversationPopoverModel(context: saved.context, historyID: saved.id)
        current.messages = saved.messages
        let prompt = current.beginReply(to: "Follow up", historyOwner: appState)
        #expect(prompt.map(\.content) == ["Question", "Partial", "Follow up"])
        current.appendReply("Current")
        old.finishReply(.success("Superseded answer"))
        #expect(appState.aiConversationHistory.first?.messages.map(\.content) == ["Question", "Partial", "Follow up", "Current"])
        current.finishReply(.success("Completed answer"))
        #expect(appState.aiConversationHistory.first?.messages == current.messages)
    }

    private static func context() -> AIExplanationContext {
        AIExplanationContext(
            selectedText: "selected",
            currentParagraph: "selected paragraph",
            nearbyText: "nearby",
            fileName: "paper.pdf",
            directoryName: nil,
            outlineTitle: nil,
            pageNumbers: [1]
        )
    }
}
