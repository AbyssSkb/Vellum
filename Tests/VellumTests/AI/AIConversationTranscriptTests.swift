import AppKit
import Testing
@preconcurrency import WebKit
@testable import VellumCore

@Suite("AI conversation transcript", .serialized)
@MainActor
struct AIConversationTranscriptTests {
    @Test(.timeLimit(.minutes(1)))
    func unchangedPayloadPreservesSelectionAndExplicitScrollStillWorks() async throws {
        let fixture = TranscriptFixture()
        defer { fixture.close() }
        let message = AIConversationMessage(role: .assistant, content: Self.longAnswer)
        fixture.render([message], followBottom: true)
        try await fixture.load()
        _ = try await fixture.webView.evaluateJavaScript("""
            window.savedMessages = document.querySelector('.messages');
            const text = document.querySelector('.assistant-markdown p').firstChild;
            const range = document.createRange();
            range.setStart(text, 0); range.setEnd(text, 6);
            const selection = window.getSelection();
            selection.removeAllRanges(); selection.addRange(range);
            window.scrollTo(0, 0); null;
            """)

        for _ in 0..<3 { fixture.render([message], followBottom: false) }
        try await fixture.settle()
        #expect(try await fixture.webView.evaluateJavaScript("window.transcriptRenders.length") as? Int == 1)
        #expect(try await fixture.webView.evaluateJavaScript("window.savedMessages === document.querySelector('.messages')") as? Bool == true)
        #expect(try await fixture.webView.evaluateJavaScript("window.getSelection().toString()") as? String == "Answer")
        #expect(try await fixture.webView.evaluateJavaScript("window.scrollY") as? Double == 0)

        fixture.render([message], followBottom: true)
        try await fixture.settle()
        #expect(try await fixture.webView.evaluateJavaScript("window.transcriptRenders.length") as? Int == 1)
        #expect(try await fixture.webView.evaluateJavaScript("window.savedMessages === document.querySelector('.messages')") as? Bool == true)
        #expect(try await fixture.webView.evaluateJavaScript("window.scrollY > 0 && isNearBottom()") as? Bool == true)

        var updated = message
        updated.content = "Updated answer"
        fixture.render([updated], followBottom: false)
        try await fixture.settle()
        #expect(try await fixture.webView.evaluateJavaScript("window.transcriptRenders.length") as? Int == 2)
        #expect(try await fixture.webView.evaluateJavaScript("document.getElementById('content').textContent.includes('Updated answer')") as? Bool == true)
    }

    @Test(.timeLimit(.minutes(1)))
    func longProviderErrorIsReadableInlineWithoutHorizontalScrolling() async throws {
        let fixture = TranscriptFixture()
        defer { fixture.close() }
        let error = "Unavailable: <\(String(repeating: "endpoint", count: 50))>"
        fixture.webView.render(messages: [], errorMessage: error, thinkingText: "Thinking", followBottom: false)
        try await fixture.load()

        #expect(try await fixture.webView.evaluateJavaScript("document.querySelector('.error-bubble').textContent") as? String == error)
        #expect(try await fixture.webView.evaluateJavaScript("document.documentElement.scrollWidth <= window.innerWidth") as? Bool == true)
    }

    @Test(.timeLimit(.minutes(1)))
    func pendingUpdatesKeepLatestPayloadAndAnyExplicitFollowRequest() async throws {
        let fixture = TranscriptFixture()
        defer { fixture.close() }
        fixture.render([AIConversationMessage(role: .assistant, content: "Previous answer")], followBottom: false)
        let latest = AIConversationMessage(role: .assistant, content: Self.longAnswer)
        fixture.render([latest], followBottom: true)
        fixture.render([latest], followBottom: false)

        try await fixture.load()

        #expect(try await fixture.webView.evaluateJavaScript("window.transcriptRenders.length") as? Int == 1)
        #expect(try await fixture.webView.evaluateJavaScript("window.transcriptRenders[0].followBottom") as? Bool == true)
        #expect(try await fixture.webView.evaluateJavaScript("window.transcriptRenders[0].payload.messages[0].content") as? String == Self.longAnswer)
        #expect(try await fixture.webView.evaluateJavaScript("window.scrollY > 0 && isNearBottom()") as? Bool == true)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func manualScrollSurvivesLateFormulaLayout(forced: Bool) async throws {
        let fixture = TranscriptFixture()
        defer { fixture.close() }
        let webView = fixture.webView
        var message = AIConversationMessage(role: .assistant, content: Self.longAnswer)
        fixture.render([message], followBottom: true)
        try await fixture.load()
        _ = try await webView.evaluateJavaScript("window.scrollTo(0, 24); null;")

        message.content += "\n\n$$x$$"
        fixture.render([message], followBottom: forced)
        try await fixture.settle()
        #expect(try await webView.evaluateJavaScript("isNearBottom()") as? Bool == forced)
        if !forced {
            #expect(try await webView.evaluateJavaScript("window.scrollY") as? Double == 24)
        }

        let height = try #require(try await webView.evaluateJavaScript("document.getElementById('content').offsetHeight") as? Double)
        var reportedHeight: CGFloat = 0
        webView.onContentHeightChange = { reportedHeight = $0 }
        _ = try await webView.evaluateJavaScript("window.scrollTo(0, 92); window.finishFormula(); null;")
        try await waitForTestCondition("Updated formula height reaches the native popover") {
            reportedHeight > height + 100
        }
        #expect(try await webView.evaluateJavaScript("window.scrollY") as? Double == 92)
    }

    @Test(.timeLimit(.minutes(1)), arguments: [false, true])
    func lateFormulaFollowsNearBottomOrNewerJump(explicitJump: Bool) async throws {
        let fixture = TranscriptFixture()
        defer { fixture.close() }
        let webView = fixture.webView
        var message = AIConversationMessage(role: .assistant, content: Self.longAnswer)
        fixture.render([message], followBottom: true)
        try await fixture.load()
        _ = try await webView.evaluateJavaScript(explicitJump ? "window.scrollTo(0, 24); null;" : "window.scrollBy(0, -6); null;")
        message.content += "\n\n$$x$$"
        fixture.render([message], followBottom: false)
        try await fixture.settle()
        if explicitJump {
            fixture.render([message], followBottom: true)
            try await fixture.settle()
        }
        let before = try #require(try await webView.evaluateJavaScript("window.scrollY") as? Double)
        _ = try await webView.evaluateJavaScript("window.finishFormula(); null;")
        #expect(try await webView.evaluateJavaScript("window.scrollY > \(before) + 100 && isNearBottom()") as? Bool == true)
    }

    @Test(.timeLimit(.minutes(1)))
    func slowFormulaLayoutSkipsIntermediateAnswersAndLeavesEarlierMathAlone() async throws {
        let fixture = TranscriptFixture()
        defer { fixture.close() }
        let webView = fixture.webView
        var answer = AIConversationMessage(role: .assistant, content: "$$a$$")
        fixture.render([answer], followBottom: true)
        try await fixture.load()
        for text in ["$$b$$", "$$c$$"] {
            answer.content = text
            fixture.render([answer], followBottom: false)
            try await fixture.settle()
        }
        #expect(try await webView.evaluateJavaScript("window.formulas") as? [String] == ["$$a$$"])
        _ = try await webView.evaluateJavaScript("window.finishFormula(); null;")
        #expect(try await webView.evaluateJavaScript("window.formulas") as? [String] == ["$$a$$", "$$c$$"])
        _ = try await webView.evaluateJavaScript("window.finishFormula(); null;")

        var followUp = AIConversationMessage(role: .assistant, content: "New")
        fixture.render([answer, followUp], followBottom: false)
        try await fixture.settle()
        _ = try await webView.evaluateJavaScript("window.finishFormula(); null;")
        followUp.content += " answer"
        fixture.render([answer, followUp], followBottom: false)
        try await fixture.settle()
        #expect(try await webView.evaluateJavaScript("window.formulas") as? [String] == ["$$a$$", "$$c$$", "$$c$$"])
    }

    @Test(.timeLimit(.minutes(1)))
    func streamingBurstPreservesEarlierRowsAndDeliversLatestTextAndJump() async throws {
        let fixture = TranscriptFixture()
        defer { fixture.close() }
        let webView = fixture.webView
        let earlier = AIConversationMessage(role: .assistant, content: Self.longAnswer)
        var answer = AIConversationMessage(role: .assistant, content: "Starting")
        fixture.render([earlier, answer], followBottom: false)
        try await fixture.load()
        let height = try #require(try await webView.evaluateJavaScript("""
            window.earlierRow = document.querySelector('.row');
            window.scrollTo(0, 0);
            document.getElementById('content').offsetHeight;
            """) as? Double)
        var reportedHeight: CGFloat = 0
        webView.onContentHeightChange = { reportedHeight = $0 }
        for index in 1...30 {
            answer.content = index == 30 ? Self.longAnswer : "Part \(index)"
            fixture.render([earlier, answer], followBottom: index == 10)
        }
        try await waitForTestCondition("The last streamed answer reaches WebKit") { reportedHeight > height + 200 }
        #expect(try await webView.evaluateJavaScript("window.earlierRow === document.querySelector('.row')") as? Bool == true)
        #expect(try await webView.evaluateJavaScript("document.querySelector('.row:last-child').textContent.includes('Answer paragraph 30')") as? Bool == true)
        #expect(try await webView.evaluateJavaScript("isNearBottom()") as? Bool == true)
        #expect(try await webView.evaluateJavaScript("window.transcriptRenders.length") as? Int == 3)
    }

    private static let longAnswer = (1...30).map { "Answer paragraph \($0) with enough content to scroll." }.joined(separator: "\n\n")
}

@MainActor
private final class TranscriptFixture: NSObject, WKNavigationDelegate {
    let webView: AIConversationTranscriptWKWebView
    private let window: NSWindow
    private var loaded = false
    private var loadingError: Error?

    override init() {
        _ = NSApplication.shared
        webView = AIConversationTranscriptWKWebView()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 220), styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        webView.stopLoading()
        webView.navigationDelegate = self
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.orderFront(nil)
    }

    func render(_ messages: [AIConversationMessage], followBottom: Bool) {
        webView.render(messages: messages, errorMessage: nil, thinkingText: "Thinking", followBottom: followBottom)
    }

    func load() async throws {
        let instrumentation = """
            <script>
            // These checks exercise DOM updates and scrolling, independent of window visibility.
            window.requestAnimationFrame = function(callback) { callback(performance.now()); return 0; };
            // Resolve the engine locally. The test controls when the formula changes
            // the document height, independently of navigation and network timing.
            window.formulas = [];
            document.head.appendChild = script => {
              const engine = window.MathJax;
              engine.startup.promise = Promise.resolve();
              engine.typesetPromise = ([content]) => new Promise(resolve => {
                const formula = content.querySelector('.math-display');
                window.formulas.push(formula.textContent);
                window.finishFormula = () => {
                  formula.style.height = '240px';
                  resolve();
                };
              });
              engine.typesetClear = () => { delete window.finishFormula; };
              script.onload();
              return script;
            };
            window.transcriptRenders = [];
            const originalRender = window.vellumSetConversation;
            window.vellumSetConversation = function(payload, followBottom) {
              window.transcriptRenders.push({payload, followBottom});
              originalRender(payload, followBottom);
            };
            </script>
            """
        let document = AIConversationTranscriptHTML.document
            .replacingOccurrences(of: "</body>", with: instrumentation + "</body>")
        webView.loadHTMLString(document, baseURL: nil)
        try await waitForTestCondition("Conversation transcript document loaded") { self.loaded || self.loadingError != nil }
        if let loadingError { throw loadingError }
        try await settle()
    }

    func settle() async throws {
        _ = try await webView.evaluateJavaScript("null;")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        self.webView.webView(webView, didFinish: navigation)
        loaded = true
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { loadingError = error }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        loadingError = error
    }

    func close() {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        window.close()
    }
}
