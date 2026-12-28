enum VimKeyMap {
    // Only these shifted keys share their lowercase action. In particular, K, H,
    // L and N must not fall through to selection or scrolling commands.
    static func canonicalKey(_ key: String) -> String {
        switch key {
        case "B", "C", "E", "J", "V", "W", "Y": key.lowercased()
        case "+": "="
        default: key
        }
    }

    static func isSelectionMotion(_ key: String) -> Bool {
        switch canonicalKey(key) {
        case "h", "j", "k", "l", "w", "b", "e", "^", "$": true
        default: false
        }
    }

    static func isHandledKey(_ key: String, hasNavigableTextSelection: Bool) -> Bool {
        guard key.utf8.count == 1 else { return false }
        return key == "g" || ("1"..."9").contains(key) || command(for: key) != nil
            || (hasNavigableTextSelection && isSelectionMotion(key))
    }

    static func isContinuousKey(_ key: String) -> Bool {
        switch canonicalKey(key) {
        case "j", "k", "d", "u", "D", "U", "h", "l", "=", "-": true
        default: false
        }
    }

    static func isReleaseForHeldContinuousKey(_ releasedKey: String, heldKey: String) -> Bool {
        canonicalKey(releasedKey).lowercased() == heldKey.lowercased()
    }

    static func gCommand(for key: String) -> VimCommand? {
        switch key {
        case "g": .firstPage
        case "t": .nextTab
        case "T": .previousTab
        case "v": .restoreTextSelection
        case "n": .nextHighlight
        case "N": .previousHighlight
        default: nil
        }
    }

    static func innerObject(for key: String) -> VimCommand? {
        switch key {
        case "w": .selectInnerWord
        case "p": .selectInnerParagraph
        default: nil
        }
    }

    static func command(for key: String) -> VimCommand? {
        switch canonicalKey(key) {
        case "o": .open
        case "O": .openInNewTab
        case "x": .closeTab
        case "X": .restoreClosedTab
        case "[", "H": .previousTab
        case "]", "L": .nextTab
        case "T": .showTabSwitcher
        case "Z": .showPDFQuickOpen
        case "t": .toggleOutline
        case "j": .scrollDown
        case "k": .scrollUp
        case "d": .largeScrollDown
        case "u": .largeScrollUp
        case "D": .extraLargeScrollDown
        case "U": .extraLargeScrollUp
        case "h": .scrollLeft
        case "l": .scrollRight
        case " ", "f": .pageDown
        case "b": .pageUp
        case "G": .lastPage
        case "{": .previousParagraph
        case "}": .nextParagraph
        case "=": .zoomIn
        case "-": .zoomOut
        case "0": .zoomPageFit
        case "z": .zoomFit
        case "/": .beginSearch
        case "*": .searchSelectedText
        case "n": .searchNext
        case "N": .searchPrevious
        case "s": .beginWordJump
        case "F": .beginLinkJump
        case "p": .beginLinkPreview
        case "v": .materializeSearchSelection
        case "y": .copySelection
        case "c": .cycleHighlightColor
        case "m": .highlightSelection
        case "M": .showHighlights
        case "K": .lookupDictionary
        case "a": .explainSelection
        case "A": .showAIExplanationHistory
        case "i": .startAIConversation
        case "I": .showAIConversationHistory
        default: nil
        }
    }
}
