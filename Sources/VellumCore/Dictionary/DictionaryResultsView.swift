@preconcurrency import AppKit
import SwiftUI

@MainActor
final class DictionaryResultsView: NSView {
    var onDismiss: (() -> Void)?
    var onLookupError: ((ToastMessage, Bool) -> Void)?
    var onPreferredHeightChange: ((CGFloat) -> Void)?
    var onLoadingChange: ((Bool) -> Void)?
    var onLinkedWord: ((String, String?, URL) -> Void)?
    var onBack: (() -> Void)? {
        didSet { header.rootView.onBack = onBack }
    }
    var allowsEntryActions = true {
        didSet { results.forEach { $0.allowsEntryActions = allowsEntryActions } }
    }
    var isEditingContent: Bool { results.contains(where: \.isEditingContent) }
    var hasPresentedEntry: Bool { results.contains(where: \.hasPresentedEntry) }
    var failureMessage: ToastMessage? { results.lazy.compactMap(\.failureMessage).first }
    private(set) var preferredHeight: CGFloat = 160
    private(set) var isLoading = false
    private(set) var results: [DictionaryPopoverView]
    let locations: [URL]

    // A lone WebKit document owns its vertical viewport. A list instead sizes
    // each document to its contents and scrolls the stack under a fixed header.
    private let scrollView: NSScrollView?
    private var content: NSView { scrollView?.documentView ?? self }
    private let header: NSHostingView<DictionaryResultsHeader>
    private var generation = UUID()
    private var audioGeneration = UUID()
    private var outstanding = 0
    private var pendingG = false
    private struct ScrollTarget {
        weak var view: DictionaryPopoverView?
        let keyCode: UInt16
    }
    private var scrollTarget: ScrollTarget?
    private var pendingAnchor: (location: URL, id: String)?
    private var verticalTimer: Timer?
    private var verticalKeyCode: UInt16?

    init(locations: [URL], reusable: DictionaryPopoverView? = nil) {
        precondition(!locations.isEmpty)
        self.locations = locations
        let grouped = locations.count > 1
        if grouped {
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.documentView = FlippedDictionaryResultsView()
            scrollView = scroll
        } else {
            scrollView = nil
        }
        results = locations.map { location in
            if !grouped, let reusable, reusable.location == location { return reusable }
            return DictionaryPopoverView(location: location, showsDictionaryName: grouped)
        }
        header = NSHostingView(rootView: DictionaryResultsHeader(height: grouped ? 42 : 43))
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = VellumColors.panelColor.cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = VellumColors.borderColor.cgColor
        layer?.masksToBounds = true
        if let scrollView { addSubview(scrollView) }
        header.rootView.onDismiss = { [weak self] in self?.onDismiss?() }
        addSubview(header)
        for result in results { mount(result) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let height = min(header.rootView.height, bounds.height)
        header.frame = NSRect(x: 0, y: bounds.height - height, width: bounds.width, height: height)
        let viewport = NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - height)
        if let scrollView { scrollView.frame = viewport }
        else { results.first?.frame = viewport }
        layoutResults()
    }

    private func mount(_ view: DictionaryPopoverView) {
        view.allowsEntryActions = allowsEntryActions
        view.onLinkedWord = { [weak self] word, anchor, location in
            self?.onLinkedWord?(word, anchor, location)
        }
        view.onPlay = { [weak self, weak view] in
            guard let self else { return }
            self.audioGeneration = UUID()
            for other in self.results where other !== view { other.stopAudio() }
        }
        view.onEditingBegan = { [weak self] in
            guard let self else { return }
            self.pendingG = false
            self.cancelVerticalTimer()
            self.scrollTarget?.view?.endKeyboardScroll()
            if self.scrollView == nil { self.scrollTarget = nil }
        }
        view.onPreferredHeightChange = { [weak self] _ in self?.layoutResults() }
        content.addSubview(view)
    }

    func lookup(_ text: String, anchor: (location: URL, id: String)? = nil) {
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else {
            onLookupError?(ToastMessage(AppUILanguage.saved().text(.dictionaryNoSelection), kind: .warning), hasPresentedEntry)
            return
        }
        header.rootView.word = word
        generation = UUID()
        audioGeneration = UUID()
        stopVerticalScroll()
        scrollTarget = nil
        pendingG = false
        if let scrollView {
            pendingAnchor = anchor
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
        // A previous miss may have removed a dictionary from the visible list.
        if results.count != locations.count {
            var remaining = results[...]
            results = locations.map { location in
                if remaining.first?.location == location { return remaining.removeFirst() }
                let view = DictionaryPopoverView(location: location, showsDictionaryName: scrollView != nil)
                mount(view)
                return view
            }
        }
        let id = generation
        outstanding = results.count
        isLoading = true
        onLoadingChange?(true)
        for view in results {
            view.isHidden = false
            view.onCompletion = { [weak self, weak view] outcome in
                guard let self, let view, self.generation == id, self.isLoading else { return }
                view.onCompletion = nil
                switch outcome {
                case .missing: view.isHidden = true
                case let .failed(message, retained) where self.scrollView == nil:
                    self.isLoading = false
                    if retained {
                        self.header.rootView.word = view.word
                        self.onLoadingChange?(false)
                    }
                    self.onLookupError?(message, retained)
                    return
                default: break
                }
                self.finished(word, id: id)
            }
            view.lookup(word, anchor: view.location == anchor?.location ? anchor?.id : nil)
        }
        layoutResults()
    }

    private func finished(_ word: String, id: UUID) {
        outstanding -= 1
        guard outstanding == 0 else { return }
        results.removeAll { view in
            guard view.isHidden else { return false }
            view.stop()
            view.removeFromSuperview()
            return true
        }
        isLoading = false
        guard let first = results.first else {
            onLookupError?(ToastMessage(AppUILanguage.saved().text(.dictionaryNotFound(word)), kind: .warning), false)
            return
        }
        if scrollView == nil { header.rootView.word = first.word }
        layoutResults()
        onLoadingChange?(false)
        scrollToPendingAnchor(id: id)
        if allowsEntryActions, AppPreferences.automaticallyPronouncesDictionary() {
            playFirst(at: 0, generation: id, audio: audioGeneration)
        }
    }

    private func scrollToPendingAnchor(id: UUID) {
        guard let anchor = pendingAnchor, let view = results.first(where: { $0.location == anchor.location }) else { return }
        view.webView.callAsyncJavaScript("return document.getElementById(anchor)?.getBoundingClientRect().top ?? null;",
                                        arguments: ["anchor": anchor.id], in: nil, in: .defaultClient) { [weak self, weak view] result in
            guard let self, let scrollView = self.scrollView, let view, self.pendingAnchor != nil, self.generation == id else { return }
            self.pendingAnchor = nil
            guard case let .success(value) = result,
                  let offset = value as? Double, offset.isFinite else { return }
            let point = view.webView.convert(NSPoint(x: 0, y: offset), to: self.content)
            // Align to the clip view's pixel grid so reattaching a live page preserves its scroll origin.
            let alignedY = self.content.backingAlignedRect(NSRect(origin: point, size: .zero),
                                                           options: .alignAllEdgesNearest).minY
            self.scroll(to: alignedY, in: scrollView)
        }
    }

    private func playFirst(at index: Int, generation id: UUID, audio: UUID, reportMissing: Bool = false) {
        guard generation == id, audioGeneration == audio else { return }
        guard results.indices.contains(index) else {
            if reportMissing { results.first(where: \.hasPresentedEntry)?.reportPronunciationUnavailable() }
            return
        }
        let view = results[index]
        view.preferredPronunciation { [weak self, weak view] link in
            guard let self, self.generation == id, self.audioGeneration == audio,
                  reportMissing || AppPreferences.automaticallyPronouncesDictionary() else { return }
            if let link, let view { view.playPronunciation(link, automatically: !reportMissing) }
            else { self.playFirst(at: index + 1, generation: id, audio: audio, reportMissing: reportMissing) }
        }
    }

    func stopPlaybackAndScrolling() {
        audioGeneration = UUID()
        pendingAnchor = nil
        stopVerticalScroll()
        scrollTarget = nil
        pendingG = false
        results.forEach { $0.stopPlaybackAndScrolling() }
    }

    func stop() {
        generation = UUID()
        stopVerticalScroll()
        scrollTarget = nil
        pendingG = false
        results.forEach { $0.stop() }
    }

    func handleKeyEvent(_ event: NSEvent) -> Bool {
        let key = event.charactersIgnoringModifiers ?? ""
        // A list hold interrupted by editing still owns its eventual release.
        if event.type == .keyUp, event.keyCode == verticalKeyCode {
            stopVerticalScroll()
            return true
        }
        if event.type == .keyUp, event.keyCode == scrollTarget?.keyCode {
            endWebScroll()
            return true
        }
        if key != "\u{1b}", isEditingContent { return false }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            pendingG = false
            stopVerticalScroll()
            endWebScroll()
            return false
        }
        if key == "p", event.modifierFlags.contains(.shift) { return false }
        let navigationKeys = ["j", "k", "h", "l", "d", "u", "f", "b", " ", "g", "G", "p", "\u{1b}"]
        if event.type == .keyUp { return navigationKeys.contains(key) }
        guard event.type == .keyDown else { return false }
        if key != "g" { pendingG = false }
        if ["j", "k", "h", "l"].contains(key) {
            guard !event.isARepeat, verticalKeyCode != event.keyCode, scrollTarget?.keyCode != event.keyCode else { return true }
            stopVerticalScroll()
            endWebScroll()
            if let scrollView, key == "j" || key == "k" {
                verticalKeyCode = event.keyCode
                let delta: CGFloat = key == "j" ? 11.2 : -11.2
                scroll(to: scrollView.contentView.bounds.minY + delta, in: scrollView)
                let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self, weak scrollView] _ in
                    MainActor.assumeIsolated {
                        guard let scrollView else { return }
                        self?.scroll(to: scrollView.contentView.bounds.minY + delta, in: scrollView)
                    }
                }
                verticalTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            } else {
                let visible = scrollView?.contentView.bounds ?? bounds
                if let target = results.first(where: { $0.frame.intersects(visible) }) ?? results.first {
                    scrollTarget = ScrollTarget(view: target, keyCode: event.keyCode)
                    target.startKeyboardScroll(key)
                }
            }
            return true
        }
        stopVerticalScroll()
        endWebScroll()
        let script: String
        let height = scrollView?.contentView.bounds.height ?? 0
        var y = scrollView?.contentView.bounds.minY ?? 0
        switch key {
        case "\u{1b}":
            if !event.isARepeat { onDismiss?() }
            return true
        case "p":
            if !event.isARepeat, !isLoading {
                audioGeneration = UUID()
                playFirst(at: 0, generation: generation, audio: audioGeneration, reportMissing: true)
            }
            return true
        case "d": y += height / 2; script = "by(0,window.innerHeight/2)"
        case "u": y -= height / 2; script = "by(0,-window.innerHeight/2)"
        case "f", " ": y += height; script = "by(0,window.innerHeight)"
        case "b": y -= height; script = "by(0,-window.innerHeight)"
        case "g":
            guard !event.isARepeat else { return true }
            guard pendingG else { pendingG = true; return true }
            pendingG = false
            y = 0
            script = "edge(false)"
        case "G":
            guard !event.isARepeat else { return true }
            y = content.bounds.height
            script = "edge(true)"
        default: return false
        }
        if let scrollView { scroll(to: y, in: scrollView) }
        else { results.first?.scroll(script) }
        return true
    }

    private func scroll(to position: CGFloat, in scrollView: NSScrollView) {
        let y = max(0, min(position, max(0, content.bounds.height - scrollView.contentView.bounds.height)))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func endWebScroll() {
        scrollTarget?.view?.endKeyboardScroll()
        scrollTarget = nil
    }

    private func cancelVerticalTimer() {
        verticalTimer?.invalidate()
        verticalTimer = nil
    }

    private func stopVerticalScroll() {
        cancelVerticalTimer()
        verticalKeyCode = nil
    }

    private func layoutResults() {
        let height: CGFloat
        if let scrollView {
            let width = max(1, scrollView.contentView.bounds.width)
            var y: CGFloat = 0
            for view in results where !view.isHidden {
                let height = max(160, view.preferredHeight)
                view.frame = NSRect(x: 0, y: y, width: width, height: height)
                y += height
            }
            content.frame = NSRect(x: 0, y: 0, width: width, height: max(y, scrollView.contentView.bounds.height))
            height = max(160, y + header.rootView.height)
        } else {
            height = results.first.map { $0.preferredHeight + header.rootView.height } ?? 160
        }
        if abs(preferredHeight - height) > 0.5 { preferredHeight = height; onPreferredHeightChange?(height) }
    }
}

private struct DictionaryResultsHeader: View {
    let height: CGFloat
    var word = ""
    var onBack: (() -> Void)?
    var onDismiss: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let onBack { DictionaryBackButton(action: onBack) }
                Text(word.isEmpty ? AppUILanguage.saved().text(.dictionaryTitle) : word)
                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                Button { onDismiss?() } label: { Image(systemName: "xmark") }
                    .buttonStyle(DictionaryToolbarButtonStyle())
                    .help(AppUILanguage.saved().text(.dictionaryClose))
                    .accessibilityLabel(AppUILanguage.saved().text(.dictionaryClose))
            }
            .padding(.horizontal, 10).frame(height: height - 1)
            VellumDivider(axis: .horizontal).frame(height: 1)
        }
        .foregroundStyle(VellumColors.foregroundColor)
        .background(VellumColors.panelColor)
        .environment(\.colorScheme, .dark)
    }
}

private final class FlippedDictionaryResultsView: NSView {
    override var isFlipped: Bool { true }
}
