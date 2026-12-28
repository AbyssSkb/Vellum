@preconcurrency import AppKit
import AVFoundation
import SwiftUI
import WebKit

@MainActor
final class DictionaryPopoverView: NSView, WKNavigationDelegate, WKScriptMessageHandler {
    // Keep one closed page ready so the next lookup can reuse WebKit's loaded resources.
    static var reusable: DictionaryPopoverView?

    enum Outcome {
        case presented
        case missing
        case failed(ToastMessage, retained: Bool)
    }

    var onCompletion: ((Outcome) -> Void)?
    var onPreferredHeightChange: ((CGFloat) -> Void)?
    var onLinkedWord: ((String, String?, URL) -> Void)?
    var allowsEntryActions = true
    var hasPresentedEntry: Bool { presentedEntry != nil }
    var failureMessage: ToastMessage? { model.message }
    var onPlay: (() -> Void)?
    var onEditingBegan: (() -> Void)?
    var location: URL { resourceHandler.location }
    private var originHost: String { resourceHandler.host }
    private(set) var word = ""
    private(set) var preferredHeight: CGFloat
    private var contentHeight: CGFloat?
    private let model = DictionaryPopoverModel()
    private let resourceHandler: DictionaryResourceHandler
    let webView: WKWebView
    private var lookupTask: Task<Void, Never>?
    private var audioTask: Task<Void, Never>?
    private(set) var player: AVAudioPlayer?
    private var activeNavigation: WKNavigation?
    private var lookupID = UUID()
    private var presentedEntry: (id: UUID, word: String, height: CGFloat?, editing: Bool)?
    private var pendingAnchor: String?
    private var isEditing = false {
        didSet { if isEditing && !oldValue { onEditingBegan?() } }
    }
    private var scrollingKey: String?

    private var isLoading = false
    var isEditingContent: Bool { isEditing }
    private var pageID: UUID { isLoading ? lookupID : presentedEntry?.id ?? lookupID }

    init(location: URL, showsDictionaryName: Bool) {
        let resourceHandler = DictionaryResourceHandler(location: location)
        self.resourceHandler = resourceHandler
        preferredHeight = showsDictionaryName ? 160 : 117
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
        if showsDictionaryName { model.dictionaryName = location.deletingPathExtension().lastPathComponent }
        webView.navigationDelegate = self
        webView.appearance = NSAppearance(named: .darkAqua)
        webView.setValue(false, forKey: "drawsBackground")
        configuration.userContentController.add(WeakScriptMessageHandler(self), contentWorld: .defaultClient, name: "dictionary")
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

    func lookup(_ word: String, anchor: String?) {
        // A list must never mix retained definitions of the previous word with
        // new results. A lone document can be restored if its next lookup fails.
        cancelLookup(keepingEntry: model.dictionaryName == nil && presentedEntry != nil)
        isLoading = true
        self.word = word
        model.message = nil
        model.audioStatus = nil
        model.resourceStatus = nil
        contentHeight = nil
        updatePreferredHeight()
        pendingAnchor = anchor
        let id = lookupID
        let location = location
        lookupTask = Task { [weak self] in
            do {
                guard !Task.isCancelled else { return }
                let entry = try await DictionaryStore.shared.lookup(word, at: location)
                guard !Task.isCancelled, let self, self.lookupID == id else { return }
                guard let entry else {
                    self.isLoading = false
                    self.onCompletion?(.missing)
                    return
                }
                self.word = entry.word
                let url = self.resourceHandler.setDocument(entry.html, id: id)
                self.activeNavigation = self.webView.load(URLRequest(url: url))
            } catch {
                guard !Task.isCancelled, let self, self.lookupID == id else { return }
                self.showFailure(self.message(for: error))
            }
        }
    }

    func stopPlaybackAndScrolling() {
        scrollingKey = nil
        scroll("cancel()")
        stopAudio()
    }

    func stop() {
        cancelLookup(keepingEntry: false)
    }

    private func cancelLookup(keepingEntry: Bool) {
        stopPlaybackAndScrolling()
        isEditing = false
        lookupID = UUID()
        lookupTask?.cancel()
        lookupTask = nil
        activeNavigation = nil
        webView.stopLoading()
        if keepingEntry {
            resourceHandler.cancelRequests()
        } else {
            presentedEntry = nil
            resourceHandler.stop()
        }
    }

    func startKeyboardScroll(_ key: String) {
        scrollingKey = key
        guard !isLoading else { return }
        let x = key == "h" ? -1 : key == "l" ? 1 : 0
        let y = key == "k" ? -1 : key == "j" ? 1 : 0
        scroll("start(\(x),\(y))")
    }

    func endKeyboardScroll() {
        guard scrollingKey != nil else { return }
        scrollingKey = nil
        scroll("end()")
    }

    func scroll(_ action: String) {
        webView.evaluateJavaScript("window.vellumDictionaryScroll?.\(action);null;", in: nil, in: .defaultClient)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard navigation === activeNavigation, DictionaryPage.isEntryURL(webView.url, id: lookupID, host: originHost) else { return }
        let id = lookupID
        webView.callAsyncJavaScript("return await window.vellumDictionaryPresentation.prepare();", in: nil, in: .defaultClient) { [weak self] result in
            guard let self, self.lookupID == id, self.isLoading else { return }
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
                guard let self, self.lookupID == id, self.isLoading else { return }
                switch result {
                case let .failure(error): self.navigationFailed(error)
                case .success:
                    self.presentEntry()
                }
            }
        }
    }

    private func presentEntry() {
        isLoading = false
        presentedEntry = (lookupID, word, contentHeight, isEditing)
        pendingAnchor = nil
        onCompletion?(.presented)
        if let scrollingKey { startKeyboardScroll(scrollingKey) }
    }

    func preferredPronunciation(_ completion: @escaping (String?) -> Void) {
        let id = lookupID
        guard !isLoading, model.message == nil, DictionaryPage.isEntryURL(webView.url, id: pageID, host: originHost) else {
            completion(nil)
            return
        }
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
        showFailure(ToastMessage(language.text(.dictionaryDamaged), kind: .error))
    }

    private func showFailure(_ message: ToastMessage) {
        isLoading = false
        if let previous = presentedEntry, DictionaryPage.isEntryURL(webView.url, id: previous.id, host: originHost),
           resourceHandler.hasDocument(id: previous.id) {
            word = previous.word
            contentHeight = previous.height
            isEditing = previous.editing
        } else {
            presentedEntry = nil
            model.message = message
            contentHeight = nil
        }
        updatePreferredHeight()
        onCompletion?(.failed(message, retained: hasPresentedEntry))
    }

    private func setAudioStatus(_ status: ToastMessage?) {
        model.audioStatus = status
        updatePreferredHeight()
    }

    private func updatePreferredHeight() {
        let grouped = model.dictionaryName != nil
        let height = contentHeight.map {
            (grouped ? max(100, ceil($0) + 33) : max(57, ceil($0)))
                + (model.status == nil ? 0 : DictionaryPopoverModel.statusHeight)
        } ?? (grouped ? 160 : 117)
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
    var dictionaryName: String?
    @Published var message: ToastMessage?
    @Published var audioStatus: ToastMessage?
    @Published var resourceStatus: ToastMessage?
    static let statusHeight: CGFloat = 24
    var status: ToastMessage? { message == nil ? resourceStatus ?? audioStatus : nil }
}

private struct DictionaryPopoverSurface: View {
    @ObservedObject var model: DictionaryPopoverModel
    let webView: WKWebView

    var body: some View {
        VStack(spacing: 0) {
            if let name = model.dictionaryName {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(VellumColors.mutedColor).lineLimit(1)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 10).frame(height: 32)
                VellumDivider(axis: .horizontal).frame(height: 1)
            }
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
