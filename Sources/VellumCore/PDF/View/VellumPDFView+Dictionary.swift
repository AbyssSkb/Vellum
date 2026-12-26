@preconcurrency import AppKit
import PDFKit

extension VellumPDFView {
    var isDictionaryInteractionActive: Bool {
        dictionaryOverlay?.superview != nil
    }

    var dictionaryPopover: DictionaryPopoverView? { dictionaryTrail?.current as? DictionaryPopoverView }
    var dictionaryResults: DictionaryResultsView? { dictionaryTrail?.current as? DictionaryResultsView }

    func vimLookupDictionary() {
        guard appState == nil || appState?.activeReaderController === self else { return }
        let locations = AppPreferences.dictionaryLocations()
        guard !locations.isEmpty else {
            cancelWordJump()
            dismissDictionaryPopover(restoreFocus: false)
            clearTextSelectionForVimNavigation()
            showNotification(AppUILanguage.saved().text(.dictionaryUnavailable), kind: .warning)
            return
        }
        let text = AISelectedTextNormalizer.normalized(currentSelection?.string ?? "")
        guard !text.isEmpty else {
            if wordJumpController == nil { wordJumpController = PDFWordJumpController(pdfView: self) }
            wordJumpController?.begin(mode: .lookupWord)
            updateSelectionEndpointOverlay()
            return
        }
        guard let window else { return }

        cancelWordJump()
        cancelLinkPreview()
        stopScrollAnimation()
        stopZoomState()
        endAIInteraction()

        dictionaryAccessTask?.cancel()
        dictionaryAccessCompletion = nil
        if let dictionaryTrail, dictionaryResults?.locations == locations ||
            (locations.count == 1 && dictionaryPopover?.location == locations.first) {
            dictionaryTrail.lookup(text)
            return
        }
        if dictionaryTrail != nil { dismissDictionaryPopover(restoreFocus: false) }

        let document = document
        installDictionaryLifecycleObservers(observeFocus: false)
        dictionaryAccessTask = Task { [weak self, weak window] in
            for location in locations {
                guard !Task.isCancelled else { return }
                await DictionaryStore.shared.requestAccess(at: location)
            }
            guard !Task.isCancelled, let self else { return }
            self.dictionaryAccessTask = nil
            self.dictionaryAccessCompletion = { [weak self, weak window] in
                guard let self else { return }
                guard let window, self.window === window, self.document === document,
                      self.appState == nil || self.appState?.activeReaderController === self,
                      AppPreferences.dictionaryLocations() == locations,
                      AISelectedTextNormalizer.normalized(self.currentSelection?.string ?? "") == text,
                      window.isVisible, !window.isMiniaturized, window.attachedSheet == nil else {
                    self.dismissDictionaryPopover(restoreFocus: false)
                    return
                }
                // Consent can finish before AppKit restores the reader's key window.
                guard NSApp.isActive, window.isKeyWindow else { return }
                self.dictionaryAccessCompletion = nil
                self.presentDictionaryLookup(text)
            }
            self.dictionaryAccessCompletion?()
        }
    }

    private func presentDictionaryLookup(_ text: String) {
        guard let window else { return }
        let trail: DictionaryLookupTrail
        if AppPreferences.dictionaryLocations().count > 1 {
            trail = DictionaryLookupTrail(page: DictionaryResultsView()) { DictionaryResultsView() }
        } else {
            let reusable = DictionaryPopoverView.reusable
            let page = reusable?.location == AppPreferences.dictionaryLocation() ? reusable : nil
            DictionaryPopoverView.reusable = nil
            trail = DictionaryLookupTrail(page: page ?? DictionaryPopoverView()) { DictionaryPopoverView() }
        }
        trail.onDismiss = { [weak self] in self?.dismissDictionaryPopover() }
        trail.onFailure = { [weak self, weak trail] message, retainedEntry in
            guard let self, self.dictionaryTrail === trail else { return }
            if !retainedEntry {
                self.dismissDictionaryPopover(restoreFocus: false)
                self.clearTextSelectionForVimNavigation()
            }
            self.showNotification(message.text, kind: message.kind)
        }
        trail.onPreferredHeightChange = { [weak self, weak trail] height in
            guard let self, self.dictionaryTrail === trail else { return }
            self.dictionaryPreferredHeight = height
            self.updateDictionaryOverlayFrame()
            self.dictionaryOverlay?.layoutSubtreeIfNeeded()
        }
        trail.onLoadingChange = { [weak self, weak trail] loading in
            guard let self, self.dictionaryTrail === trail else { return }
            if !loading { self.dictionaryOverlay?.layoutSubtreeIfNeeded() }
            // Keep WebKit visible to its renderer while preparing the first painted frame.
            self.dictionaryOverlay?.alphaValue = loading ? 0 : 1
        }
        let overlay = AIFloatingOverlayContainerView(contentView: trail)
        dictionaryTrail = trail
        dictionaryOverlay = overlay
        trail.lookup(text)
        dictionaryPreferredHeight = trail.current.preferredHeight
        updateDictionaryOverlayFrame()
        addSubview(overlay)
        selectionEndpointOverlay?.isHidden = true
        window.makeFirstResponder(overlay)
        installDictionaryDismissMonitor()
        installDictionaryLifecycleObservers()
    }

    func handleDictionaryKeyEvent(_ event: NSEvent) -> Bool {
        guard isDictionaryInteractionActive else { return false }
        let handled = dictionaryTrail?.handleKeyEvent(event) ?? false
        if handled, event.type == .keyDown, event.charactersIgnoringModifiers == "\u{1b}",
           !isDictionaryInteractionActive {
            clearTextSelectionForVimNavigation()
        }
        return handled
    }

    func dismissDictionaryPopover(restoreFocus: Bool = true) {
        dictionaryAccessTask?.cancel()
        dictionaryAccessTask = nil
        dictionaryAccessCompletion = nil
        dictionaryLifecycleObservers.forEach(NotificationCenter.default.removeObserver)
        dictionaryLifecycleObservers = []
        guard let dictionaryTrail else { return }
        dictionaryTrail.stop()
        DictionaryPopoverView.reusable = dictionaryPopover
        self.dictionaryTrail = nil
        if let overlay = dictionaryOverlay, let responder = window?.firstResponder as? NSView,
           responder === overlay || responder.isDescendant(of: overlay) {
            window?.makeFirstResponder(self)
        }
        dictionaryOverlay?.removeFromSuperview()
        dictionaryOverlay = nil
        if let dictionaryDismissMonitor {
            NSEvent.removeMonitor(dictionaryDismissMonitor)
            self.dictionaryDismissMonitor = nil
        }
        updateSelectionEndpointOverlay()
        if restoreFocus { focus() }
    }

    func updateDictionaryOverlayFrame() {
        guard let dictionaryOverlay else { return }
        let size = NSSize(width: min(600, max(1, visibleRect.width - 36)),
                          height: min(dictionaryPreferredHeight, max(1, visibleRect.height - 94)))
        dictionaryOverlay.frame = AIFloatingOverlayLayout.frame(
            in: visibleRect, size: size, backingScale: backingScale
        )
    }

    private func installDictionaryDismissMonitor() {
        dictionaryDismissMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            guard let self, self.isDictionaryInteractionActive,
                  event.window === self.window,
                  self.appState == nil || self.appState?.activeReaderController === self else { return event }
            let point = self.convert(event.locationInWindow, from: nil)
            if self.dictionaryOverlay?.frame.insetBy(dx: -3, dy: -3).contains(point) != true {
                self.dismissDictionaryPopover(restoreFocus: false)
            }
            return event
        }
    }

    private func installDictionaryLifecycleObservers(observeFocus: Bool = true) {
        dictionaryLifecycleObservers.forEach(NotificationCenter.default.removeObserver)
        let names: [Notification.Name] = [NSWindow.willMiniaturizeNotification, NSWindow.willCloseNotification]
            + (observeFocus ? [NSWindow.didResignKeyNotification] : [])
        dictionaryLifecycleObservers = names.map { name in
            NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.dismissDictionaryPopover(restoreFocus: false) }
            }
        }
        guard observeFocus else {
            for name in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification] {
                dictionaryLifecycleObservers.append(NotificationCenter.default.addObserver(
                    forName: name, object: nil, queue: .main
                ) { [weak self] notification in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        if let keyWindow = notification.object as? NSWindow, keyWindow !== self.window {
                            self.dismissDictionaryPopover(restoreFocus: false)
                        } else {
                            self.dictionaryAccessCompletion?()
                        }
                    }
                })
            }
            return
        }
        dictionaryLifecycleObservers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.willResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissDictionaryPopover(restoreFocus: false) }
        })
    }
}
