@preconcurrency import AppKit
import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("Keyboard controller")
struct KeyboardControllerTests {
    private let notificationCenter = NotificationCenter()

    private func bindings(_ values: String...) throws -> ReaderKeyBindings {
        var bindings = ReaderKeyBindings()
        for (line, value) in values.enumerated() {
            try bindings.add(value, line: line, language: .english)
        }
        return bindings
    }

    @Test
    func readerBindingsResolveOnceAndDisabledKeysConsumePendingCounts() throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        controller.keyBindings = try bindings("q x", "x none", "Q n")
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "3", keyCode: 20)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "x", keyCode: 7)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "x", keyCode: 7, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "x", keyCode: 7)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "Q", keyCode: 12, modifierFlags: .shift)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "Q", keyCode: 12, isRepeat: true, modifierFlags: .shift)))
        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12, modifierFlags: .command)))
        #expect(delegate.commands == [.closeTab, .searchNext, .searchNext])
    }

    @Test
    func mappedMovementUsesThePhysicalKeyForCountsRepeatsAndRelease() async throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        controller.keyBindings = try bindings("Q j", "q k")
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "3", keyCode: 20)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "Q", keyCode: 12, modifierFlags: .shift)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "q", keyCode: 12)))
        #expect(delegate.commands == [.counted(.scrollDown, 3)])

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "Q", keyCode: 12, modifierFlags: .shift)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12, isRepeat: true)))
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "j", keyCode: 38)))
        try await waitForHeldScroll(delegate)
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "q", keyCode: 12)))
        let commands = delegate.commands
        #expect(commands.dropFirst().allSatisfy { $0 == .scrollDown })
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == commands)
    }

    @Test
    func changingBindingsCancelsPendingPrefixesAndHeldInputUntilTheNextPress() async throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        let initial = try bindings("q j")
        controller.keyBindings = initial
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "2", keyCode: 19)))
        controller.keyBindings = initial
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12)))
        #expect(delegate.commands == [.counted(.scrollDown, 2)])
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12)))
        try await waitForHeldScroll(delegate)
        let commands = delegate.commands
        controller.keyBindings = try bindings("q k")
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "q", keyCode: 12)))
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == commands)
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "q", keyCode: 12)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "2", keyCode: 19)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "g", keyCode: 5)))
        controller.keyBindings = ReaderKeyBindings()
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "n", keyCode: 45)))
        #expect(delegate.commands == commands + [.scrollUp, .searchNext])
    }

    @Test(arguments: [
        ("gg", VimCommand.jumpToPage(3)), ("gt", .nextTab), ("gT", .previousTab),
        ("gv", .restoreTextSelection), ("gn", .nextHighlight), ("gN", .previousHighlight),
        ("viw", .selectInnerWord), ("vip", .selectInnerParagraph)
    ])
    func mappedSequencesConsumeCountsAndNeverRepeatTheirFinalKey(target: String, command: VimCommand) throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        controller.keyBindings = try bindings("q \(target)", "g none")
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "3", keyCode: 20)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "q", keyCode: 12)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "n", keyCode: 45)))
        #expect(delegate.commands == [command, .searchNext])
    }

    @Test
    func mappedSelectionMotionAndLookupKeepTheirReaderPrecedence() throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        controller.keyBindings = try bindings("q w", "r K")
        delegate.reader.hasNavigableTextSelection = true
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "2", keyCode: 19)))
        delegate.reader.textSelectionKeyResult = true
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "q", keyCode: 12)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "r", keyCode: 15)))
        #expect(delegate.reader.actions == [.countedSelection("w", 2)])
        #expect(delegate.commands == [.lookupDictionary])
    }

    @Test
    func readerBindingsLeaveTextEntryAIAndDictionaryInputAlone() throws {
        let window = makeWindow()
        defer { window.close() }
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        controller.delegate = delegate
        controller.keyBindings = try bindings("q x")
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "q"
        event.physicalKeyCode = 12
        let content = try #require(window.contentView)
        let editor = NSTextView(frame: content.bounds)
        content.addSubview(editor)
        #expect(window.makeFirstResponder(editor))
        #expect(!controller.routeKeyEvent(event))
        #expect(window.makeFirstResponder(nil))
        delegate.reader.isAIInteractionActive = true
        #expect(!controller.routeKeyEvent(event))
        delegate.reader.isAIInteractionActive = false
        delegate.reader.isDictionaryInteractionActive = true
        delegate.reader.dictionaryKeyResult = true
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.reader.actions == [.aiKey, .dictionaryKey("q")])
        #expect(delegate.commands.isEmpty)
    }

    @Test
    func wordLabelsReferenceAndGallerySeeRawKeysBeforeReaderMappings() throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        controller.keyBindings = try bindings("q s", "j x")
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\u{1b}", keyCode: 53)))
        delegate.reader.isReferencePreviewActive = true
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "x", keyCode: 7)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\t", keyCode: 48)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "\t", keyCode: 48)))
        #expect(delegate.commands == [.beginWordJump])
        #expect(delegate.reader.actions == [
            .beginWordJump, .wordJumpKey("j"), .cancelWordJump, .referencePreviewKey("j"), .referencePreviewKey("x"),
            .beginPageOverview, .movePageOverview(.nextRow), .finishPageOverview
        ])
    }

    @Test
    func restoreSelectionSequenceDoesNotMaterializeSearchOnRepeat() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "g", keyCode: 5)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "v", keyCode: 9)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "v", keyCode: 9, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "v", keyCode: 9)))
        #expect(delegate.commands == [.restoreTextSelection])
        delegate.reader.hasSearchTextTarget = true
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "v", keyCode: 9)))
        #expect(delegate.commands == [.restoreTextSelection, .materializeSearchSelection])
    }

    @Test(arguments: [("w", VimCommand.selectInnerWord), ("p", .selectInnerParagraph)], [false, true])
    func innerObjectsTakePrecedenceOverSelectionAndConversation(suffix: (String, VimCommand), selected: Bool) throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.reader.hasNavigableTextSelection = selected
        controller.keyBindings = try bindings("q v", "r i")
        for (key, code) in [("q", UInt16(12)), ("r", 15)] {
            #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: code)))
            _ = controller.handleKeyEvent(keyEvent(.keyUp, key: key, keyCode: code))
        }
        delegate.reader.textSelectionKeyResult = true
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: suffix.0, keyCode: 13)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: suffix.0, keyCode: 13, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: suffix.0, keyCode: 13)))
        #expect(delegate.commands == [suffix.1])
        #expect(!delegate.reader.textSelectionKeys.contains(suffix.0))
    }

    @Test
    func cancelledOrInvalidInnerObjectCannotDeleteHighlightsOrStartChat() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.reader.hasNavigableTextSelection = true
        delegate.reader.deleteHighlightsResult = true
        for suffix in ["d", "\u{1b}"] {
            for (key, code) in [("v", UInt16(9)), ("i", 34), (suffix, 2)] {
                #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: code)))
                _ = controller.handleKeyEvent(keyEvent(.keyUp, key: key, keyCode: code))
            }
        }
        #expect(delegate.reader.actions.isEmpty)
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "i", keyCode: 34)))
        #expect(delegate.commands == [.startAIConversation])
    }

    @Test
    func selectionEndpointSwapRunsOnceAndClearsPendingCounts() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.hasNavigableTextSelection = true
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "3", keyCode: 20)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "o", keyCode: 31)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "o", keyCode: 31, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "o", keyCode: 31)))
        #expect(delegate.reader.actions == [.swapSelectionEndpoint])
        #expect(delegate.commands.isEmpty)
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "G", keyCode: 5)))
        #expect(delegate.commands == [.lastPage])
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "o", keyCode: 31)))
        #expect(delegate.reader.actions == [.swapSelectionEndpoint, .swapSelectionEndpoint])
    }

    @Test
    func openShortcutsKeepTheirBehaviorOutsideSelectionSwap() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "o", keyCode: 31)))
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "o", keyCode: 31)))
        delegate.reader.hasNavigableTextSelection = true
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "O", keyCode: 31, modifierFlags: .shift)))
        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "o", keyCode: 31, modifierFlags: .command)))
        #expect(delegate.commands == [.open, .openInNewTab])
        #expect(delegate.reader.actions.isEmpty)
    }

    @Test
    func selectedTextSearchRunsOnceAndLeavesNextMatchNavigationAvailable() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.hasNavigableTextSelection = true
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "*", keyCode: 28, modifierFlags: .shift)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "*", keyCode: 28, isRepeat: true, modifierFlags: .shift)))
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "*", keyCode: 28)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "n", keyCode: 45)))
        #expect(delegate.commands == [.searchSelectedText, .searchNext])
    }

    @Test(arguments: ["o", "*", "p", "P", "Z", "K"])
    func selectionShortcutsRemainTextInEditableFields(key: String) {
        let window = makeWindow()
        defer { window.close() }
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        window.contentView = field
        #expect(window.makeFirstResponder(field))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.hasNavigableTextSelection = true
        delegate.readerWindow = window
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = key
        event.flags = ["Z", "K"].contains(key) ? .shift : []

        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.reader.actions.isEmpty)
        #expect(delegate.commands.isEmpty)
    }

    @Test
    func dictionaryLookupPrecedesSelectionMovementAndConsumesCountAndRepeat() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.reader.hasNavigableTextSelection = true
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "3", keyCode: 20)))
        delegate.reader.textSelectionKeyResult = true

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "K", keyCode: 40, modifierFlags: .shift)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "K", keyCode: 40, isRepeat: true, modifierFlags: .shift)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "k", keyCode: 40)))
        #expect(delegate.commands == [.lookupDictionary])
        #expect(!delegate.reader.textSelectionKeys.contains("K"))
        #expect(delegate.reader.actions.isEmpty)

        delegate.reader.textSelectionKeyResult = false
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "G", keyCode: 5)))
        #expect(delegate.commands == [.lookupDictionary, .lastPage])
    }

    @Test
    func dictionaryLookupStopsHeldReaderScrolling() async throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "K", keyCode: 40, modifierFlags: .shift)))
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == [.scrollDown, .lookupDictionary])
    }

    @Test(arguments: [false, true])
    func lowercaseKStillNavigatesReaderAndSelection(hasSelection: Bool) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.reader.hasNavigableTextSelection = hasSelection
        delegate.reader.textSelectionKeyResult = hasSelection

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "k", keyCode: 40)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "k", keyCode: 40)))
        #expect(delegate.commands == (hasSelection ? [] : [.scrollUp]))
        #expect(delegate.reader.textSelectionKeys.contains("k") == hasSelection)
    }

    @Test
    func nativeEditorsPrecedeDictionaryAndDictionaryPrecedesReaderCommands() {
        let window = makeWindow()
        defer { window.close() }
        let editor = NSTextView()
        window.contentView?.addSubview(editor)
        #expect(window.makeFirstResponder(editor))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        delegate.reader.isDictionaryInteractionActive = true
        delegate.reader.dictionaryKeyResult = true
        delegate.reader.isAIInteractionActive = true
        delegate.reader.aiKeyResult = true
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "j"
        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.reader.actions.isEmpty)
        #expect(window.makeFirstResponder(nil))

        for key in ["j", "k", "\u{1b}"] {
            event.key = key
            for type: NSEvent.EventType in [.keyDown, .keyUp] {
                event.eventType = type
                #expect(controller.routeKeyEvent(event))
            }
        }
        #expect(delegate.reader.actions == [
            .dictionaryKey("j"), .dictionaryKey("j"),
            .dictionaryKey("k"), .dictionaryKey("k"),
            .dictionaryKey("\u{1b}"), .dictionaryKey("\u{1b}")
        ])
        #expect(delegate.reader.textSelectionKeys.isEmpty)
        #expect(delegate.commands.isEmpty)
    }

    @Test
    func unhandledDictionaryKeysStayNativeAndTabDoesNotStartGallery() {
        let window = makeWindow()
        defer { window.close() }
        let controller = KeyboardController(tabPageOverviewDelay: 0, installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        delegate.reader.isDictionaryInteractionActive = true
        let event = WindowKeyboardEvent()
        event.targetWindow = window

        for key in ["j", "K", "\t"] {
            event.key = key
            for type: NSEvent.EventType in [.keyDown, .keyUp] {
                event.eventType = type
                #expect(!controller.routeKeyEvent(event))
            }
        }
        event.key = "o"
        event.flags = .control
        event.eventType = .keyDown
        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.commands.isEmpty)
        #expect(delegate.focusSwitches == 0)
        #expect(!delegate.reader.isPageOverviewActive)
        #expect(delegate.reader.actions.allSatisfy { action in
            if case .dictionaryKey = action { return true }
            return false
        })
    }

    @Test
    func linkJumpOwnsLabelKeysAndEscapeBeforeReaderCommands() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "F", keyCode: 3)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "F", keyCode: 3)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "f", keyCode: 3)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\u{1b}", keyCode: 53)))
        #expect(delegate.commands == [.beginLinkJump])
        #expect(delegate.reader.actions == [.beginLinkJump, .wordJumpKey("f"), .cancelWordJump])
        #expect(!delegate.reader.isWordJumpActive)
    }

    @Test
    func choosingAPreviewLabelKeepsThePreviewOpenForTheNextKey() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.reader.onWordJumpKey = { [weak reader = delegate.reader] in
            reader?.isWordJumpActive = false
            reader?.isReferencePreviewActive = true
        }

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "p", keyCode: 35)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "p", keyCode: 35)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "f", keyCode: 3)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "f", keyCode: 3)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        #expect(delegate.commands == [.beginLinkPreview])
        #expect(delegate.reader.actions == [.beginLinkPreview, .wordJumpKey("f"), .referencePreviewKey("j")])
        #expect(delegate.reader.isReferencePreviewActive)
    }

    @Test(arguments: ["j", "\t", "\u{1b}"])
    func temporaryPreviewHandlesKeysBeforeTheSelectionAndGallery(key: String) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.isReferencePreviewActive = true
        delegate.reader.hasNavigableTextSelection = true
        delegate.reader.textSelectionKeyResult = true
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: key, keyCode: 0)))
        #expect(delegate.reader.actions == [.referencePreviewKey(key)])
        #expect(delegate.reader.textSelectionKeys.isEmpty)
        #expect(!delegate.reader.isPageOverviewActive)
        #expect(delegate.reader.hasNavigableTextSelection)
        #expect(delegate.commands.isEmpty)
    }

    @Test(arguments: ["p", "\u{1b}", "\r", "x"])
    func finishingAPreviewConsumesItsHeldRepeatAndRelease(key: String) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.isReferencePreviewActive = true
        if key == "x" {
            delegate.reader.hasNavigableTextSelection = true
            delegate.reader.textSelectionKeyResult = true
        }
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: key, keyCode: 0)))
        #expect(delegate.reader.actions == [.referencePreviewKey(key)])
        #expect(delegate.commands.isEmpty)
        #expect(!delegate.reader.isReferencePreviewActive)
        #expect(delegate.reader.textSelectionKeys.isEmpty)
    }

    @Test
    func uppercasePDoesNotStartAReaderCommand() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "P", keyCode: 35, modifierFlags: .shift)))
        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "P", keyCode: 35, isRepeat: true, modifierFlags: .shift)))
        #expect(delegate.commands.isEmpty)
        #expect(delegate.reader.actions.isEmpty)
    }

    @Test(arguments: [NSEvent.ModifierFlags.command, .control, .option])
    func modifiedKeysCancelOnlyTheTemporaryPreview(flags: NSEvent.ModifierFlags) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.isReferencePreviewActive = true
        controller.delegate = delegate

        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12, modifierFlags: flags)))
        #expect(delegate.reader.actions == [.cancelLinkPreview])
        #expect(!delegate.reader.isReferencePreviewActive)
        #expect(delegate.commands.isEmpty)
    }

    @Test(arguments: [("h", UInt16(4)), ("\u{8}", 4), ("", 4),
                      ("j", 38), ("\u{a}", 38), ("", 38),
                      ("k", 40), ("\u{b}", 40), ("", 40),
                      ("l", 37), ("\u{c}", 37), ("", 37)])
    func directionalControlKeysReachTheReferenceOnPressAndRelease(key: String, keyCode: UInt16) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "3", keyCode: 20)))
        delegate.reader.isReferencePreviewActive = true

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: keyCode, modifierFlags: .control)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: key, keyCode: keyCode, modifierFlags: .control)))
        #expect(delegate.reader.referencePreviewEventTypes == [.keyDown, .keyUp])
        #expect(delegate.reader.actions == [.referencePreviewKey(key)])
        #expect(delegate.reader.isReferencePreviewActive)
        delegate.reader.isReferencePreviewActive = false
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "G", keyCode: 5)))
        #expect(delegate.commands == [.lastPage])
    }

    @Test(arguments: [NSEvent.ModifierFlags.command, .option])
    func directionalControlKeysWithOtherModifiersKeepTheNormalCancellation(flags: NSEvent.ModifierFlags) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.isReferencePreviewActive = true
        controller.delegate = delegate

        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "h", keyCode: 4, modifierFlags: flags.union(.control))))
        #expect(delegate.reader.referencePreviewEventTypes.isEmpty)
        #expect(delegate.reader.actions == [.cancelLinkPreview])
    }

    @Test
    func controlWDoesNotStartTheRemovedReferenceFocusChord() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.isReferencePreviewActive = true
        controller.delegate = delegate

        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "w", keyCode: 13, modifierFlags: .control)))
        #expect(delegate.reader.referencePreviewEventTypes.isEmpty)
        #expect(delegate.reader.actions == [.cancelLinkPreview])
    }

    @Test
    func xStillClosesTheMainTabWhenNoReferenceHasKeyboardFocus() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "x", keyCode: 7)))
        #expect(delegate.commands == [.closeTab])
    }

    @Test(arguments: [NSApplication.willResignActiveNotification, NSWindow.didResignKeyNotification])
    func losingFocusCancelsOnlyTheTemporaryPreview(name: Notification.Name) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.isReferencePreviewActive = true
        controller.delegate = delegate

        withExtendedLifetime(controller) {
            notificationCenter.post(name: name, object: nil)
        }
        #expect(delegate.reader.actions == [.cancelLinkPreview])
        #expect(!delegate.reader.isReferencePreviewActive)
    }

    @Test(arguments: ["h", "j", "k", "l", "w", "b", "e", "^", "$"])
    func selectionMotionsConsumeTheCountInOneReaderCall(key: String) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.hasNavigableTextSelection = true
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "3", keyCode: 20)))
        delegate.reader.textSelectionKeyResult = true
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0)))
        #expect(delegate.reader.actions == [.countedSelection(key, 3)])
        #expect(delegate.commands.isEmpty)
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0, isRepeat: true)))
        #expect(delegate.reader.actions == [.countedSelection(key, 3)])
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: key, keyCode: 0)))
        delegate.reader.textSelectionKeyResult = false
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "G", keyCode: 5)))
        #expect(delegate.commands == [.lastPage])
    }

    @Test(arguments: [NSApplication.willResignActiveNotification, NSWindow.didResignKeyNotification])
    func deactivationDiscardsTheCountBeforeSearchNavigation(name: Notification.Name) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "3", keyCode: 20)))
        notificationCenter.post(name: name, object: nil)
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "n", keyCode: 45)))
        #expect(delegate.commands == [.searchNext])
    }

    @Test(arguments: [("j", VimCommand.scrollDown), ("n", .searchNext), ("f", .pageDown)])
    func countedMovementExecutesOnceUntilKeyRelease(key: String, command: VimCommand) async throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "3", keyCode: 20)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0, isRepeat: true)))
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == [.counted(command, 3)])
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: key, keyCode: 0)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0)))
        #expect(delegate.commands == [.counted(command, 3), command])
        controller.cancelInput()
    }

    @Test(arguments: [("n", VimCommand.nextHighlight, VimCommand.searchNext), ("N", .previousHighlight, .searchPrevious)])
    func heldHighlightNavigationNeverFallsThroughToSearch(key: String, highlight: VimCommand, search: VimCommand) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "g", keyCode: 5)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 45)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 45, isRepeat: true)))
        #expect(delegate.commands == [highlight])
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: key, keyCode: 45)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 45)))
        #expect(delegate.commands == [highlight, search])
    }

    @Test
    func wordJumpOwnsQueryKeysBeforeSelectionNavigationAndVimCommands() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.hasNavigableTextSelection = true
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "s", keyCode: 1)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "s", keyCode: 1)))
        delegate.reader.textSelectionKeyResult = true
        for key in ["g", "j", "H", "2", "K"] {
            #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0)))
            #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0, isRepeat: true)))
            #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: key, keyCode: 0)))
        }

        #expect(delegate.commands == [.beginWordJump])
        #expect(delegate.reader.actions == [.beginWordJump, .wordJumpKey("g"), .wordJumpKey("j"), .wordJumpKey("H"), .wordJumpKey("2"), .wordJumpKey("K")])
        #expect(delegate.reader.textSelectionKeys == ["s"])
        #expect(delegate.reader.hasNavigableTextSelection)
    }

    @Test
    func escapeCancelsWordJumpWithoutReachingTheOldSelection() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.hasNavigableTextSelection = true
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "s", keyCode: 1)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\u{1b}", keyCode: 53)))
        #expect(!delegate.reader.isWordJumpActive)
        #expect(delegate.reader.hasNavigableTextSelection)
        #expect(delegate.reader.textSelectionKeys == ["s"])
        #expect(delegate.reader.actions == [.beginWordJump, .cancelWordJump])
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "G", keyCode: 5)))
        #expect(delegate.commands == [.beginWordJump, .lastPage])
    }

    @Test(arguments: [false, true])
    func tabCancelsWordJumpAndRetainsTapAndHoldBehavior(holdsTab: Bool) async throws {
        let controller = KeyboardController(
            tabPageOverviewDelay: holdsTab ? 0.001 : 10,
            installsKeyMonitor: false, notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "s", keyCode: 1)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\t", keyCode: 48)))
        #expect(!delegate.reader.isWordJumpActive)
        if holdsTab { try await waitForPageOverview(delegate.reader) }
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "\t", keyCode: 48)))
        #expect(delegate.focusSwitches == (holdsTab ? 0 : 1))
        #expect(delegate.reader.actions == (holdsTab
            ? [.beginWordJump, .cancelWordJump, .beginPageOverview, .finishPageOverview]
            : [.beginWordJump, .cancelWordJump]))
    }

    @Test(arguments: [NSApplication.willResignActiveNotification, NSWindow.didResignKeyNotification])
    func deactivationCancelsWordJump(name: Notification.Name) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "s", keyCode: 1)))
        notificationCenter.post(name: name, object: nil)
        #expect(!delegate.reader.isWordJumpActive)
        #expect(delegate.reader.actions == [.beginWordJump, .cancelWordJump])
    }

    @Test(arguments: [false, true])
    func changingReaderOrEnteringOutlineCancelsTheOriginalWordJump(changesReader: Bool) {
        let window = makeWindow()
        defer { window.close() }
        let responder = KeyboardFocusView(frame: window.contentView!.bounds)
        let outline = PDFOutlineKeyView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(responder)
        window.contentView?.addSubview(outline)
        #expect(window.makeFirstResponder(responder))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "s"
        #expect(controller.routeKeyEvent(event))
        let originalReader = delegate.reader
        if changesReader {
            delegate.reader = RecordingKeyboardReaderController()
        } else {
            #expect(window.makeFirstResponder(outline))
        }
        event.key = "q"
        #expect(!controller.routeKeyEvent(event))
        #expect(!originalReader.isWordJumpActive)
        #expect(originalReader.actions == [.beginWordJump, .cancelWordJump])
        #expect(delegate.commands == [.beginWordJump])
    }

    @Test
    func systemShortcutCancelsWordJumpAndKeepsItsNativeRouting() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "s", keyCode: 1)))
        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "o", keyCode: 31, modifierFlags: [.command])))
        #expect(!delegate.reader.isWordJumpActive)
        #expect(delegate.reader.actions == [.beginWordJump, .cancelWordJump])
        #expect(delegate.commands == [.beginWordJump])
    }

    @Test
    func wordJumpTracksReaderFocusEstablishedByItsStartCommand() {
        let window = makeWindow()
        defer { window.close() }
        let readerView = KeyboardFocusView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(readerView)
        #expect(window.makeFirstResponder(nil))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        delegate.reader.onBeginWordJump = { #expect(window.makeFirstResponder(readerView)) }
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "s"
        #expect(controller.routeKeyEvent(event))
        event.key = "g"
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.reader.isWordJumpActive)
        #expect(delegate.reader.actions == [.beginWordJump, .wordJumpKey("g")])
    }

    @Test(arguments: [false, true], [NSApplication.willResignActiveNotification, NSWindow.didResignKeyNotification])
    func dictionaryWordSelectionTracksReaderFocusAndCancelsOnDeactivation(fromOutline: Bool, notification: Notification.Name) {
        let window = makeWindow()
        defer { window.close() }
        let readerView = KeyboardFocusView(frame: window.contentView!.bounds)
        let outline = PDFOutlineKeyView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(readerView)
        window.contentView?.addSubview(outline)
        #expect(window.makeFirstResponder(fromOutline ? outline : nil))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        delegate.onLookupDictionary = { delegate.reader.beginWordJumpCommand() }
        delegate.reader.onBeginWordJump = { #expect(window.makeFirstResponder(readerView)) }
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "K"
        event.flags = .shift
        #expect(fromOutline ? controller.routeOutlineGlobalKeyEvent(event) : controller.routeKeyEvent(event))
        #expect(delegate.reader.isWordJumpActive)
        event.eventType = .keyUp
        #expect(controller.routeKeyEvent(event))
        event.eventType = .keyDown
        event.key = "w"
        event.flags = []
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.reader.isWordJumpActive)
        #expect(delegate.reader.actions.contains(.wordJumpKey("w")))
        #expect(delegate.commands == [.lookupDictionary])

        notificationCenter.post(name: notification, object: nil)
        #expect(!delegate.reader.isWordJumpActive)
        #expect(delegate.reader.actions.last == .cancelWordJump)
        delegate.onLookupDictionary = nil
    }

    @Test
    func shortTabPressSwitchesReadingFocusOnRelease() {
        let controller = KeyboardController(
            tabPageOverviewDelay: 10,
            installsKeyMonitor: false,
            notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\t", keyCode: 48)))
        #expect(delegate.focusSwitches == 0)
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "\t", keyCode: 48)))

        #expect(delegate.commands.isEmpty)
        #expect(delegate.focusSwitches == 1)
        #expect(delegate.reader.actions == [])
    }

    @Test
    func longTabPressBeginsMovesAndFinishesPageOverview() async throws {
        let controller = KeyboardController(
            tabPageOverviewDelay: 0.001,
            installsKeyMonitor: false,
            notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\t", keyCode: 48)))
        try await waitForPageOverview(delegate.reader)

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "l", keyCode: 37)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "l", keyCode: 37)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "\t", keyCode: 48)))

        #expect(delegate.commands == [])
        #expect(delegate.readerFocusRequests == 1)
        #expect(delegate.reader.actions == [
            .beginPageOverview,
            .movePageOverview(.next),
            .finishPageOverview
        ])
    }

    @Test(arguments: [false, true])
    func outlineTabUsesTheSameTapAndHoldGesture(holdsTab: Bool) async throws {
        let window = makeWindow()
        defer { window.close() }
        let outline = PDFOutlineKeyView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(outline)
        #expect(window.makeFirstResponder(outline))
        let controller = KeyboardController(
            tabPageOverviewDelay: holdsTab ? 0.001 : 10,
            installsKeyMonitor: false, notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "\t"
        event.physicalKeyCode = 48
        #expect(controller.routeKeyEvent(event))
        #expect(window.firstResponder === outline)
        #expect(delegate.focusSwitches == 0)
        if holdsTab {
            try await waitForPageOverview(delegate.reader)
            event.key = "l"
            #expect(controller.routeKeyEvent(event))
            #expect(window.firstResponder === outline)
            #expect(delegate.reader.actions == [.beginPageOverview, .movePageOverview(.next)])
        }
        event.key = "\t"
        event.eventType = .keyUp
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.commands.isEmpty)
        #expect(delegate.focusSwitches == (holdsTab ? 0 : 1))
        #expect(delegate.readerFocusRequests == (holdsTab ? 1 : 0))
        #expect(delegate.reader.actions == (holdsTab
            ? [.beginPageOverview, .movePageOverview(.next), .finishPageOverview] : []))
    }

    @Test(arguments: [false, true], ["l", "j"])
    func fastTabNavigationPreviewsBeforeTheHoldThreshold(startsInOutline: Bool, key: String) {
        let window = makeWindow()
        defer { window.close() }
        let responder: NSView = startsInOutline
            ? PDFOutlineKeyView(frame: window.contentView!.bounds)
            : KeyboardFocusView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(responder)
        #expect(window.makeFirstResponder(responder))
        let controller = KeyboardController(
            tabPageOverviewDelay: 10,
            installsKeyMonitor: false, notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "\t"
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.reader.actions.isEmpty)
        #expect(window.firstResponder === responder)
        event.key = key
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.reader.actions == [.beginPageOverview, .movePageOverview(key == "l" ? .next : .nextRow)])
        #expect(delegate.commands.isEmpty)
        #expect(window.firstResponder === responder)
        event.eventType = .keyUp
        #expect(controller.routeKeyEvent(event))
        event.key = "\t"
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.reader.actions == [
            .beginPageOverview, .movePageOverview(key == "l" ? .next : .nextRow), .finishPageOverview
        ])
        #expect(delegate.focusSwitches == 0)
        #expect(delegate.readerFocusRequests == 1)
        #expect(delegate.commands.isEmpty)
    }

    @Test(arguments: [false, true])
    func armedTabConsumesUnrelatedKeysWithoutMovingEitherPane(startsInOutline: Bool) {
        let window = makeWindow()
        defer { window.close() }
        let responder: NSView = startsInOutline
            ? PDFOutlineKeyView(frame: window.contentView!.bounds)
            : KeyboardFocusView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(responder)
        #expect(window.makeFirstResponder(responder))
        let controller = KeyboardController(
            tabPageOverviewDelay: 10,
            installsKeyMonitor: false, notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "\t"
        #expect(controller.routeKeyEvent(event))
        for key in ["/", "t", "g", "3"] {
            event.key = key
            event.eventType = .keyDown
            #expect(controller.routeKeyEvent(event))
            event.eventType = .keyUp
            #expect(controller.routeKeyEvent(event))
        }
        #expect(delegate.reader.actions.isEmpty)
        #expect(delegate.commands.isEmpty)
        #expect(window.firstResponder === responder)
        event.key = "\t"
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.focusSwitches == 1)
        #expect(delegate.readerFocusRequests == 0)
    }

    @Test(arguments: [false, true])
    func escapeCancelsTabGestureAndConsumesItsRelease(active: Bool) async throws {
        let window = makeWindow()
        defer { window.close() }
        let outline = PDFOutlineKeyView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(outline)
        #expect(window.makeFirstResponder(outline))
        let controller = KeyboardController(
            tabPageOverviewDelay: active ? 0.001 : 10,
            installsKeyMonitor: false, notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "\t"
        #expect(controller.routeKeyEvent(event))
        if active { try await waitForPageOverview(delegate.reader) }
        event.key = "\u{1b}"
        #expect(controller.routeKeyEvent(event))
        #expect(window.firstResponder === outline)
        // An intervening outline movement must not turn the release into a tap.
        event.key = "j"
        #expect(!controller.routeKeyEvent(event))
        event.key = "\t"
        event.eventType = .keyUp
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.commands.isEmpty)
        #expect(delegate.focusSwitches == 0)
        #expect(delegate.readerFocusRequests == 0)
        #expect(delegate.reader.actions == (active ? [.beginPageOverview, .cancelPageOverview] : []))
        event.eventType = .keyDown
        #expect(controller.routeKeyEvent(event))
        event.eventType = .keyUp
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.focusSwitches == 1)
    }

    @Test
    func galleryEntryResponderChangeRetainsGestureOwnershipAndEscapeRestoresOutline() async throws {
        let window = makeWindow()
        defer { window.close() }
        let outline = PDFOutlineKeyView(frame: window.contentView!.bounds)
        let readerView = KeyboardFocusView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(outline)
        window.contentView?.addSubview(readerView)
        #expect(window.makeFirstResponder(outline))
        let controller = KeyboardController(
            tabPageOverviewDelay: 0.001,
            installsKeyMonitor: false, notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        delegate.reader.onBeginPageOverview = { _ = window.makeFirstResponder(readerView) }
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "\t"
        #expect(controller.routeKeyEvent(event))
        try await waitForPageOverview(delegate.reader)
        #expect(window.firstResponder === readerView)
        event.key = "l"
        #expect(controller.routeKeyEvent(event))
        event.key = "\u{1b}"
        #expect(controller.routeKeyEvent(event))
        #expect(window.firstResponder === outline)
        event.key = "\t"
        event.eventType = .keyUp
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.reader.actions == [.beginPageOverview, .movePageOverview(.next), .cancelPageOverview])
        #expect(delegate.focusSwitches == 0)
    }

    @Test
    func tabPreservesTextInputSettingsAndShiftTab() {
        let window = makeWindow()
        let settingsWindow = makeWindow()
        defer { window.close(); settingsWindow.close() }
        let editor = NSTextView()
        window.contentView?.addSubview(editor)
        #expect(window.makeFirstResponder(editor))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.key = "\t"
        event.physicalKeyCode = 48
        for type: NSEvent.EventType in [.keyDown, .keyUp] {
            event.eventType = type
            event.targetWindow = window
            #expect(!controller.routeKeyEvent(event))
            event.targetWindow = settingsWindow
            #expect(!controller.routeKeyEvent(event))
        }
        #expect(window.makeFirstResponder(nil))
        event.targetWindow = window
        event.eventType = .keyDown
        event.flags = [.shift]
        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.commands.isEmpty)
        #expect(delegate.focusSwitches == 0)
        #expect(delegate.reader.actions.isEmpty)
    }

    @Test(arguments: ["g", "2"])
    func escapeClearsReaderPrefixesBeforeTextActions(prefix: String) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: prefix, keyCode: 0)))
        delegate.reader.textSelectionKeyResult = true
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\u{1b}", keyCode: 53)))
        delegate.reader.textSelectionKeyResult = false
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "G", keyCode: 5)))
        #expect(delegate.commands == [.lastPage])
    }

    @Test
    func repeatedNSearchKeyRoutesEveryEvent() {
        let controller = KeyboardController(
            installsKeyMonitor: false,
            notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "n", keyCode: 45)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "n", keyCode: 45, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "N", keyCode: 45, isRepeat: true)))

        #expect(delegate.commands == [.searchNext, .searchNext, .searchPrevious])
        #expect(delegate.reader.actions == [])
    }

    @Test
    func dScrollsWhenOnlySearchTargetExists() {
        let controller = KeyboardController(
            installsKeyMonitor: false,
            notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.hasSearchTextTarget = true
        delegate.reader.deleteHighlightsResult = true
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "d", keyCode: 2)))

        #expect(delegate.commands == [.largeScrollDown])
        #expect(delegate.reader.actions == [])
    }

    @Test
    func dDeletesHighlightOnceWhileHeldWhenTextSelectionExists() {
        let controller = KeyboardController(
            installsKeyMonitor: false,
            notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.hasNavigableTextSelection = true
        delegate.reader.deleteHighlightsResult = true
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "d", keyCode: 2)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "d", keyCode: 2, isRepeat: true)))
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "d", keyCode: 2)))

        #expect(delegate.commands == [])
        #expect(delegate.reader.actions == [.deleteHighlights])
    }

    @Test
    func uppercaseDScrollsEvenWhenTextSelectionExists() {
        let controller = KeyboardController(
            installsKeyMonitor: false,
            notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.hasNavigableTextSelection = true
        delegate.reader.deleteHighlightsResult = true
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "D", keyCode: 2)))

        #expect(delegate.commands == [.extraLargeScrollDown])
        #expect(delegate.reader.actions == [])
    }

    @Test
    func commandShortcutsPassThroughToAppMenus() {
        let controller = KeyboardController(
            installsKeyMonitor: false,
            notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "q", keyCode: 12, modifierFlags: [.command])))

        #expect(delegate.commands == [])
        #expect(delegate.reader.actions == [])
    }

    @Test(arguments: [NSEvent.ModifierFlags.command, .control, .option])
    func modifiedKeyReleaseStopsContinuousScrolling(modifier: NSEvent.ModifierFlags) async throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        try await waitForHeldScroll(delegate)
        let commands = delegate.commands
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "j", keyCode: 38, modifierFlags: modifier)))
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == commands)

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        #expect(delegate.commands == commands + [.scrollDown])
        #expect(controller.handleKeyEvent(keyEvent(.keyUp, key: "j", keyCode: 38)))
    }

    @Test
    func modifierShortcutStopsContinuousScrollingWithoutBeingConsumed() async throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        try await waitForHeldScroll(delegate)
        let commands = delegate.commands
        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "o", keyCode: 31, modifierFlags: [.command])))
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == commands)
    }

    @Test(arguments: [NSApplication.willResignActiveNotification, NSWindow.didResignKeyNotification])
    func deactivationClearsScrollingAndPendingTabPress(name: Notification.Name) async throws {
        let controller = KeyboardController(
            tabPageOverviewDelay: 0.001,
            installsKeyMonitor: false,
            notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        try await waitForHeldScroll(delegate)
        let commands = delegate.commands
        notificationCenter.post(name: name, object: nil)
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == commands)

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\t", keyCode: 48)))
        notificationCenter.post(name: name, object: nil)
        try await observeHeldKeyTimerTurns()
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "\t", keyCode: 48)))
        #expect(delegate.commands == commands)
        #expect(delegate.reader.actions.isEmpty)
    }

    @Test
    func deactivationDismissesActivePageOverview() async throws {
        let controller = KeyboardController(
            tabPageOverviewDelay: 0.001,
            installsKeyMonitor: false,
            notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\t", keyCode: 48)))
        try await waitForPageOverview(delegate.reader)
        notificationCenter.post(name: NSApplication.willResignActiveNotification, object: nil)
        #expect(delegate.reader.actions == [.beginPageOverview, .cancelPageOverview])
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "\t", keyCode: 48)))
    }

    @Test
    func changingFirstResponderStopsContinuousScrolling() async throws {
        let window = makeWindow()
        defer { window.close() }
        let first = KeyboardFocusView()
        let second = KeyboardFocusView()
        window.contentView?.addSubview(first)
        window.contentView?.addSubview(second)
        #expect(window.makeFirstResponder(first))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate

        let event = WindowKeyboardEvent()
        event.targetWindow = window
        #expect(controller.handleKeyEvent(event))
        try await waitForHeldScroll(delegate)
        let commandsBeforeFocusChange = delegate.commands
        #expect(window.makeFirstResponder(second))
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == commandsBeforeFocusChange)
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "j", keyCode: 38)))
    }

    @Test(arguments: ["g", "1"], [false, true])
    func pendingInputBelongsToItsStartingResponderAndReader(firstKey: String, changesReader: Bool) {
        let window = makeWindow()
        defer { window.close() }
        let first = KeyboardFocusView()
        let second = KeyboardFocusView()
        window.contentView?.addSubview(first)
        window.contentView?.addSubview(second)
        #expect(window.makeFirstResponder(first))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = firstKey
        #expect(controller.handleKeyEvent(event))

        if changesReader {
            delegate.reader = RecordingKeyboardReaderController()
        } else {
            #expect(window.makeFirstResponder(second))
        }
        event.key = firstKey == "g" ? "g" : "2"
        #expect(controller.handleKeyEvent(event))
        #expect(delegate.commands.isEmpty)
        event.key = firstKey == "g" ? "g" : "G"
        #expect(controller.handleKeyEvent(event))
        #expect(delegate.commands == (firstKey == "g" ? [.firstPage] : [.jumpToPage(2)]))
    }

    @Test
    func numericSequenceRetainsItsStartingContextUntilConsumed() {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "1", keyCode: 18)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "2", keyCode: 19)))
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "G", keyCode: 5)))
        #expect(delegate.commands == [.jumpToPage(12)])
    }

    @Test(arguments: ["g", "1", "/", "T", "H", "L", "Z"])
    func startingAnotherCommandStopsHeldScrolling(key: String) async throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        try await waitForHeldScroll(delegate)
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0)))
        let commands = delegate.commands
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == commands)
        #expect(commands.filter { $0 == .scrollDown }.count >= 2)
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "j", keyCode: 38)))
    }

    @Test
    func changingReaderStopsHeldScrollingBeforeItsNextTick() async throws {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "j", keyCode: 38)))
        try await waitForHeldScroll(delegate)
        let commands = delegate.commands
        delegate.reader = RecordingKeyboardReaderController()
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == commands)
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "j", keyCode: 38)))
    }

    @Test(arguments: ["j", "g"])
    func blockingPresentationCancelsInputBeforeItsEditorTakesFocus(key: String) async throws {
        let window = makeWindow()
        defer { window.close() }
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = key
        #expect(controller.routeKeyEvent(event))
        if key == "j" { try await waitForHeldScroll(delegate) }
        let commands = delegate.commands
        let readerActions = delegate.reader.actions
        delegate.hasBlockingReaderPresentation = true
        try await observeHeldKeyTimerTurns()
        #expect(!controller.routeKeyEvent(event))
        event.key = "j"
        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.commands == commands)
        #expect(delegate.reader.actions == readerActions)

        delegate.hasBlockingReaderPresentation = false
        event.key = "g"
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.commands == commands)
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.commands == commands + [.firstPage])
    }

    @Test
    func hidingInputWindowStopsHeldScrolling() async throws {
        let window = makeWindow()
        defer { window.close() }
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        #expect(controller.routeKeyEvent(event))
        try await waitForHeldScroll(delegate)
        let commands = delegate.commands
        window.orderOut(nil)
        try await observeHeldKeyTimerTurns()
        #expect(delegate.commands == commands)
        #expect(!controller.routeKeyEvent(event))
        window.orderFront(nil)
        event.eventType = .keyUp
        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.commands == commands)
    }

    @Test
    func attachedSheetCancelsReaderPrefixesAndBlocksCommands() async throws {
        let window = makeWindow()
        let sheet = makeWindow()
        sheet.orderOut(nil)
        defer {
            window.endSheet(sheet)
            sheet.orderOut(nil)
            sheet.close()
            window.close()
        }
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "g"
        #expect(controller.routeKeyEvent(event))
        window.beginSheet(sheet, completionHandler: nil)
        #expect(window.attachedSheet === sheet)
        #expect(!controller.routeKeyEvent(event))
        event.key = "j"
        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.commands.isEmpty)
        window.endSheet(sheet)
        sheet.orderOut(nil)
        try await waitForTestCondition("The reader sheet finishes detaching") { window.attachedSheet == nil }
        event.key = "g"
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.commands.isEmpty)
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.commands == [.firstPage])
    }

    @Test(arguments: [("H", VimCommand.previousTab), ("L", .nextTab)])
    func uppercaseTabCommandsTakePrecedenceOverTextSelection(key: String, command: VimCommand) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.reader.textSelectionKeyResult = true
        controller.delegate = delegate
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 0, modifierFlags: [.shift])))
        #expect(delegate.commands == [command])
        #expect(delegate.reader.actions.isEmpty)
    }

    @Test(arguments: [
        ("o", UInt16(31), VimCommand.jumpBack),
        ("i", 34, .jumpForward),
        ("O", 34, .jumpBack),
        ("\u{000F}", 0, .jumpBack),
        ("\t", 34, .jumpForward),
        ("\t", 31, .jumpForward),
        ("", 31, .jumpBack)
    ])
    func controlHistoryKeysWorkFromOutline(key: String, keyCode: UInt16, command: VimCommand) {
        let window = makeWindow()
        defer { window.close() }
        let outline = PDFOutlineKeyView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(outline)
        #expect(window.makeFirstResponder(outline))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = key
        event.physicalKeyCode = keyCode
        event.flags = [.control]

        #expect(controller.routeKeyEvent(event))
        #expect(delegate.commands == [command])
        #expect(window.firstResponder === outline)
        event.eventType = .keyUp
        #expect(!controller.routeOutlineGlobalKeyEvent(event))
        #expect(delegate.commands == [command])
    }

    @Test(arguments: [false, true])
    func controlTabPreservesItsNativeShortcut(shifted: Bool) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        let flags: NSEvent.ModifierFlags = shifted ? [.control, .shift] : [.control]

        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: "\t", keyCode: 48, modifierFlags: flags)))
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "\t", keyCode: 48, modifierFlags: flags)))
        #expect(delegate.commands.isEmpty)
        #expect(delegate.focusSwitches == 0)
        #expect(delegate.reader.actions.isEmpty)
    }

    @Test(arguments: ["p", "щ", "ы", "\u{0010}", "\u{0003}"])
    func controlHistoryDoesNotOverrideOtherLayoutCharacters(key: String) {
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 31, modifierFlags: [.control])))
        #expect(!controller.handleKeyEvent(keyEvent(.keyDown, key: key, keyCode: 34, modifierFlags: [.control])))
        #expect(delegate.commands.isEmpty)
    }

    @Test
    func controlHistoryPreservesTextEditorAndWindowOwnership() {
        let window = makeWindow()
        let settingsWindow = makeWindow()
        defer { window.close(); settingsWindow.close() }
        let editor = NSTextView()
        window.contentView?.addSubview(editor)
        #expect(window.makeFirstResponder(editor))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "o"
        event.flags = [.control]
        event.physicalKeyCode = 31
        #expect(!controller.routeKeyEvent(event))
        #expect(window.makeFirstResponder(nil))
        event.targetWindow = settingsWindow
        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.commands.isEmpty)
    }

    @Test(arguments: [
        ("H", VimCommand.previousTab), ("L", .nextTab), ("o", .open), ("O", .openInNewTab),
        ("x", .closeTab), ("X", .restoreClosedTab), ("T", .showTabSwitcher), ("/", .beginSearch),
        ("Z", .showPDFQuickOpen), ("K", .lookupDictionary),
        ("A", .showAIExplanationHistory), ("I", .showAIConversationHistory), ("M", .showHighlights),
        ("[", .previousTab), ("]", .nextTab), ("n", .searchNext), ("N", .searchPrevious)
    ])
    func outlineGlobalCommandsWaitForLocalOutlineHandling(key: String, command: VimCommand) {
        let window = makeWindow()
        defer { window.close() }
        let outline = PDFOutlineKeyView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(outline)
        #expect(window.makeFirstResponder(outline))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        delegate.reader.hasNavigableTextSelection = key == "K"
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = key
        event.flags = key == "K" ? .shift : []

        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.commands.isEmpty)
        #expect(controller.routeOutlineGlobalKeyEvent(event))
        #expect(delegate.commands == [command])
        #expect(delegate.reader.actions.isEmpty)
        event.repeats = true
        #expect(controller.routeOutlineGlobalKeyEvent(event))
        let commands = ["n", "N"].contains(key) ? [command, command] : [command]
        #expect(delegate.commands == commands)
        event.eventType = .keyUp
        #expect(!controller.routeOutlineGlobalKeyEvent(event))
        #expect(delegate.commands == commands)
    }

    @Test(arguments: ["j", "k", "h", "l", "g", "G", "z", "d", "u", "f", "b", " ", "=", "m", "a", "i", "v", "y", "c", "p", "P"])
    func outlineNeverFallsThroughToReaderMovementsOrTextActions(key: String) {
        let window = makeWindow()
        defer { window.close() }
        let outline = PDFOutlineKeyView(frame: window.contentView!.bounds)
        window.contentView?.addSubview(outline)
        #expect(window.makeFirstResponder(outline))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = key

        #expect(!controller.routeKeyEvent(event))
        #expect(!controller.routeOutlineGlobalKeyEvent(event))
        #expect(delegate.commands.isEmpty)
        #expect(delegate.reader.actions.isEmpty)
    }

    @Test(arguments: [false, true])
    func changingReaderCancelsTabOverviewOnItsStartingReader(active: Bool) async throws {
        let controller = KeyboardController(
            tabPageOverviewDelay: active ? 0.001 : 10,
            installsKeyMonitor: false,
            notificationCenter: notificationCenter
        )
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        let startingReader = delegate.reader
        #expect(controller.handleKeyEvent(keyEvent(.keyDown, key: "\t", keyCode: 48)))
        if active {
            try await waitForPageOverview(startingReader)
        }

        delegate.reader = RecordingKeyboardReaderController()
        #expect(!controller.handleKeyEvent(keyEvent(.keyUp, key: "\t", keyCode: 48)))

        #expect(startingReader.actions == (active ? [.beginPageOverview, .cancelPageOverview] : []))
        #expect(delegate.reader.actions.isEmpty)
        #expect(delegate.commands.isEmpty)
    }

    @Test
    func standaloneUpdateWindowKeysRemainAvailableToItsOwnHandler() {
        let readerWindow = makeWindow()
        let updateWindow = makeWindow()
        defer { readerWindow.close(); updateWindow.close() }
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = readerWindow
        let event = WindowKeyboardEvent()
        event.targetWindow = updateWindow

        for key in ["j", "k", "\t", "\u{1b}", "r", "u", "o", "l", "c"] {
            event.key = key
            for type: NSEvent.EventType in [.keyDown, .keyUp] {
                event.eventType = type
                #expect(!controller.routeKeyEvent(event))
            }
        }
        #expect(delegate.commands.isEmpty)
        #expect(delegate.reader.actions.isEmpty)
        #expect(delegate.focusSwitches == 0)
        #expect(delegate.readerFocusRequests == 0)
    }

    @Test
    func readerWindowAndTextInputOwnershipAreCheckedBeforeAI() {
        let readerWindow = makeWindow()
        let settingsWindow = makeWindow()
        defer { readerWindow.close(); settingsWindow.close() }
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = readerWindow
        delegate.reader.isAIInteractionActive = true
        delegate.reader.aiKeyResult = true
        let event = WindowKeyboardEvent()
        event.targetWindow = settingsWindow

        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.reader.actions.isEmpty)
        let editor = NSTextView()
        readerWindow.contentView?.addSubview(editor)
        #expect(readerWindow.makeFirstResponder(editor))
        event.targetWindow = readerWindow
        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.reader.actions.isEmpty)

        #expect(readerWindow.makeFirstResponder(nil))
        #expect(controller.routeKeyEvent(event))
        #expect(delegate.reader.actions == [.aiKey])
        #expect(delegate.commands.isEmpty)
    }

    @Test(arguments: [("o", VimCommand.open), ("Z", .showPDFQuickOpen)])
    func emptyReaderStillRoutesOpenKeys(key: String, command: VimCommand) {
        let window = makeWindow()
        defer { window.close() }
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        delegate.hasActiveReader = false
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = key
        event.flags = key == "Z" ? .shift : []

        #expect(controller.routeKeyEvent(event))
        #expect(delegate.commands == [command])
    }

    @Test(arguments: ["j", "Z"])
    func conversationInputKeepsTypingAndEscapeDismissal(key: String) throws {
        let window = makeWindow()
        defer { window.close() }
        let reader = VellumPDFView(frame: window.contentView!.bounds)
        window.contentView = reader
        let overlay = NSView(frame: reader.bounds)
        reader.document = try makeTextPDF(pages: [[("selection", NSPoint(x: 50, y: 600))]])
        let page = try #require(reader.document?.page(at: 0))
        reader.setCurrentSelection(page.selection(for: NSRange(location: 0, length: 9)), animate: false)
        let editor = NSTextView(frame: overlay.bounds)
        overlay.addSubview(editor)
        reader.addSubview(overlay)
        reader.overlays.aiInteraction.conversationOverlay = overlay
        reader.overlays.aiInteraction.activeConversationModel = AIConversationPopoverModel(context: AIExplanationContext(
            selectedText: "test", currentParagraph: nil, nearbyText: "test", fileName: "test.pdf", pageNumbers: [1]
        ))
        #expect(window.makeFirstResponder(editor))
        let controller = KeyboardController(installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        controller.delegate = delegate
        delegate.readerWindow = window
        delegate.overrideReader = reader
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = key
        event.flags = key == "Z" ? .shift : []

        #expect(!controller.routeKeyEvent(event))
        #expect(window.firstResponder === editor)
        #expect(delegate.commands.isEmpty)
        event.key = "\u{1b}"
        event.flags = []
        #expect(controller.routeKeyEvent(event))
        #expect(!reader.isAIInteractionActive)
        #expect(reader.currentSelection?.string == "selection")
    }

    @Test(arguments: ["window", "selection", "search", "reference", "dictionary", "ai"])
    func tabAndHeldMotionCannotCrossAnInteractionBoundary(_ change: String) async throws {
        let window = makeWindow()
        let replacement = makeWindow()
        defer { window.close(); replacement.close() }
        for key in ["\t", "j"] {
            let controller = KeyboardController(tabPageOverviewDelay: 0.001, installsKeyMonitor: false,
                                                notificationCenter: notificationCenter)
            let delegate = RecordingKeyboardDelegate()
            delegate.readerWindow = window
            controller.delegate = delegate
            let event = WindowKeyboardEvent()
            event.targetWindow = window
            event.key = key
            event.physicalKeyCode = key == "\t" ? 48 : 38
            try #require(controller.routeKeyEvent(event))
            let before = delegate.commands
            switch change {
            case "window": delegate.readerWindow = replacement
            case "selection": delegate.reader.hasNavigableTextSelection = true
            case "search": delegate.reader.hasSearchTextTarget = true
            case "reference": delegate.reader.isReferencePreviewActive = true
            case "dictionary": delegate.reader.isDictionaryInteractionActive = true
            default: delegate.reader.isAIInteractionActive = true
            }
            try await observeHeldKeyTimerTurns()
            #expect(delegate.commands == before)
            #expect(delegate.reader.actions.isEmpty)
            #expect(!delegate.reader.isPageOverviewActive)
            if key == "j" {
                event.repeats = true
                _ = controller.routeKeyEvent(event)
                #expect(delegate.commands == before)
                #expect(delegate.reader.actions.isEmpty)
            }
            event.eventType = .keyUp
            _ = controller.routeKeyEvent(event)
            #expect(delegate.focusSwitches == 0)
        }
    }

    @Test
    func replacingTheDocumentOnTheSameReaderInvalidatesAnArmedTab() throws {
        let window = makeWindow()
        defer { window.close() }
        let reader = VellumPDFView(frame: window.contentView!.bounds)
        window.contentView = reader
        reader.document = PDFDocument()
        let controller = KeyboardController(tabPageOverviewDelay: 10, installsKeyMonitor: false, notificationCenter: notificationCenter)
        let delegate = RecordingKeyboardDelegate()
        delegate.readerWindow = window
        delegate.overrideReader = reader
        controller.delegate = delegate
        let event = WindowKeyboardEvent()
        event.targetWindow = window
        event.key = "\t"
        event.physicalKeyCode = 48
        try #require(controller.routeKeyEvent(event))
        reader.document = PDFDocument()
        event.eventType = .keyUp
        #expect(!controller.routeKeyEvent(event))
        #expect(delegate.focusSwitches == 0)
        #expect(!reader.isPageOverviewActive)
    }

    private func makeWindow() -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        return window
    }

    private func waitForPageOverview(_ reader: RecordingKeyboardReaderController) async throws {
        try await waitForTestCondition("The Tab hold timer starts the gallery") { reader.isPageOverviewActive }
    }

    private func waitForHeldScroll(_ delegate: RecordingKeyboardDelegate) async throws {
        try await waitForTestCondition("The held-key timer repeats scrolling") {
            delegate.commands.filter { $0 == .scrollDown }.count >= 2
        }
    }

    private func observeHeldKeyTimerTurns() async throws {
        // Two live 24 Hz ticks prove the run loop serviced the canceled timer's next deadline.
        var ticks = 0
        let timer = Timer(timeInterval: 1.0 / 24.0, repeats: true) { _ in
            MainActor.assumeIsolated { ticks += 1 }
        }
        RunLoop.main.add(timer, forMode: .common)
        defer { timer.invalidate() }
        try await waitForTestCondition("The positive-control timer advances after cancellation") { ticks >= 2 }
    }

    private func keyEvent(
        _ type: NSEvent.EventType,
        key: String,
        keyCode: UInt16,
        isRepeat: Bool = false,
        modifierFlags: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        NSEvent.keyEvent(
            with: type,
            location: .zero,
            modifierFlags: modifierFlags,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: key,
            charactersIgnoringModifiers: key,
            isARepeat: isRepeat,
            keyCode: keyCode
        )!
    }
}

private final class WindowKeyboardEvent: NSEvent {
    var targetWindow: NSWindow?
    var key = "j"
    var flags: NSEvent.ModifierFlags = []
    var physicalKeyCode: UInt16 = 38
    var eventType: NSEvent.EventType = .keyDown
    var repeats = false
    override var window: NSWindow? { targetWindow }
    override var type: NSEvent.EventType { eventType }
    override var modifierFlags: NSEvent.ModifierFlags { flags }
    override var charactersIgnoringModifiers: String? { key }
    override var keyCode: UInt16 { physicalKeyCode }
    override var isARepeat: Bool { repeats }
}

@MainActor
private final class RecordingKeyboardDelegate: KeyboardControllerDelegate {
    var reader = RecordingKeyboardReaderController()
    var overrideReader: ReaderController?
    var hasActiveReader = true
    var readerWindow: NSWindow?
    var hasBlockingReaderPresentation = false
    var onLookupDictionary: (() -> Void)?
    private(set) var focusSwitches = 0
    private(set) var readerFocusRequests = 0
    private(set) var commands: [VimCommand] = []

    var activeReaderController: ReaderController? {
        hasActiveReader ? overrideReader ?? reader : nil
    }

    func handleVimCommand(_ command: VimCommand) {
        commands.append(command)
        if command == .beginWordJump {
            activeReaderController?.beginWordJumpCommand()
        } else if command == .beginLinkJump {
            activeReaderController?.beginLinkJumpCommand()
        } else if command == .beginLinkPreview {
            activeReaderController?.beginLinkPreviewCommand()
        } else if command == .lookupDictionary {
            onLookupDictionary?()
        }
    }

    func switchReadingFocus() { focusSwitches += 1 }

    func focusReaderContent() { readerFocusRequests += 1 }
}

@MainActor
private final class RecordingKeyboardReaderController: ReaderController {
    var isAIInteractionActive = false
    var isDictionaryInteractionActive = false
    var hasNavigableTextSelection = false
    var hasSearchTextTarget = false
    var isPageOverviewActive = false
    var isWordJumpActive = false
    var isReferencePreviewActive = false
    var deleteHighlightsResult = false
    var aiKeyResult = false
    var dictionaryKeyResult = false
    var textSelectionKeyResult = false
    var onBeginPageOverview: (() -> Void)?
    var onBeginWordJump: (() -> Void)?
    var onWordJumpKey: (() -> Void)?
    private(set) var textSelectionKeys: [String] = []
    private(set) var referencePreviewEventTypes: [NSEvent.EventType] = []
    private(set) var actions: [Action] = []

    func snapshot() -> ReaderSnapshot? { nil }

    func focus() {}

    func beginPageOverview() -> Bool {
        actions.append(.beginPageOverview)
        isPageOverviewActive = true
        onBeginPageOverview?()
        return true
    }

    func movePageOverview(_ navigation: PageOverviewNavigation) -> Bool {
        actions.append(.movePageOverview(navigation))
        return true
    }

    func finishPageOverview() {
        actions.append(.finishPageOverview)
        isPageOverviewActive = false
    }

    func cancelPageOverview() {
        actions.append(.cancelPageOverview)
        isPageOverviewActive = false
    }

    func beginSearchCommand() {
        actions.append(.beginSearch)
    }

    func beginWordJumpCommand() {
        actions.append(.beginWordJump)
        isWordJumpActive = true
        onBeginWordJump?()
    }

    func beginLinkJumpCommand() {
        actions.append(.beginLinkJump)
        isWordJumpActive = true
        onBeginWordJump?()
    }

    func beginLinkPreviewCommand() {
        actions.append(.beginLinkPreview)
        isWordJumpActive = true
        onBeginWordJump?()
    }

    func handleWordJumpKey(_ event: NSEvent) -> Bool {
        actions.append(.wordJumpKey(event.charactersIgnoringModifiers ?? ""))
        onWordJumpKey?()
        return isWordJumpActive
    }

    func cancelWordJump() {
        guard isWordJumpActive else { return }
        actions.append(.cancelWordJump)
        isWordJumpActive = false
    }

    func handleReferencePreviewKey(_ event: NSEvent) -> Bool {
        guard isReferencePreviewActive else { return false }
        referencePreviewEventTypes.append(event.type)
        if event.type == .keyDown, let key = event.charactersIgnoringModifiers {
            actions.append(.referencePreviewKey(key))
            if ["p", "\u{1b}", "\r", "\n", "x"].contains(key), !event.modifierFlags.contains(.control) {
                isReferencePreviewActive = false
            }
        }
        return true
    }

    func cancelLinkPreview() {
        guard isReferencePreviewActive else { return }
        actions.append(.cancelLinkPreview)
        isReferencePreviewActive = false
    }

    func handleAIKeyEvent(_ event: NSEvent) -> Bool {
        actions.append(.aiKey)
        return aiKeyResult
    }

    func handleDictionaryKeyEvent(_ event: NSEvent) -> Bool {
        actions.append(.dictionaryKey(event.charactersIgnoringModifiers ?? ""))
        return dictionaryKeyResult
    }

    func dismissSearch() -> Bool {
        let active = hasSearchTextTarget
        hasSearchTextTarget = false
        return active
    }

    func handleTextSelectionKey(_ rawKey: String, eventType: NSEvent.EventType) -> Bool {
        textSelectionKeys.append(rawKey)
        return textSelectionKeyResult
    }

    func handleTextSelectionKey(_ rawKey: String, eventType: NSEvent.EventType, count: Int) -> Bool {
        actions.append(.countedSelection(rawKey, count))
        return textSelectionKeyResult
    }

    func vimDeleteHighlightsForSelection() -> Bool {
        actions.append(.deleteHighlights)
        return deleteHighlightsResult
    }

    func vimScroll(x: CGFloat, y: CGFloat) {}

    func vimMoveByPage(_ delta: Int) {}

    func vimGoToFirstPage() {}

    func vimGoToLastPage() {}

    func vimGoToPage(_ pageNumber: Int) {}

    func vimGoToDestination(_ destination: PDFDestination) {}

    func vimJumpBack() {}

    func vimJumpForward() {}

    func vimSwapTextSelectionEndpoint() -> Bool {
        actions.append(.swapSelectionEndpoint)
        return hasNavigableTextSelection
    }

    func vimSearchSelectedText() {}

    func vimSearchNext() {}

    func vimSearchPrevious() {}

    func vimRestoreTextSelection() {}

    func vimMaterializeSearchSelection() {}

    func vimSelectInnerWord() { actions.append(.innerWord) }
    func vimSelectInnerParagraph() { actions.append(.innerParagraph) }
    func vimMoveByParagraph(_ delta: Int) { actions.append(.paragraph(delta)) }

    func vimCopySelection() {}

    func vimHighlightSelection(color: NSColor) {}

    func explainSelection() {}

    func vimStartAIConversation() {}

    func vimZoom(by factor: CGFloat) {}

    func vimZoomToPageFit() {}

    func vimZoomToFit() {}

    enum Action: Equatable {
        case beginPageOverview
        case movePageOverview(PageOverviewNavigation)
        case finishPageOverview
        case cancelPageOverview
        case beginSearch
        case beginWordJump
        case beginLinkJump
        case beginLinkPreview
        case wordJumpKey(String)
        case cancelWordJump
        case referencePreviewKey(String)
        case cancelLinkPreview
        case deleteHighlights
        case aiKey
        case dictionaryKey(String)
        case countedSelection(String, Int)
        case innerWord, innerParagraph, paragraph(Int)
        case swapSelectionEndpoint
    }
}

@MainActor
private final class KeyboardFocusView: NSView {
    override var acceptsFirstResponder: Bool { true }
}
