@preconcurrency import AppKit
import SwiftUI
import WebKit

enum AIConversationPopoverMetrics {
    static let width: CGFloat = AIExplanationPopoverMetrics.width
    static let maximumHeight: CGFloat = AIExplanationPopoverMetrics.maximumHeight
    static let composerTextMinimumHeight: CGFloat = 40
    static let composerOuterVerticalPadding: CGFloat = 16
    static let dividerHeight: CGFloat = 1
    static let followUpTextMaximumHeight = floor(maximumHeight * 0.4) - composerOuterVerticalPadding

    static var minimumComposerHeight: CGFloat {
        composerHeight(forTextHeight: composerTextMinimumHeight)
    }

    static var minimumHeight: CGFloat {
        minimumComposerHeight
    }

    static var initialSize: NSSize {
        NSSize(width: width, height: minimumHeight)
    }

    static func normalizedComposerTextHeight(_ textHeight: CGFloat) -> CGFloat {
        min(
            maximumHeight - composerOuterVerticalPadding,
            max(composerTextMinimumHeight, ceil(textHeight))
        )
    }

    static func composerHeight(forTextHeight textHeight: CGFloat) -> CGFloat {
        normalizedComposerTextHeight(textHeight) + composerOuterVerticalPadding
    }
}

@MainActor
final class AIConversationPopoverModel: ObservableObject {
    @Published var messages: [AIConversationMessage] = [] {
        didSet {
            invalidateMessageHeight()
        }
    }
    @Published var draft = ""
    @Published var requestStatus: AIRequestVisualStatus = .idle
    var isSending: Bool { requestStatus == .streaming }
    private var reply: AIConversationReply?
    private weak var historyOwner: AppState?
    private var displayTask: Task<Void, Never>?
    @Published var errorMessage: String? {
        didSet {
            invalidateMessageHeight()
        }
    }
    @Published private var naturalComposerTextHeight = AIConversationPopoverMetrics.composerTextMinimumHeight
    @Published private(set) var preferredHeight = AIConversationPopoverMetrics.minimumHeight
    @Published private(set) var transcriptScrollToBottomGeneration = 0
    private(set) var hasConversationContent = false
    private var measuredMessageContentHeight: CGFloat?
    let historyID: UUID
    let context: AIExplanationContext

    init(context: AIExplanationContext, historyID: UUID = UUID()) {
        self.context = context
        self.historyID = historyID
    }

    var selectedTextTitle: String {
        context.selectedText.aiPopoverTitle
    }

    var contextWindowText: String {
        [
            "File: \(context.fileName)",
            "Pages: \(context.pageNumbers.map(String.init).joined(separator: ", "))",
            "Selected: \(context.selectedText)",
            "Current: \(context.currentParagraph ?? context.nearbyText)"
        ]
        .joined(separator: "\n\n")
    }

    deinit {
        displayTask?.cancel()
    }

    func beginReply(to question: String, historyOwner: AppState?) -> [AIConversationMessage] {
        errorMessage = nil
        requestStatus = .streaming
        messages.append(AIConversationMessage(role: .user, content: question))
        let reply = AIConversationReply()
        self.reply = reply
        self.historyOwner = historyOwner
        let request = historyItem(updatedAt: reply.updatedAt)
        historyOwner?.upsertAIConversationHistory(request, reply: reply)
        messages.append(reply.message)
        refreshPreferredHeight()
        return request.messages
    }

    func appendReply(_ chunk: String) {
        guard let reply, !chunk.isEmpty else { return }
        reply.message.content.append(chunk)
        reply.updatedAt = Date()
        // Keep a single trailing update, without postponing it on a continuous stream.
        guard displayTask == nil else { return }
        displayTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            guard !Task.isCancelled, let self, let reply = self.reply else { return }
            displayTask = nil
            if let index = messages.lastIndex(where: { $0.id == reply.message.id }) {
                messages[index] = reply.message
            }
            historyOwner?.updateAIConversationHistory(id: historyID, reply: reply)
        }
    }

    // A cancelled request keeps its partial text but never leaves a thinking bubble.
    func finishReply(_ result: Result<String, any Error>? = nil) {
        guard let reply else { return }
        displayTask?.cancel()
        displayTask = nil
        self.reply = nil
        switch result {
        case .success(let answer):
            reply.message.content = answer
            reply.updatedAt = Date()
            requestStatus = .completed
        case .failure(let error):
            errorMessage = error.localizedDescription
            reply.updatedAt = Date()
            requestStatus = .failed
        case nil:
            requestStatus = .idle
        }
        if let index = messages.lastIndex(where: { $0.id == reply.message.id }) {
            if reply.message.content.isEmpty {
                messages.remove(at: index)
            } else if messages[index] != reply.message {
                messages[index] = reply.message
            }
        }
        if errorMessage != nil || reply.message.content.isEmpty { refreshPreferredHeight() }
        historyOwner?.updateAIConversationHistory(
            id: historyID, reply: reply, finished: historyItem(updatedAt: reply.updatedAt)
        )
        historyOwner = nil
    }

    var preferredSize: NSSize {
        NSSize(width: AIConversationPopoverMetrics.width, height: preferredHeight)
    }

    var composerTextHeight: CGFloat {
        hasConversationContent
            ? min(naturalComposerTextHeight, AIConversationPopoverMetrics.followUpTextMaximumHeight)
            : naturalComposerTextHeight
    }

    var composerHeight: CGFloat {
        AIConversationPopoverMetrics.composerHeight(forTextHeight: composerTextHeight)
    }

    private func historyItem(updatedAt: Date) -> AIConversationHistoryItem {
        AIConversationHistoryItem(id: historyID, context: context, messages: messages, updatedAt: updatedAt)
    }

    @discardableResult
    func updateComposerTextHeight(_ textHeight: CGFloat) -> Bool {
        let normalizedHeight = AIConversationPopoverMetrics.normalizedComposerTextHeight(textHeight)
        guard naturalComposerTextHeight != normalizedHeight else { return false }
        let previousHeight = composerTextHeight
        naturalComposerTextHeight = normalizedHeight
        guard composerTextHeight != previousHeight else { return false }
        return recalculatePreferredHeight()
    }

    @discardableResult
    func updateMessageContentHeight(_ contentHeight: CGFloat) -> Bool {
        measuredMessageContentHeight = max(0, ceil(contentHeight))
        return recalculatePreferredHeight()
    }

    @discardableResult
    private func updateContentHeight(_ contentHeight: CGFloat) -> Bool {
        let clampedHeight = min(
            AIConversationPopoverMetrics.maximumHeight,
            max(composerHeight, ceil(contentHeight))
        )

        guard abs(preferredHeight - clampedHeight) > 1 else { return false }
        preferredHeight = clampedHeight
        return true
    }

    @discardableResult
    func refreshPreferredHeight() -> Bool {
        recalculatePreferredHeight()
    }

    func requestTranscriptScrollToBottom() {
        transcriptScrollToBottomGeneration += 1
    }

    @discardableResult
    func submitDraft(using send: (String) -> Bool) -> Bool {
        guard !isSending else { return false }
        let prompt = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, send(prompt) else { return false }
        draft = ""
        requestTranscriptScrollToBottom()
        return true
    }

    private func invalidateMessageHeight() {
        measuredMessageContentHeight = nil
        let hasContent = !messages.isEmpty || errorMessage != nil
        guard hasContent != hasConversationContent else { return }
        hasConversationContent = hasContent
        recalculatePreferredHeight()
    }

    @discardableResult
    private func recalculatePreferredHeight() -> Bool {
        let messageContentHeight = currentMessageContentHeight()
        let totalHeight = messageContentHeight > 0
            ? messageContentHeight
                + AIConversationPopoverMetrics.dividerHeight
                + composerHeight
            : composerHeight

        return updateContentHeight(totalHeight)
    }

    private func currentMessageContentHeight() -> CGFloat {
        if let measuredMessageContentHeight {
            return measuredMessageContentHeight
        }

        return Self.estimatedMessageContentHeight(messages: messages, errorMessage: errorMessage)
    }

    private static func estimatedMessageContentHeight(
        messages: [AIConversationMessage],
        errorMessage: String?
    ) -> CGFloat {
        guard !messages.isEmpty || errorMessage != nil else {
            return 0
        }

        var messageHeights = messages.map(estimatedMessageHeight)
        if let errorMessage {
            messageHeights.append(estimatedTextHeight(errorMessage, charactersPerLine: 54) + 18)
        }

        let spacing = CGFloat(max(0, messageHeights.count - 1)) * 14
        return 28 + messageHeights.reduce(0, +) + spacing
    }

    private static func estimatedMessageHeight(_ message: AIConversationMessage) -> CGFloat {
        switch message.role {
        case .user:
            return estimatedTextHeight(message.content, charactersPerLine: 38) + 18
        case .assistant:
            let trimmed = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return 20 }

            let lines = trimmed.components(separatedBy: .newlines)
            let estimatedLines = lines.reduce(0) { partialResult, line in
                let trimmedLine = line.trimmingCharacters(in: .whitespaces)
                guard !trimmedLine.isEmpty else { return partialResult + 1 }
                let charactersPerLine = trimmedLine.hasPrefix("```") ? 46 : 56
                return partialResult + max(1, Int(ceil(Double(trimmedLine.count) / Double(charactersPerLine))))
            }
            let headingCount = lines.filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }.count
            let listCount = lines.filter { line in
                let trimmedLine = line.trimmingCharacters(in: .whitespaces)
                return trimmedLine.hasPrefix("- ")
                    || trimmedLine.hasPrefix("* ")
                    || trimmedLine.range(of: #"^\d+\.\s+"#, options: .regularExpression) != nil
            }.count
            return CGFloat(max(1, estimatedLines)) * 20
                + CGFloat(headingCount) * 4
                + CGFloat(listCount) * 2
        }
    }

    private static func estimatedTextHeight(_ text: String, charactersPerLine: Int) -> CGFloat {
        let lines = text.components(separatedBy: .newlines)
        let estimatedLines = lines.reduce(0) { partialResult, line in
            partialResult + max(1, Int(ceil(Double(max(1, line.count)) / Double(charactersPerLine))))
        }
        return CGFloat(max(1, estimatedLines)) * 19
    }
}

struct AIConversationPopoverView: View {
    @Environment(\.appUILanguage) private var language
    @ObservedObject var model: AIConversationPopoverModel
    let onDismiss: () -> Void
    let onSend: (String) -> Bool
    let onPreferredSizeChange: (NSSize) -> Void
    @State private var inputIsFocused = true
    @State private var inputFocusGeneration = 0

    var body: some View {
        visibleContent
        .frame(width: AIConversationPopoverMetrics.width, height: model.preferredHeight)
        .background(VellumColors.panelColor)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(VellumColors.foregroundColor.opacity(0.12), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .foregroundStyle(VellumColors.foregroundColor)
        .overlay(alignment: .topLeading) {
            if model.requestStatus != .idle {
                AIRequestStatusIndicator(status: model.requestStatus)
                    .padding(8)
            }
        }
        .onChange(of: model.preferredHeight) { _, _ in
            onPreferredSizeChange(model.preferredSize)
        }
        .onAppear {
            DispatchQueue.main.async {
                onPreferredSizeChange(model.preferredSize)
            }
        }
        .onExitCommand(perform: onDismiss)
    }

    private var messageViewportHeight: CGFloat {
        guard model.hasConversationContent else { return 0 }
        return max(
            0,
            model.preferredHeight
                - model.composerHeight
                - AIConversationPopoverMetrics.dividerHeight
        )
    }

    private var visibleContent: some View {
        VStack(spacing: 0) {
            if model.hasConversationContent {
                messagesView
                VellumDivider(axis: .horizontal)
            }

            composer
        }
    }

    private var messagesView: some View {
        AIConversationTranscriptWebView(
            messages: model.messages,
            errorMessage: model.errorMessage,
            thinkingText: language.text(.aiChatThinking),
            scrollToBottomGeneration: model.transcriptScrollToBottomGeneration,
            onDismiss: onDismiss,
            onContentHeightChange: applyMeasuredContentHeight
        )
        .frame(height: messageViewportHeight)
        .background(VellumColors.panelColor)
    }

    private var composer: some View {
        ZStack(alignment: .bottomTrailing) {
            AIConversationInputTextView(
                text: $model.draft,
                isFocused: $inputIsFocused,
                focusGeneration: inputFocusGeneration,
                onHeightChange: applyMeasuredComposerTextHeight,
                onSubmit: sendDraft
            )
            .frame(height: model.composerTextHeight)
            .padding(.leading, 12)
            .padding(.trailing, 42)

            if model.draft.isEmpty {
                Text(language.text(.aiChatPlaceholder))
                    .font(.system(size: 13))
                    .foregroundStyle(VellumColors.mutedColor)
                    .padding(.top, 11)
                    .padding(.leading, 12)
                    .padding(.trailing, 42)
                    .allowsHitTesting(false)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            Button {
                sendDraft()
            } label: {
                Image(systemName: model.isSending ? "hourglass" : "arrow.up")
                    .font(.system(size: 11.5, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(AIConversationSendButtonStyle())
            .focusable(false)
            .disabled(model.isSending || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help(language.text(.aiChatSend))
            .padding(.trailing, 7)
            .padding(.bottom, 7)
        }
        .frame(height: model.composerTextHeight)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(inputIsFocused ? VellumColors.blueColor.opacity(0.7) : Color.clear)
                .frame(height: 1)
                .padding(.horizontal, 12)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            refocusInput()
        }
        .padding(8)
        .frame(height: model.composerHeight)
        .background(VellumColors.backgroundColor)
    }

    private func sendDraft() {
        guard model.submitDraft(using: onSend) else { return }
        refocusInput()
    }

    private func refocusInput() {
        inputIsFocused = true
        inputFocusGeneration += 1
    }

    private func applyMeasuredContentHeight(_ messageContentHeight: CGFloat) {
        guard model.hasConversationContent, messageContentHeight > 0 else { return }
        if model.updateMessageContentHeight(messageContentHeight) {
            onPreferredSizeChange(model.preferredSize)
        }
    }

    private func applyMeasuredComposerTextHeight(_ textHeight: CGFloat) {
        if model.updateComposerTextHeight(textHeight) {
            onPreferredSizeChange(model.preferredSize)
        }
    }

}

struct AIConversationInputTextView: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    let focusGeneration: Int
    let onHeightChange: (CGFloat) -> Void
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, isFocused: $isFocused, onHeightChange: onHeightChange)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = ComposerScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .none

        let textView = AIConversationNSTextView()
        textView.delegate = context.coordinator
        textView.onCommandReturn = onSubmit
        textView.shouldFocusWhenAttached = isFocused
        textView.string = text
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: 13)
        textView.textColor = VellumColors.foreground
        textView.insertionPointColor = VellumColors.foreground
        textView.textContainerInset = NSSize(width: 0, height: 11)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.minSize = NSSize(width: 0, height: 40)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.autoresizingMask = [.width]
        textView.selectedTextAttributes = [
            .backgroundColor: VellumColors.selection,
            .foregroundColor: VellumColors.foreground
        ]

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? AIConversationNSTextView else { return }
        textView.onCommandReturn = onSubmit
        textView.shouldFocusWhenAttached = isFocused
        context.coordinator.onHeightChange = onHeightChange
        if textView.string != text {
            textView.string = text
        }
        context.coordinator.reportTextHeight(in: scrollView)

        if textView.window?.firstResponder === textView, !isFocused {
            DispatchQueue.main.async {
                isFocused = true
            }
        }

        let shouldRefocus = isFocused
            && context.coordinator.focusGeneration != focusGeneration
        context.coordinator.focusGeneration = focusGeneration

        if shouldRefocus {
            textView.requestFocusAndShowInsertionPoint()
        }
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        guard let editor = scrollView.documentView as? AIConversationNSTextView else { return }
        editor.shouldFocusWhenAttached = false
        editor.onCommandReturn = nil
        editor.delegate = nil
    }

    private final class ComposerScrollView: NSScrollView {
        override func setFrameSize(_ newSize: NSSize) {
            let isShrinking = newSize.height < frame.height
            super.setFrameSize(newSize)
            if isShrinking, let editor = documentView as? AIConversationNSTextView,
               editor.window?.firstResponder === editor {
                editor.revealCaret()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        @Binding var text: String
        @Binding var isFocused: Bool
        var onHeightChange: (CGFloat) -> Void
        var focusGeneration = 0
        private var lastReportedHeight: CGFloat?

        init(text: Binding<String>, isFocused: Binding<Bool>, onHeightChange: @escaping (CGFloat) -> Void) {
            _text = text
            _isFocused = isFocused
            self.onHeightChange = onHeightChange
            super.init()
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? AIConversationNSTextView else { return }
            text = textView.string
            reportTextHeight(in: textView.enclosingScrollView)
            textView.revealCaret()
        }

        func textDidBeginEditing(_ notification: Notification) {
            isFocused = true
        }

        func textDidEndEditing(_ notification: Notification) {
            isFocused = false
        }

        func reportTextHeight(in scrollView: NSScrollView?) {
            guard let scrollView,
                  let textView = scrollView.documentView as? NSTextView else { return }

            let availableWidth = scrollView.contentSize.width
            guard availableWidth > 1 else { return }

            if abs(textView.frame.width - availableWidth) > 0.5 {
                textView.frame.size.width = availableWidth
            }

            guard let textContainer = textView.textContainer,
                  let layoutManager = textView.layoutManager else { return }

            textContainer.containerSize = NSSize(
                width: availableWidth,
                height: CGFloat.greatestFiniteMagnitude
            )
            layoutManager.ensureLayout(for: textContainer)

            let usedHeight = max(layoutManager.usedRect(for: textContainer).maxY, layoutManager.extraLineFragmentRect.maxY)
            let measuredHeight = ceil(usedHeight + textView.textContainerInset.height * 2 + 1)
            let normalizedHeight = AIConversationPopoverMetrics.normalizedComposerTextHeight(measuredHeight)
            let documentHeight = max(measuredHeight, scrollView.contentSize.height)
            if abs(textView.frame.height - documentHeight) > 0.5 {
                textView.frame.size.height = documentHeight
            }

            guard lastReportedHeight.map({ abs($0 - normalizedHeight) > 0.5 }) ?? true else { return }
            lastReportedHeight = normalizedHeight
            onHeightChange(normalizedHeight)
        }
    }
}

final class AIConversationNSTextView: NSTextView {
    var onCommandReturn: (() -> Void)?
    var shouldFocusWhenAttached = true
    private var pendingFocusGeneration = 0

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        requestFocusAndShowInsertionPoint()
    }

    fileprivate func revealCaret() {
        let selection = selectedRange()
        if selection.length == 0 {
            scrollRangeToVisible(selection)
        }
    }

    func requestFocusAndShowInsertionPoint() {
        pendingFocusGeneration += 1
        let generation = pendingFocusGeneration
        guard shouldFocusWhenAttached, let window else { return }
        let responder = window.firstResponder

        DispatchQueue.main.async { [weak self, weak window, weak responder] in
            guard let self, let window,
                  self.pendingFocusGeneration == generation,
                  self.shouldFocusWhenAttached,
                  self.window === window,
                  window.firstResponder === responder else { return }
            self.focusAndShowInsertionPoint()
        }
    }

    func focusAndShowInsertionPoint() {
        guard shouldFocusWhenAttached, let window,
              NSApp.modalWindow == nil, window.attachedSheet == nil,
              NSApp.keyWindow == nil || NSApp.keyWindow === window else { return }
        var overlay: NSView = self
        while let parent = overlay.superview {
            if let reader = parent as? VellumPDFView {
                guard reader.canFocusAIFloatingOverlay(overlay) else { return }
                break
            }
            overlay = parent
        }
        guard window.makeFirstResponder(self) else { return }
        scrollRangeToVisible(selectedRange())
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        let commandModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        let shouldSend = isReturn
            && !hasMarkedText()
            && event.modifierFlags.intersection(commandModifiers).isEmpty
            && !event.modifierFlags.contains(.shift)

        guard shouldSend else {
            super.keyDown(with: event)
            return
        }

        onCommandReturn?()
    }
}

private struct AIConversationTranscriptWebView: NSViewRepresentable {
    let messages: [AIConversationMessage]
    let errorMessage: String?
    let thinkingText: String
    let scrollToBottomGeneration: Int
    let onDismiss: () -> Void
    let onContentHeightChange: (CGFloat) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(scrollToBottomGeneration: scrollToBottomGeneration)
    }

    func makeNSView(context: Context) -> AIConversationTranscriptWKWebView {
        let webView = AIConversationTranscriptWKWebView()
        webView.onDismiss = onDismiss
        webView.onContentHeightChange = onContentHeightChange
        webView.render(
            messages: messages,
            errorMessage: errorMessage,
            thinkingText: thinkingText,
            followBottom: true
        )
        return webView
    }

    func updateNSView(_ webView: AIConversationTranscriptWKWebView, context: Context) {
        webView.onDismiss = onDismiss
        webView.onContentHeightChange = onContentHeightChange
        webView.render(
            messages: messages,
            errorMessage: errorMessage,
            thinkingText: thinkingText,
            followBottom: context.coordinator.consumeScrollToBottomRequest(scrollToBottomGeneration)
        )
    }

    static func dismantleNSView(_ webView: AIConversationTranscriptWKWebView, coordinator: Coordinator) {
        webView.detach()
    }

    final class Coordinator {
        private var lastScrollToBottomGeneration: Int

        init(scrollToBottomGeneration: Int) {
            lastScrollToBottomGeneration = scrollToBottomGeneration
        }

        func consumeScrollToBottomRequest(_ generation: Int) -> Bool {
            guard generation != lastScrollToBottomGeneration else { return false }
            lastScrollToBottomGeneration = generation
            return true
        }
    }
}

final class AIConversationTranscriptWKWebView: WKWebView, WKNavigationDelegate, WKScriptMessageHandler {
    var onDismiss: (() -> Void)?
    var onContentHeightChange: ((CGFloat) -> Void)?
    private var pendingPayload: Payload?
    private var pendingFollowBottom = false
    private var didLoadDocument = false
    private var isRendering = false
    private var lastRenderedPayload: Payload?

    private struct Payload: Equatable {
        let messages: [AIConversationMessage]
        let errorMessage: String?
        let thinkingText: String

        func arguments(after previous: Payload?) -> [String: Any] {
            var payload: [String: Any] = ["thinkingText": thinkingText]
            if let previous, let last = messages.last, last.role == .assistant,
               previous.messages.last?.id == last.id, previous.thinkingText == thinkingText,
               errorMessage == nil, previous.errorMessage == nil,
               messages.dropLast().elementsEqual(previous.messages.dropLast()) {
                payload["lastAssistant"] = last.content
            } else {
                payload["messages"] = messages.map { ["role": $0.role.rawValue, "content": $0.content] }
                if let errorMessage { payload["errorMessage"] = errorMessage }
            }
            return payload
        }
    }

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        super.init(frame: .zero, configuration: configuration)
        navigationDelegate = self
        configuration.userContentController.add(WeakScriptMessageHandler(self), name: "vellumConversation")
        setValue(false, forKey: "drawsBackground")
        loadHTMLString(AIConversationTranscriptHTML.document, baseURL: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              event.keyCode == 53 || event.charactersIgnoringModifiers == "\u{1b}" else {
            super.keyDown(with: event)
            return
        }

        onDismiss?()
    }

    fileprivate func detach() {
        didLoadDocument = false
        pendingPayload = nil
        lastRenderedPayload = nil
        onDismiss = nil
        onContentHeightChange = nil
        navigationDelegate = nil
        configuration.userContentController.removeScriptMessageHandler(forName: "vellumConversation")
        stopLoading()
    }

    func render(
        messages: [AIConversationMessage],
        errorMessage: String?,
        thinkingText: String,
        followBottom: Bool
    ) {
        pendingPayload = Payload(messages: messages, errorMessage: errorMessage, thinkingText: thinkingText)
        pendingFollowBottom = pendingFollowBottom || followBottom
        renderPendingPayload()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        didLoadDocument = true
        pendingPayload = pendingPayload ?? lastRenderedPayload
        lastRenderedPayload = nil
        renderPendingPayload()
    }

    // WebKit can lag behind a stream. Keep one evaluation and only the latest
    // waiting payload, delaying bridge conversion until it can actually be used.
    private func renderPendingPayload() {
        guard didLoadDocument, !isRendering, let payload = pendingPayload else { return }
        pendingPayload = nil
        let followBottom = pendingFollowBottom
        pendingFollowBottom = false
        let script: String
        let arguments: [String: Any]
        if payload == lastRenderedPayload {
            guard followBottom else { return }
            script = "window.vellumScrollConversationToBottom(); return null;"
            arguments = [:]
        } else {
            script = "window.vellumSetConversation(payload, followBottom); return null;"
            arguments = ["payload": payload.arguments(after: lastRenderedPayload), "followBottom": followBottom]
            lastRenderedPayload = payload
        }

        isRendering = true
        callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page) { [weak self] result in
            guard let self else { return }
            isRendering = false
            if case .failure = result { lastRenderedPayload = nil }
            renderPendingPayload()
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        AIWebLinkNavigationPolicy.decide(for: navigationAction, decisionHandler: decisionHandler)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "vellumConversation",
              let payload = message.body as? [String: Any],
              let command = payload["command"] as? String,
              command == "contentHeight",
              let height = payload["height"] as? NSNumber else { return }
        onContentHeightChange?(CGFloat(truncating: height))
    }
}

private struct AIConversationSendButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? VellumColors.backgroundDeepColor : VellumColors.mutedColor)
            .background(
                isEnabled
                    ? VellumColors.foregroundColor.opacity(configuration.isPressed ? 0.82 : 1)
                    : VellumColors.panelElevatedColor,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
    }
}
