@preconcurrency import AppKit
import SwiftUI

@MainActor
final class DictionaryResultsView: NSView, DictionaryLookupPage {
    var onDismiss: (() -> Void)?
    var onLookupMiss: ((String) -> Void)?
    var onLookupError: ((ToastMessage, Bool) -> Void)?
    var onPreferredHeightChange: ((CGFloat) -> Void)?
    var onLoadingChange: ((Bool) -> Void)?
    var onLinkedWord: ((String, String?, URL?) -> Void)?
    var onBack: (() -> Void)? {
        didSet { header.rootView.onBack = onBack }
    }
    var allowsEntryActions = true {
        didSet { results.forEach { $0.allowsEntryActions = allowsEntryActions } }
    }
    var isEditingContent: Bool { results.contains(where: \.isEditingContent) }
    var hasPresentedEntry: Bool { results.contains(where: \.hasPresentedEntry) }
    var webViewCount: Int { results.count }
    var failureMessage: ToastMessage? { results.lazy.compactMap(\.failureMessage).first }
    private(set) var preferredHeight: CGFloat = 160
    private(set) var isLoading = false
    private(set) var results: [DictionaryPopoverView] = []
    private(set) var locations: [URL] = []
    private let scrollView = NSScrollView()
    private let content = FlippedDictionaryResultsView()
    private let header = NSHostingView(rootView: DictionaryResultsHeader(word: "", onDismiss: {}))
    private var generation = UUID()
    private var audioGeneration = UUID()
    private var outstanding = 0
    private var pendingG = false
    private struct HorizontalTarget {
        weak var view: DictionaryPopoverView?
        let keyCode: UInt16
    }
    private var horizontalTarget: HorizontalTarget?
    private var pendingAnchor: (location: URL, id: String)?
    private var verticalTimer: Timer?
    private var verticalKeyCode: UInt16?

    override init(frame: NSRect) {
        super.init(frame: frame)
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = content
        wantsLayer = true
        layer?.backgroundColor = VellumColors.panelColor.cgColor
        layer?.cornerRadius = 8
        layer?.borderWidth = 1
        layer?.borderColor = VellumColors.borderColor.cgColor
        layer?.masksToBounds = true
        addSubview(scrollView)
        addSubview(header)
    }

    convenience init() { self.init(frame: .zero) }
    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let headerHeight = min(42, bounds.height)
        header.frame = NSRect(x: 0, y: bounds.height - headerHeight, width: bounds.width, height: headerHeight)
        scrollView.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - headerHeight))
        layoutResults()
    }

    func lookup(_ word: String) {
        lookup(word, anchor: nil, source: nil)
    }

    func lookup(_ word: String, anchor: String?, source: URL?) {
        header.rootView = DictionaryResultsHeader(word: word, onBack: onBack) { [weak self] in self?.onDismiss?() }
        generation = UUID()
        audioGeneration = UUID()
        stopVerticalScroll()
        horizontalTarget = nil
        pendingAnchor = source.flatMap { location in anchor.map { (location, $0) } }
        scrollView.contentView.scroll(to: .zero)
        scrollView.reflectScrolledClipView(scrollView.contentView)
        let id = generation
        results.forEach { $0.stop(); $0.removeFromSuperview() }
        locations = AppPreferences.dictionaryLocations()
        results = locations.map { DictionaryPopoverView(location: $0) }
        outstanding = results.count
        isLoading = true
        onLoadingChange?(true)
        for (location, view) in zip(locations, results) {
            view.automaticallyPlays = false
            view.allowsEntryActions = allowsEntryActions
            view.onDismiss = { [weak self] in self?.onDismiss?() }
            view.onLinkedWord = { [weak self] word, anchor, location in
                self?.onLinkedWord?(word, anchor, location)
            }
            view.onPlay = { [weak self, weak view] in
                guard let self else { return }
                self.audioGeneration = UUID()
                self.results.filter { $0 !== view }.forEach { $0.stopAudio() }
            }
            view.onEditingBegan = { [weak self] in
                self?.cancelVerticalTimer()
                self?.horizontalTarget?.view?.endKeyboardScroll()
            }
            view.onPreferredHeightChange = { [weak self] _ in self?.layoutResults() }
            view.onLookupMiss = { [weak self, weak view] _ in
                guard let self, let view, self.generation == id else { return }
                view.isHidden = true
                self.finished(word, id: id)
            }
            view.onLoadingChange = { [weak self] loading in
                guard !loading, let self, self.generation == id else { return }
                self.finished(word, id: id)
            }
            content.addSubview(view)
            view.lookup(word, anchor: location == source ? anchor : nil, source: location)
        }
        if results.isEmpty { finished(word, id: id) }
        layoutResults()
    }

    private func finished(_ word: String, id: UUID) {
        guard isLoading, generation == id else { return }
        outstanding -= 1
        guard outstanding <= 0 else { return }
        results.filter(\.isHidden).forEach { $0.stop(); $0.removeFromSuperview() }
        results.removeAll { $0.isHidden }
        isLoading = false
        layoutResults()
        if results.isEmpty { onLookupMiss?(word); return }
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
            guard let self, let view, self.pendingAnchor != nil, self.generation == id else { return }
            self.pendingAnchor = nil
            guard case let .success(value) = result,
                  let offset = value as? Double, offset.isFinite else { return }
            let point = view.webView.convert(NSPoint(x: 0, y: offset), to: self.content)
            let height = self.scrollView.contentView.bounds.height
            // CSS anchors can land between pixels. Use the same pixel grid as the
            // clip view so reattaching this entry does not shift its scroll origin.
            let alignedY = self.content.backingAlignedRect(NSRect(origin: point, size: .zero),
                                                           options: .alignAllEdgesNearest).minY
            let y = max(0, min(alignedY, max(0, self.content.bounds.height - height)))
            self.scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
            self.scrollView.reflectScrolledClipView(self.scrollView.contentView)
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
            guard let self, self.generation == id, self.audioGeneration == audio else { return }
            if let link, let view { view.playPronunciation(link, automatically: !reportMissing) }
            else { self.playFirst(at: index + 1, generation: id, audio: audio, reportMissing: reportMissing) }
        }
    }

    func stopPlaybackAndScrolling() {
        audioGeneration = UUID()
        pendingAnchor = nil
        stopVerticalScroll()
        horizontalTarget = nil
        pendingG = false
        results.forEach { $0.stopPlaybackAndScrolling() }
    }

    func stop() {
        generation = UUID()
        audioGeneration = UUID()
        stopVerticalScroll()
        horizontalTarget = nil
        results.forEach { $0.stop() }
    }

    func handleKeyEvent(_ event: NSEvent) -> Bool {
        let key = event.charactersIgnoringModifiers ?? ""
        // A hold interrupted by editing still owns its eventual release.
        if event.type == .keyUp, event.keyCode == verticalKeyCode {
            stopVerticalScroll()
            return true
        }
        if event.type == .keyUp, event.keyCode == horizontalTarget?.keyCode {
            horizontalTarget?.view?.endKeyboardScroll()
            horizontalTarget = nil
            return true
        }
        if key != "\u{1b}", isEditingContent { return false }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            stopVerticalScroll()
            return false
        }
        if key == "j" || key == "k" {
            guard event.type == .keyDown else { return true }
            guard !event.isARepeat, verticalKeyCode != event.keyCode else { return true }
            stopVerticalScroll()
            verticalKeyCode = event.keyCode
            let delta: CGFloat = key == "j" ? 11.2 : -11.2
            scrollBy(delta)
            let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.scrollBy(delta) }
            }
            verticalTimer = timer
            RunLoop.main.add(timer, forMode: .common)
            return true
        }
        if event.type == .keyDown { stopVerticalScroll() }
        if key == "\u{1b}" { if event.type == .keyDown && !event.isARepeat { onDismiss?() }; return true }
        if key == "p" && !event.modifierFlags.contains(.shift) {
            if event.type == .keyDown && !event.isARepeat {
                audioGeneration = UUID()
                playFirst(at: 0, generation: generation, audio: audioGeneration, reportMissing: true)
            }
            return true
        }
        if key == "h" || key == "l" {
            guard event.type == .keyDown, !event.isARepeat else { return true }
            let visible = scrollView.contentView.bounds
            guard let target = results.first(where: { $0.frame.intersects(visible) }) ?? results.first else { return true }
            if horizontalTarget?.view !== target { horizontalTarget?.view?.endKeyboardScroll() }
            horizontalTarget = HorizontalTarget(view: target, keyCode: event.keyCode)
            return target.handleKeyEvent(event)
        }
        guard ["j", "k", "d", "u", "f", "b", " ", "g", "G"].contains(key) else { return false }
        guard event.type == .keyDown else { return true }
        let height = scrollView.contentView.bounds.height
        var y = scrollView.contentView.bounds.origin.y
        switch key {
        case "d": y += height / 2
        case "u": y -= height / 2
        case "f", " ": y += height
        case "b": y -= height
        case "g": if pendingG { y = 0; pendingG = false } else { pendingG = true; return true }
        case "G": y = content.bounds.height
        default: break
        }
        pendingG = false
        y = max(0, min(y, max(0, content.bounds.height - height)))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        return true
    }

    private func scrollBy(_ delta: CGFloat) {
        let height = scrollView.contentView.bounds.height
        let y = max(0, min(scrollView.contentView.bounds.origin.y + delta, max(0, content.bounds.height - height)))
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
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
        let width = max(1, scrollView.contentView.bounds.width)
        var y: CGFloat = 0
        for view in results where !view.isHidden {
            let height = max(160, view.preferredHeight)
            view.frame = NSRect(x: 0, y: y, width: width, height: height)
            y += height
        }
        content.frame = NSRect(x: 0, y: 0, width: width, height: max(y, scrollView.contentView.bounds.height))
        let height = max(160, y + 42)
        if abs(preferredHeight - height) > 0.5 { preferredHeight = height; onPreferredHeightChange?(height) }
    }
}

private struct DictionaryResultsHeader: View {
    let word: String
    var onBack: (() -> Void)? = nil
    let onDismiss: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let onBack { DictionaryBackButton(action: onBack) }
                Text(word.isEmpty ? AppUILanguage.saved().text(.dictionaryTitle) : word)
                    .font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 4)
                Button(action: onDismiss) { Image(systemName: "xmark") }
                    .buttonStyle(DictionaryToolbarButtonStyle())
                    .help(AppUILanguage.saved().text(.dictionaryClose))
                    .accessibilityLabel(AppUILanguage.saved().text(.dictionaryClose))
            }
            .padding(.horizontal, 10).frame(height: 41)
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
