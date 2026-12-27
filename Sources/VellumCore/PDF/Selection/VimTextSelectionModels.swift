@preconcurrency import AppKit

struct VimTextSelectionNavigationState: Equatable, Sendable {
    var anchorOffset: Int
    var extentOffset: Int
    var preferredX: CGFloat?
    var anchorCaret: VimTextCaret?
    var extentCaret: VimTextCaret?
    var indexedPages: Range<Int>?

    mutating func rebase(by shift: Int, in pages: Range<Int>) {
        indexedPages = pages
        anchorOffset += shift
        extentOffset += shift
        anchorCaret?.offset += shift
        extentCaret?.offset += shift
    }
}

struct VimTextCaret: Equatable, Sendable {
    var offset: Int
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
