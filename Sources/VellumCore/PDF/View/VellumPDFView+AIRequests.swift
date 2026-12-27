@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func endAIInteraction() {
        cancelPendingHoverPopoverHide()
        stopAIContinuousScroll()
        overlays.aiInteraction.activeWebView?.stopPronunciation()
        overlays.aiInteraction.cancelRequest()
        overlays.aiInteraction.clearPopoverState()
        overlays.aiOrigin = nil
        updateSelectionEndpointOverlay()
    }

    func explainSelection() {
        guard let selection = currentSelection ?? searchController?.activeSearchSelection,
              let selectedText = selection.string?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !selectedText.isEmpty else {
            showNotification(AIExplanationError.noSelection.localizedDescription, kind: .warning)
            return
        }

        let configuration: AIConfiguration
        do {
            configuration = try AIConfiguration.current()
        } catch {
            showNotification(error.localizedDescription, kind: .error)
            return
        }

        guard let context = AIExplanationContextBuilder.context(
            for: selection,
            selectedText: selectedText,
            document: document
        ) else {
            showNotification(AIExplanationError.noSelection.localizedDescription, kind: .warning)
            return
        }

        startAIExplanation(
            for: selection,
            context: context,
            configuration: configuration,
            using: AIExplanationClient.client(for: configuration)
        )
    }

    func startAIExplanation(
        for selection: PDFSelection,
        context: AIExplanationContext,
        configuration: AIConfiguration,
        using client: any AIExplaining
    ) {
        let popoverModel = showStreamingAIExplanationPopover(
            title: context.selectedText.aiPopoverTitle,
            pronunciationSpeechText: context.selectedText
        )
        overlays.aiInteraction.activeSelection = selection.copy() as? PDFSelection ?? selection
        let requestDocument = document

        overlays.aiInteraction.startRequest { [weak self] requestID in
            do {
                let explanation = try await client.streamExplanation(
                    context: context,
                    configuration: configuration,
                    onChunk: { [weak self] chunk in
                        guard let self,
                              self.overlays.aiInteraction.ownsRequest(requestID),
                              self.document === requestDocument else { return }
                        popoverModel.append(chunk)
                    }
                )
                guard let self,
                      !Task.isCancelled,
                      self.overlays.aiInteraction.ownsRequest(requestID),
                      self.document === requestDocument else { return }

                self.appState?.upsertAIExplanationHistory(
                    AIExplanationHistoryItem(
                        id: UUID(),
                        selectedText: context.selectedText,
                        explanation: explanation,
                        fileName: context.fileName,
                        documentKey: context.documentKey,
                        pageNumbers: context.pageNumbers,
                        updatedAt: Date()
                    )
                )
                popoverModel.text = explanation
                popoverModel.isStreaming = false
                popoverModel.requestStatus = .completed
            } catch {
                guard let self,
                      !Task.isCancelled,
                      self.overlays.aiInteraction.ownsRequest(requestID),
                      self.document === requestDocument else { return }
                popoverModel.isStreaming = false
                popoverModel.requestStatus = .failed
                popoverModel.title = AppUILanguage.saved().text(.aiExplanationFailed)
                popoverModel.text = error.localizedDescription
            }
        }
    }

    func vimStartAIConversation() {
        guard let selection = currentSelection ?? searchController?.activeSearchSelection,
              let selectedText = selection.string?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !selectedText.isEmpty else {
            showNotification(AIExplanationError.noSelection.localizedDescription, kind: .warning)
            return
        }

        guard let context = AIExplanationContextBuilder.context(
            for: selection,
            selectedText: selectedText,
            document: document
        ) else {
            showNotification(AIExplanationError.noSelection.localizedDescription, kind: .warning)
            return
        }

        let model = AIConversationPopoverModel(context: context)
        showAIConversationPopover(model: model)
        overlays.aiInteraction.activeSelection = selection.copy() as? PDFSelection ?? selection
    }

    @discardableResult
    func sendAIConversationMessage(_ prompt: String, model: AIConversationPopoverModel?) -> Bool {
        guard let model,
              overlays.aiInteraction.activeConversationModel === model,
              !model.isSending else { return false }

        let question = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return false }

        let configuration: AIConfiguration
        do {
            configuration = try AIConfiguration.current(profile: .conversation)
        } catch {
            model.errorMessage = error.localizedDescription
            model.requestStatus = .failed
            return false
        }

        startAIConversationMessage(
            question,
            model: model,
            configuration: configuration,
            using: AIExplanationClient.client(for: configuration)
        )
        return true
    }

    func startAIConversationMessage(
        _ question: String,
        model: AIConversationPopoverModel,
        configuration: AIConfiguration,
        using client: any AIExplaining
    ) {
        guard overlays.aiInteraction.activeConversationModel === model, !model.isSending else { return }
        let context = model.context
        let messagesForRequest = model.beginReply(to: question, historyOwner: appState)

        overlays.aiInteraction.startRequest(conversation: model) { [weak self, weak model] requestID in
            do {
                let answer = try await client.streamConversation(
                    context: context,
                    messages: messagesForRequest,
                    configuration: configuration,
                    onChunk: { [weak self, weak model] chunk in
                        guard let self, let model,
                              self.overlays.aiInteraction.ownsRequest(requestID),
                              self.overlays.aiInteraction.activeConversationModel === model else { return }
                        model.appendReply(chunk)
                    }
                )
                guard let self, let model,
                      !Task.isCancelled,
                      self.overlays.aiInteraction.ownsRequest(requestID),
                      self.overlays.aiInteraction.activeConversationModel === model else { return }
                model.finishReply(.success(answer))
            } catch {
                guard let self, let model,
                      !Task.isCancelled,
                      self.overlays.aiInteraction.ownsRequest(requestID),
                      self.overlays.aiInteraction.activeConversationModel === model else { return }
                model.finishReply(.failure(error))
            }
        }
    }
}
