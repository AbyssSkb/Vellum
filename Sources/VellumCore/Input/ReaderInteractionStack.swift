@preconcurrency import AppKit

/// Project the live controllers, not a second set of booleans maintained by
/// individual presenters. A single event traverses one immutable ordering.
struct ReaderInteractionStack: Sequence, IteratorProtocol, Equatable {
    enum Mode: Int {
        case nativeInput, dictionary, ai, shortcuts, labels, reference, gallery, outline
        case bindings, prefix, dictionaryLookup, selection, search, normal
    }

    private var modes: UInt16 = 0

    @MainActor
    init(reader: ReaderController?, responder: NSResponder?) {
        if Self.usesNativeInput(responder, reader: reader) { include(.nativeInput) }
        if reader?.isDictionaryInteractionActive == true { include(.dictionary) }
        if reader?.isAIInteractionActive == true { include(.ai) }
        include(.shortcuts)
        if reader?.isWordJumpActive == true { include(.labels) }
        if reader?.isReferencePreviewActive == true { include(.reference) }
        if reader?.isPageOverviewActive == true { include(.gallery) }
        if responder is PDFOutlineKeyView { include(.outline) }
        include(.bindings)
        if reader?.isWaitingForDictionary == true { include(.dictionaryLookup) }
        if reader?.hasAnyTextSelection == true { include(.selection) }
        if reader?.isSearchInteractionActive == true { include(.search) }
        include(.normal)
    }

    mutating func include(_ mode: Mode) { modes |= 1 << mode.rawValue }
    func contains(_ mode: Mode) -> Bool { modes & (1 << mode.rawValue) != 0 }

    mutating func next() -> Mode? {
        guard modes != 0 else { return nil }
        let index = modes.trailingZeroBitCount
        modes &= modes - 1
        return Mode(rawValue: index)
    }

    @MainActor
    private static func usesNativeInput(_ responder: NSResponder?, reader: ReaderController?) -> Bool {
        guard let view = responder as? NSView else { return false }
        if view is NSTextView || view is NSTextField {
            // The composer owns Escape and marked text; its other keys pass
            // straight to AppKit. Unrelated editors always outrank overlays.
            guard let reader = reader as? VellumPDFView, reader.isAIInteractionActive else { return true }
            let ai = reader.overlays.aiInteraction
            if let overlay = ai.conversationOverlay, view.isDescendant(of: overlay) { return false }
            if let overlay = ai.explanationOverlay, view.isDescendant(of: overlay) { return false }
            return true
        }
        if reader?.isAIInteractionActive != true {
            var current: NSView? = view
            while let candidate = current {
                if candidate is AIExplanationWebView { return true }
                current = candidate.superview
            }
        }
        return false
    }
}

/// A timer or multi-key command may continue only under its original owner.
/// Only an explicit transition (e.g. entering the gallery) may rebind focus.
@MainActor
struct ReaderInputContext {
    private(set) weak var window: NSWindow?
    private(set) weak var reader: ReaderController?
    private let windowID: ObjectIdentifier?
    private let registeredWindowID: ObjectIdentifier?
    private let readerID: ObjectIdentifier?
    private let documentID: ObjectIdentifier?
    private var responderID: ObjectIdentifier?
    private(set) var stack: ReaderInteractionStack

    init(window: NSWindow?, delegate: KeyboardControllerDelegate?, stack: ReaderInteractionStack) {
        self.window = window
        reader = delegate?.activeReaderController
        windowID = window.map(ObjectIdentifier.init)
        registeredWindowID = delegate?.readerWindow.map(ObjectIdentifier.init)
        readerID = reader.map(ObjectIdentifier.init)
        documentID = (reader as? VellumPDFView)?.document.map(ObjectIdentifier.init)
        responderID = window?.firstResponder.map(ObjectIdentifier.init)
        self.stack = stack
    }

    mutating func acceptTransition() {
        responderID = window?.firstResponder.map(ObjectIdentifier.init)
        stack = ReaderInteractionStack(reader: reader, responder: window?.firstResponder)
    }

    func matches(_ delegate: KeyboardControllerDelegate?, current: ReaderInteractionStack? = nil) -> Bool {
        guard NSApp?.modalWindow == nil, delegate?.hasBlockingReaderPresentation != true,
              registeredWindowID == delegate?.readerWindow.map(ObjectIdentifier.init),
              windowID == window.map(ObjectIdentifier.init), window?.isVisible != false, window?.attachedSheet == nil,
              readerID == delegate?.activeReaderController.map(ObjectIdentifier.init),
              documentID == (reader as? VellumPDFView)?.document.map(ObjectIdentifier.init),
              responderID == window?.firstResponder.map(ObjectIdentifier.init) else { return false }
        return stack == (current ?? ReaderInteractionStack(reader: reader, responder: window?.firstResponder))
    }
}
