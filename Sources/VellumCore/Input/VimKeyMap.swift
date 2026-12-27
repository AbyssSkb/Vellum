enum VimKeyMap {
    static func normalizedContinuousKey(_ key: String) -> String {
        switch key {
        case "+":
            return "="
        case "D", "U", "K":
            return key
        default:
            return key.lowercased()
        }
    }

    static func isContinuousKey(_ key: String) -> Bool {
        switch normalizedContinuousKey(key) {
        case "j", "k", "d", "u", "D", "U", "h", "l", "=", "-":
            return true
        default:
            return false
        }
    }

    static func isReleaseForHeldContinuousKey(_ releasedKey: String, heldKey: String) -> Bool {
        let normalizedReleasedKey = normalizedContinuousKey(releasedKey)
        return normalizedReleasedKey.lowercased() == heldKey.lowercased()
    }

    static func isHandledKey(
        _ key: String,
        hasNavigableTextSelection: Bool,
        hasTextActionTarget: Bool
    ) -> Bool {
        switch key {
        case "g", "G", "H", "L", "O", "N", "T", "Z", "A", "I", "F", "M", "K", "p", "/", "*", "s", "a", "c", "i", "j", "k", "d", "u", "D", "U", "h", "l", "m", "n", " ", "f", "b", "v", "y", "+", "=", "-", "0", "1", "2", "3", "4", "5", "6", "7", "8", "9", "z", "o", "t", "x", "]", "[", "{", "}":
            return true
        case "S", "P":
            return false
        case "w", "e", "^", "$":
            return hasNavigableTextSelection
        default:
            let lowered = key.lowercased()
            return lowered != key && isHandledKey(
                lowered,
                hasNavigableTextSelection: hasNavigableTextSelection,
                hasTextActionTarget: hasTextActionTarget
            )
        }
    }

    static func lowercaseFallback(for key: String) -> String? {
        guard key != "F", key != "M", key != "Z", key != "K" else { return nil }
        let lowered = key.lowercased()
        guard lowered != key else { return nil }

        switch lowered {
        case "c", "j", "k", "d", "u", "h", "l", "m", "f", "b", "v", "w", "e", "n", "o", "t", "x", "y", "z":
            return lowered
        default:
            return nil
        }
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
        switch key {
        case "t":
            return .toggleOutline
        case "/":
            return .beginSearch
        case "*":
            return .searchSelectedText
        case "s":
            return .beginWordJump
        case "F":
            return .beginLinkJump
        case "p":
            return .beginLinkPreview
        case "n":
            return .searchNext
        case "N":
            return .searchPrevious
        case "H":
            return .previousTab
        case "L":
            return .nextTab
        case "X":
            return .restoreClosedTab
        case "O":
            return .openInNewTab
        case "T":
            return .showTabSwitcher
        case "Z":
            return .showPDFQuickOpen
        case "A":
            return .showAIExplanationHistory
        case "I":
            return .showAIConversationHistory
        case "j":
            return .scrollDown
        case "k":
            return .scrollUp
        case "d":
            return .largeScrollDown
        case "u":
            return .largeScrollUp
        case "D":
            return .extraLargeScrollDown
        case "U":
            return .extraLargeScrollUp
        case "h":
            return .scrollLeft
        case "l":
            return .scrollRight
        case "a":
            return .explainSelection
        case "i":
            return .startAIConversation
        case "K":
            return .lookupDictionary
        case "c":
            return .cycleHighlightColor
        case "m":
            return .highlightSelection
        case "M":
            return .showHighlights
        case "v":
            return .materializeSearchSelection
        case "{":
            return .previousParagraph
        case "}":
            return .nextParagraph
        case "y":
            return .copySelection
        case " ", "f":
            return .pageDown
        case "b":
            return .pageUp
        case "+", "=":
            return .zoomIn
        case "-":
            return .zoomOut
        case "0":
            return .zoomPageFit
        case "z":
            return .zoomFit
        case "o":
            return .open
        case "x":
            return .closeTab
        case "]":
            return .nextTab
        case "[":
            return .previousTab
        default:
            return nil
        }
    }

    static func repeatableCommand(for key: String) -> VimCommand? {
        switch key {
        case "n":
            return .searchNext
        case "N":
            return .searchPrevious
        default:
            return nil
        }
    }

    static func continuousCommand(for key: String) -> VimCommand? {
        switch key {
        case "j":
            return .scrollDown
        case "k":
            return .scrollUp
        case "d":
            return .largeScrollDown
        case "u":
            return .largeScrollUp
        case "D":
            return .extraLargeScrollDown
        case "U":
            return .extraLargeScrollUp
        case "h":
            return .scrollLeft
        case "l":
            return .scrollRight
        case "=":
            return .zoomIn
        case "-":
            return .zoomOut
        default:
            return nil
        }
    }
}
