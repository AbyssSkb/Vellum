@preconcurrency import AppKit

struct VimTextSelectionNavigationState {
    var anchorOffset: Int
    var extentOffset: Int
    var preferredX: CGFloat?
    var anchorCaret: VimTextCaret?
    var extentCaret: VimTextCaret?
}

struct VimTextCaret {
    let offset: Int
    let pageIndex: Int
    let slotIndex: Int
    let point: NSPoint
    let lineMidY: CGFloat
}

struct VimTextCaretPosition {
    let pageIndex: Int
    let lineIndex: Int
    let slotIndex: Int
}

enum VimTextCharacterClass: Equatable {
    case whitespace
    case word
    case punctuation
}
