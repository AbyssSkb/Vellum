@preconcurrency import AppKit

/// A return address for a temporary layer. AppKit reuses field editors,
/// so remember the owning control instead of the shared text view.
@MainActor
struct ReaderFocusBookmark {
    private weak var window: NSWindow?
    private(set) weak var responder: NSResponder?
    let tabID: PDFTab.ID?
    private let documentID: ObjectIdentifier?

    init(window: NSWindow?, state: AppState?) {
        self.window = window
        tabID = state?.selectedTabID
        documentID = state?.selectedTab?.document.map(ObjectIdentifier.init)
        if let editor = window?.firstResponder as? NSTextView, editor.isFieldEditor,
           let field = editor.delegate as? NSTextField {
            responder = field
        } else {
            responder = window?.firstResponder
        }
    }

    @discardableResult
    func restore(in current: NSWindow?, state: AppState?) -> Bool {
        guard let window, current === window, state?.selectedTabID == tabID,
              state?.selectedTab?.document.map(ObjectIdentifier.init) == documentID,
              state?.canFocusReaderContent != false, window.attachedSheet == nil, NSApp?.modalWindow == nil,
              let view = responder as? NSView, view.window === window, !view.isHiddenOrHasHiddenAncestor,
              !(view is PDFOutlineKeyView) || state?.isOutlineVisible != false else { return false }
        return window.makeFirstResponder(view)
    }

    static func returnFromOverlay(_ bookmark: Self?, to reader: VellumPDFView) {
        guard let window = reader.window, reader.appState?.canFocusReaderContent != false,
              reader.appState == nil || reader.appState?.activeReaderController === reader,
              NSApp?.modalWindow == nil, window.attachedSheet == nil,
              NSApp?.keyWindow == nil || window.isKeyWindow else { return }
        if bookmark?.restore(in: window, state: reader.appState) != true { reader.focus() }
    }
}

/// A queued focus request cannot override newer pane intent or an editor that
/// took focus in the meantime. No native document or editor is retained.
@MainActor
struct ReaderFocusRequest {
    let tabID: PDFTab.ID?
    let documentID: ObjectIdentifier?
    let generation: Int
    private let readerWindowID: ObjectIdentifier?
    private let listGeneration: Int
    private weak var initiatingResponder: NSResponder?

    init(state: AppState, window: NSWindow?, tabID: PDFTab.ID?, documentID: ObjectIdentifier?, generation: Int) {
        self.tabID = tabID
        self.documentID = documentID
        self.generation = generation
        readerWindowID = state.readerWindow.map(ObjectIdentifier.init)
        listGeneration = state.readerListGeneration
        initiatingResponder = window?.firstResponder
    }

    func applies(to state: AppState, in window: NSWindow?) -> Bool {
        guard state.selectedTabID == tabID, state.selectedTab?.document.map(ObjectIdentifier.init) == documentID,
              state.readingFocusGeneration == generation, state.readerWindow.map(ObjectIdentifier.init) == readerWindowID,
              state.readerListGeneration == listGeneration, !state.hasBlockingReaderPresentation,
              window?.attachedSheet == nil else { return false }
        if let current = window?.firstResponder as? NSView, current !== initiatingResponder,
           current.window === window { return false }
        return true
    }
}
