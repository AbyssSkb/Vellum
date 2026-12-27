@preconcurrency import AppKit
import PDFKit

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

    private let tabPageOverviewDelay: TimeInterval
    private let installsKeyMonitor: Bool
    private let notificationCenter: NotificationCenter
    nonisolated(unsafe) private var keyMonitor: Any?
    private var vimInput = VimInputController()
    private var completedSequenceKeyCode: UInt16?
    private var readerPress: (code: UInt16, mapping: String?)?
    nonisolated(unsafe) private var heldKeyTimer: Timer?
    nonisolated(unsafe) private var tabPageOverviewTimer: Timer?
    nonisolated(unsafe) private var lifecycleObservers: [NSObjectProtocol] = []
    private weak var inputWindow: NSWindow?
    private weak var inputResponder: NSResponder?
    private weak var inputReader: ReaderController?
    private var tabPageOverviewArmed = false
    private var tabPageOverviewActive = false
    private weak var tabPageOverviewEntryResponder: NSResponder?
    private var cancelledTabPageOverviewRelease = false
    private weak var cancelledTabPageOverviewWindow: NSWindow?

    init(
        tabPageOverviewDelay: TimeInterval = 0.35,
        installsKeyMonitor: Bool = true,
        notificationCenter: NotificationCenter = .default
    ) {
        self.tabPageOverviewDelay = tabPageOverviewDelay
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
        tabPageOverviewTimer?.invalidate()
        lifecycleObservers.forEach(notificationCenter.removeObserver)
    }

    func handleKeyEvent(_ event: NSEvent) -> Bool {
        if let reader = delegate?.activeReaderController, reader.isDictionaryInteractionActive {
            cancelInput()
            return reader.handleDictionaryKeyEvent(event)
        }
        if hasInputSequence, (!inputContextIsValid || event.window !== inputWindow) {
            cancelInput()
        }
        if PDFReferenceController.focusDirection(for: event) != nil,
           delegate?.activeReaderController?.handleReferencePreviewKey(event) == true {
            stopHeldKeyTimer()
            vimInput.clearPendingInput()
            return true
        }
        if event.type == .keyDown, handleControlJump(event) {
            return true
        }

        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            cancelInput()
            return false
        }

        guard var key = event.charactersIgnoringModifiers, !key.isEmpty else { return false }
        if key == "\t", event.modifierFlags.contains(.shift) {
            cancelInput()
            return false
        }
        if event.type == .keyDown, !hasInputSequence {
            inputWindow = event.window
            inputResponder = event.window?.firstResponder
            inputReader = delegate?.activeReaderController
        }

        defer {
            if event.type == .keyUp, readerPress?.code == event.keyCode { readerPress = nil }
        }
        if completedSequenceKeyCode == event.keyCode {
            if event.type == .keyUp {
                self.completedSequenceKeyCode = nil
                return true
            }
            if event.isARepeat { return true }
        }
        if event.type == .keyDown, !event.isARepeat {
            completedSequenceKeyCode = nil
        }

        if inputReader?.isWordJumpActive == true {
            if key == "\t", event.type == .keyDown {
                inputReader?.cancelWordJump()
            } else if key == "\u{1b}", event.type == .keyDown {
                cancelInput()
                return true
            } else {
                if event.type == .keyDown, !event.isARepeat {
                    _ = inputReader?.handleWordJumpKey(event)
                }
                return true
            }
        }

        if delegate?.activeReaderController?.handleReferencePreviewKey(event) == true {
            stopHeldKeyTimer()
            vimInput.clearPendingInput()
            if event.type == .keyDown, !event.isARepeat, ["p", "x", "\u{1b}", "\r", "\n"].contains(key) {
                completedSequenceKeyCode = event.keyCode
            }
            return true
        }

        if handleTabPageOverviewKey(key, event: event) {
            return true
        }

        if tabPageOverviewActive {
            return true
        }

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
                    _ = applyVimInputAction(vimInput.handleGCommand(command))
                    completedSequenceKeyCode = event.keyCode
                }
                return true
            }
            key = target
        }

        if key == "K" {
            stopHeldKeyTimer()
            vimInput.clearPendingInput()
            if event.type == .keyDown, !event.isARepeat {
                _ = applyVimInputAction(.command(.lookupDictionary))
                completedSequenceKeyCode = event.keyCode
            }
            return true
        }

        if key == "\u{1b}", event.type == .keyDown,
           vimInput.state.pendingKey != nil || !vimInput.state.numericPrefix.isEmpty {
            stopHeldKeyTimer()
            vimInput.clearPendingInput()
            return true
        }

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

        switch event.type {
        case .keyDown:
            return handleKeyDown(key, event: event)
        case .keyUp:
            guard readerPress?.code == event.keyCode else { return false }
            return handleKeyUp(key)
        default:
            return false
        }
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
            cancelInput()
            return false
        }

        if delegate?.activeReaderController?.isDictionaryInteractionActive == true {
            return handleKeyEvent(event)
        }

        if let responder = window.firstResponder,
           (responder is NSTextView || responder is NSTextField) && !responderIsInsideAIOverlay(responder) {
            cancelInput()
            return false
        }

        if hasInputSequence, (!inputContextIsValid || window !== inputWindow) {
            cancelInput()
        }

        if event.charactersIgnoringModifiers == "\t", event.modifierFlags.contains(.shift) {
            cancelInput()
            return false
        }

        let isPlainTab = event.charactersIgnoringModifiers == "\t"
            && event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty
        if tabPageOverviewArmed || tabPageOverviewActive
            || (isPlainTab && delegate?.activeReaderController?.isAIInteractionActive != true
                && !responderIsInsideAIExplanation(window.firstResponder)) {
            return handleKeyEvent(event)
        }

        if window.firstResponder is PDFOutlineKeyView {
            cancelInput()
            if event.type == .keyDown, handleControlJump(event) { return true }
            guard allowsOutlineGlobalCommands,
                  event.type == .keyDown,
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  let key = event.charactersIgnoringModifiers,
                  ["o", "O", "T", "Z", "K", "H", "L", "x", "X", "/", "A", "I", "M", "[", "]", "n", "N"].contains(key) else { return false }
            return applyVimInputAction(vimInput.handleKeyDown(
                key, isRepeat: event.isARepeat, hasNavigableTextSelection: false, hasTextActionTarget: false
            ))
        }

        if delegate?.activeReaderController?.handleAIKeyEvent(event) == true {
            cancelInput()
            return true
        }

        guard delegate?.activeReaderController?.isAIInteractionActive != true,
              !responderIsInsideAIExplanation(window.firstResponder) else {
            cancelInput()
            return false
        }

        return handleKeyEvent(event)
    }

    private func responderIsInsideAIOverlay(_ responder: NSResponder) -> Bool {
        guard let reader = delegate?.activeReaderController as? VellumPDFView,
              let view = responder as? NSView else { return false }
        return [reader.overlays.aiInteraction.conversationOverlay, reader.overlays.aiInteraction.explanationOverlay]
            .compactMap { $0 }
            .contains { view === $0 || view.isDescendant(of: $0) }
    }

    private func responderIsInsideAIExplanation(_ responder: NSResponder?) -> Bool {
        guard let view = responder as? NSView else { return false }

        var current: NSView? = view
        while let candidate = current {
            if candidate is AIExplanationWebView {
                return true
            }
            current = candidate.superview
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

        if !isRepeat, hasNavigableTextSelection,
           key == "d",
           delegate?.activeReaderController?.vimDeleteHighlightsForSelection() == true {
            stopHeldKeyTimer()
            vimInput.beginHeldKey("d")
            vimInput.clearPendingInput()
            return true
        }

        let hasTextActionTarget = hasNavigableTextSelection
            || delegate?.activeReaderController?.hasSearchTextTarget == true

        let completesGSequence = vimInput.state.pendingKey == "g"
        let action = vimInput.handleKeyDown(
            key,
            isRepeat: isRepeat,
            hasNavigableTextSelection: hasNavigableTextSelection,
            hasTextActionTarget: hasTextActionTarget
        )
        let handled = applyVimInputAction(action)
        if case .command(let command) = action {
            if case .counted(_, _) = command { completedSequenceKeyCode = event.keyCode }
            if completesGSequence { completedSequenceKeyCode = event.keyCode }
        }
        return handled
    }

    private func handleKeyUp(_ key: String) -> Bool {
        applyVimInputAction(vimInput.handleKeyUp(key))
    }

    // MARK: - Tab Page Overview

    private func handleTabPageOverviewKey(_ key: String, event: NSEvent) -> Bool {
        if key == "\u{1b}", event.type == .keyDown,
           tabPageOverviewArmed || tabPageOverviewActive {
            let window = inputWindow
            let responder = tabPageOverviewEntryResponder
            let canRestoreFocus = inputContextIsValid
            cancelInput()
            cancelledTabPageOverviewRelease = true
            cancelledTabPageOverviewWindow = window
            if canRestoreFocus, let responder,
               (responder as? NSView)?.window === window {
                window?.makeFirstResponder(responder)
            }
            return true
        }
        if key == "\t" {
            switch event.type {
            case .keyDown:
                if !event.isARepeat {
                    cancelledTabPageOverviewRelease = false
                    cancelledTabPageOverviewWindow = nil
                }
                return handleTabPageOverviewKeyDown(isRepeat: event.isARepeat)
            case .keyUp:
                if cancelledTabPageOverviewRelease {
                    cancelledTabPageOverviewRelease = false
                    let ownsRelease = event.window === cancelledTabPageOverviewWindow
                    cancelledTabPageOverviewWindow = nil
                    return ownsRelease
                }
                return handleTabPageOverviewKeyUp()
            default:
                return false
            }
        }

        guard tabPageOverviewArmed || tabPageOverviewActive else { return false }
        guard let navigation = tabPageOverviewNavigation(for: key) else { return true }

        if event.type == .keyDown {
            if !tabPageOverviewActive { activateTabPageOverview() }
            if tabPageOverviewActive { _ = inputReader?.movePageOverview(navigation) }
        }
        return event.type == .keyDown || event.type == .keyUp
    }

    private func handleTabPageOverviewKeyDown(isRepeat: Bool) -> Bool {
        guard !isRepeat else { return true }

        stopHeldKeyTimer()
        vimInput.clearPendingInput()

        guard !tabPageOverviewArmed, !tabPageOverviewActive else { return true }
        tabPageOverviewArmed = true
        tabPageOverviewEntryResponder = inputResponder

        let timer = Timer(timeInterval: tabPageOverviewDelay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.activateTabPageOverview()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tabPageOverviewTimer = timer
        return true
    }

    private func handleTabPageOverviewKeyUp() -> Bool {
        tabPageOverviewTimer?.invalidate()
        tabPageOverviewTimer = nil

        if tabPageOverviewActive {
            tabPageOverviewActive = false
            tabPageOverviewArmed = false
            inputReader?.finishPageOverview()
            delegate?.focusReaderContent()
            tabPageOverviewEntryResponder = nil
            return true
        }

        if tabPageOverviewArmed {
            tabPageOverviewArmed = false
            delegate?.switchReadingFocus()
            tabPageOverviewEntryResponder = nil
            return true
        }

        return false
    }

    private func activateTabPageOverview() {
        tabPageOverviewTimer?.invalidate()
        tabPageOverviewTimer = nil
        guard tabPageOverviewArmed else { return }
        guard inputContextIsValid else {
            cancelInput()
            return
        }
        guard inputReader?.beginPageOverview() == true else {
            tabPageOverviewArmed = false
            tabPageOverviewEntryResponder = nil
            return
        }
        tabPageOverviewActive = true
        inputResponder = inputWindow?.firstResponder
    }

    private func tabPageOverviewNavigation(for key: String) -> PageOverviewNavigation? {
        switch key.lowercased() {
        case "h":
            return .previous
        case "l":
            return .next
        case "k":
            return .previousRow
        case "j":
            return .nextRow
        default:
            return nil
        }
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
                guard self.vimInput.heldKey != nil, self.inputContextIsValid else {
                    self.cancelInput()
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

    private var inputContextIsValid: Bool {
        NSApp?.modalWindow == nil
            && delegate?.hasBlockingReaderPresentation != true
            && delegate?.activeReaderController?.isAIInteractionActive != true
            && delegate?.activeReaderController?.isDictionaryInteractionActive != true
            && delegate?.activeReaderController === inputReader
            && inputWindow?.attachedSheet == nil
            && (inputWindow == nil || inputWindow?.isVisible == true)
            && (inputWindow == nil || inputWindow?.firstResponder === inputResponder)
    }

    private var hasInputSequence: Bool {
        vimInput.state.pendingKey != nil || !vimInput.state.numericPrefix.isEmpty
            || vimInput.heldKey != nil || completedSequenceKeyCode != nil || tabPageOverviewArmed || tabPageOverviewActive
            || inputReader?.isWordJumpActive == true
    }

    func cancelInput() {
        inputReader?.cancelWordJump()
        inputReader?.cancelLinkPreview()
        if delegate?.activeReaderController !== inputReader {
            delegate?.activeReaderController?.cancelLinkPreview()
        }
        stopHeldKeyTimer()
        vimInput.clearPendingInput()
        completedSequenceKeyCode = nil
        readerPress = nil
        tabPageOverviewTimer?.invalidate()
        tabPageOverviewTimer = nil
        tabPageOverviewArmed = false
        if tabPageOverviewActive {
            tabPageOverviewActive = false
            inputReader?.cancelPageOverview()
        }
        inputWindow = nil
        inputResponder = nil
        inputReader = nil
        tabPageOverviewEntryResponder = nil
    }

    // MARK: - Vim Input Dispatch

    private func performContinuousKey(_ key: String?) {
        guard let key else { return }

        if delegate?.activeReaderController?.handleTextSelectionKey(key, eventType: .keyDown) == true {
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
            if command == .lookupDictionary {
                inputWindow = delegate?.readerWindow ?? inputWindow
                inputReader = delegate?.activeReaderController
            }
            delegate?.handleVimCommand(command)
            if command == .beginWordJump || command == .beginLinkJump || command == .beginLinkPreview || command == .lookupDictionary {
                inputResponder = inputWindow?.firstResponder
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
