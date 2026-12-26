@preconcurrency import AppKit
import SwiftUI

@MainActor
protocol DictionaryLookupPage: NSView {
    var preferredHeight: CGFloat { get }
    var isEditingContent: Bool { get }
    var isLoading: Bool { get }
    var hasPresentedEntry: Bool { get }
    var webViewCount: Int { get }
    var failureMessage: ToastMessage? { get }
    var allowsEntryActions: Bool { get set }
    var onBack: (() -> Void)? { get set }
    var onDismiss: (() -> Void)? { get set }
    var onLookupMiss: ((String) -> Void)? { get set }
    var onLookupError: ((ToastMessage, Bool) -> Void)? { get set }
    var onPreferredHeightChange: ((CGFloat) -> Void)? { get set }
    var onLoadingChange: ((Bool) -> Void)? { get set }
    var onLinkedWord: ((String, String?, URL?) -> Void)? { get set }
    func lookup(_ word: String, anchor: String?, source: URL?)
    func handleKeyEvent(_ event: NSEvent) -> Bool
    func stopPlaybackAndScrolling()
    func stop()
}

/// Stage linked pages in the window so WebKit can paint them, without resizing or
/// navigating the entry under the cursor. Detached history keeps the live document,
/// including its form values, scroll position, and (for lists) outer scroll view.
@MainActor
final class DictionaryLookupTrail: NSView {
    private(set) var current: any DictionaryLookupPage
    private var pending: (any DictionaryLookupPage)?
    private var history: [any DictionaryLookupPage] = []
    private let makePage: () -> any DictionaryLookupPage
    private var ownsBackKey = false
    var onDismiss: (() -> Void)?
    var onFailure: ((ToastMessage, Bool) -> Void)?
    var onPreferredHeightChange: ((CGFloat) -> Void)?
    var onLoadingChange: ((Bool) -> Void)?

    init(page: any DictionaryLookupPage, makePage: @escaping () -> any DictionaryLookupPage) {
        self.current = page
        self.makePage = makePage
        super.init(frame: .zero)
        connect(page)
        mount(page)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }

    func lookup(_ word: String) {
        cancelPending()
        clearHistory()
        current.onBack = nil
        current.lookup(word, anchor: nil, source: nil)
    }

    private func connect(_ page: any DictionaryLookupPage) {
        page.allowsEntryActions = true
        page.onBack = nil
        page.onDismiss = { [weak self, weak page] in
            guard let self, self.current === page else { return }
            self.onDismiss?()
        }
        page.onLinkedWord = { [weak self, weak page] word, anchor, location in
            guard let self, let page, self.current === page, !page.isLoading, page.hasPresentedEntry else { return }
            self.follow(word, anchor: anchor, location: location)
        }
        page.onPreferredHeightChange = { [weak self, weak page] height in
            guard let self, self.current === page else { return }
            self.onPreferredHeightChange?(height)
        }
        page.onLoadingChange = { [weak self, weak page] loading in
            guard let self, let page else { return }
            if self.pending === page, !loading {
                if page.hasPresentedEntry {
                    self.pending = nil
                    self.history.append(self.current)
                    // Bound retained WebKit pages, but always allow one step back.
                    var cost = self.history.reduce(0) { $0 + $1.webViewCount }
                    while self.history.count > 1 && cost > 8 {
                        let evicted = self.history.removeFirst()
                        cost -= evicted.webViewCount
                        evicted.stop()
                    }
                    self.reveal(page)
                } else if let message = page.failureMessage {
                    self.failed(page, message: message, retained: false)
                }
            } else if self.current === page {
                self.onLoadingChange?(loading)
            }
        }
        page.onLookupMiss = { [weak self, weak page] word in
            guard let page else { return }
            let message = ToastMessage(AppUILanguage.saved().text(.dictionaryNotFound(word)), kind: .warning)
            self?.failed(page, message: message, retained: false)
        }
        page.onLookupError = { [weak self, weak page] message, retained in
            guard let page else { return }
            self?.failed(page, message: message, retained: retained)
        }
    }

    private func failed(_ page: any DictionaryLookupPage, message: ToastMessage, retained: Bool) {
        if pending === page {
            cancelPending()
            onFailure?(message, true)
        } else if current === page {
            onFailure?(message, retained)
        }
    }

    private func follow(_ word: String, anchor: String?, location: URL?) {
        cancelPending()
        current.stopPlaybackAndScrolling()
        let page = makePage()
        pending = page
        connect(page)
        page.allowsEntryActions = false
        page.alphaValue = 0
        page.setAccessibilityHidden(true)
        mount(page, below: current)
        page.lookup(word, anchor: anchor, source: location)
    }

    private func mount(_ page: any DictionaryLookupPage, below other: NSView? = nil) {
        page.frame = bounds
        page.autoresizingMask = [.width, .height]
        addSubview(page, positioned: other == nil ? .above : .below, relativeTo: other)
    }

    private func reveal(_ page: any DictionaryLookupPage) {
        if let responder = window?.firstResponder as? NSView, responder.isDescendant(of: current) {
            window?.makeFirstResponder(self)
        }
        current.stopPlaybackAndScrolling()
        current.allowsEntryActions = false
        current.removeFromSuperview()
        current = page
        page.allowsEntryActions = true
        page.onBack = history.isEmpty ? nil : { [weak self, weak page] in
            guard let self, self.current === page else { return }
            self.goBack()
        }
        onPreferredHeightChange?(page.preferredHeight)
        if page.superview == nil { mount(page) }
        page.layoutSubtreeIfNeeded()
        page.setAccessibilityHidden(false)
        page.alphaValue = 1
    }

    func goBack() {
        guard let previous = history.popLast() else { return }
        cancelPending()
        let discarded = current
        reveal(previous)
        discarded.stop()
    }

    func handleKeyEvent(_ event: NSEvent) -> Bool {
        if event.charactersIgnoringModifiers == "[" {
            if event.type == .keyUp, ownsBackKey { ownsBackKey = false; return true }
            if event.type == .keyDown, !current.isEditingContent,
               event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command,
               !history.isEmpty || (event.isARepeat && ownsBackKey) {
                ownsBackKey = true
                if !event.isARepeat { goBack() }
                return true
            }
        }
        return current.handleKeyEvent(event)
    }

    private func cancelPending() {
        let page = pending
        pending = nil
        page?.stop()
        page?.removeFromSuperview()
    }

    private func clearHistory() {
        history.forEach { $0.stop() }
        history.removeAll()
    }

    func stop() {
        cancelPending()
        clearHistory()
        current.onBack = nil
        current.allowsEntryActions = false
        current.stop()
    }
}

struct DictionaryBackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) { Image(systemName: "chevron.backward") }
            .buttonStyle(DictionaryToolbarButtonStyle())
            .help(AppUILanguage.saved().text(.dictionaryBack) + " (⌘[)")
            .accessibilityLabel(AppUILanguage.saved().text(.dictionaryBack))
    }
}
