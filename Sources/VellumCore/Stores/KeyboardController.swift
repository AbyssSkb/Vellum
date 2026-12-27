@preconcurrency import AppKit

@MainActor
protocol KeyboardControllerDelegate: AnyObject {
    var activeReaderController: ReaderController? { get }
    var readerWindow: NSWindow? { get }
    var hasBlockingReaderPresentation: Bool { get }
    func handleVimCommand(_ command: VimCommand)
    func switchReadingFocus()
    func focusReaderContent()
}

extension KeyboardControllerDelegate {
    var hasBlockingReaderPresentation: Bool { false }
    func switchReadingFocus() {}
    func focusReaderContent() { activeReaderController?.focus() }
}

@MainActor
final class KeyboardController {
    weak var delegate: KeyboardControllerDelegate?
    var keyBindings = ReaderKeyBindings() {
        didSet {
            guard oldValue != keyBindings else { return }
            let pressedCode = readerPress?.code
            cancelInput()
            // A held key must not start a different action on the next native repeat.
            if let pressedCode { readerPress = (pressedCode, ReaderKeyBindings.disabled) }
        }
    }

    private let gallery: TabOverviewGesture
    private var context: ReaderInputContext?
    private var labelOrigin: ReaderFocusBookmark?
    private let installsKeyMonitor: Bool
    private let notificationCenter: NotificationCenter
    nonisolated(unsafe) private var keyMonitor: Any?
    private var vimInput = VimInputController()
    private var completedSequenceKeyCode: UInt16?
    private var readerPress: (code: UInt16, mapping: String?)?
    private var cancelledRepeat: UInt16?
    nonisolated(unsafe) private var heldKeyTimer: Timer?
    nonisolated(unsafe) private var lifecycleObservers: [NSObjectProtocol] = []

    init(
        tabPageOverviewDelay: TimeInterval = 0.35,
        installsKeyMonitor: Bool = true,
        notificationCenter: NotificationCenter = .default
    ) {
        gallery = TabOverviewGesture(delay: tabPageOverviewDelay)
        self.installsKeyMonitor = installsKeyMonitor
        self.notificationCenter = notificationCenter
        installLifecycleObservers()
        if installsKeyMonitor {
            installKeyMonitor()
        }
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        heldKeyTimer?.invalidate()
        lifecycleObservers.forEach(notificationCenter.removeObserver)
    }

    // MARK: - Monitor Installation

    private func installKeyMonitor() {
        guard installsKeyMonitor else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { [weak self] event in
            guard let self else { return event }
            return self.routeKeyEvent(event) ? nil : event
        }
    }

    private func installLifecycleObservers() {
        lifecycleObservers = [NSApplication.willResignActiveNotification, NSWindow.didResignKeyNotification].map { name in
            notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.cancelInput()
                }
            }
        }
    }

    // MARK: - Routing

    func routeKeyEvent(_ event: NSEvent) -> Bool {
        let outline = event.window?.firstResponder as? PDFOutlineKeyView
        let handled = routeKeyEvent(event, allowsOutlineGlobalCommands: false)
        if handled { outline?.clearPendingInput() }
        return handled
    }

    func routeOutlineGlobalKeyEvent(_ event: NSEvent) -> Bool {
        routeKeyEvent(event, allowsOutlineGlobalCommands: true)
    }

    private func routeKeyEvent(_ event: NSEvent, allowsOutlineGlobalCommands: Bool) -> Bool {
        guard NSApp?.modalWindow == nil,
              delegate?.hasBlockingReaderPresentation != true,
              let window = event.window,
              window === delegate?.readerWindow,
              window.isVisible,
              window.attachedSheet == nil,
              !(window is NSPanel) else {
            abandonSequence()
            return false
        }
        return handleKeyEvent(event, allowsOutlineGlobalCommands: allowsOutlineGlobalCommands)
    }

    func handleKeyEvent(_ event: NSEvent, allowsOutlineGlobalCommands: Bool = false) -> Bool {
        let reader = delegate?.activeReaderController
        var stack = ReaderInteractionStack(reader: reader, responder: event.window?.firstResponder)
        if hasInputSequence, context?.window !== event.window || context?.matches(delegate, current: stack) != true {
            abandonSequence()
            if event.type == .keyDown, event.isARepeat { return !stack.contains(.nativeInput) }
            stack = ReaderInteractionStack(reader: reader, responder: event.window?.firstResponder)
        }
        if event.type == .keyDown, cancelledRepeat == event.keyCode {
            if event.isARepeat { return !stack.contains(.nativeInput) }
            cancelledRepeat = nil
        }
        var key = event.charactersIgnoringModifiers ?? ""
        let plainTab = key == "\t" && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        if event.type == .keyDown, !hasInputSequence {
            context = ReaderInputContext(window: event.window, delegate: delegate, stack: stack)
        }
        if gallery.inProgress || plainTab { stack.include(.gallery) }
        if vimInput.state.pendingKey != nil || !vimInput.state.numericPrefix.isEmpty { stack.include(.prefix) }
        defer {
            if event.type == .keyUp, readerPress?.code == event.keyCode { readerPress = nil }
            if event.type == .keyUp, cancelledRepeat == event.keyCode { cancelledRepeat = nil }
        }

        for mode in stack {
            switch mode {
            case .nativeInput:
                abandonSequence()
                return false
            case .dictionary, .ai:
                abandonSequence()
                if key == "\u{1b}", event.type == .keyDown, event.isARepeat { return true }
                return mode == .dictionary ? reader?.handleDictionaryKeyEvent(event) == true
                    : reader?.handleAIKeyEvent(event) == true
            case .shortcuts:
                if stack.contains(.reference), PDFReferenceController.focusDirection(for: event) != nil,
                   reader?.handleReferencePreviewKey(event) == true {
                    clearMotion()
                    return true
                }
                if event.type == .keyDown, handleControlJump(event) { return true }
                guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                      key != "\t" || plainTab else { cancelInput(); return false }
                guard !key.isEmpty else { return false }
                if consumesCompletedPress(event) { return true }
                // The outline owns its own prefix. Handling its repeat here
                // would clear that prefix before the outline could ignore it.
                if key == "\u{1b}", event.type == .keyDown, event.isARepeat {
                    return gallery.inProgress || !stack.contains(.outline)
                }
            case .labels:
                if plainTab, event.type == .keyDown {
                    reader?.cancelWordJump()
                    labelOrigin = nil
                    context?.acceptTransition()
                    continue
                }
                if event.type == .keyDown, !event.isARepeat {
                    if key == "\u{1b}" {
                        reader?.cancelWordJump()
                        labelOrigin?.restore(in: event.window, state: delegate as? AppState)
                    } else {
                        _ = reader?.handleWordJumpKey(event)
                    }
                    if reader?.isWordJumpActive != true { labelOrigin = nil }
                    context?.acceptTransition()
                }
                return true
            case .reference:
                if reader?.handleReferencePreviewKey(event) == true {
                    clearMotion()
                    if event.type == .keyDown, !event.isARepeat, ["p", "x", "\u{1b}", "\r", "\n"].contains(key) {
                        completedSequenceKeyCode = event.keyCode
                        context?.acceptTransition()
                    }
                    return true
                }
            case .gallery:
                clearMotion()
                return gallery.handle(key, event: event, delegate: delegate) { [weak self] in
                    guard let self else { return }
                    guard self.context?.matches(self.delegate) == true else { self.abandonSequence(); return }
                    if self.gallery.begin() { self.context?.acceptTransition() }
                }
            case .outline:
                clearMotion()
                return allowsOutlineGlobalCommands && handleOutlineCommand(key, event: event)
            case .bindings:
                if resolveBinding(&key, event: event) { return true }
            case .prefix:
                if key == "\u{1b}", event.type == .keyDown {
                    let materialized = vimInput.state.pendingKey == "v" && reader?.hasSearchTextTarget == true
                    clearMotion()
                    if !materialized { return true }
                }
                if vimInput.state.pendingKey == "vi" || (vimInput.state.pendingKey == "v" && key == "i") {
                    return event.type == .keyUp || handleKeyDown(key, event: event)
                }
            case .dictionaryLookup:
                if key == "\u{1b}" { return reader?.handleDictionaryKeyEvent(event) == true }
            case .selection:
                if handleVisualKey(key, event: event) { return true }
            case .search:
                if key == "\u{1b}" { return event.type == .keyUp || reader?.dismissSearch() == true }
            case .normal:
                switch event.type {
                case .keyDown: return handleKeyDown(key, event: event)
                case .keyUp: return readerPress?.code == event.keyCode && handleKeyUp(key)
                default: return false
                }
            }
        }
        return false
    }

    private func consumesCompletedPress(_ event: NSEvent) -> Bool {
        if completedSequenceKeyCode == event.keyCode {
            if event.type == .keyUp {
                completedSequenceKeyCode = nil
                return true
            }
            if event.isARepeat { return true }
        }
        if event.type == .keyDown, !event.isARepeat { completedSequenceKeyCode = nil }
        return false
    }

    private func handleOutlineCommand(_ key: String, event: NSEvent) -> Bool {
        guard event.type == .keyDown,
              ["o", "O", "T", "Z", "K", "H", "L", "x", "X", "/", "A", "I", "M", "[", "]", "n", "N"].contains(key)
        else { return false }
        return applyVimInputAction(vimInput.handleKeyDown(
            key, isRepeat: event.isARepeat, hasNavigableTextSelection: false, hasTextActionTarget: false
        ))
    }

    private func resolveBinding(_ key: inout String, event: NSEvent) -> Bool {
        // Bind only reader input, after modal interactions have seen the original event.
        // Keep the mapping from key-down even if Shift changes before the release.
        if event.type == .keyDown, !event.isARepeat || readerPress?.code != event.keyCode {
            readerPress = (event.keyCode, keyBindings.mappings[key])
        }
        if let press = readerPress, press.code == event.keyCode, let target = press.mapping {
            if target == ReaderKeyBindings.disabled {
                if event.type == .keyDown, !event.isARepeat {
                    stopHeldKeyTimer()
                    vimInput.clearPendingInput()
                }
                return true
            }
            if let command = ReaderKeyBindings.sequenceCommand(for: target) {
                if event.type == .keyDown, !event.isARepeat {
                    _ = applyVimInputAction(vimInput.handleSequenceCommand(command))
                    completedSequenceKeyCode = event.keyCode
                }
                return true
            }
            key = target
        }

        if key == "K", vimInput.state.pendingKey != "vi" {
            stopHeldKeyTimer()
            vimInput.clearPendingInput()
            if event.type == .keyDown, !event.isARepeat {
                _ = applyVimInputAction(.command(.lookupDictionary))
                completedSequenceKeyCode = event.keyCode
            }
            return true
        }
        return false
    }

    private func handleVisualKey(_ key: String, event: NSEvent) -> Bool {
        if key == "o", let reader = delegate?.activeReaderController, reader.hasNavigableTextSelection {
            if event.type == .keyDown, !event.isARepeat {
                stopHeldKeyTimer()
                vimInput.clearPendingInput()
                _ = reader.vimSwapTextSelectionEndpoint()
                completedSequenceKeyCode = event.keyCode
            }
            return true
        }

        if event.type == .keyDown, !vimInput.state.numericPrefix.isEmpty,
           key != "H", key != "L", ["h", "j", "k", "l", "w", "b", "e", "^", "$"].contains(key.lowercased()),
           let reader = delegate?.activeReaderController, reader.hasNavigableTextSelection {
            let count = vimInput.consumeRepeatCount()
            if reader.handleTextSelectionKey(key, eventType: event.type, count: count) {
                stopHeldKeyTimer()
                completedSequenceKeyCode = event.keyCode
                return true
            }
        }

        if key != "H", key != "L",
           delegate?.activeReaderController?.handleTextSelectionKey(key, eventType: event.type) == true {
            stopHeldKeyTimer()
            vimInput.clearPendingInput()
            return true
        }
        return false
    }

    // MARK: - Key Handling

    private func handleControlJump(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.contains(.control),
              event.modifierFlags.intersection([.command, .option]).isEmpty else { return false }

        let command: VimCommand
        switch event.charactersIgnoringModifiers?.lowercased() ?? "" {
        case "o", "\u{000F}": command = .jumpBack
        case "i": command = .jumpForward
        case "\t" where event.keyCode != 48: command = .jumpForward
        case "":
            switch event.keyCode {
            case 31: command = .jumpBack
            case 34: command = .jumpForward
            default: return false
            }
        default: return false
        }
        cancelInput()
        delegate?.handleVimCommand(command)
        return true
    }

    private func handleKeyDown(_ key: String, event: NSEvent) -> Bool {
        let isRepeat = event.isARepeat
        if !VimKeyMap.isContinuousKey(key) {
            stopHeldKeyTimer()
        }

        let hasNavigableTextSelection = delegate?.activeReaderController?.hasNavigableTextSelection == true

        if !isRepeat, hasNavigableTextSelection, vimInput.state.pendingKey != "vi",
           key == "d",
           delegate?.activeReaderController?.vimDeleteHighlightsForSelection() == true {
            stopHeldKeyTimer()
            vimInput.beginHeldKey("d")
            vimInput.clearPendingInput()
            return true
        }

        let hasTextActionTarget = hasNavigableTextSelection
            || delegate?.activeReaderController?.hasSearchTextTarget == true

        let pending = vimInput.state.pendingKey
        let action = vimInput.handleKeyDown(
            key,
            isRepeat: isRepeat,
            hasNavigableTextSelection: hasNavigableTextSelection,
            hasTextActionTarget: hasTextActionTarget
        )
        let handled = applyVimInputAction(action)
        if pending == "vi", !isRepeat { completedSequenceKeyCode = event.keyCode }
        if case .command(let command) = action {
            if case .counted(_, _) = command { completedSequenceKeyCode = event.keyCode }
            if pending == "g" { completedSequenceKeyCode = event.keyCode }
            if command == .materializeSearchSelection { context?.acceptTransition() }
        }
        return handled
    }

    private func handleKeyUp(_ key: String) -> Bool {
        applyVimInputAction(vimInput.handleKeyUp(key))
    }

    // MARK: - Held Key Timer

    private func ensureHeldKeyTimer() {
        guard heldKeyTimer?.isValid != true else { return }

        let timer = Timer(timeInterval: 1.0 / 24.0, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }

            MainActor.assumeIsolated {
                guard self.vimInput.heldKey != nil, self.context?.matches(self.delegate) == true else {
                    self.abandonSequence()
                    return
                }
                self.performContinuousKey(self.vimInput.heldKey)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        heldKeyTimer = timer
    }

    private func stopHeldKeyTimer() {
        heldKeyTimer?.invalidate()
        heldKeyTimer = nil
        vimInput.clearHeldKey()
    }

    private var hasInputSequence: Bool {
        vimInput.state.pendingKey != nil || !vimInput.state.numericPrefix.isEmpty || vimInput.heldKey != nil
            || completedSequenceKeyCode != nil || gallery.inProgress || context?.stack.contains(.labels) == true
    }

    private func clearMotion() {
        stopHeldKeyTimer()
        vimInput.clearPendingInput()
    }

    // Stale input may only cancel UI that belonged to the captured reader.
    private func abandonSequence() {
        let previous = context
        context = nil
        labelOrigin = nil
        clearMotion()
        completedSequenceKeyCode = nil
        if let readerPress { cancelledRepeat = readerPress.code }
        readerPress = nil
        gallery.cancel()
        if previous?.stack.contains(.labels) == true { previous?.reader?.cancelWordJump() }
        if previous?.stack.contains(.reference) == true { previous?.reader?.cancelLinkPreview() }
    }

    func cancelInput() {
        abandonSequence()
        delegate?.activeReaderController?.cancelWordJump()
        delegate?.activeReaderController?.cancelLinkPreview()
    }

    // MARK: - Vim Input Dispatch

    private func performContinuousKey(_ key: String?) {
        guard let key else { return }

        if context?.stack.contains(.selection) == true,
           delegate?.activeReaderController?.handleTextSelectionKey(key, eventType: .keyDown) == true {
            return
        }

        if let command = VimKeyMap.continuousCommand(for: key) {
            delegate?.handleVimCommand(command)
        }
    }

    private func applyVimInputAction(_ action: VimInputAction) -> Bool {
        switch action {
        case .ignored:
            return false
        case .handled:
            return true
        case .command(let command):
            stopHeldKeyTimer()
            let entersLabels = command == .beginWordJump || command == .beginLinkJump
                || command == .beginLinkPreview || command == .lookupDictionary
            if entersLabels {
                labelOrigin = ReaderFocusBookmark(window: context?.window, state: delegate as? AppState)
            }
            delegate?.handleVimCommand(command)
            if entersLabels {
                context?.acceptTransition()
                if context?.reader?.isWordJumpActive != true { labelOrigin = nil }
            }
            return true
        case .continuousKey(let key):
            performContinuousKey(key)
            ensureHeldKeyTimer()
            return true
        case .stopContinuousKey:
            stopHeldKeyTimer()
            return true
        }
    }
}
