@preconcurrency import AppKit
import PDFKit
import SwiftUI
import Testing
@testable import VellumCore

@Suite("Reader themes", .serialized)
@MainActor
struct SettingsThemeTests {
    @Test
    func templateAndPartialOverridesInheritTheBuiltInPalette() throws {
        #expect(try SettingsTheme.parse(SettingsTheme.template, language: .english) == .standard)
        #expect(try SettingsTheme.parse("\n # no changes\r\n", language: .chinese) == .standard)
        let theme = try SettingsTheme.parse("  # dark\r\n background\t#000000  \r\nblue #fF00aA", language: .english)
        #expect(theme[.background] == NSColor(calibratedRed: 0, green: 0, blue: 0, alpha: 1))
        #expect(theme[.blue] == NSColor(calibratedRed: 1, green: 0, blue: 170.0 / 255, alpha: 1))
        #expect(theme[.foreground] == SettingsTheme.standard[.foreground])
        #expect(theme[.panelElevated] == SettingsTheme.standard[.panelElevated])
    }

    @Test(arguments: ["blue", "blue 112233", "blue #abc", "blue #11223344", "blue #+12345", "blue #11223g",
                      "blue #000000 # inline", "blue #112233;body{display:none}"])
    func invalidValuesReportThePhysicalLineWithoutEchoingInput(_ assignment: String) {
        for language in AppUILanguage.allCases {
            let issue = #expect(throws: SettingsIssue.self) {
                try SettingsTheme.parse("# theme\r\n\r\npanel #123456\r\n" + assignment, language: language)
            }
            #expect(issue?.line == 3)
            #expect(issue?.message == language.text(.configLineError(4, language.text(.themeExpectedColor("blue")))))
        }
    }

    @Test
    func duplicateAssignmentsAndUnknownColorsAreRejected() {
        let duplicate = #expect(throws: SettingsIssue.self) {
            try SettingsTheme.parse("panel #010203\n# light\npanel #ffffff", language: .english)
        }
        #expect(duplicate?.line == 2)
        let reason = AppUILanguage.english.text(.configDuplicate("panel"))
        #expect(duplicate?.message == AppUILanguage.english.text(.configLineError(3, reason)))
        for name in ["unknown", "cyan", "purple", "red"] {
            let issue = #expect(throws: SettingsIssue.self) {
                try SettingsTheme.parse("\n\(name) #000000", language: .chinese)
            }
            #expect(issue?.line == 1)
            #expect(issue?.message.contains("background") == true)
        }
    }

    @Test
    func customThemeIsCreatedAndRestoredWithoutMaterializingConfiguration() throws {
        let f = try ConfigurationFixture()
        defer { f.cleanup() }
        let config = f.configuration
        #expect(throws: SettingsIssue.self) { try config.resetThemeColors() }
        try config.set(.theme, value: "custom")
        let url = f.file.url.deletingLastPathComponent().appendingPathComponent("themes/custom.conf")
        let initial = try String(contentsOf: url, encoding: .utf8)
        #expect(initial.hasSuffix(SettingsTheme.template))
        try config.setThemeColor(.blue, color: NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        #expect(config.theme[.blue] == VellumColors.color(0x00FF00))
        let reopened = SettingsConfiguration(defaults: f.defaults, file: SettingsFile(url: f.file.url))
        #expect(reopened.theme == config.theme)
        try reopened.resetThemeColors()
        #expect(reopened.theme == .standard)
        #expect(try String(contentsOf: url, encoding: .utf8) == initial)
        #expect(try f.file.read() == nil)
    }

    @Test
    func onlyValidNamedThemesCanBeSelectedAndEditsPreserveSymlinkAndFormatting() throws {
        let f = try ConfigurationFixture(contents: "theme default\nzoom page\n")
        defer { f.cleanup() }
        let config = f.configuration
        let directory = f.file.url.deletingLastPathComponent().appendingPathComponent("themes")
        let original = "\u{feff}# blue #AAAAAA\r\n\tblue  #111111 \r\n# end"
        let target = SettingsFile(url: directory.appendingPathComponent("night.txt"))
        try target.write(original, replacing: nil)
        let link = directory.appendingPathComponent("night.conf")
        try FileManager.default.createSymbolicLink(atPath: link.path, withDestinationPath: "night.txt")
        try SettingsFile(url: directory.appendingPathComponent("bad.conf")).write("blue invalid", replacing: nil)
        try SettingsFile(url: directory.appendingPathComponent("bad name.conf")).write(original, replacing: nil)
        #expect(config.themeNames() == ["default", "custom", "night"])
        #expect(throws: SettingsIssue.self) { try config.set(.theme, value: "bad") }
        #expect(try f.file.read() == "theme default\nzoom page\n")
        #expect(config.preferences.value(.theme) == "default")

        try config.set(.theme, value: "night")
        #expect(config.theme[.blue] == VellumColors.color(0x111111))
        try config.setThemeColor(.blue, color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        try config.setThemeColor(.panel, color: NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        let patched = original.replacingOccurrences(of: "#111111", with: "#FF0000") + "\r\npanel #000000\r\n"
        #expect(try target.read() == patched)
        try config.resetThemeColors()
        #expect(config.theme == .standard)
        #expect(try target.read() == "\u{feff}# blue #AAAAAA\r\n\tblue  #A3AEC4 \r\n# end\r\npanel #1D222C\r\n")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "night.txt")
        #expect(try f.file.read() == "theme night\nzoom page\n")
    }

    @Test
    func savesRejectRacesInEitherFileAndReloadAdoptsCommentOnlyChanges() throws {
        let f = try ConfigurationFixture(contents: "theme default\n")
        defer { f.cleanup() }
        let config = f.configuration
        try config.set(.theme, value: "custom")
        let file = SettingsFile(url: try config.prepareThemeForEditing())
        let template = try #require(try file.read())
        let external = "# personal note\n" + template
        try file.write(external, replacing: template)
        #expect(throws: SettingsIssue.self) { try config.setThemeColor(.blue, color: .red) }
        #expect(throws: SettingsIssue.self) { try config.set(.restore, value: "true") }
        #expect(try f.file.read() == "theme custom\n")
        #expect(try file.read() == external)
        config.reload()
        try config.setThemeColor(.blue, color: NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        let updated = try #require(try file.read())
        #expect(updated.hasPrefix("# personal note\n"))
        try f.file.write("theme default\n", replacing: "theme custom\n")
        #expect(throws: SettingsIssue.self) { try config.resetThemeColors() }
        #expect(try file.read() == updated)
        #expect(config.theme[.blue] == VellumColors.color(0xFF0000))
    }

    @Test
    func applyingAThemeRecolorsTheMountedReaderWithoutChangingFocusOrAnnotations() async throws {
        _ = NSApplication.shared
        let original = VellumColors.theme
        defer { original.apply() }
        SettingsTheme.standard.apply()
        let highlights = [HighlightColor.cyan, .purple, .pink].map(\.annotationColor)
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let state = makeTestAppState(defaults: preferences.defaults)
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let tab = PDFTab(url: nil, document: document)
        _ = state.tabStore.openInNewTabs([tab])
        let host = NSHostingView(rootView: ReaderStack(emptyScale: 1).environmentObject(state))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 540),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        state.readerWindow = window
        window.contentView = host
        defer {
            window.contentView = nil
            window.close()
        }
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        try await waitForTestCondition("Reader mounts before the live theme change") {
            guard let reader = state.activeReaderController as? VellumPDFView else { return false }
            return reader.window === window && reader.viewport.pendingRestore == nil
        }
        let reader = try #require(state.activeReaderController as? VellumPDFView)
        defer {
            reader.saveBeforeDismantle = nil
            reader.invalidatePendingViewportNavigation()
            reader.viewport.persistence.pendingSave?.cancel()
        }
        let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 120, height: 24))
        host.addSubview(editor)
        try #require(window.makeFirstResponder(editor))
        let custom = try SettingsTheme.parse("panel #102030\nblue #A055CC", language: .english)
        #expect(reader.backgroundColor != custom[.panel])
        custom.apply()
        try await waitForTestCondition("The existing canvas picks up the new panel color") {
            reader.backgroundColor == custom[.panel]
        }
        #expect(state.selectedTabID == tab.id)
        #expect(state.activeReaderController === reader)
        #expect(reader.document === document)
        #expect(window.firstResponder === editor)
        #expect([HighlightColor.cyan, .purple, .pink].map(\.annotationColor) == highlights)
        SettingsTheme.standard.apply()
        try await waitForTestCondition("Returning to the default theme restores the existing canvas") {
            reader.backgroundColor == SettingsTheme.standard[.panel]
        }
    }
}
