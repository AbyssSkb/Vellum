@preconcurrency import AppKit
import AVFoundation
import SwiftUI
import WebKit

@MainActor
final class DictionaryPopoverView: NSView, DictionaryLookupPage, WKNavigationDelegate, WKScriptMessageHandler {
    // Keep one closed page ready so the next lookup can reuse WebKit's loaded resources.
    static var reusable: DictionaryPopoverView?

    var onDismiss: (() -> Void)?
    var onLookupMiss: ((String) -> Void)?
    var onLookupError: ((ToastMessage, Bool) -> Void)?
    var onPreferredHeightChange: ((CGFloat) -> Void)?
    var onLoadingChange: ((Bool) -> Void)?
    var onLinkedWord: ((String, String?, URL?) -> Void)?
    var onBack: (() -> Void)? {
        didSet { model.onBack = onBack }
    }
    var allowsEntryActions = true
    var hasPresentedEntry: Bool { presentedEntry != nil }
    var webViewCount: Int { 1 }
    var failureMessage: ToastMessage? { model.message }
    var onPlay: (() -> Void)?
    var onEditingBegan: (() -> Void)?
    var automaticallyPlays = true
    private let configuredLocation: URL?
    private var originHost: String
    private(set) var preferredHeight: CGFloat = 160
    private var contentHeight: CGFloat?
    private let model = DictionaryPopoverModel()
    private let resourceHandler: DictionaryResourceHandler
    let webView: WKWebView
    private var lookupTask: Task<Void, Never>?
    private var audioTask: Task<Void, Never>?
    private var audioGeneration = UUID()
    private(set) var player: AVAudioPlayer?
    private var activeNavigation: WKNavigation?
    private var lookupID = UUID()
    private var presentedEntry: (id: UUID, word: String, height: CGFloat?, location: URL, editing: Bool)?
    private(set) var location = URL(fileURLWithPath: "/")
    private var pendingAnchor: String?
    private var didAutoPronounce = false
    private var pendingG = false
    private var isEditing = false {
        didSet { if isEditing && !oldValue { onEditingBegan?() } }
    }
    private var scrollingKeyCode: UInt16?
    private var scrollingKey: String?

    var isLoading: Bool { model.isLoading }
    var isEditingContent: Bool { isEditing }
    private var pageID: UUID { model.isLoading ? lookupID : presentedEntry?.id ?? lookupID }

    private static func host(for location: URL) -> String {
        let legacyPath = UserDefaults.standard.string(forKey: AppPreferenceKeys.dictionaryPath)
        let legacyURL = legacyPath.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL }
        return location.standardizedFileURL == legacyURL ? DictionaryPage.host : DictionaryPage.originHost(for: location)
    }

    init(location: URL? = nil) {
        configuredLocation = location
        originHost = location.map(Self.host(for:)) ?? DictionaryPage.host
        let resourceHandler = DictionaryResourceHandler(host: originHost)
        self.resourceHandler = resourceHandler
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(resourceHandler, forURLScheme: DictionaryPage.scheme)
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.userContentController.addUserScript(WKUserScript(
            source: DictionaryPage.linkCaptureScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
        configuration.userContentController.addUserScript(WKUserScript(
            source: DictionaryPage.scrollScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
        configuration.userContentController.addUserScript(WKUserScript(
            source: DictionaryPage.presentationScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true,
            in: .defaultClient
        ))
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        if let location { model.dictionaryName = location.deletingPathExtension().lastPathComponent }
        webView.navigationDelegate = self
        webView.appearance = NSAppearance(named: .darkAqua)
        webView.setValue(false, forKey: "drawsBackground")
        configuration.userContentController.add(WeakScriptMessageHandler(self), contentWorld: .defaultClient, name: "dictionary")
        model.onDismiss = { [weak self] in self?.dismiss() }
        resourceHandler.onPasscodeError = { [weak self] error, documentURL in
            guard let self, DictionaryPage.isEntryURL(documentURL, id: self.pageID, host: self.originHost) else { return }
            self.model.resourceStatus = self.message(for: error)
            self.updatePreferredHeight()
        }
        let host = NSHostingView(rootView: DictionaryPopoverSurface(model: model, webView: webView))
        host.translatesAutoresizingMaskIntoConstraints = false
        addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: leadingAnchor),
            host.trailingAnchor.constraint(equalTo: trailingAnchor),
            host.topAnchor.constraint(equalTo: topAnchor),
            host.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func lookup(_ text: String) {
        lookup(text, anchor: nil, source: nil)
    }

    func lookup(_ text: String, anchor: String?, source: URL?) {
        let previousEntry = presentedEntry
        stop()
        presentedEntry = previousEntry
        model.isLoading = true
        onLoadingChange?(true)
        let word = text.trimmingCharacters(in: .whitespacesAndNewlines)
        model.word = word
        model.audioStatus = nil
        model.resourceStatus = nil
        contentHeight = nil
        updatePreferredHeight()
        didAutoPronounce = false
        pendingAnchor = anchor
        guard !word.isEmpty else {
            showMessage(ToastMessage(language.text(.dictionaryNoSelection), kind: .warning))
            return
        }
        model.message = nil
        let id = lookupID
        guard let location = configuredLocation ?? source ?? AppPreferences.dictionaryLocation() else {
            showMessage(ToastMessage(language.text(.dictionaryUnavailable), kind: .warning))
            return
        }
        self.location = location
        lookupTask = Task { [weak self] in
            do {
                let entry = try await DictionaryStore.shared.lookup(word, at: location)
                guard !Task.isCancelled, let self, self.lookupID == id else { return }
                guard let entry else {
                    if let onLookupMiss = self.onLookupMiss {
                        onLookupMiss(word)
                    } else {
                        self.showMessage(ToastMessage(self.language.text(.dictionaryNotFound(word)), kind: .warning))
                    }
                    return
                }
                self.model.word = entry.word
                if self.configuredLocation == nil {
                    self.originHost = Self.host(for: location)
                    self.resourceHandler.host = self.originHost
                }
                let url = DictionaryPage.entryURL(id: id, host: self.originHost)
                self.resourceHandler.setDocument(entry.html, at: url, location: location)
                self.activeNavigation = self.webView.load(URLRequest(url: url))
            } catch {
                guard !Task.isCancelled, let self, self.lookupID == id else { return }
                let message = self.message(for: error)
                guard let onLookupError = self.onLookupError else {
                    self.showMessage(message)
                    return
                }
                let retainedEntry = self.presentedEntry.flatMap { previous in
                    DictionaryPage.isEntryURL(self.webView.url, id: previous.id, host: self.originHost)
                        && self.resourceHandler.hasDocument(id: previous.id) ? previous : nil
                }
                if let previous = retainedEntry {
                    self.model.word = previous.word
                    self.location = previous.location
                    self.contentHeight = previous.height
                    self.isEditing = previous.editing
                    self.model.isLoading = false
                    self.updatePreferredHeight()
                    self.onLoadingChange?(false)
                }
                onLookupError(message, retainedEntry != nil)
            }
        }
    }

    func stopPlaybackAndScrolling() {
        pendingG = false
        scrollingKeyCode = nil
        scrollingKey = nil
        scroll("cancel()")
        stopAudio()
    }

    func stop() {
        stopPlaybackAndScrolling()
        isEditing = false
        lookupID = UUID()
        presentedEntry = nil
        lookupTask?.cancel()
        lookupTask = nil
        activeNavigation = nil
        webView.stopLoading()
        resourceHandler.stop()
    }

    func dismiss() {
        stop()
        onDismiss?()
    }

    func handleKeyEvent(_ event: NSEvent) -> Bool {
        if isEditing, event.charactersIgnoringModifiers != "\u{1b}" { return false }
        if event.type == .keyUp, event.keyCode == scrollingKeyCode {
            endKeyboardScroll()
            return true
        }
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty else {
            pendingG = false
            endKeyboardScroll()
            return false
        }
        let key = event.charactersIgnoringModifiers ?? ""
        if key == "p", event.modifierFlags.contains(.shift) { return false }
        let navigationKeys = ["j", "k", "h", "l", "d", "u", "f", "b", " ", "g", "G", "p", "\u{1b}"]
        if event.type == .keyUp {
            return navigationKeys.contains(key)
        }
        guard event.type == .keyDown else { return false }
        if ["j", "k", "h", "l"].contains(key) {
            pendingG = false
            guard !event.isARepeat, scrollingKey != key else { return true }
            scrollingKeyCode = event.keyCode
            scrollingKey = key
            startKeyboardScroll()
            return true
        }
        endKeyboardScroll()
        let script: String
        switch key {
        case "p":
            pendingG = false
            if !event.isARepeat { pronounce(automatically: false) }
            return true
        case "d": script = "by(0,window.innerHeight/2)"
        case "u": script = "by(0,-window.innerHeight/2)"
        case "f", " ": script = "by(0,window.innerHeight)"
        case "b": script = "by(0,-window.innerHeight)"
        case "g":
            guard !event.isARepeat else { return true }
            guard pendingG else { pendingG = true; return true }
            script = "edge(false)"
        case "G":
            guard !event.isARepeat else { pendingG = false; return true }
            script = "edge(true)"
        case "\u{1b}":
            pendingG = false
            if !event.isARepeat { dismiss() }
            return true
        default:
            pendingG = false
            return false
        }
        pendingG = false
        scroll(script)
        return true
    }

    private func startKeyboardScroll() {
        guard !model.isLoading, let key = scrollingKey else { return }
        let x = key == "h" ? -1 : key == "l" ? 1 : 0
        let y = key == "k" ? -1 : key == "j" ? 1 : 0
        scroll("start(\(x),\(y))")
    }

    func endKeyboardScroll() {
        guard scrollingKeyCode != nil else { return }
        scrollingKeyCode = nil
        scrollingKey = nil
        scroll("end()")
    }

    private func scroll(_ action: String) {
        webView.evaluateJavaScript("window.vellumDictionaryScroll?.\(action);null;", in: nil, in: .defaultClient)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard navigation === activeNavigation, DictionaryPage.isEntryURL(webView.url, id: lookupID, host: originHost) else { return }
        let id = lookupID
        webView.callAsyncJavaScript("return await window.vellumDictionaryPresentation.prepare();", in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.lookupID == id, self.model.isLoading else { return }
            switch result {
            case let .failure(error):
                self.navigationFailed(error)
                return
            case let .success(value):
                if let height = value as? Double, height.isFinite, height > 0 {
                    self.contentHeight = height
                    self.updatePreferredHeight()
                }
            }
            self.superview?.layoutSubtreeIfNeeded()
            self.layoutSubtreeIfNeeded()
            self.webView.callAsyncJavaScript("await window.vellumDictionaryPresentation.paint(anchor);", arguments: ["anchor": self.pendingAnchor ?? ""], in: nil, in: .defaultClient) { [weak self] result in
                guard let self, self.lookupID == id, self.model.isLoading else { return }
                switch result {
                case let .failure(error): self.navigationFailed(error)
                case .success:
                    self.presentEntry()
                    if self.automaticallyPlays, self.allowsEntryActions { self.pronounce(automatically: true) }
                }
            }
        }
    }

    private func presentEntry() {
        let wasLoading = model.isLoading
        model.isLoading = false
        model.message = nil
        presentedEntry = (lookupID, model.word, contentHeight, location, isEditing)
        if wasLoading { onLoadingChange?(false) }
        pendingAnchor = nil
        if wasLoading { startKeyboardScroll() }
    }

    private func pronounce(automatically: Bool) {
        guard !model.isLoading, model.message == nil, DictionaryPage.isEntryURL(webView.url, id: pageID, host: originHost) else { return }
        if automatically {
            guard AppPreferences.automaticallyPronouncesDictionary(), !didAutoPronounce else { return }
        }
        let id = lookupID
        let audio = audioGeneration
        preferredPronunciation { [weak self] link in
            guard let self, self.lookupID == id, self.audioGeneration == audio else { return }
            if automatically {
                guard AppPreferences.automaticallyPronouncesDictionary(), !self.didAutoPronounce else { return }
            }
            self.didAutoPronounce = true
            if let link {
                self.playPronunciation(link, automatically: automatically)
            } else if !automatically {
                self.reportPronunciationUnavailable()
            }
        }
    }

    func preferredPronunciation(_ completion: @escaping (String?) -> Void) {
        let id = lookupID
        guard !model.isLoading, model.message == nil else { completion(nil); return }
        webView.evaluateJavaScript(DictionaryPage.pronunciationScript) { [weak self] value, _ in
            guard let self, self.lookupID == id else { completion(nil); return }
            completion((value as? [String: String])?[AppPreferences.dictionaryPronunciationAccent().rawValue])
        }
    }

    func playPronunciation(_ raw: String, automatically: Bool) {
        guard let link = DictionaryPage.link(raw), link.kind == "sound" else {
            if !automatically { reportPronunciationUnavailable() }
            return
        }
        play(link.value, automatically: automatically)
    }

    func reportPronunciationUnavailable() {
        setAudioStatus(ToastMessage(language.text(.dictionaryAudioUnavailable), kind: .warning))
    }

    func stopAudio() {
        audioGeneration = UUID()
        audioTask?.cancel()
        audioTask = nil
        player?.stop()
        player = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard navigation === activeNavigation else { return }
        navigationFailed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard navigation === activeNavigation else { return }
        navigationFailed(error)
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
        if let link = DictionaryPage.link(url.absoluteString) {
            if DictionaryPage.isEntryURL(navigationAction.sourceFrame.request.url, id: pageID, host: originHost) {
                follow(link)
            }
            decisionHandler(.cancel)
        } else if DictionaryPage.isEntryURL(url, id: lookupID, host: originHost) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "dictionary", message.frameInfo.isMainFrame,
              DictionaryPage.isEntryURL(message.frameInfo.request.url, id: pageID, host: originHost) else { return }
        if let payload = message.body as? [String: Any], payload["type"] as? String == "layout",
           let height = payload["height"] as? Double, height.isFinite, height > 0 {
            contentHeight = height
            if presentedEntry?.id == pageID { presentedEntry?.height = height }
            updatePreferredHeight()
        } else if let payload = message.body as? [String: Any], payload["type"] as? String == "editing",
                  let editing = payload["editing"] as? Bool {
            isEditing = editing
            if presentedEntry?.id == pageID { presentedEntry?.editing = editing }
            if editing {
                pendingG = false
                endKeyboardScroll()
                scroll("cancel()")
            }
        } else if let raw = message.body as? String, let link = DictionaryPage.link(raw) {
            follow(link)
        }
    }

    private var language: AppUILanguage { AppUILanguage.saved() }

    private func follow(_ link: (kind: String, value: String, anchor: String?)) {
        guard allowsEntryActions else { return }
        if link.kind == "entry" {
            onLinkedWord?(link.value, link.anchor, location)
        } else {
            play(link.value, automatically: false)
        }
    }

    private func play(_ path: String, automatically: Bool) {
        onPlay?()
        audioTask?.cancel()
        player?.stop()
        player = nil
        let id = lookupID
        let location = location
        audioTask = Task { [weak self] in
            do {
                guard let data = try await DictionaryStore.shared.resource(path, at: location) else {
                    throw URLError(.fileDoesNotExist)
                }
                guard !Task.isCancelled, let self, self.lookupID == id else { return }
                let player = try AVAudioPlayer(data: data)
                self.player = player
                guard player.play() else { throw URLError(.cannotDecodeContentData) }
                if self.model.audioStatus != nil { self.setAudioStatus(nil) }
            } catch {
                guard !Task.isCancelled, let self, self.lookupID == id else { return }
                switch error as? DictionaryError {
                case .dictionaryPasscodeRequired, .invalidDictionaryPasscode:
                    self.setAudioStatus(self.message(for: error))
                default:
                    guard !automatically else { return }
                    self.setAudioStatus(ToastMessage(self.language.text(.dictionaryAudioUnavailable), kind: .error))
                }
            }
        }
    }

    private func navigationFailed(_ error: Error) {
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        showMessage(ToastMessage(language.text(.dictionaryDamaged), kind: .error))
    }

    private func showMessage(_ message: ToastMessage) {
        model.isLoading = false
        model.message = message
        contentHeight = nil
        updatePreferredHeight()
        onLoadingChange?(false)
    }

    private func setAudioStatus(_ status: ToastMessage?) {
        model.audioStatus = status
        updatePreferredHeight()
    }

    private func updatePreferredHeight() {
        let height = contentHeight.map {
            max(100, ceil($0) + (configuredLocation == nil ? 43 : 33))
                + (model.status == nil ? 0 : DictionaryPopoverModel.statusHeight)
        } ?? 160
        guard abs(height - preferredHeight) > 0.5 else { return }
        preferredHeight = height
        onPreferredHeightChange?(height)
    }

    private func message(for error: Error) -> ToastMessage {
        let key: AppText
        switch error as? DictionaryError {
        case .dictionaryNotFound, .unreadableFile: key = .dictionaryFileUnavailable
        case .dictionaryPasscodeRequired:
            return ToastMessage(language.text(.dictionaryPasscodeRequired), kind: .warning)
        case .invalidDictionaryPasscode: key = .dictionaryPasscodeInvalid
        case .unsupportedVersion, .encryptedArchive, .unsupportedEncoding, .unsupportedCompression: key = .dictionaryUnsupportedFormat
        default: key = .dictionaryDamaged
        }
        return ToastMessage(language.text(key), kind: .error)
    }
}

@MainActor
private final class DictionaryPopoverModel: ObservableObject {
    @Published var word = ""
    @Published var dictionaryName: String?
    @Published var message: ToastMessage?
    @Published var audioStatus: ToastMessage?
    @Published var resourceStatus: ToastMessage?
    static let statusHeight: CGFloat = 24
    var status: ToastMessage? { message == nil ? resourceStatus ?? audioStatus : nil }
    @Published var isLoading = false
    var onDismiss: (() -> Void)?
    @Published var onBack: (() -> Void)?
}

private struct DictionaryPopoverSurface: View {
    @ObservedObject var model: DictionaryPopoverModel
    let webView: WKWebView
    private var language: AppUILanguage { AppUILanguage.saved() }

    var body: some View {
        if model.dictionaryName != nil {
            content
        } else {
            content
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(VellumColors.borderColor, lineWidth: 1).allowsHitTesting(false) }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let name = model.dictionaryName {
                    Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(VellumColors.mutedColor).lineLimit(1)
                    Spacer(minLength: 4)
                } else {
                    if let back = model.onBack { DictionaryBackButton(action: back) }
                    Text(model.word.isEmpty ? language.text(.dictionaryTitle) : model.word)
                        .font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 4)
                    Button { model.onDismiss?() } label: { Image(systemName: "xmark") }
                        .buttonStyle(DictionaryToolbarButtonStyle())
                        .help(language.text(.dictionaryClose)).accessibilityLabel(language.text(.dictionaryClose))
                }
            }
            .padding(.horizontal, 10).frame(height: model.dictionaryName == nil ? 42 : 32)
            VellumDivider(axis: .horizontal).frame(height: 1)
            if let status = model.status {
                FeedbackLabel(status.text, kind: status.kind)
                    .lineLimit(1).help(status.text)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
                    .frame(height: DictionaryPopoverModel.statusHeight)
            }
            ZStack {
                DictionaryWebContent(webView: webView)
                if let message = model.message {
                    FeedbackLabel(message.text, kind: message.kind)
                        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(VellumColors.panelColor)
                }
            }
        }
        .foregroundStyle(VellumColors.foregroundColor)
        .background(VellumColors.panelColor)
        .environment(\.colorScheme, .dark)
    }
}

private struct DictionaryWebContent: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct DictionaryToolbarButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.frame(minWidth: 22, minHeight: 26).padding(.horizontal, 4)
            .foregroundStyle(hovering ? VellumColors.blueColor : VellumColors.mutedColor)
            .background(hovering || configuration.isPressed ? VellumColors.panelElevatedColor : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle()).onHover { hovering = $0 }
    }
}
