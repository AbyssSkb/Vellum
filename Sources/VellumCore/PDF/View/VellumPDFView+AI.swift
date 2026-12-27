@preconcurrency import AppKit
import PDFKit
import SwiftUI

extension AnnotationController {
    func explanationAnnotations(matching explanation: String, on page: PDFPage) -> [PDFAnnotation] {
        page.annotations.filter { annotation in
            annotation.type == "Highlight"
                && AIExplanationAnnotation.answer(in: annotation) == explanation
        }
    }
}

extension VellumPDFView {
    func updateHoveredAIExplanation(for event: NSEvent) {
        guard overlays.prepareForAIHover(in: self) else { return }

        let point = convert(event.locationInWindow, from: nil)
        guard let annotation = aiExplanationAnnotation(at: point),
              let explanation = AIExplanationAnnotation.answer(in: annotation) else {
            if let suppressedHoverAnnotation = overlays.aiInteraction.suppressedHoverAnnotation,
               let suppressedHoverText = overlays.aiInteraction.suppressedHoverText,
               isPoint(point, insideExplanationGroupFor: suppressedHoverAnnotation, explanation: suppressedHoverText) {
                endAIInteraction()
                return
            }

            if let hoveredAnnotation = overlays.aiInteraction.hoveredAnnotation,
               let hoveredText = overlays.aiInteraction.hoveredText,
               isPoint(point, insideExplanationGroupFor: hoveredAnnotation, explanation: hoveredText) {
                cancelPendingHoverPopoverHide()
                return
            }

            clearSuppressedHoverExplanation()
            scheduleHoverPopoverHide()
            return
        }
        let hoverKey = hoverExplanationKey(for: annotation, explanation: explanation)

        if overlays.aiInteraction.suppressedHoverKey == hoverKey {
            endAIInteraction()
            return
        }
        clearSuppressedHoverExplanation()

        cancelPendingHoverPopoverHide()

        if overlays.aiInteraction.hoveredKey == hoverKey,
           overlays.aiInteraction.hoveredText == explanation,
           overlays.aiInteraction.explanationOverlay?.superview != nil {
            overlays.aiInteraction.hoveredAnnotation = annotation
            return
        }

        showAIExplanationPopover(explanation, annotation: annotation, hoverKey: hoverKey)
    }

    func aiExplanationAnnotation(at pointInView: NSPoint) -> PDFAnnotation? {
        guard let page = page(for: pointInView, nearest: false) else { return nil }

        let pointOnPage = convert(pointInView, to: page)
        return page.annotations.reversed().first { annotation in
            annotation.type == "Highlight"
                && AIExplanationAnnotation.answer(in: annotation) != nil
                && HighlightGeometry.regions(for: annotation).contains { region in
                    region.insetBy(dx: -2, dy: -2).contains(pointOnPage)
                }
        }
    }

    func showAIExplanationPopover(
        _ explanation: String,
        annotation: PDFAnnotation,
        hoverKey: String
    ) {
        let model = AIExplanationPopoverModel(
            title: AppUILanguage.saved().text(.aiSavedExplanation),
            text: explanation,
            initialHeight: AIExplanationPopoverMetrics.estimatedHoverHeight(for: explanation),
            pronunciationSpeechText: pronunciationSpeechText(for: annotation, explanation: explanation)
        )
        showPopover(
            model: model,
            kind: .hover
        )
        clearSuppressedHoverExplanation()
        overlays.aiInteraction.hoveredAnnotation = annotation
        overlays.aiInteraction.hoveredText = explanation
        overlays.aiInteraction.hoveredKey = hoverKey
    }

    func showStreamingAIExplanationPopover(
        title: String,
        pronunciationSpeechText: String?
    ) -> AIExplanationPopoverModel {
        let model = AIExplanationPopoverModel(
            title: title,
            isStreaming: true,
            initialHeight: AIExplanationPopoverMetrics.streamingMinimumHeight,
            pronunciationSpeechText: pronunciationSpeechText
        )
        showPopover(model: model, kind: .streaming)
        clearSuppressedHoverExplanation()
        overlays.aiInteraction.hoveredAnnotation = nil
        overlays.aiInteraction.hoveredText = nil
        overlays.aiInteraction.hoveredKey = nil
        return model
    }

    func showPopover(
        model: AIExplanationPopoverModel,
        kind: AIExplanationPopoverKind
    ) {
        guard overlays.prepareForAI(in: self) else { return }
        showAIExplanationOverlay(model: model, kind: kind)
    }

    private func showAIExplanationOverlay(
        model: AIExplanationPopoverModel,
        kind: AIExplanationPopoverKind
    ) {
        let expectedResponder = window?.firstResponder
        let overlay = showAIFloatingOverlay(
            rootView: AIExplanationPopoverView(
                model: model,
                kind: kind,
                onDismiss: { [weak self, weak model] in
                    guard let self, let model, self.overlays.aiInteraction.activeExplanationModel === model else { return }
                    switch kind {
                    case .hover:
                        self.dismissHoverAIExplanation(suppressCurrent: true)
                    case .message, .streaming:
                        self.dismissAIInteractionAndReturnToReader()
                    }
                },
                onHighlight: { [weak self, weak model] in
                    guard let self, let model, self.overlays.aiInteraction.activeExplanationModel === model else { return }
                    self.highlightActiveAISelection()
                },
                onCycleColor: { [weak self, weak model] in
                    guard let self, let model, self.overlays.aiInteraction.activeExplanationModel === model else { return }
                    self.appState?.cycleHighlightColor(preserveFocus: true)
                },
                onContentHeightChange: { [weak self, model, kind] contentHeight in
                    guard kind.allowsDynamicHeight else { return }

                    switch kind {
                    case .streaming:
                        self?.scheduleStreamingPopoverHeightUpdate(model: model, contentHeight: contentHeight)
                    case .message:
                        self?.applyPopoverHeight(model: model, contentHeight: contentHeight, scrollToBottom: false)
                    case .hover:
                        self?.applyPopoverHeight(
                            model: model,
                            contentHeight: contentHeight,
                            minimumHeight: AIExplanationPopoverMetrics.hoverMinimumHeight,
                            scrollToBottom: false
                        )
                    }
                },
                onWebViewReady: { [weak self, weak expectedResponder, model, kind] webView in
                    DispatchQueue.main.async { [weak self, weak webView] in
                        guard let self, let webView,
                              self.overlays.aiInteraction.activeExplanationModel === model,
                              let overlay = self.overlays.aiInteraction.explanationOverlay,
                              overlay.superview === self, webView.isDescendant(of: overlay) else { return }
                        self.overlays.aiInteraction.activeWebView = webView
                    }
                    webView.onInitialFocus = { [weak self, weak webView, weak expectedResponder] in
                        guard let self, let webView, kind.shouldFocusWebView,
                              self.overlays.aiInteraction.activeExplanationModel === model,
                              let overlay = self.overlays.aiInteraction.explanationOverlay,
                              webView.isDescendant(of: overlay),
                              self.canFocusAIFloatingOverlay(overlay),
                              self.window?.firstResponder === expectedResponder
                                || self.window?.firstResponder === overlay
                                || (self.window?.firstResponder as? NSView)?.isDescendant(of: overlay) == true else { return false }
                        self.overlays.aiInteraction.activeWebView = webView
                        return self.window?.makeFirstResponder(webView) == true
                    }
                }
            ),
            size: model.preferredSize,
            focusWhenReady: kind.shouldFocusWebView
        )
        overlays.aiInteraction.explanationOverlay = overlay
        overlays.aiInteraction.activeExplanationModel = model
        installAIFloatingOverlayDismissMonitor()
        installAIFloatingOverlayActivationObserver()
    }

    func showAIConversationPopover(
        model: AIConversationPopoverModel
    ) {
        guard overlays.prepareForAI(in: self) else { return }
        showAIConversationOverlay(model: model)
    }

    private func showAIConversationOverlay(model: AIConversationPopoverModel) {
        weak var overlay: NSView?

        let createdOverlay = showAIFloatingOverlay(
            rootView: AIConversationPopoverView(
                model: model,
                onDismiss: { [weak self, weak model] in
                    guard let self, let model, self.overlays.aiInteraction.activeConversationModel === model else { return }
                    self.dismissAIInteractionAndReturnToReader()
                },
                onSend: { [weak self, weak model] prompt in
                    self?.sendAIConversationMessage(prompt, model: model) ?? false
                },
                onPreferredSizeChange: { [weak self] size in
                    guard let self, let overlay else { return }
                    self.resizeAIFloatingOverlay(overlay, size: size)
                }
            ),
            size: model.preferredSize,
            focusWhenReady: true
        )
        overlay = createdOverlay

        overlays.aiInteraction.conversationOverlay = createdOverlay
        overlays.aiInteraction.activeConversationModel = model
        installAIFloatingOverlayDismissMonitor()
        installAIFloatingOverlayActivationObserver()
    }

    private func installAIFloatingOverlayDismissMonitor() {
        if let floatingOverlayDismissMonitor = overlays.aiInteraction.floatingOverlayDismissMonitor {
            NSEvent.removeMonitor(floatingOverlayDismissMonitor)
        }

        overlays.aiInteraction.floatingOverlayDismissMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self, event.window === self.window,
                  self.appState == nil || self.appState?.activeReaderController === self else { return event }
            guard self.overlays.aiInteraction.explanationOverlay?.superview != nil
                || self.overlays.aiInteraction.conversationOverlay?.superview != nil else {
                return event
            }

            if self.eventIsInsideActiveAIFloatingOverlay(event) {
                return event
            }

            self.dismissAIInteractionAndReturnToReader()
            return event
        }
    }

    private func installAIFloatingOverlayActivationObserver() {
        guard overlays.aiInteraction.floatingOverlayLifecycleObservers.isEmpty else { return }

        overlays.aiInteraction.floatingOverlayLifecycleObservers = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.willResignActiveNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification
        ].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    if name == NSApplication.didBecomeActiveNotification || name == NSWindow.didBecomeKeyNotification {
                        self?.restoreAIFloatingOverlayPresentation()
                    } else {
                        self?.stopAIContinuousScroll()
                    }
                }
            }
        }
    }

    private func eventIsInsideActiveAIFloatingOverlay(_ event: NSEvent) -> Bool {
        guard event.window === window else { return false }
        let pointInView = convert(event.locationInWindow, from: nil)
        if let explanationOverlay = overlays.aiInteraction.explanationOverlay,
           explanationOverlay.superview != nil,
           explanationOverlay.frame.insetBy(dx: -3, dy: -3).contains(pointInView) {
            return true
        }

        if let conversationOverlay = overlays.aiInteraction.conversationOverlay,
           conversationOverlay.superview != nil,
           conversationOverlay.frame.insetBy(dx: -3, dy: -3).contains(pointInView) {
            return true
        }

        return false
    }

    private func showAIFloatingOverlay<Content: View>(
        rootView: Content,
        size: NSSize,
        focusWhenReady: Bool
    ) -> NSView {
        let hostingView = NSHostingView(rootView: AppLanguageObservedView(content: rootView))
        hostingView.translatesAutoresizingMaskIntoConstraints = true

        let overlay = AIFloatingOverlayContainerView(contentView: hostingView)
        overlay.frame = floatingOverlayFrame(for: size)
        addSubview(overlay)
        selectionEndpointOverlay?.isHidden = true

        if focusWhenReady {
            let expectedResponder = window?.firstResponder
            DispatchQueue.main.async { [weak self, weak overlay, weak expectedResponder] in
                guard let self, let overlay, self.canFocusAIFloatingOverlay(overlay),
                      self.window?.firstResponder === expectedResponder else { return }
                self.focusAIFloatingOverlay(overlay)
            }
        }

        return overlay
    }

    private func resizeAIFloatingOverlay(_ overlay: NSView, size: NSSize) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            context.allowsImplicitAnimation = false
            overlay.frame = floatingOverlayFrame(for: size)
        }
    }

    func updateAIFloatingOverlayFrames() {
        if let explanationOverlay = overlays.aiInteraction.explanationOverlay,
           let activeExplanationModel = overlays.aiInteraction.activeExplanationModel {
            explanationOverlay.frame = AIFloatingOverlayLayout.frame(
                in: visibleRect,
                size: activeExplanationModel.preferredSize,
                backingScale: backingScale
            )
        }

        if let conversationOverlay = overlays.aiInteraction.conversationOverlay,
           let activeConversationModel = overlays.aiInteraction.activeConversationModel {
            conversationOverlay.frame = AIFloatingOverlayLayout.frame(
                in: visibleRect,
                size: activeConversationModel.preferredSize,
                backingScale: backingScale
            )
        }
    }

    func restoreAIFloatingOverlayPresentation() {
        guard isAIInteractionActive,
              window?.isVisible == true else {
            return
        }

        if let explanationOverlay = overlays.aiInteraction.explanationOverlay,
           let activeExplanationModel = overlays.aiInteraction.activeExplanationModel,
           canFocusAIFloatingOverlay(explanationOverlay) {
            resizeAIFloatingOverlay(explanationOverlay, size: activeExplanationModel.preferredSize)
            if let responder = window?.firstResponder as? NSView,
               responder === explanationOverlay || responder.isDescendant(of: explanationOverlay) {
                overlays.aiInteraction.activeWebView?.requestInitialFocus()
            }
        }

        if let conversationOverlay = overlays.aiInteraction.conversationOverlay,
           let activeConversationModel = overlays.aiInteraction.activeConversationModel,
           canFocusAIFloatingOverlay(conversationOverlay) {
            resizeAIFloatingOverlay(conversationOverlay, size: activeConversationModel.preferredSize)
        }
    }

    func canFocusAIFloatingOverlay(_ overlay: NSView) -> Bool {
        guard overlay.superview === self, let window, overlay.window === window,
              overlay === overlays.aiInteraction.explanationOverlay || overlay === overlays.aiInteraction.conversationOverlay,
              appState?.canFocusReaderContent != false,
              appState == nil || appState?.activeReaderController === self,
              NSApp.modalWindow == nil, window.attachedSheet == nil,
              NSApp.keyWindow == nil || window.isKeyWindow else { return false }
        return true
    }

    private func focusAIFloatingOverlay(_ overlay: NSView) {
        guard canFocusAIFloatingOverlay(overlay) else { return }
        if let textView = firstTextView(in: overlay) {
            window?.makeFirstResponder(textView)
            textView.setSelectedRange(NSRange(location: textView.string.utf16.count, length: 0))
            textView.scrollRangeToVisible(textView.selectedRange())
            textView.needsDisplay = true
            return
        }

        window?.makeFirstResponder(overlay)
    }

    private func firstTextView(in view: NSView?) -> NSTextView? {
        guard let view else { return nil }
        if let textView = view as? NSTextView {
            return textView
        }

        for subview in view.subviews {
            if let textView = firstTextView(in: subview) {
                return textView
            }
        }

        return nil
    }

    func scheduleStreamingPopoverHeightUpdate(model: AIExplanationPopoverModel, contentHeight: CGFloat) {
        guard overlays.aiInteraction.activeExplanationModel === model else { return }
        overlays.aiInteraction.pendingPopoverContentHeight = contentHeight

        guard overlays.aiInteraction.popoverHeightUpdateWorkItem == nil else { return }

        let workItem = DispatchWorkItem { [weak self, model] in
            guard let self, self.overlays.aiInteraction.activeExplanationModel === model else { return }

            let latestHeight = self.overlays.aiInteraction.pendingPopoverContentHeight ?? contentHeight
            self.overlays.aiInteraction.pendingPopoverContentHeight = nil
            self.overlays.aiInteraction.popoverHeightUpdateWorkItem = nil
            self.applyPopoverHeight(
                model: model,
                contentHeight: latestHeight,
                minimumHeight: AIExplanationPopoverMetrics.streamingMinimumHeight,
                scrollToBottom: true
            )
        }
        overlays.aiInteraction.popoverHeightUpdateWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.045, execute: workItem)
    }

    func applyPopoverHeight(
        model: AIExplanationPopoverModel,
        contentHeight: CGFloat,
        minimumHeight: CGFloat = AIExplanationPopoverMetrics.minimumHeight,
        scrollToBottom: Bool
    ) {
        guard overlays.aiInteraction.activeExplanationModel === model else { return }

        if model.updateContentHeight(contentHeight, minimumHeight: minimumHeight) {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                context.allowsImplicitAnimation = false
                if let explanationOverlay = overlays.aiInteraction.explanationOverlay {
                    explanationOverlay.frame = floatingOverlayFrame(for: model.preferredSize)
                }
            }
        }

        if scrollToBottom, let webView = overlays.aiInteraction.activeWebView {
            let shouldStickToBottom = ceil(contentHeight) > model.maximumHeight + 1
            let alignScroll = { [weak webView] in
                if shouldStickToBottom {
                    webView?.scrollToBottom()
                } else {
                    webView?.scrollToTop()
                }
            }

            alignScroll()
            DispatchQueue.main.async {
                alignScroll()
            }
        }
    }

    func dismissHoverAIExplanation(suppressCurrent: Bool) {
        if suppressCurrent, let hoveredKey = overlays.aiInteraction.hoveredKey {
            overlays.aiInteraction.suppressedHoverKey = hoveredKey
            overlays.aiInteraction.suppressedHoverAnnotation = overlays.aiInteraction.hoveredAnnotation
            overlays.aiInteraction.suppressedHoverText = overlays.aiInteraction.hoveredText
        }
        endAIInteraction()
        focus()
    }

    func clearSuppressedHoverExplanation() {
        overlays.aiInteraction.clearSuppressedHover()
    }

    func pronunciationSpeechText(for annotation: PDFAnnotation, explanation: String) -> String? {
        guard let page = annotation.page else { return nil }

        let annotations = self.annotations.explanationAnnotations(matching: explanation, on: page)
        let sourceAnnotations = annotations.isEmpty ? [annotation] : annotations
        let text = sourceAnnotations
            .sorted { lhs, rhs in
                if abs(lhs.bounds.midY - rhs.bounds.midY) > 2 {
                    return lhs.bounds.midY > rhs.bounds.midY
                }
                return lhs.bounds.minX < rhs.bounds.minX
            }
            .compactMap { sourceAnnotation in
                sourceAnnotation.page?
                    .selection(for: sourceAnnotation.bounds.insetBy(dx: -1, dy: -1))?
                    .string?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
            }
            .joined(separator: " ")

        return AIExplanationPronunciationSpeech.normalizedSelectionText(text)
    }

    func hoverExplanationKey(for annotation: PDFAnnotation, explanation: String) -> String {
        let pageIndex: Int
        if let page = annotation.page, let document {
            let index = document.index(for: page)
            pageIndex = index == NSNotFound ? -1 : index
        } else {
            pageIndex = -1
        }

        return "\(pageIndex):\(explanation)"
    }

    func scheduleHoverPopoverHide() {
        guard overlays.aiInteraction.hoveredAnnotation != nil else { return }

        overlays.aiInteraction.hoverPopoverHideWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.hideHoverPopoverIfNeeded()
        }
        overlays.aiInteraction.hoverPopoverHideWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: workItem)
    }

    func hideHoverPopoverIfNeeded() {
        guard let hoveredKey = overlays.aiInteraction.hoveredKey else { return }

        if mouseIsHoveringExplanationGroup(hoveredKey)
            || mouseIsInsideExplanationPopover() {
            scheduleHoverPopoverHide()
            return
        }

        endAIInteraction()
    }

    func cancelPendingHoverPopoverHide() {
        overlays.aiInteraction.hoverPopoverHideWorkItem?.cancel()
        overlays.aiInteraction.hoverPopoverHideWorkItem = nil
    }

    func mouseIsInsideExplanationPopover() -> Bool {
        if let explanationOverlay = overlays.aiInteraction.explanationOverlay,
           explanationOverlay.superview != nil,
           let point = currentMousePointInView() {
            return explanationOverlay.frame.insetBy(dx: -3, dy: -3).contains(point)
        }

        return false
    }

    func mouseIsHoveringExplanationGroup(_ hoverKey: String) -> Bool {
        guard let point = currentMousePointInView(),
              bounds.insetBy(dx: -4, dy: -4).contains(point) else { return false }

        if let annotation = aiExplanationAnnotation(at: point),
           let explanation = AIExplanationAnnotation.answer(in: annotation) {
            return hoverExplanationKey(for: annotation, explanation: explanation) == hoverKey
        }

        guard let hoveredAnnotation = overlays.aiInteraction.hoveredAnnotation,
              let hoveredText = overlays.aiInteraction.hoveredText,
              overlays.aiInteraction.hoveredKey == hoverKey else { return false }

        return isPoint(point, insideExplanationGroupFor: hoveredAnnotation, explanation: hoveredText)
    }

    func isPoint(
        _ pointInView: NSPoint,
        insideExplanationGroupFor referenceAnnotation: PDFAnnotation,
        explanation: String
    ) -> Bool {
        guard let page = referenceAnnotation.page else { return false }

        let annotations = self.annotations.explanationAnnotations(matching: explanation, on: page)
        let sourceAnnotations = annotations.isEmpty ? [referenceAnnotation] : annotations
        let regions = sourceAnnotations.flatMap(HighlightGeometry.regions)

        guard let groupBounds = AIExplanationGeometry.groupBounds(for: regions) else { return false }
        let pointOnPage = convert(pointInView, to: page)
        return AIExplanationGeometry.hoverContains(pointOnPage, in: groupBounds)
    }

    func currentMousePointInView() -> NSPoint? {
        guard let window else { return nil }

        let pointInWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        return convert(pointInWindow, from: nil)
    }

    func handleAIKeyEvent(_ event: NSEvent) -> Bool {
        guard isAIInteractionActive else { return false }
        if event.type == .keyUp,
           event.keyCode == overlays.aiInteraction.continuousScrollKeyCode {
            stopAIContinuousScroll()
            return true
        }
        if let editor = window?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        guard let key = event.charactersIgnoringModifiers?.lowercased(), !key.isEmpty else { return false }

        if overlays.aiInteraction.activeConversationModel != nil {
            if key == "\u{1b}", event.type == .keyDown {
                dismissAIInteractionAndReturnToReader()
                return true
            }
            return false
        }

        switch AIKeyEventRouter.action(
            key: key,
            eventType: event.type,
            hasHoveredExplanation: overlays.aiInteraction.hoveredKey != nil,
            continuousScrollKey: overlays.aiInteraction.continuousScrollKey
        ) {
        case .none:
            return false
        case .dismissHover:
            dismissHoverAIExplanation(suppressCurrent: true)
            return true
        case .startContinuousScroll(let directionKey):
            startAIContinuousScroll(directionKey, keyCode: event.keyCode)
            return true
        case .stopContinuousScroll:
            stopAIContinuousScroll()
            return true
        case .forwardToWebView(let key):
            if overlays.aiInteraction.activeWebView?.handleKey(key) == true {
                return true
            }
            switch key {
            case "\u{1b}":
                dismissAIInteractionAndReturnToReader()
            case "m":
                highlightActiveAISelection()
            case "c":
                appState?.cycleHighlightColor(preserveFocus: true)
            default:
                break
            }
            return true
        case .consume:
            return true
        }
    }

    func startAIContinuousScroll(_ key: String, keyCode: UInt16) {
        overlays.aiInteraction.continuousScrollKeyCode = keyCode
        overlays.aiInteraction.continuousScrollKey = key
        overlays.aiInteraction.activeWebView?.startContinuousScroll(direction: key == "j" ? 1 : -1)
    }

    func stopAIContinuousScroll() {
        overlays.aiInteraction.continuousScrollKey = nil
        overlays.aiInteraction.continuousScrollKeyCode = nil
        overlays.aiInteraction.activeWebView?.stopContinuousScroll()
    }

    func dismissAIInteractionAndReturnToReader() {
        let origin = overlays.aiOrigin
        endAIInteraction()
        ReaderFocusBookmark.returnFromOverlay(origin, to: self)
    }

    func aiExplanationHistoryItems() -> [AIExplanationHistoryItem] {
        guard let document else { return [] }

        var items: [AIExplanationHistoryItem] = []
        var seen = Set<String>()

        for pageIndex in 0..<document.pageCount {
            guard let page = document.page(at: pageIndex) else { continue }

            for annotation in page.annotations where annotation.type == "Highlight" {
                guard let explanation = AIExplanationAnnotation.answer(in: annotation) else { continue }

                let groupID = HighlightAnnotationMetadata.groupID(for: annotation)
                let key = groupID ?? "\(pageIndex):\(annotation.bounds.integral.debugDescription):\(explanation)"
                guard seen.insert(key).inserted else { continue }

                let selectedText = page.selection(for: annotation.bounds)?.string?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .nilIfEmpty
                    ?? explanation.aiPopoverTitle

                items.append(
                    AIExplanationHistoryItem(
                        id: UUID(),
                        selectedText: selectedText,
                        explanation: explanation,
                        fileName: document.documentURL?.lastPathComponent ?? AppUILanguage.saved().text(.untitled),
                        documentKey: document.documentURL?.standardizedFileURL.path,
                        pageNumbers: [pageIndex + 1],
                        updatedAt: annotation.modificationDate ?? Date.distantPast
                    )
                )
            }
        }

        return items.sorted { $0.updatedAt > $1.updatedAt }
    }

    func restoreAIExplanation(_ item: AIExplanationHistoryItem) {
        let model = AIExplanationPopoverModel(
            title: item.selectedText.aiPopoverTitle,
            text: item.explanation,
            initialHeight: AIExplanationPopoverMetrics.estimatedHeight(for: item.explanation),
            pronunciationSpeechText: item.selectedText
        )
        showPopover(model: model, kind: .message)
    }

    func restoreAIConversation(_ item: AIConversationHistoryItem) {
        let model = AIConversationPopoverModel(context: item.context, historyID: item.id)
        model.messages = item.messages
        model.refreshPreferredHeight()
        showAIConversationPopover(model: model)
    }

    var backingScale: CGFloat {
        window?.backingScaleFactor
            ?? window?.screen?.backingScaleFactor
            ?? NSScreen.main?.backingScaleFactor
            ?? 2
    }

    private func floatingOverlayFrame(for size: NSSize) -> NSRect {
        AIFloatingOverlayLayout.frame(in: visibleRect, size: size, backingScale: backingScale)
    }

    func viewRect(for pageRect: NSRect, on page: PDFPage) -> NSRect? {
        HighlightGeometry.rect(containing: [
            convert(NSPoint(x: pageRect.minX, y: pageRect.minY), from: page),
            convert(NSPoint(x: pageRect.maxX, y: pageRect.minY), from: page),
            convert(NSPoint(x: pageRect.minX, y: pageRect.maxY), from: page),
            convert(NSPoint(x: pageRect.maxX, y: pageRect.maxY), from: page)
        ])
    }
}

enum AIFloatingOverlayLayout {
    static func frame(in visibleRect: NSRect, size: NSSize, backingScale: CGFloat) -> NSRect {
        let topInset: CGFloat = 76
        let minimumInset: CGFloat = 18
        let origin = NSPoint(
            x: visibleRect.midX - size.width / 2,
            y: max(visibleRect.minY + minimumInset, visibleRect.maxY - topInset - size.height)
        )
        return pixelAligned(NSRect(origin: origin, size: size), backingScale: backingScale)
    }

    private static func pixelAligned(_ rect: NSRect, backingScale: CGFloat) -> NSRect {
        guard backingScale > 0 else { return rect.integral }

        func align(_ value: CGFloat) -> CGFloat {
            (value * backingScale).rounded() / backingScale
        }

        return NSRect(
            x: align(rect.origin.x),
            y: align(rect.origin.y),
            width: max(1 / backingScale, align(rect.size.width)),
            height: max(1 / backingScale, align(rect.size.height))
        )
    }
}

final class AIFloatingOverlayContainerView: NSView {
    private let contentView: NSView

    init(contentView: NSView) {
        self.contentView = contentView
        super.init(frame: .zero)

        wantsLayer = true
        canDrawSubviewsIntoLayer = false
        layer?.masksToBounds = false
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.24
        layer?.shadowRadius = 22
        layer?.shadowOffset = NSSize(width: 0, height: -8)

        contentView.translatesAutoresizingMaskIntoConstraints = true
        contentView.frame = bounds
        contentView.autoresizingMask = [.width, .height]
        addSubview(contentView)
    }

    override var acceptsFirstResponder: Bool { true }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()
        contentView.frame = bounds
        updateShadowPath()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateShadowPath()
    }

    private func updateShadowPath() {
        layer?.shadowPath = CGPath(
            roundedRect: bounds,
            cornerWidth: 8,
            cornerHeight: 8,
            transform: nil
        )
    }
}
