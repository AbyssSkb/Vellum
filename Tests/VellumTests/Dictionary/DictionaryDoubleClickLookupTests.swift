import AppKit
import Testing
@preconcurrency import WebKit
@testable import VellumCore

@Suite("Dictionary double-click lookup", .serialized)
@MainActor
struct DictionaryDoubleClickLookupTests {
    @Test
    func selectedDefinitionWordsOpenInTheSamePopoverAndCanBeLookedUpAgain() async throws {
        try await withPopover { root, trail in
            var view = root
            #expect(try await headword(in: view) == "source")
            let position = try #require(try await root.webView.evaluateJavaScript("window.scrollTo(0, 180); window.scrollY") as? Double)
            #expect(position > 0)
            for word in ["target", "source"] {
                let previous = view
                let selected = try await doubleClick("lookup", in: view)
                #expect(selected == word)
                try await waitForTestCondition("Double-clicked dictionary entry is presented", dispatchAppKitEvents: true) { trail.current !== previous }
                view = try #require(trail.current as? DictionaryPopoverView)
                #expect(try await headword(in: view) == word)
            }
            trail.goBack()
            let target = try #require(trail.current as? DictionaryPopoverView)
            #expect(try await headword(in: target) == "target")
            trail.goBack()
            #expect(trail.current === root)
            #expect(try await root.webView.evaluateJavaScript("window.scrollY") as? Double == position)
        }
    }

    @Test
    func emptySelectionsAndInteractiveControlsDoNotStartAnotherLookup() async throws {
        try await withPopover { view, _ in
            let originalURL = view.webView.url
            var started = false
            view.onLinkedWord = { _, _, _ in started = true }
            _ = try await doubleClick("lookup", selectingText: false, in: view)
            try await drainPageEvents(in: view)
            #expect(!started)
            #expect(try await doubleClick("headword", selectedID: "lookup", in: view) == "target")
            try await drainPageEvents(in: view)
            #expect(!started)
            for id in ["button-word", "link-word", "editable-word"] {
                #expect(try await doubleClick(id, in: view) == "target")
                try await drainPageEvents(in: view)
                #expect(!started)
            }
            #expect(view.webView.url == originalURL)
            #expect(try await headword(in: view) == "source")
        }
    }

    @Test
    func dismissedPagesCannotLookUpDoubleClickedWords() async throws {
        try await withPopover { view, _ in
            let originalURL = view.webView.url
            view.dismiss()
            var started = false
            view.onLinkedWord = { _, _, _ in started = true }
            #expect(try await doubleClick("lookup", in: view) == "target")
            try await drainPageEvents(in: view)
            #expect(!started)
            #expect(view.webView.url == originalURL)
            #expect(try await headword(in: view) == "source")
        }
    }

    @Test
    func missingDoubleClickedWordLeavesTheEntryAndItsBackDestinationIntact() async throws {
        try await withPopover { root, trail in
            _ = try await doubleClick("lookup", in: root)
            try await waitForTestCondition("The linked entry is visible", dispatchAppKitEvents: true) { trail.current !== root }
            let target = try #require(trail.current as? DictionaryPopoverView)
            var message: ToastMessage?
            trail.onFailure = { failure, _ in message = failure }
            #expect(try await doubleClick("absent", in: target) == "absent")
            try await waitForTestCondition("The double-click miss is reported", dispatchAppKitEvents: true) { message != nil }
            #expect(message?.text == AppUILanguage.saved().text(.dictionaryNotFound("absent")))
            #expect(message?.kind == .warning)
            #expect(trail.current === target)
            #expect(try await headword(in: target) == "target")
            trail.goBack()
            #expect(trail.current === root)
        }
    }

    @Test
    func pendingDoubleClickCannotReplaceTheEntryAfterGoingBack() async throws {
        let gate = DictionaryLinkPaintGate()
        var staged: DictionaryPopoverView?
        try await withPopover(configureLinkedPage: { page in
            if staged != nil { page.webView.navigationDelegate = gate }
            staged = page
        }) { root, trail in
            _ = try await doubleClick("lookup", in: root)
            try await waitForTestCondition("The target replaces the source", dispatchAppKitEvents: true) { trail.current !== root }
            let target = try #require(trail.current as? DictionaryPopoverView)
            _ = try await doubleClick("lookup", in: target)
            try await waitForTestCondition("The next navigation is waiting to paint", dispatchAppKitEvents: true) { gate.navigation != nil }
            #expect(trail.current === target)
            #expect(try await headword(in: target) == "target")
            let pending = try #require(staged)
            let navigation = try #require(gate.navigation)
            trail.goBack()
            pending.webView(pending.webView, didFinish: navigation)
            try await drainPageEvents(in: root)
            #expect(trail.current === root)
            #expect(try await headword(in: root) == "source")
        }
    }

    private func headword(in view: DictionaryPopoverView) async throws -> String? {
        try await view.webView.evaluateJavaScript("document.querySelector('h1').textContent") as? String
    }

    private func doubleClick(_ id: String, selectingText: Bool = true, selectedID: String? = nil, in view: DictionaryPopoverView) async throws -> String? {
        try await view.webView.evaluateJavaScript("""
            (() => {
              const element = document.getElementById('\(id)');
              const selection = window.getSelection();
              selection.removeAllRanges();
              if (\(selectingText ? "true" : "false")) {
                const range = document.createRange();
                range.selectNodeContents(document.getElementById('\(selectedID ?? id)'));
                selection.addRange(range);
              }
              const text = selection.toString();
              const rect = element.getBoundingClientRect();
              element.dispatchEvent(new MouseEvent('dblclick', {bubbles: true, cancelable: true, detail: 2,
                clientX: rect.x + rect.width / 2, clientY: rect.y + rect.height / 2}));
              return text;
            })();
            """) as? String
    }

    private func drainPageEvents(in view: DictionaryPopoverView) async throws {
        // Order the barrier after the actual dictionary messages, including for
        // detached WebKit pages where no further animation frame is scheduled.
        let controller = view.webView.configuration.userContentController
        let barrier = DictionaryClickBarrier()
        controller.add(barrier, contentWorld: .defaultClient, name: "clickBarrier")
        defer { controller.removeScriptMessageHandler(forName: "clickBarrier", contentWorld: .defaultClient) }
        _ = try await view.webView.evaluateJavaScript(
            "window.webkit.messageHandlers.clickBarrier.postMessage(null); null;", in: nil, contentWorld: .defaultClient
        )
        try await waitForTestCondition("Double-click page events finish", dispatchAppKitEvents: true) { barrier.delivered }
        await nextTestMainQueueTurn()
    }

    private func withPopover(configureLinkedPage: @escaping @MainActor (DictionaryPopoverView) -> Void = { _ in },
                             _ body: @MainActor (DictionaryPopoverView, DictionaryLookupTrail) async throws -> Void) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("VellumDoubleClick-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = "<h1 id='headword'>source</h1><div style='height:220px'></div><p>Definition: <span id='lookup'>target</span></p><button><span id='button-word'>target</span></button><a href='entry://source'><span id='link-word'>target</span></a><div contenteditable='true'><span id='editable-word'>target</span></div><div style='height:850px'></div>"
        let target = "<h1>target</h1><p>Definition: <span id='lookup'>source</span> <span id='absent'>absent</span></p>"
        let mdx = directory.appendingPathComponent("fixture.mdx")
        try MDictFixture(entries: [("source", Data(source.utf8)), ("target", Data(target.utf8))]).data.write(to: mdx)
        let defaults = UserDefaults.standard
        let keys = [AppPreferenceKeys.dictionaryAutoPronunciationEnabled]
        let saved = keys.map { defaults.object(forKey: $0) }
        defaults.set(false, forKey: AppPreferenceKeys.dictionaryAutoPronunciationEnabled)
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        let view = DictionaryPopoverView(location: mdx)
        let trail = DictionaryLookupTrail(page: view) {
            let page = DictionaryPopoverView(location: mdx)
            configureLinkedPage(page)
            return page
        }
        trail.frame = NSRect(x: 0, y: 0, width: 600, height: 620)
        let window = NSWindow(contentRect: trail.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = trail
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        window.makeKeyAndOrderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        defer { trail.stop(); window.contentView = nil; window.close() }
        var initialFailure: ToastMessage?
        trail.onFailure = { message, _ in initialFailure = message }
        trail.lookup("source")
        try await waitForTestCondition("The initial dictionary page is fully presented", dispatchAppKitEvents: true) {
            !view.isLoading || initialFailure != nil
        }
        try #require(initialFailure == nil)
        #expect(try await headword(in: view) == "source")
        try await body(view, trail)
    }
}

@MainActor
private final class DictionaryClickBarrier: NSObject, WKScriptMessageHandler {
    var delivered = false
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        delivered = true
    }
}

@MainActor
private final class DictionaryLinkPaintGate: NSObject, WKNavigationDelegate {
    var navigation: WKNavigation?
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { self.navigation = navigation }
}
