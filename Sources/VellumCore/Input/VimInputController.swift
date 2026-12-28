struct VimInputController {
    static let maximumRepeatCount = 1000
    private(set) var state = VimKeyState()
    private(set) var heldKey: String?

    mutating func clearPendingInput() { state.clearPendingInput() }
    mutating func clearHeldKey() { heldKey = nil }
    mutating func beginHeldKey(_ key: String) { heldKey = key }

    mutating func consumeRepeatCount() -> Int {
        defer { state.clearPendingInput() }
        return min(state.numericPrefix ?? 1, Self.maximumRepeatCount)
    }

    mutating func handleKeyDown(
        _ key: String,
        isRepeat: Bool,
        hasNavigableTextSelection: Bool,
        hasTextActionTarget: Bool
    ) -> VimInputAction {
        if state.pendingKey == .innerObject {
            return isRepeat ? .handled : handleKey(key)
        }
        if VimKeyMap.isContinuousKey(key) {
            let normalized = VimKeyMap.canonicalKey(key)
            if !isRepeat, state.numericPrefix != nil, let command = VimKeyMap.command(for: normalized), command.acceptsCount {
                return commandAction(command)
            }
            state.clearPendingInput()
            guard heldKey != normalized else { return .handled }
            heldKey = normalized
            return .continuousKey(normalized)
        }
        if isRepeat {
            if key == "n" || key == "N", let command = VimKeyMap.command(for: key) {
                state.clearPendingInput()
                return .command(command)
            }
            return VimKeyMap.isHandledKey(key, hasNavigableTextSelection: hasNavigableTextSelection) ? .handled : .ignored
        }
        return handleKey(key, hasNavigableTextSelection: hasNavigableTextSelection, hasTextActionTarget: hasTextActionTarget)
    }

    mutating func handleKeyUp(_ key: String) -> VimInputAction {
        guard let heldKey, VimKeyMap.isReleaseForHeldContinuousKey(key, heldKey: heldKey) else { return .ignored }
        clearHeldKey()
        return .stopContinuousKey
    }

    mutating func handleKey(
        _ key: String,
        hasNavigableTextSelection: Bool = true,
        hasTextActionTarget: Bool = true
    ) -> VimInputAction {
        if state.pendingKey == .innerObject {
            state.clearPendingInput()
            return VimKeyMap.innerObject(for: key).map(VimInputAction.command) ?? .handled
        }
        if state.pendingKey == .visual {
            state.clearPendingInput()
            if key == "i" {
                state.pendingKey = .innerObject
                return .handled
            }
        }
        if state.handleNumericPrefixKey(key) { return .handled }
        // Dedicated uppercase actions cancel g, except gT and gN which are sequences.
        if state.pendingKey == .go, !["G", "H", "L", "X", "O", "K"].contains(key) {
            return handleSequenceCommand(VimKeyMap.gCommand(for: key))
        }
        if key == "g" {
            state.pendingKey = .go
            return .handled
        }
        guard let command = VimKeyMap.command(for: key) else {
            state.clearPendingInput()
            return .ignored
        }
        switch command {
        case .lastPage:
            return handleSequenceCommand(command)
        case .materializeSearchSelection:
            // A search hit becomes a selection immediately. A following i
            // extends the same keystroke into a text object.
            state.clearPendingInput()
            state.pendingKey = .visual
            return hasTextActionTarget && !hasNavigableTextSelection ? .command(command) : .handled
        default:
            return commandAction(command)
        }
    }

    mutating func handleSequenceCommand(_ command: VimCommand?) -> VimInputAction {
        defer { state.clearPendingInput() }
        guard let command else { return .ignored }
        if command == .firstPage || command == .lastPage, let page = state.numericPrefix {
            return .command(.jumpToPage(page))
        }
        return .command(command)
    }

    private mutating func commandAction(_ command: VimCommand) -> VimInputAction {
        let counted = state.numericPrefix != nil && command.acceptsCount
        let count = consumeRepeatCount()
        return .command(counted ? .counted(command, count) : command)
    }
}

enum VimInputAction: Equatable {
    case ignored
    case handled
    case command(VimCommand)
    case continuousKey(String)
    case stopContinuousKey
}
