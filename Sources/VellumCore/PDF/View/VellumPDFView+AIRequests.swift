@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    func endAIInteraction() {
        cancelPendingHoverPopoverHide()
        stopAIContinuousScroll()
        aiInteraction.activeWebView?.stopPronunciation()
        aiInteraction.cancelRequest()
        aiInteraction.clearPopoverState()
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

        let targetAnnotations = highlightedAnnotations(intersecting: selection)

        let configuration: AIConfiguration
        do {
            configuration = try AIConfiguration.current()
        } catch {
            showNotification(error.localizedDescription, kind: .warning)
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
            annotations: targetAnnotations,
            using: AIExplanationClient.client(for: configuration)
        )
    }

    func startAIExplanation(
        for selection: PDFSelection,
        context: AIExplanationContext,
        configuration: AIConfiguration,
        annotations targetAnnotations: [PDFAnnotation],
        using client: any AIExplaining
    ) {
        let popoverModel = showStreamingAIExplanationPopover(
            title: context.selectedText.aiPopoverTitle,
            pronunciationSpeechText: context.selectedText
        )
        aiInteraction.activeSelection = selection.copy() as? PDFSelection ?? selection
        let requestDocument = document

        aiInteraction.startRequest { [weak self] requestID in
            do {
                let explanation = try await client.streamExplanation(
                    context: context,
                    configuration: configuration,
                    onChunk: { [weak self] chunk in
                        guard let self,
                              self.aiInteraction.ownsRequest(requestID),
                              self.document === requestDocument else { return }
                        popoverModel.append(chunk)
                    }
                )
                guard let self,
                      !Task.isCancelled,
                      self.aiInteraction.ownsRequest(requestID),
                      self.document === requestDocument else { return }

                self.saveExplanation(explanation, to: targetAnnotations, in: requestDocument)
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
                      self.aiInteraction.ownsRequest(requestID),
                      self.document === requestDocument else { return }
                popoverModel.isStreaming = false
                popoverModel.requestStatus = .failed
                popoverModel.title = AppUILanguage.saved().text(.aiExplanationFailed)
                popoverModel.text = error.localizedDescription
                NSSound.beep()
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
        aiInteraction.activeSelection = selection.copy() as? PDFSelection ?? selection
    }

    @discardableResult
    func sendAIConversationMessage(_ prompt: String, model: AIConversationPopoverModel?) -> Bool {
        guard let model,
              aiInteraction.activeConversationModel === model,
              !model.isSending else { return false }

        let question = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return false }

        let configuration: AIConfiguration
        do {
            configuration = try AIConfiguration.current(profile: .conversation)
        } catch {
            model.errorMessage = error.localizedDescription
            model.requestStatus = .failed
            NSSound.beep()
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
        model.errorMessage = nil
        model.isSending = true
        model.requestStatus = .streaming
        let context = model.context
        model.messages.append(AIConversationMessage(role: .user, content: question))
        let assistantMessage = AIConversationMessage(role: .assistant, content: "")
        model.messages.append(assistantMessage)
        model.refreshPreferredHeight()
        appState?.upsertAIConversationHistory(model.historyItem)
        let messagesForRequest = Array(model.messages.dropLast())
        let assistantMessageID = assistantMessage.id

        aiInteraction.startRequest { [weak self, weak model] requestID in
            do {
                let answer = try await client.streamConversation(
                    context: context,
                    messages: messagesForRequest,
                    configuration: configuration,
                    onChunk: { chunk in
                        guard let self, let model,
                              self.aiInteraction.ownsRequest(requestID),
                              self.aiInteraction.activeConversationModel === model,
                              let index = model.messages.firstIndex(where: { $0.id == assistantMessageID }) else { return }
                        model.messages[index].content += chunk
                        self.appState?.upsertAIConversationHistory(model.historyItem)
                    }
                )
                guard let self, let model,
                      !Task.isCancelled,
                      self.aiInteraction.ownsRequest(requestID),
                      self.aiInteraction.activeConversationModel === model,
                      let index = model.messages.firstIndex(where: { $0.id == assistantMessageID }) else { return }
                model.messages[index].content = answer
                model.isSending = false
                model.requestStatus = .completed
                self.appState?.upsertAIConversationHistory(model.historyItem)
            } catch {
                guard let self, let model,
                      !Task.isCancelled,
                      self.aiInteraction.ownsRequest(requestID),
                      self.aiInteraction.activeConversationModel === model else { return }
                if let index = model.messages.firstIndex(where: { $0.id == assistantMessageID }),
                   model.messages[index].content.isEmpty {
                    model.messages.remove(at: index)
                }
                model.errorMessage = error.localizedDescription
                model.isSending = false
                model.requestStatus = .failed
                model.refreshPreferredHeight()
                self.appState?.upsertAIConversationHistory(model.historyItem)
                NSSound.beep()
            }
        }
    }
}
