import AppKit
import Testing
@preconcurrency import WebKit
@testable import VellumCore

@Suite("Multiple dictionary lookup", .serialized)
@MainActor
struct DictionaryMultiLookupTests {
    @Test(.timeLimit(.minutes(1)))
    func reportsMissingPronunciationAcrossAllResults() async throws {
        try await withDictionaries { view, _, first, second, _, _ in
            AppPreferences.setDictionaryLocations([first, second])
            view.lookup("hello")
            try await waitForTestCondition("Dictionary entries finish loading", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !view.isLoading && view.results.count == 2
            }
            let firstPage = try #require(view.results.first)
            let height = firstPage.preferredHeight
            #expect(try view.handleKeyEvent(keyEvent("p", in: #require(view.window))))
            try await waitForTestCondition("Missing pronunciation displays feedback", timeout: .seconds(10), dispatchAppKitEvents: true) {
                firstPage.preferredHeight >= height + 24
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func horizontalKeysScrollTheVisibleResult() async throws {
        try await withDictionaries { view, _, first, second, _, _ in
            AppPreferences.setDictionaryLocations([first, second])
            view.lookup("tall")
            try await waitForTestCondition("Wide entries finish loading", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !view.isLoading && view.results.count == 2
            }
            let page = try #require(view.results.first)
            let window = try #require(view.window)
            let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
            try await installScrollClock(in: page.webView)
            let releases: [(String, NSEvent.ModifierFlags)] = [("l", .option), ("h", .command), ("l", [])]
            for (key, modifiers) in releases {
                scroll.contentView.scroll(to: .zero)
                _ = try await page.webView.evaluateJavaScript("window.scrollTo(900, 0)")
                #expect(try view.handleKeyEvent(keyEvent(key, in: window)))
                let moving = try await advanceScrollClock(12, in: page.webView)[0]
                #expect(key == "l" ? moving > 900 : moving < 900)

                // A repeat after another result becomes visible must not retarget the release.
                scroll.contentView.scroll(to: NSPoint(x: 0, y: view.results[1].frame.midY))
                try #require(!scroll.contentView.bounds.intersects(page.frame))
                #expect(try view.handleKeyEvent(keyEvent(key, repeated: true, in: window)))
                #expect(try view.handleKeyEvent(keyEvent(key, type: .keyUp, modifiers: modifiers, in: window)))
                let stopped = try await advanceScrollClock(36, in: page.webView)[0]
                #expect(try await advanceScrollClock(12, in: page.webView)[0] == stopped)
            }
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func horizontalHoldEndsWhenAnotherResultStartsEditing() async throws {
        try await withDictionaries { view, _, first, second, _, _ in
            AppPreferences.setDictionaryLocations([first, second])
            view.lookup("tall")
            try await waitForTestCondition("Wide entries finish loading", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !view.isLoading && view.results.count == 2
            }
            let window = try #require(view.window)
            let page = view.results[0]
            let editor = view.results[1]
            try await installScrollClock(in: page.webView)
            #expect(try view.handleKeyEvent(keyEvent("l", in: window)))
            #expect(try await advanceScrollClock(12, in: page.webView)[0] > 0)
            _ = try await editor.webView.evaluateJavaScript("document.getElementById('input').focus({preventScroll:true})")
            try await waitForTestCondition("Another result starts editing", dispatchAppKitEvents: true) { editor.isEditingContent }
            let stopped = try await advanceScrollClock(36, in: page.webView)[0]
            #expect(try await advanceScrollClock(12, in: page.webView)[0] == stopped)
            #expect(try !view.handleKeyEvent(keyEvent("h", type: .keyUp, modifiers: .option, in: window)))
            #expect(try view.handleKeyEvent(keyEvent("l", type: .keyUp, modifiers: .option, in: window)))
            #expect(try !view.handleKeyEvent(keyEvent("l", in: window)))
            #expect(try !view.handleKeyEvent(keyEvent("l", type: .keyUp, in: window)))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func keyboardReachesTheEndOfLongEntries() async throws {
        try await withDictionaries { view, _, first, second, _, _ in
            AppPreferences.setDictionaryLocations([first, second])
            view.lookup("tall")
            try await waitForTestCondition("Long entries finish loading", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !view.isLoading && view.results.count == 2
            }
            let window = try #require(view.window)
            let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
            let document = try #require(scroll.documentView)
            #expect(document.bounds.height > scroll.contentView.bounds.height)
            #expect(try view.handleKeyEvent(keyEvent("G", in: window)))
            #expect(scroll.contentView.bounds.maxY >= document.bounds.maxY - 2)
            let last = try #require(view.results.last)
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            var reachedEnd = false
            repeat {
                reachedEnd = (try await last.webView.evaluateJavaScript("window.scrollY + window.innerHeight >= document.documentElement.scrollHeight - 2") as? Bool) == true
                if reachedEnd { break }
                await nextTestMainQueueTurn()
            } while ContinuousClock.now < deadline
            #expect(reachedEnd)
            view.lookup("hello")
            try await waitForTestCondition("New lookup is ready", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !view.isLoading && view.results.count == 2
            }
            #expect(scroll.contentView.bounds.minY == 0)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func linkedAnchorScrollsToTheSourceDictionary() async throws {
        try await withDictionaries { view, trail, first, second, _, _ in
            AppPreferences.setDictionaryLocations([first, second])
            view.lookup("hello")
            try await waitForTestCondition("Dictionary entries finish loading", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !view.isLoading && view.results.count == 2
            }
            let previous = try #require(view.results.first)
            _ = try await previous.webView.evaluateJavaScript("document.getElementById('next').click()")
            try await waitForTestCondition("Linked entries finish loading", timeout: .seconds(20), dispatchAppKitEvents: true) {
                trail.current !== view
            }
            let linked = try #require(trail.current as? DictionaryResultsView)
            let source = try #require(linked.results.first)
            let scroll = try #require(linked.subviews.compactMap { $0 as? NSScrollView }.first)
            let deadline = ContinuousClock.now.advanced(by: .seconds(5))
            while scroll.contentView.bounds.minY < 100 && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(30))
            }
            #expect(scroll.contentView.bounds.minY > source.frame.minY + 100)
            #expect(scroll.contentView.bounds.minY < linked.results[1].frame.minY)
            let anchorPosition = scroll.contentView.bounds.origin
            var failure: ToastMessage?
            trail.onFailure = { message, _ in failure = message }
            _ = try await source.webView.evaluateJavaScript("document.getElementById('missing').click()")
            try await waitForTestCondition("The absent linked word reports a miss", dispatchAppKitEvents: true) { failure != nil }
            #expect(failure?.text == AppUILanguage.saved().text(.dictionaryNotFound("absent")))
            #expect(failure?.kind == .warning)
            #expect(trail.current === linked)
            #expect(scroll.contentView.bounds.origin == anchorPosition)

            _ = try await source.webView.evaluateJavaScript("document.getElementById('previous').click()")
            try await waitForTestCondition("The next link opens", dispatchAppKitEvents: true) { trail.current !== linked }
            trail.goBack()
            #expect(trail.current === linked)
            #expect(linked.results.first === source)
            #expect(scroll.contentView.bounds.origin == anchorPosition)
            trail.goBack()
            #expect(trail.current === view)
            #expect(view.results.first === previous)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func heldVerticalKeyScrollsUntilReleased() async throws {
        try await withDictionaries { view, _, first, second, _, _ in
            AppPreferences.setDictionaryLocations([first, second])
            view.lookup("tall")
            try await waitForTestCondition("Long entries finish loading", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !view.isLoading && view.results.count == 2
            }
            let window = try #require(view.window)
            let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
            #expect(try view.handleKeyEvent(keyEvent("j", in: window)))
            let initial = scroll.contentView.bounds.minY
            try await waitForTestCondition("Holding j continues beyond the initial movement", dispatchAppKitEvents: true) {
                scroll.contentView.bounds.minY > initial + 15
            }
            #expect(try view.handleKeyEvent(keyEvent("j", type: .keyUp, in: window)))
            let stopped = scroll.contentView.bounds.minY
            try await Task.sleep(for: .milliseconds(100))
            #expect(scroll.contentView.bounds.minY == stopped)
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func editingStopsHeldVerticalScrollBeforeKeyUp() async throws {
        try await withDictionaries { view, _, first, second, _, _ in
            AppPreferences.setDictionaryLocations([first, second])
            view.lookup("tall")
            try await waitForTestCondition("Long entries finish loading", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !view.isLoading && view.results.count == 2
            }
            let window = try #require(view.window)
            let page = try #require(view.results.first)
            let scroll = try #require(view.subviews.compactMap { $0 as? NSScrollView }.first)
            let document = try #require(scroll.documentView)
            #expect(try view.handleKeyEvent(keyEvent("j", in: window)))
            let initial = scroll.contentView.bounds.minY
            try await waitForTestCondition("Held key advances the results") { scroll.contentView.bounds.minY > initial }

            _ = try await page.webView.evaluateJavaScript("document.getElementById('input').focus({preventScroll:true})")
            try await waitForTestCondition("Editable focus reaches its result", dispatchAppKitEvents: true) { page.isEditingContent }
            let stopped = scroll.contentView.bounds.minY
            try #require(scroll.contentView.bounds.maxY + 100 < document.bounds.maxY)
            try await Task.sleep(for: .milliseconds(120))
            #expect(scroll.contentView.bounds.minY == stopped)
            let release = try keyEvent("j", type: .keyUp, in: window)
            #expect(view.handleKeyEvent(release))
            try await Task.sleep(for: .milliseconds(120))
            #expect(scroll.contentView.bounds.minY == stopped)
            #expect(try !view.handleKeyEvent(keyEvent("j", in: window)))
            #expect(!view.handleKeyEvent(release))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func editingInAResultDoesNotInterceptTyping() async throws {
        try await withDictionaries { view, _, first, second, _, _ in
            AppPreferences.setDictionaryLocations([first, second])
            view.lookup("hello")
            try await waitForTestCondition("Dictionary entries finish loading", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !view.isLoading && view.results.count == 2
            }
            let page = try #require(view.results.first)
            _ = try await page.webView.evaluateJavaScript("document.getElementById('input').focus()")
            try await waitForTestCondition("Editable focus reaches its result", dispatchAppKitEvents: true) { page.isEditingContent }
            let window = try #require(view.window)
            #expect(try !view.handleKeyEvent(keyEvent("j", in: window)))
            #expect(try !view.handleKeyEvent(keyEvent("p", in: window)))
            #expect(try view.handleKeyEvent(keyEvent("\u{1b}", in: window)))
        }
    }

    @Test(.timeLimit(.minutes(1)))
    func showsEveryMatchInOrderWithIsolatedResourcesAndStorage() async throws {
        try await withDictionaries { view, trail, first, second, missing, broken in
            AppPreferences.setDictionaryLocations([missing, broken, second, first])
            view.lookup("hello")
            try await waitForTestCondition("All dictionary lookups complete", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !view.isLoading && view.results.filter { $0.location == first || $0.location == second }.count == 2
            }
            #expect(view.results.first?.location == broken)
            #expect(view.results.first?.failureMessage?.kind == .error)
            let matching = view.results.filter { $0.location == first || $0.location == second }
            #expect(matching.map(\.location) == [second, first])
            #expect(view.results[1].frame.minY == view.results[0].frame.maxY)

            let firstPage = try #require(matching.first { $0.location == first })
            let secondPage = try #require(matching.first { $0.location == second })
            #expect(try await firstPage.webView.evaluateJavaScript("document.querySelector('#meaning').textContent") as? String == "first")
            #expect(try await secondPage.webView.evaluateJavaScript("document.querySelector('#meaning').textContent") as? String == "second")
            #expect(try await firstPage.webView.evaluateJavaScript("getComputedStyle(document.querySelector('#meaning')).color") as? String == "rgb(255, 0, 0)")
            #expect(try await secondPage.webView.evaluateJavaScript("getComputedStyle(document.querySelector('#meaning')).color") as? String == "rgb(0, 0, 255)")

            _ = try await firstPage.webView.evaluateJavaScript("localStorage.setItem('isolation-test', 'first')")
            _ = try await secondPage.webView.evaluateJavaScript("localStorage.setItem('isolation-test', 'second')")
            #expect(try await firstPage.webView.evaluateJavaScript("localStorage.getItem('isolation-test')") as? String == "first")
            #expect(try await secondPage.webView.evaluateJavaScript("localStorage.getItem('isolation-test')") as? String == "second")

            _ = try await firstPage.webView.evaluateJavaScript("document.querySelector('#next').click()")
            try await waitForTestCondition("A link looks up the word across dictionaries", timeout: .seconds(20), dispatchAppKitEvents: true) {
                trail.current !== view
            }
            let linked = try #require(trail.current as? DictionaryResultsView)
            let firstLinked = try #require(linked.results.first { $0.location == first })
            let secondLinked = try #require(linked.results.first { $0.location == second })
            #expect(try await firstLinked.webView.evaluateJavaScript("document.querySelector('#meaning').textContent") as? String == "first world")
            #expect(try await secondLinked.webView.evaluateJavaScript("document.querySelector('#meaning').textContent") as? String == "second world")

            AppPreferences.setDictionaryLocations([first, second])
            trail.lookup("hello")
            try await waitForTestCondition("Reordered results finish", timeout: .seconds(20), dispatchAppKitEvents: true) {
                !linked.isLoading && linked.results.map(\.location) == [first, second]
            }
        }
    }

    private func withDictionaries(_ body: @MainActor (DictionaryResultsView, DictionaryLookupTrail, URL, URL, URL, URL) async throws -> Void) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("VellumMulti-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        func makeDictionary(_ name: String, color: String, includesWord: Bool = true) throws -> URL {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let html = "<link rel='stylesheet' href='shared.css'><div id='meaning'>\(name)</div><a id='next' href='entry://world#anchor'>world</a><input id='input'>"
            let world = "<div id='meaning'>\(name) world</div><div style='height:1400px'></div><div id='anchor'><a id='missing' href='entry://absent'>Absent</a> <a id='previous' href='entry://hello'>Hello</a></div>"
            let tall = "<input id='input'><div style='height:2400px;width:2400px'>\(name) long entry</div><div id='end'>End</div>"
            let url = directory.appendingPathComponent("\(name).mdx")
            try MDictFixture(entries: [(includesWord ? "hello" : "other", Data(html.utf8)), ("tall", Data(tall.utf8)), ("world", Data(world.utf8))]).data.write(to: url)
            try Data("#meaning { color: \(color); }".utf8).write(to: directory.appendingPathComponent("shared.css"))
            return url
        }
        let first = try makeDictionary("first", color: "rgb(255, 0, 0)")
        let second = try makeDictionary("second", color: "rgb(0, 0, 255)")
        let missing = try makeDictionary("missing", color: "black", includesWord: false)
        let broken = root.appendingPathComponent("broken.mdx")
        try Data("invalid".utf8).write(to: broken)
        let defaults = UserDefaults.standard
        let keys = [AppPreferenceKeys.dictionaryPath, AppPreferenceKeys.dictionaryPaths, AppPreferenceKeys.dictionaryAutoPronunciationEnabled]
        let saved = keys.map { defaults.object(forKey: $0) }
        defaults.set(false, forKey: AppPreferenceKeys.dictionaryAutoPronunciationEnabled)
        defer {
            for (key, value) in zip(keys, saved) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
            Task { await DictionaryStore.shared.forgetAllDictionaries() }
        }
        await DictionaryStore.shared.forgetAllDictionaries()
        let view = DictionaryResultsView()
        let trail = DictionaryLookupTrail(page: view) { DictionaryResultsView() }
        trail.frame = NSRect(x: 0, y: 0, width: 600, height: 620)
        let window = NSWindow(contentRect: trail.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = trail
        window.makeKeyAndOrderFront(nil)
        defer { trail.stop(); window.contentView = nil; window.close() }
        try await body(view, trail, first, second, missing, broken)
    }

    private func keyEvent(_ key: String, type: NSEvent.EventType = .keyDown, modifiers: NSEvent.ModifierFlags = [],
                          repeated: Bool = false, in window: NSWindow) throws -> NSEvent {
        let codes: [String: UInt16] = ["h": 4, "j": 38, "k": 40, "l": 37, "G": 5, "p": 35, "\u{1b}": 53]
        return try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: 0,
                                             windowNumber: window.windowNumber, context: nil, characters: key,
                                             charactersIgnoringModifiers: key, isARepeat: repeated, keyCode: codes[key] ?? 0))
    }
}
