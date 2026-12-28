import AppKit
import Testing
@preconcurrency import WebKit
@testable import VellumCore

@MainActor
@Suite("Oxford dictionary content height", .serialized)
struct DictionaryOxfordHeightTests {
    @Test(.timeLimit(.minutes(1)))
    func configuredTypographyHeightExcludesInvisibleSettings() async throws {
        guard let path = ProcessInfo.processInfo.environment["VELLUM_TEST_MDX_PATH"] else { return }
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: AppPreferenceKeys.dictionaryAutoPronunciationEnabled)
        defaults.set(false, forKey: AppPreferenceKeys.dictionaryAutoPronunciationEnabled)
        defer { defaults.set(previous, forKey: AppPreferenceKeys.dictionaryAutoPronunciationEnabled) }
        let view = DictionaryResultsView(locations: [URL(fileURLWithPath: path)])
        view.frame = NSRect(x: 0, y: 0, width: 600, height: 620)
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        defer { view.stop(); window.contentView = nil; window.close() }
        view.lookup("typography")
        try await waitForTestCondition("Oxford typography document loaded", timeout: .seconds(20), dispatchAppKitEvents: true) {
            !view.isLoading && !view.results[0].webView.isLoading
        }
        _ = try await view.results[0].webView.callAsyncJavaScript("await document.fonts.ready; return true;", contentWorld: .page)
        let visibleBottom = try #require(try await view.results[0].webView.evaluateJavaScript(#"""
            (() => {
              const derivative = document.querySelector('.oald.visible .xrefs[xt="derivative"]');
              const entry = derivative.closest('.oald-entry-root');
              return derivative.getBoundingClientRect().bottom + scrollY + parseFloat(getComputedStyle(entry).marginBottom);
            })();
            """#) as? Double)
        #expect(abs(view.preferredHeight - visibleBottom - 12 - 43) < 3)
    }
}
