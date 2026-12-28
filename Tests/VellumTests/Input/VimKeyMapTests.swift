import Testing
@testable import VellumCore

@Suite("Vim key map")
struct VimKeyMapTests {
    @Test
    func tabGestureDoesNotShareTheSidebarToggleCommand() {
        #expect(VimKeyMap.command(for: "\t") == nil)
        #expect(VimKeyMap.command(for: "t") == .toggleOutline)
    }

    @Test(arguments: [("+", "=", VimCommand.zoomIn), ("D", "D", .extraLargeScrollDown), ("U", "U", .extraLargeScrollUp),
                      ("J", "j", .scrollDown), ("k", "k", .scrollUp)])
    func continuousKeysRouteTheirCanonicalCommand(key: String, held: String, command: VimCommand) {
        #expect(VimKeyMap.isContinuousKey(key))
        #expect(VimKeyMap.canonicalKey(key) == held)
        #expect(VimKeyMap.command(for: key) == command)
    }

    @Test(arguments: ["w", "e", "W", "E", "^", "$"])
    func selectionMotionKeysDependOnNavigableSelection(key: String) {
        #expect(!VimKeyMap.isHandledKey(key, hasNavigableTextSelection: false))
        #expect(VimKeyMap.isHandledKey(key, hasNavigableTextSelection: true))
    }

    @Test(arguments: ["H", "L", "K"])
    func dedicatedUppercaseActionsNeverMoveTheSelection(key: String) {
        #expect(!VimKeyMap.isSelectionMotion(key))
        #expect(!VimKeyMap.isContinuousKey(key))
        #expect(VimKeyMap.isSelectionMotion(key.lowercased()))
    }

    @Test(arguments: [
        ("y", VimCommand.copySelection), ("i", .startAIConversation), ("I", .showAIConversationHistory),
        ("a", .explainSelection), ("A", .showAIExplanationHistory), ("/", .beginSearch), ("*", .searchSelectedText),
        ("s", .beginWordJump), ("F", .beginLinkJump), ("f", .pageDown), ("K", .lookupDictionary),
        ("p", .beginLinkPreview), ("M", .showHighlights), ("m", .highlightSelection), ("v", .materializeSearchSelection),
        ("T", .showTabSwitcher), ("Z", .showPDFQuickOpen), ("z", .zoomFit), ("H", .previousTab), ("L", .nextTab)
    ])
    func discreteActionsAreAvailableWithoutSelectionAndSuppressHeldRepeats(key: String, command: VimCommand) {
        #expect(VimKeyMap.command(for: key) == command)
        #expect(!VimKeyMap.isContinuousKey(key))
        var input = VimInputController()
        #expect(input.handleKeyDown(key, isRepeat: true, hasNavigableTextSelection: false, hasTextActionTarget: false) == .handled)
    }

    @Test(arguments: ["P", "S"])
    func unassignedShiftedKeysDoNotStartHintsOrPreviews(key: String) {
        #expect(VimKeyMap.command(for: key) == nil)
        #expect(!VimKeyMap.isHandledKey(key, hasNavigableTextSelection: true))
    }

    @Test(arguments: [("n", VimCommand.searchNext), ("N", .searchPrevious)])
    func searchDirectionSurvivesNativeRepeats(key: String, command: VimCommand) {
        var input = VimInputController()
        for repeated in [false, true] {
            #expect(input.handleKeyDown(key, isRepeat: repeated, hasNavigableTextSelection: false, hasTextActionTarget: false) == .command(command))
        }
    }
}
