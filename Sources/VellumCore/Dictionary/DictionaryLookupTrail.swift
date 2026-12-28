@preconcurrency import AppKit
import SwiftUI

/// Stage linked pages in the window so WebKit can paint them, without resizing or
/// navigating the entry under the cursor. Detached history keeps the live document,
/// including its form values, scroll position, and (for lists) outer scroll view.
@MainActor
final class DictionaryLookupTrail: NSView {
    private(set) var current: DictionaryResultsView
    private var pending: DictionaryResultsView?
    private var history: [DictionaryResultsView] = []
    private var ownsBackKey = false
    var onDismiss: (() -> Void)?
    var onFailure: ((ToastMessage, Bool) -> Void)?
    var onPreferredHeightChange: ((CGFloat) -> Void)?
    var onLoadingChange: ((Bool) -> Void)?

    init(locations: [URL], reusable: DictionaryPopoverView? = nil) {
        current = DictionaryResultsView(locations: locations, reusable: reusable)
        super.init(frame: .zero)
        connect(current)
        mount(current)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }

    func lookup(_ word: String) {
        cancelPending()
        clearHistory()
        current.onBack = nil
        current.lookup(word)
    }

    private func connect(_ page: DictionaryResultsView) {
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
                    var cost = self.history.reduce(0) { $0 + $1.results.count }
                    while self.history.count > 1 && cost > 8 {
                        let evicted = self.history.removeFirst()
                        cost -= evicted.results.count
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
        page.onLookupError = { [weak self, weak page] message, retained in
            guard let page else { return }
            self?.failed(page, message: message, retained: retained)
        }
    }

    private func failed(_ page: DictionaryResultsView, message: ToastMessage, retained: Bool) {
        if pending === page {
            cancelPending()
            onFailure?(message, true)
        } else if current === page {
            onFailure?(message, retained)
        }
    }

    private func follow(_ word: String, anchor: String?, location: URL) {
        cancelPending()
        current.stopPlaybackAndScrolling()
        let page = DictionaryResultsView(locations: current.locations)
        pending = page
        connect(page)
        page.allowsEntryActions = false
        page.alphaValue = 0
        page.setAccessibilityHidden(true)
        mount(page, below: current)
        page.lookup(word, anchor: anchor.map { (location, $0) })
    }

    private func mount(_ page: DictionaryResultsView, below other: NSView? = nil) {
        page.frame = bounds
        page.autoresizingMask = [.width, .height]
        addSubview(page, positioned: other == nil ? .above : .below, relativeTo: other)
    }

    private func reveal(_ page: DictionaryResultsView) {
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
