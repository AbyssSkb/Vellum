import AppKit
import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("Dictionary reader interaction")
struct PDFDictionaryInteractionTests {
    @Test
    func multipleDictionariesShowInOrderAndEscapeReturnsFocus() async throws {
        try await withReader { window, view, _ in
            let first = try #require(AppPreferences.dictionaryLocations().first)
            let second = FileManager.default.temporaryDirectory.appendingPathComponent("VellumDictionarySecond-\(UUID().uuidString).mdx")
            try MDictFixture(entries: [("hello", Data("<p id='definition'>Second definition</p>".utf8))]).data.write(to: second)
            defer { try? FileManager.default.removeItem(at: second) }
            AppPreferences.setDictionaryLocations([second, first])
            view.vimLookupDictionary()
            try await waitForTestCondition("Multiple dictionaries are presented", timeout: .seconds(20), dispatchAppKitEvents: true) {
                guard let results = view.dictionaryResults else { return false }
                return !results.isLoading && results.results.map(\.location) == [second, first]
            }
            let results = try #require(view.dictionaryResults)
            #expect(window.firstResponder === view.overlays.dictionaryOverlay)
            #expect(try await results.results[0].webView.evaluateJavaScript("document.querySelector('#definition').textContent") as? String == "Second definition")
            #expect(try view.handleDictionaryKeyEvent(keyEvent("\u{1b}", in: window)))
            #expect(view.dictionaryResults == nil)
            #expect(view.overlays.dictionaryOverlay == nil)
            #expect(window.firstResponder === view)
        }
    }

    @Test
    func changedDictionaryOrderDoesNotReuseThePreviousResultList() async throws {
        try await withReader { _, view, _ in
            let first = try #require(AppPreferences.dictionaryLocations().first)
            let second = FileManager.default.temporaryDirectory.appendingPathComponent("VellumDictionarySecond-\(UUID().uuidString).mdx")
            try MDictFixture(entries: [("hello", Data("<p>Second definition</p>".utf8))]).data.write(to: second)
            defer { try? FileManager.default.removeItem(at: second) }
            AppPreferences.setDictionaryLocations([first, second])
            view.vimLookupDictionary()
            try await waitForTestCondition("Initial dictionary results are ready", timeout: .seconds(20), dispatchAppKitEvents: true) {
                guard let results = view.dictionaryResults else { return false }
                return !results.isLoading && results.results.map(\.location) == [first, second]
            }
            let previous = try #require(view.dictionaryResults)
            AppPreferences.setDictionaryLocations([second, first])
            view.vimLookupDictionary()
            try await waitForTestCondition("Reordered dictionary results replace the previous list", timeout: .seconds(20), dispatchAppKitEvents: true) {
                guard let results = view.dictionaryResults else { return false }
                return results !== previous && !results.isLoading && results.results.map(\.location) == [second, first]
            }
        }
    }

    @Test
    func dictionaryKeyWithoutSelectionLooksUpTheChosenWord() async throws {
        try await withReader { window, view, _ in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("VellumDictionaryWordJump-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let mdx = directory.appendingPathComponent("fixture.mdx")
            try MDictFixture(entries: [("world", Data("<p id='definition'>Chosen word definition</p>".utf8))]).data.write(to: mdx)
            AppPreferences.setDictionaryLocations([mdx])
            view.clearTextSelectionForVimNavigation()
            let keyboard = KeyboardController(installsKeyMonitor: false)
            let delegate = DictionaryKeyboardDelegate(reader: view)
            keyboard.delegate = delegate
            defer { keyboard.cancelInput() }

            let start = try keyEvent("K", in: window)
            #expect(keyboard.routeKeyEvent(start))
            #expect(try keyboard.routeKeyEvent(keyEvent("K", in: window, type: .keyUp)))
            #expect(view.isWordJumpActive)
            #expect(view.dictionaryResults == nil)
            #expect(view.overlays.dictionaryAccessTask == nil)
            #expect(try keyboard.routeKeyEvent(keyEvent("w", in: window)))
            #expect(try keyboard.routeKeyEvent(keyEvent("\r", in: window)))

            #expect(!view.isWordJumpActive)
            #expect(view.currentSelection?.string == "world")
            try await waitForDictionary(in: view)
            let popover = try #require(view.dictionaryResults)
            #expect(window.firstResponder === view.overlays.dictionaryOverlay)
            #expect(try !view.handleWordJumpKey(keyEvent("\r", in: window)))
            #expect(view.dictionaryResults === popover)
            try await waitForTestCondition("The chosen word loads its local definition", dispatchAppKitEvents: true) { !popover.isLoading }
            #expect(try await popover.results[0].webView.evaluateJavaScript("document.getElementById('definition')?.textContent") as? String == "Chosen word definition")
        }
    }

    @Test(arguments: [false, true])
    func unconfiguredDictionaryKeyShowsAToastWithoutStartingASelectionOrPopover(hasSelection: Bool) async throws {
        try await withReader { window, view, _ in
            AppPreferences.setDictionaryLocations([])
            if !hasSelection { view.clearTextSelectionForVimNavigation() }
            let keyboard = KeyboardController(installsKeyMonitor: false)
            let delegate = DictionaryKeyboardDelegate(reader: view)
            keyboard.delegate = delegate
            defer { keyboard.cancelInput() }

            let start = try keyEvent("K", in: window)
            #expect(keyboard.routeKeyEvent(start))
            #expect(try keyboard.routeKeyEvent(keyEvent("K", in: window, type: .keyUp)))

            #expect(currentToast(in: window)?.message == AppUILanguage.saved().text(.dictionaryUnavailable))
            #expect(currentToast(in: window)?.kind == .warning)
            #expect(!view.isWordJumpActive)
            #expect(!view.isDictionaryInteractionActive)
            #expect(view.dictionaryResults == nil)
            #expect(view.overlays.dictionaryAccessTask == nil)
            #expect(view.currentSelection == nil)
            #expect(window.firstResponder === view)
        }
    }

    @Test(arguments: ["wordSelection", "access", "popover"])
    func removingTheDictionaryCancelsExistingLookupInteraction(interaction: String) async throws {
        try await withReader { window, view, _ in
            if interaction == "wordSelection" { view.clearTextSelectionForVimNavigation() }
            view.vimLookupDictionary()
            if interaction == "popover" { try await waitForDictionary(in: view) }
            let pendingAccess = view.overlays.dictionaryAccessTask
            #expect(interaction != "wordSelection" || view.isWordJumpActive)
            #expect(interaction != "access" || pendingAccess != nil)
            #expect(interaction != "popover" || view.dictionaryResults != nil)

            AppPreferences.setDictionaryLocations([])
            view.vimLookupDictionary()
            await pendingAccess?.value
            await nextTestMainQueueTurn()

            #expect(currentToast(in: window)?.message == AppUILanguage.saved().text(.dictionaryUnavailable))
            #expect(currentToast(in: window)?.kind == .warning)
            #expect(!view.isWordJumpActive)
            #expect(!view.isDictionaryInteractionActive)
            #expect(view.dictionaryResults == nil)
            #expect(view.overlays.dictionaryAccessTask == nil)
            #expect(view.overlays.dictionaryAccessCompletion == nil)
            #expect(view.overlays.dictionaryLifecycleObservers.isEmpty)
            #expect(view.currentSelection == nil)
            #expect(window.firstResponder === view)
        }
    }

    @Test(arguments: [false, true])
    func missingDictionaryEntryShowsAToastAndReturnsToReading(selectWithDictionaryKey: Bool) async throws {
        try await withReader { window, view, _ in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("VellumDictionaryMiss-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let mdx = directory.appendingPathComponent("fixture.mdx")
            try MDictFixture(entries: [("another", Data("<p>Another definition</p>".utf8))]).data.write(to: mdx)
            AppPreferences.setDictionaryLocations([mdx])
            if selectWithDictionaryKey { view.clearTextSelectionForVimNavigation() }
            let keyboard = KeyboardController(installsKeyMonitor: false)
            let delegate = DictionaryKeyboardDelegate(reader: view)
            keyboard.delegate = delegate
            defer { keyboard.cancelInput() }

            #expect(try keyboard.routeKeyEvent(keyEvent("K", in: window)))
            #expect(try keyboard.routeKeyEvent(keyEvent("K", in: window, type: .keyUp)))
            if selectWithDictionaryKey {
                #expect(view.isWordJumpActive)
                #expect(try keyboard.routeKeyEvent(keyEvent("h", in: window)))
                #expect(try keyboard.routeKeyEvent(keyEvent("\r", in: window)))
            }
            try await waitForTestCondition("An absent entry reports its result without an empty popover", dispatchAppKitEvents: true) {
                currentToast(in: window)?.message == AppUILanguage.saved().text(.dictionaryNotFound("hello"))
            }
            #expect(currentToast(in: window)?.kind == .warning)

            #expect(!view.isWordJumpActive)
            #expect(!view.isDictionaryInteractionActive)
            #expect(view.dictionaryResults == nil)
            #expect(view.overlays.dictionaryOverlay == nil)
            #expect(view.overlays.dictionaryAccessTask == nil)
            #expect(view.overlays.dictionaryLifecycleObservers.isEmpty)
            #expect(view.overlays.dictionaryDismissMonitor == nil)
            #expect(view.currentSelection == nil)
            #expect(window.firstResponder === view)
            #expect(try keyboard.routeKeyEvent(keyEvent("j", in: window)))
            #expect(!view.isDictionaryInteractionActive)
        }
    }

    @Test(arguments: [false, true])
    func anUnreadableDictionaryShowsAToastWithoutOpeningAPopover(damaged: Bool) async throws {
        try await withReader { window, view, _ in
            let path = FileManager.default.temporaryDirectory.appendingPathComponent("VellumInvalid-\(UUID().uuidString).mdx")
            defer { try? FileManager.default.removeItem(at: path) }
            if damaged { try Data("not a dictionary".utf8).write(to: path) }
            AppPreferences.setDictionaryLocations([path])
            view.vimLookupDictionary()
            let message = AppUILanguage.saved().text(damaged ? .dictionaryDamaged : .dictionaryFileUnavailable)
            try await waitForTestCondition("The unreadable dictionary reports its error", dispatchAppKitEvents: true) {
                currentToast(in: window)?.message == message
            }
            #expect(currentToast(in: window)?.kind == .error)
            #expect(!view.isDictionaryInteractionActive)
            #expect(view.dictionaryResults == nil)
            #expect(view.currentSelection == nil)
            #expect(window.firstResponder === view)
        }
    }

    @Test(arguments: [false, true])
    func failingEntryLookupKeepsThePreviousEntry(cancel: Bool) async throws {
        try await withReader { window, view, _ in
            let location = try #require(AppPreferences.dictionaryLocations().first)
            let resource = location.deletingLastPathComponent().appendingPathComponent("VellumResource-\(UUID().uuidString).css")
            try Data("original-resource".utf8).write(to: resource)
            defer { try? FileManager.default.removeItem(at: resource) }
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let popover = try #require(view.dictionaryResults)
            try await waitForTestCondition("The entry is ready", dispatchAppKitEvents: true) { !popover.isLoading }
            let originalURL = try #require(popover.results[0].webView.url)
            if !cancel {
                _ = try await popover.results[0].webView.evaluateJavaScript("document.getElementById('entry-field').focus()")
                let key = try keyEvent("j", in: window)
                try await waitForTestCondition("The dictionary input has editing focus", dispatchAppKitEvents: true) {
                    !popover.handleKeyEvent(key)
                }
            }

            let originalFile = try Data(contentsOf: location)
            await DictionaryStore.shared.discardCachedArchive(at: location)
            try FileManager.default.removeItem(at: location)
            popover.lookup("another")
            if cancel {
                view.dismissDictionaryPopover()
                await DictionaryStore.shared.forgetAllDictionaries()
                await nextTestMainQueueTurn()
                #expect(currentToast(in: window) == nil)
                #expect(!view.isDictionaryInteractionActive)
            } else {
                try await waitForTestCondition("The lookup reports the file error", dispatchAppKitEvents: true) {
                    currentToast(in: window)?.message == AppUILanguage.saved().text(.dictionaryFileUnavailable)
                }
                #expect(currentToast(in: window)?.kind == .error)
                #expect(view.dictionaryResults === popover)
                #expect(view.isDictionaryInteractionActive)
                #expect(!popover.isLoading)
                #expect(popover.results[0].webView.url == originalURL)
                #expect(popover.results[0].location == location)
                #expect(view.overlays.dictionaryOverlay?.alphaValue == 1)
                let text = try await popover.results[0].webView.evaluateJavaScript("document.body.textContent") as? String
                #expect(text?.contains("Definition") == true)
                try originalFile.write(to: location)
                let resourceText = try await popover.results[0].webView.callAsyncJavaScript(
                    "return await (await fetch(path)).text()", arguments: ["path": "/\(resource.lastPathComponent)"],
                    in: nil, contentWorld: .page
                ) as? String
                #expect(resourceText == "original-resource")
                #expect(try !popover.handleKeyEvent(keyEvent("j", in: window)))
                _ = try await popover.results[0].webView.evaluateJavaScript("document.getElementById('entry-field').blur()")
                let key = try keyEvent("j", in: window)
                try await waitForTestCondition("Leaving the restored input restores navigation", dispatchAppKitEvents: true) {
                    popover.handleKeyEvent(key)
                }
            }
        }
    }

    @Test
    func supersededDictionaryFailureDoesNotShowAToast() async throws {
        try await withReader { window, view, _ in
            let location = try #require(AppPreferences.dictionaryLocations().first)
            try MDictFixture(entries: [("another", Data("@@@LINK=another".utf8)), ("hello", Data("Definition".utf8))]).data.write(to: location)
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let popover = try #require(view.dictionaryResults)
            try await waitForTestCondition("The entry is ready", dispatchAppKitEvents: true) { !popover.isLoading }
            popover.lookup("another")
            popover.lookup("hello")
            try await waitForTestCondition("The replacement entry is ready", dispatchAppKitEvents: true) { !popover.isLoading }
            await DictionaryStore.shared.forgetAllDictionaries()
            await nextTestMainQueueTurn()
            #expect(currentToast(in: window) == nil)
            #expect(view.dictionaryResults === popover)
            #expect(view.isDictionaryInteractionActive)
        }
    }

    @Test(arguments: ["application", "window", "document", "close"])
    func cancellingAMissingEntryLookupDoesNotShowALateToast(cancellation: String) async throws {
        try await withReader { window, view, _ in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("VellumDictionaryCancelledMiss-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let mdx = directory.appendingPathComponent("fixture.mdx")
            try MDictFixture(entries: [("hello", Data("<p>Definition</p>".utf8))]).data.write(to: mdx)
            AppPreferences.setDictionaryLocations([mdx])
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let popover = try #require(view.dictionaryResults)
            try await waitForTestCondition("The entry loads before testing cancellation", dispatchAppKitEvents: true) { !popover.isLoading }
            let selectedText = view.currentSelection?.string

            popover.lookup("missing")
            #expect(popover.isLoading)
            switch cancellation {
            case "application":
                NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: NSApp)
            case "window":
                NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            case "document":
                view.document = try makeTextPDF(pages: [[("another", NSPoint(x: 72, y: 720))]])
            default:
                window.close()
            }
            await nextTestMainQueueTurn()
            await DictionaryStore.shared.forgetAllDictionaries()
            await nextTestMainQueueTurn()

            #expect(currentToast(in: window) == nil)
            #expect(!view.isDictionaryInteractionActive)
            #expect(view.dictionaryResults == nil)
            #expect(view.overlays.dictionaryLifecycleObservers.isEmpty)
            if cancellation != "document" { #expect(view.currentSelection?.string == selectedText) }
        }
    }

    @Test(arguments: ["escape", "application", "window"])
    func cancellingDictionaryWordJumpDoesNotTurnOrdinarySelectionIntoALookup(cancellation: String) async throws {
        try await withReader { window, view, _ in
            view.clearTextSelectionForVimNavigation()
            let keyboard = KeyboardController(installsKeyMonitor: false)
            let delegate = DictionaryKeyboardDelegate(reader: view)
            keyboard.delegate = delegate
            defer { keyboard.cancelInput() }
            let start = try keyEvent("K", in: window)
            #expect(keyboard.routeKeyEvent(start))
            #expect(try keyboard.routeKeyEvent(keyEvent("K", in: window, type: .keyUp)))
            #expect(view.isWordJumpActive)
            switch cancellation {
            case "application":
                NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: NSApp)
            case "window":
                NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            default:
                #expect(try keyboard.routeKeyEvent(keyEvent("\u{1b}", in: window)))
            }
            #expect(!view.isWordJumpActive)
            #expect(view.overlays.dictionaryAccessTask == nil)
            #expect(try keyboard.routeKeyEvent(keyEvent("s", in: window)))
            #expect(try keyboard.routeKeyEvent(keyEvent("s", in: window, type: .keyUp)))
            #expect(try keyboard.routeKeyEvent(keyEvent("w", in: window)))
            #expect(try keyboard.routeKeyEvent(keyEvent("\r", in: window)))
            #expect(view.currentSelection?.string == "world")
            #expect(!view.isWordJumpActive)
            #expect(view.overlays.dictionaryAccessTask == nil)
            #expect(view.dictionaryResults == nil)
        }
    }

    @Test
    func doubleClickLookupFitsTheCanvasAndEscapePreservesTheSelection() async throws {
        try await withReader { window, view, page in
            let bounds = try #require(view.currentSelection?.bounds(for: page))
            let point = view.convert(NSPoint(x: bounds.midX, y: bounds.midY), from: page)
            UserDefaults.standard.set(DoubleClickActionPreference.dictionary.rawValue, forKey: AppPreferenceKeys.doubleClickAction)
            view.performDoubleClickActionIfNeeded(at: point)
            try await waitForDictionary(in: view)
            #expect(view.isDictionaryInteractionActive)
            let overlay = try #require(view.overlays.dictionaryOverlay)
            #expect(view.visibleRect.insetBy(dx: 17, dy: 17).contains(overlay.frame))
            let escape = try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53
            ))
            #expect(view.handleDictionaryKeyEvent(escape))
            #expect(!view.isDictionaryInteractionActive)
            #expect(view.currentSelection?.string == "hello")
            #expect(window.firstResponder === view)
        }
    }

    @Test
    func escapeUnwindsDictionarySelectionAndSearchOnePressAtATime() async throws {
        try await withReader { window, view, _ in
            let selection = try #require(view.currentSelection)
            let search = PDFSearchController(pdfView: view)
            view.searchController = search
            search.searchSelectedText("hello")
            try await waitForTestCondition("Search results are visible") { !search.isSearchPending && search.hasVisibleHighlights }
            view.setCurrentSelection(selection, animate: false)
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let keyboard = KeyboardController(installsKeyMonitor: false)
            let delegate = DictionaryKeyboardDelegate(reader: view)
            keyboard.delegate = delegate
            let escape = try keyEvent("\u{1b}", in: window)
            #expect(keyboard.routeKeyEvent(escape))
            #expect(!view.isDictionaryInteractionActive)
            #expect(view.currentSelection?.string == "hello")
            #expect(window.firstResponder === view)
            let repeated = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}", isARepeat: true, keyCode: 53))
            #expect(keyboard.routeKeyEvent(repeated))
            #expect(view.currentSelection?.string == "hello")
            #expect(keyboard.routeKeyEvent(escape))
            #expect(view.currentSelection == nil)
            #expect(search.hasVisibleHighlights)
            #expect(keyboard.routeKeyEvent(escape))
            #expect(!search.hasVisibleHighlights)
        }
    }

    @Test(arguments: [true, false])
    func reopeningTheDictionaryReusesItsWebView(restoreFocus: Bool) async throws {
        try await withReader { _, view, _ in
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let first = try #require(view.dictionaryResults?.results.first)
            view.dismissDictionaryPopover(restoreFocus: restoreFocus)
            #expect(!view.isDictionaryInteractionActive)
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            #expect(view.dictionaryResults?.results.first === first)
        }
    }

    @Test
    func changingDictionaryFilesDoesNotReuseThePreviousPage() async throws {
        try await withReader { _, view, _ in
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let first = try #require(view.dictionaryResults?.results.first)
            view.dismissDictionaryPopover()
            let another = FileManager.default.temporaryDirectory.appendingPathComponent("VellumAnother-\(UUID().uuidString).mdx")
            defer { try? FileManager.default.removeItem(at: another) }
            try MDictFixture(entries: [("hello", Data("<p>Another definition</p>".utf8))]).data.write(to: another)
            AppPreferences.setDictionaryLocations([another])
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let replacement = try #require(view.dictionaryResults?.results.first)
            #expect(replacement !== first)
            try await waitForTestCondition("The replacement dictionary is ready", dispatchAppKitEvents: true) {
                replacement.hasPresentedEntry
            }
            #expect(replacement.webView.url?.host == DictionaryPage.originHost(for: another))
            #expect(replacement.webView.url?.host != DictionaryPage.originHost(for: first.location))
        }
    }

    @Test
    func dictionaryPresentsTheEntryAtItsMeasuredHeightWithoutFlashingALoadingPanel() async throws {
        try await withReader { window, view, _ in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("VellumDictionaryReveal-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let mdx = directory.appendingPathComponent("fixture.mdx")
            try MDictFixture(entries: [("hello", Data("<div style='height:1200px'>Definition <a id='missing' href='entry://missing'>Missing entry</a></div>".utf8))]).data.write(to: mdx)
            AppPreferences.setDictionaryLocations([mdx])

            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let popover = try #require(view.dictionaryResults)
            let overlay = try #require(view.overlays.dictionaryOverlay)
            var viewportHeightWhenRevealed: CGFloat?
            let onLoadingChange = popover.onLoadingChange
            popover.onLoadingChange = { [weak popover] loading in
                onLoadingChange?(loading)
                if !loading { viewportHeightWhenRevealed = popover?.results.first?.webView.bounds.height }
            }
            #expect(popover.isLoading)
            #expect(!overlay.isHidden)
            #expect(overlay.alphaValue == 0)
            try await waitForTestCondition("The dictionary entry is ready to present", dispatchAppKitEvents: true) { !popover.isLoading }
            #expect(overlay.alphaValue == 1)
            #expect(overlay.frame.height > 300)
            let viewportHeight = try #require(viewportHeightWhenRevealed)
            #expect(abs(viewportHeight - overlay.frame.height + 43) < 1)

            popover.lookup("hello")
            #expect(overlay.alphaValue == 0)
            try await waitForTestCondition("The next dictionary entry is ready to present", dispatchAppKitEvents: true) { !popover.isLoading }
            #expect(overlay.alphaValue == 1)
            #expect(overlay.frame.height > 300)

            let originalURL = popover.results[0].webView.url
            let selection = view.currentSelection?.string
            let originalFrame = overlay.frame
            let position = try #require(try await popover.results[0].webView.evaluateJavaScript("window.scrollTo(0, 200); window.scrollY") as? Double)
            #expect(position > 0)
            _ = try await popover.results[0].webView.evaluateJavaScript("document.getElementById('missing').click()")
            try await waitForTestCondition("A missing linked entry shows a toast", dispatchAppKitEvents: true) {
                currentToast(in: window)?.message == AppUILanguage.saved().text(.dictionaryNotFound("missing"))
            }
            #expect(currentToast(in: window)?.kind == .warning)
            #expect(view.dictionaryResults === popover)
            #expect(view.isDictionaryInteractionActive)
            #expect(overlay.alphaValue == 1)
            #expect(overlay.frame == originalFrame)
            #expect(popover.results[0].webView.url == originalURL)
            #expect(try await popover.results[0].webView.evaluateJavaScript("window.scrollY") as? Double == position)
            #expect(view.currentSelection?.string == selection)
            #expect(window.firstResponder === overlay)
        }
    }

    @Test(arguments: [false, true])
    func commandBracketReturnsToTheLiveEntryWithoutHijackingAnEditor(multiple: Bool) async throws {
        try await withReader { window, view, _ in
            let location = try #require(AppPreferences.dictionaryLocations().first)
            let linked = "<input id='editor'><p>Linked definition</p>"
            let root = "<p><a href='entry://next'>Next</a></p><input id='editor'>"
            let data = try MDictFixture(entries: [("hello", Data(root.utf8)), ("next", Data(linked.utf8))]).data
            try data.write(to: location)
            let second = FileManager.default.temporaryDirectory.appendingPathComponent("VellumTrail-\(UUID().uuidString).mdx")
            defer { try? FileManager.default.removeItem(at: second) }
            if multiple {
                try data.write(to: second)
                AppPreferences.setDictionaryLocations([location, second])
            }
            view.vimLookupDictionary()
            @MainActor func visibleEntry() -> DictionaryPopoverView? {
                return view.dictionaryResults?.results.first
            }
            try await waitForTestCondition("The source entries are ready", dispatchAppKitEvents: true) {
                visibleEntry()?.hasPresentedEntry == true && view.dictionaryResults?.isLoading != true
            }
            let source = try #require(visibleEntry())
            let sourceURL = source.webView.url
            _ = try await source.webView.evaluateJavaScript("document.querySelector('input').value='keep this'; document.querySelector('a').click()")
            try await waitForTestCondition("The visible definition changes", dispatchAppKitEvents: true) {
                visibleEntry() != nil && visibleEntry() !== source
            }
            let target = try #require(visibleEntry())
            let keyboard = KeyboardController(installsKeyMonitor: false)
            let delegate = DictionaryKeyboardDelegate(reader: view)
            keyboard.delegate = delegate
            defer { keyboard.cancelInput() }
            func back(_ type: NSEvent.EventType) throws -> NSEvent {
                try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: .command,
                    timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    characters: "[", charactersIgnoringModifiers: "[", isARepeat: false, keyCode: 33))
            }
            _ = try await target.webView.evaluateJavaScript("document.querySelector('input').focus()")
            try await waitForTestCondition("The dictionary editor is focused", dispatchAppKitEvents: true) { target.isEditingContent }
            #expect(try !keyboard.routeKeyEvent(back(.keyDown)))
            #expect(visibleEntry() === target)
            _ = try await target.webView.evaluateJavaScript("document.querySelector('input').blur()")
            try await waitForTestCondition("Editing ends", dispatchAppKitEvents: true) { !target.isEditingContent }
            #expect(try keyboard.routeKeyEvent(back(.keyDown)))
            #expect(try keyboard.routeKeyEvent(back(.keyUp)))
            #expect(visibleEntry() === source)
            #expect(source.webView.url == sourceURL)
            #expect(try await source.webView.evaluateJavaScript("document.querySelector('input').value") as? String == "keep this")
            #expect(view.currentSelection?.string == "hello")
        }
    }

    @Test
    func firstDoubleClickContinuesAfterDictionaryPermissionInterruptsFocus() async throws {
        try await withReader { window, view, page in
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("VellumDictionaryPermission-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let mdx = directory.appendingPathComponent("fixture.mdx")
            try MDictFixture(entries: [("hello", Data("<p id='definition'>First lookup definition</p>".utf8))]).data.write(to: mdx)
            AppPreferences.setDictionaryLocations([mdx])
            UserDefaults.standard.set(DoubleClickActionPreference.dictionary.rawValue, forKey: AppPreferenceKeys.doubleClickAction)
            let bounds = try #require(view.currentSelection?.bounds(for: page))
            let point = view.convert(NSPoint(x: bounds.midX, y: bounds.midY), from: page)

            view.performDoubleClickActionIfNeeded(at: point)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            NotificationCenter.default.post(name: NSApplication.willResignActiveNotification, object: NSApp)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)

            try await waitForTestCondition("The first lookup presents after permission returns focus", dispatchAppKitEvents: true) {
                view.dictionaryResults?.isLoading == false && view.overlays.dictionaryOverlay?.alphaValue == 1
            }
            let popover = try #require(view.dictionaryResults)
            #expect(view.isDictionaryInteractionActive)
            #expect(try await popover.results[0].webView.evaluateJavaScript("document.getElementById('definition')?.textContent") as? String == "First lookup definition")
        }
    }

    @Test(arguments: [true, false])
    func firstDoubleClickWaitsForTheReaderToRegainKeyAfterPermission(applicationActivationFirst: Bool) async throws {
        try await withReader { window, view, page in
            let window = try #require(window as? DictionaryReaderTestWindow)
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("VellumDictionaryPermissionFocus-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let mdx = directory.appendingPathComponent("fixture.mdx")
            try MDictFixture(entries: [("hello", Data("<p id='definition'>Permission restored definition</p>".utf8))]).data.write(to: mdx)
            AppPreferences.setDictionaryLocations([mdx])
            UserDefaults.standard.set(DoubleClickActionPreference.dictionary.rawValue, forKey: AppPreferenceKeys.doubleClickAction)
            let bounds = try #require(view.currentSelection?.bounds(for: page))
            let point = view.convert(NSPoint(x: bounds.midX, y: bounds.midY), from: page)

            view.performDoubleClickActionIfNeeded(at: point)
            window.reportedKeyWindow = false
            let pending = try #require(view.overlays.dictionaryAccessTask)
            await pending.value
            #expect(!view.isDictionaryInteractionActive)
            #expect(view.dictionaryResults == nil)

            if applicationActivationFirst {
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
                #expect(view.dictionaryResults == nil)
            }
            window.reportedKeyWindow = true
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
            if !applicationActivationFirst {
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
            }
            try await waitForTestCondition("The first lookup resumes when the permission prompt returns key focus", dispatchAppKitEvents: true) {
                view.dictionaryResults?.isLoading == false && view.overlays.dictionaryOverlay?.alphaValue == 1
            }
            let popover = try #require(view.dictionaryResults)
            #expect(try await popover.results[0].webView.evaluateJavaScript("document.getElementById('definition')?.textContent") as? String == "Permission restored definition")
        }
    }

    @Test
    func dictionaryHeightStartsCompactAndFollowsShortContent() async throws {
        try await withReader { _, view, _ in
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let popover = try #require(view.dictionaryResults)
            let overlay = try #require(view.overlays.dictionaryOverlay)
            #expect(overlay.frame.height <= 180)
            popover.onPreferredHeightChange?(300)
            #expect(abs(overlay.frame.height - 300) < 1)
            popover.onPreferredHeightChange?(180)
            #expect(abs(overlay.frame.height - 180) < 1)
        }
    }

    @Test
    func longDictionaryContentUsesTheAvailableCanvasHeight() async throws {
        try await withReader { window, view, _ in
            window.setContentSize(NSSize(width: 850, height: 1_000))
            window.contentView?.layoutSubtreeIfNeeded()
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let popover = try #require(view.dictionaryResults)
            let overlay = try #require(view.overlays.dictionaryOverlay)
            popover.onPreferredHeightChange?(2_000)
            #expect(overlay.frame.height > 620)
            #expect(abs(overlay.frame.height - (view.visibleRect.height - 94)) < 1)
            #expect(overlay.frame.width == 600)
            #expect(view.visibleRect.insetBy(dx: 17, dy: 17).contains(overlay.frame))
        }
    }

    @Test
    func resizingTheCanvasClampsAndRestoresTheDictionaryPreferredHeight() async throws {
        try await withReader { window, view, _ in
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            let popover = try #require(view.dictionaryResults)
            let overlay = try #require(view.overlays.dictionaryOverlay)
            popover.onPreferredHeightChange?(300)
            window.setContentSize(NSSize(width: 420, height: 280))
            window.contentView?.layoutSubtreeIfNeeded()
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            #expect(abs(overlay.frame.height - (view.visibleRect.height - 94)) < 1)
            #expect(view.visibleRect.insetBy(dx: 17, dy: 17).contains(overlay.frame))
            window.setContentSize(NSSize(width: 520, height: 700))
            window.contentView?.layoutSubtreeIfNeeded()
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            #expect(abs(overlay.frame.height - 300) < 1)
        }
    }

    @Test
    func doubleClickUsesTheConfiguredActionAndIgnoresPointsOutsideTheSelection() async throws {
        try await withReader { _, view, page in
            let bounds = try #require(view.currentSelection?.bounds(for: page))
            let point = view.convert(NSPoint(x: bounds.midX, y: bounds.midY), from: page)
            UserDefaults.standard.set(DoubleClickActionPreference.none.rawValue, forKey: AppPreferenceKeys.doubleClickAction)
            view.performDoubleClickActionIfNeeded(at: point)
            #expect(!view.isDictionaryInteractionActive)

            UserDefaults.standard.set(DoubleClickActionPreference.dictionary.rawValue, forKey: AppPreferenceKeys.doubleClickAction)
            view.performDoubleClickActionIfNeeded(at: NSPoint(x: -100, y: -100))
            #expect(!view.isDictionaryInteractionActive)
            view.performDoubleClickActionIfNeeded(at: point)
            try await waitForDictionary(in: view)
            #expect(view.isDictionaryInteractionActive)
        }
    }

    @Test
    func replacingTheDocumentDismissesTheDictionary() async throws {
        try await withReader { _, view, _ in
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            #expect(view.isDictionaryInteractionActive)
            view.document = try makeTextPDF(pages: [[("another", NSPoint(x: 72, y: 720))]])
            #expect(!view.isDictionaryInteractionActive)
        }
    }

    @Test(arguments: [NSWindow.didResignKeyNotification, NSWindow.willMiniaturizeNotification, NSWindow.willCloseNotification])
    func leavingTheReaderCancelsPendingLookupAndPronunciation(notification: Notification.Name) async throws {
        try await withReader { window, view, _ in
            let selectedText = view.currentSelection?.string
            view.vimLookupDictionary()
            try await waitForDictionary(in: view)
            #expect(view.isDictionaryInteractionActive)
            NotificationCenter.default.post(name: notification, object: window)
            #expect(!view.isDictionaryInteractionActive)
            #expect(view.dictionaryResults == nil)
            #expect(view.overlays.dictionaryLifecycleObservers.isEmpty)
            #expect(view.currentSelection?.string == selectedText)
        }
    }

    @Test(arguments: ["escape", "dismiss", "document", "selection", "dictionary", "hide", "minimize", "close", "anotherWindow"], [false, true])
    func cancelledDictionaryAccessDoesNotPresentALateLookup(action: String, afterAccess: Bool) async throws {
        try await withReader { window, view, page in
            let readerWindow = try #require(window as? DictionaryReaderTestWindow)
            view.vimLookupDictionary()
            let pending = try #require(view.overlays.dictionaryAccessTask)
            if afterAccess {
                readerWindow.reportedKeyWindow = false
                await pending.value
                #expect(view.overlays.dictionaryAccessCompletion != nil)
            }
            var otherWindow: NSWindow?
            defer { otherWindow?.close() }
            switch action {
            case "escape":
                let keyboard = KeyboardController(installsKeyMonitor: false)
                let delegate = DictionaryKeyboardDelegate(reader: view)
                keyboard.delegate = delegate
                #expect(try keyboard.routeKeyEvent(keyEvent("\u{1b}", in: window)))
                #expect(view.currentSelection?.string == "hello")
            case "dismiss":
                view.dismissDictionaryPopover()
            case "document":
                view.document = try makeTextPDF(pages: [[("another", NSPoint(x: 72, y: 720))]])
            case "selection":
                let text = try #require(page.string as NSString?)
                view.setCurrentSelection(page.selection(for: text.range(of: "world")), animate: false)
            case "dictionary":
                AppPreferences.setDictionaryLocations([URL(fileURLWithPath: "/another-dictionary-test.mdx")])
            case "hide":
                window.orderOut(nil)
            case "minimize":
                NotificationCenter.default.post(name: NSWindow.willMiniaturizeNotification, object: window)
            case "close":
                NotificationCenter.default.post(name: NSWindow.willCloseNotification, object: window)
            case "anotherWindow":
                let other = DictionaryReaderTestWindow(contentRect: window.frame, styleMask: .borderless, backing: .buffered, defer: false)
                other.isReleasedWhenClosed = false
                otherWindow = other
                other.makeKeyAndOrderFront(nil)
                #expect(other.isKeyWindow)
            default:
                Issue.record("Unexpected cancellation action: \(action)")
            }
            await pending.value
            readerWindow.reportedKeyWindow = true
            NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
            await nextTestMainQueueTurn()
            #expect(view.overlays.dictionaryAccessTask == nil)
            #expect(view.overlays.dictionaryAccessCompletion == nil)
            #expect(!view.isDictionaryInteractionActive)
            #expect(view.dictionaryResults == nil)
            #expect(currentToast(in: window) == nil)
        }
    }

    @Test
    func dictionaryDoubleClickCompletesOnTheNextMainQueueTurn() async throws {
        try await withReader { window, view, page in
            let bounds = try #require(view.currentSelection?.bounds(for: page))
            let point = view.convert(NSPoint(x: bounds.midX, y: bounds.midY), from: page)
            UserDefaults.standard.set(DoubleClickActionPreference.dictionary.rawValue, forKey: AppPreferenceKeys.doubleClickAction)
            view.isMouseSelectingText = true
            view.selectionController.mouse.doubleClickPoint = point
            view.selectionController.mouse.handledDoubleClick = true
            let event = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 0
            ))
            view.mouseUp(with: event)
            let completed = await withCheckedContinuation { continuation in
                DispatchQueue.main.async {
                    continuation.resume(returning: !view.isMouseSelectingText)
                }
            }
            #expect(completed)
        }
    }

    @Test
    func delayedDoubleClickDoesNotOpenDictionaryForAHiddenReader() async throws {
        try await withReader { window, view, page in
            let bounds = try #require(view.currentSelection?.bounds(for: page))
            let point = view.convert(NSPoint(x: bounds.midX, y: bounds.midY), from: page)
            UserDefaults.standard.set(DoubleClickActionPreference.dictionary.rawValue, forKey: AppPreferenceKeys.doubleClickAction)
            view.isMouseSelectingText = true
            view.selectionController.mouse.doubleClickPoint = point
            view.selectionController.mouse.handledDoubleClick = true
            let event = try #require(NSEvent.mouseEvent(
                with: .leftMouseUp, location: view.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 0
            ))
            view.mouseUp(with: event)

            window.orderOut(nil)
            #expect(!window.isVisible)
            try await waitForTestCondition("The delayed double-click callback completes") {
                !view.isMouseSelectingText
            }
            let openedDictionary = view.isDictionaryInteractionActive
            let retainedPopover = view.dictionaryResults != nil
            #expect(!openedDictionary)
            #expect(!retainedPopover)
        }
    }

    private func withReader(_ body: @MainActor (NSWindow, VellumPDFView, PDFPage) async throws -> Void) async throws {
        _ = NSApplication.shared
        if !Self.didFinishLaunching {
            NSApp.setActivationPolicy(.regular)
            NSApp.finishLaunching()
            Self.didFinishLaunching = true
        }
        let defaults = UserDefaults.standard
        let keys = [AppPreferenceKeys.dictionaryPaths, AppPreferenceKeys.dictionaryAutoPronunciationEnabled,
                    AppPreferenceKeys.doubleClickAction]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        let dictionary = FileManager.default.temporaryDirectory.appendingPathComponent("VellumDictionaryReader-\(UUID().uuidString).mdx")
        try MDictFixture(entries: [("hello", Data("<p>Definition</p><input id='entry-field'>".utf8))]).data.write(to: dictionary)
        defer { try? FileManager.default.removeItem(at: dictionary) }
        AppPreferences.setDictionaryLocations([dictionary])
        defaults.set(false, forKey: AppPreferenceKeys.dictionaryAutoPronunciationEnabled)
        let document = try makeTextPDF(pages: [[("hello world", NSPoint(x: 72, y: 720))]])
        let page = try #require(document.page(at: 0))
        let view = VellumPDFView(frame: NSRect(x: 0, y: 0, width: 520, height: 500))
        let window = DictionaryReaderTestWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = PDFReaderContainer(reader: view)
        window.center()
        window.makeKeyAndOrderFront(nil)
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        defer {
            view.dismissDictionaryPopover(restoreFocus: false)
            view.stopViewportMovement()
            view.viewport.persistence.pendingReport?.cancel()
            view.viewport.persistence.pendingSave?.cancel()
            window.contentView = nil
            window.close()
        }
        view.document = document
        view.layoutDocumentView()
        // Do not start a lookup while AppKit is still delivering the previous
        // fixture's focus changes. Those events dismiss a live dictionary.
        try await waitForTestCondition("The dictionary reader is active and visible", dispatchAppKitEvents: true) {
            NSApp.isActive && window.isKeyWindow && NSApp.keyWindow === window && window.occlusionState.contains(.visible)
        }
        let text = try #require(page.string as NSString?)
        let selection = try #require(page.selection(for: text.range(of: "hello")))
        view.setCurrentSelection(selection, animate: false)
        try await body(window, view, page)
    }

    private static var didFinishLaunching = false

    private func keyEvent(_ key: String, in window: NSWindow, type: NSEvent.EventType = .keyDown) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: key == "K" ? .shift : [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 0))
    }

    private func waitForDictionary(in view: VellumPDFView) async throws {
        try await waitForTestCondition("The dictionary popover is created", dispatchAppKitEvents: true) {
            view.dictionaryResults != nil
        }
    }

    private func currentToast(in window: NSWindow) -> ToastView? {
        window.contentView?.superview?.subviews.compactMap { $0 as? ToastView }.first
    }
}

@MainActor
private final class DictionaryKeyboardDelegate: KeyboardControllerDelegate {
    let reader: VellumPDFView
    var activeReaderController: ReaderController? { reader }
    var readerWindow: NSWindow? { reader.window }
    var hasBlockingReaderPresentation: Bool { reader.appState?.hasBlockingReaderPresentation ?? false }

    func switchReadingFocus() { reader.appState?.switchReadingFocus() }
    func focusReaderContent() { reader.focus() }

    init(reader: VellumPDFView) { self.reader = reader }

    func handleVimCommand(_ command: VimCommand) {
        if command == .lookupDictionary { reader.vimLookupDictionary() }
        if command == .beginWordJump { reader.beginWordJumpCommand() }
    }
}

private final class DictionaryReaderTestWindow: NSWindow {
    var reportedKeyWindow: Bool?
    override var isKeyWindow: Bool { reportedKeyWindow ?? super.isKeyWindow }
    override var canBecomeKey: Bool { true }
}
