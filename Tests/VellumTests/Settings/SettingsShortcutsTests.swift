import Foundation
import Testing
@testable import VellumCore

@Suite("Settings shortcuts")
struct SettingsShortcutsTests {
    @Test(arguments: AppUILanguage.allCases)
    func settingsUseStandardNavigationWithoutReaderKeys(_ language: AppUILanguage) throws {
        let groups = ShortcutCatalog.groups(language: language)
        let settings = try #require(groups.first { $0.id == .settings })
        #expect(settings.items.first { $0.matchesKey("Cmd ,") }?.action == language.text(.shortcutOpenSettings))
        #expect(settings.items.first { $0.matchesKey("Cmd F") }?.action == language.text(.shortcutSearchSettings))
        for key in ["Tab", "Shift Tab", "↑", "↓", "Return", "Esc"] {
            #expect(settings.items.contains { $0.matchesKey(key) })
        }
        for key in ["Cmd Option ,", "Cmd Ctrl ,", "j", "K", "?", "/", "q", "12j", "gg", "Ctrl O"] {
            #expect(!settings.items.contains { $0.matchesKey(key) })
        }
        #expect(groups.first { $0.id == .dictionary }?.items.contains { $0.matchesKey("K") } == true)
    }

    @Test(arguments: AppUILanguage.allCases)
    func pickerCoversEveryPermittedTargetWithDistinctDirectionalActions(_ language: AppUILanguage) throws {
        let choices = ShortcutCatalog.mappingTargets(language: language)
        let candidates = (33...126).flatMap { value in
            let key = String(UnicodeScalar(value)!)
            return [key, "g" + key, "vi" + key]
        } + [ReaderKeyBindings.disabled]
        let accepted = candidates.filter { target in
            var bindings = ReaderKeyBindings()
            return (try? bindings.add("q \(target)", line: 0, language: language)) != nil
        }
        #expect(choices.map(\.value).sorted() == accepted.sorted())
        for (key, name): (String, AppText) in [("j", .mappingScrollDown), ("k", .mappingScrollUp),
                                               ("gT", .previousTab), ("gt", .nextTab), ("none", .mappingDisable)] {
            let choice = try #require(choices.first { $0.value == key })
            #expect(choice.title.contains(language.text(name)))
        }
    }

    @Test(arguments: AppUILanguage.allCases)
    func effectiveMappingsStayNonrecursiveAndContextSpecific(_ language: AppUILanguage) throws {
        var bindings = ReaderKeyBindings()
        for (index, value) in ["q o", "o x", "x none", "J j", "j none", "W gg", "é K", "K none"].enumerated() {
            try bindings.add(value, line: index, language: language)
        }
        let groups = ShortcutCatalog.groups(language: language, bindings: bindings)
        func match(_ id: ShortcutGroup.Context, _ query: String) -> ShortcutItem? {
            groups.first { $0.id == id }?.items.first { $0.matchesKey(query) }
        }
        #expect(match(.files, "q")?.id == "o")
        #expect(match(.files, "o")?.id == "x")
        #expect(match(.files, "O")?.id == "O")
        #expect(match(.selection, "q")?.id == "o")
        #expect(match(.files, "x") == nil)
        #expect(match(.preview, "x") != nil)
        #expect(match(.dictionary, "é")?.id == "K")
        #expect(match(.dictionary, "K") == nil)
        #expect(match(.reading, "12J")?.keys.contains("10J") == true)
        #expect(match(.selection, "12J")?.keys.contains("3J") == true)
        #expect(match(.reading, "12j") == nil)
        #expect(match(.contents, "12j") != nil)
        #expect(match(.reading, "42W")?.keys.contains("[num]W") == true)
        #expect(match(.contents, "42W") == nil)
        #expect(match(.reading, "0W") == nil)
    }

    @Test
    func remappedPrefixAndShiftedTargetsKeepCountedSearchAvailable() throws {
        var bindings = ReaderKeyBindings()
        for (index, value) in ["q g", "g none", "; J", "j none", "f none", "n none", "a N"].enumerated() {
            try bindings.add(value, line: index, language: .english)
        }
        let groups = ShortcutCatalog.groups(language: .english, bindings: bindings)
        let reading = try #require(groups.first { $0.id == .reading })
        #expect(reading.items.contains { $0.matchesKey("42qq") })
        #expect(!reading.items.contains { $0.matchesKey("42gg") })
        #expect(reading.items.contains { $0.matchesKey("12;") })
        #expect(reading.items.contains { $0.matchesKey("12a") })
        #expect(groups.first { $0.id == .highlights }?.items.contains { $0.matchesKey("qa") } == true)
        #expect(groups.first { $0.id == .contents }?.items.contains { $0.matchesKey("42gg") } == true)
    }

    @Test(arguments: AppUILanguage.allCases)
    func textObjectAliasesAndPickerKeysRemainSearchable(_ language: AppUILanguage) throws {
        var mappings = ReaderKeyBindings()
        for (i, value) in ["q v", "v none", "r vip", "i none", "a i", "s }", "} none"].enumerated() {
            try mappings.add(value, line: i, language: language)
        }
        let groups = ShortcutCatalog.groups(language: language, bindings: mappings)
        let selection = try #require(groups.first { $0.id == .selection })
        #expect(selection.items.first { $0.matchesKey("qaw") }?.action == language.text(.selectInnerWord))
        #expect(selection.items.first { $0.matchesKey("r") }?.action == language.text(.selectInnerParagraph))
        #expect(!selection.items.contains { $0.matchesKey("vip") })
        #expect(selection.items.first { $0.matchesKey("3s") }?.action == language.text(.nextParagraph))
        let picker = try #require(groups.first { $0.id == .picker })
        #expect(picker.items.first { $0.matchesKey("Ctrl J") }?.action == language.text(.pickerMove))
        #expect(picker.items.first { $0.matchesKey("Cmd Shift E") }?.action == language.text(.exportHighlights))
    }

    @Test
    func tabGesturesAndChordsRemainSearchableInTheirOwnContexts() throws {
        let groups = ShortcutCatalog.groups(language: .english)
        let gallery = try #require(groups.first { $0.id == .gallery })
        #expect(gallery.items.filter { $0.matchesKey("Tab") }.map(\.id) == ["Hold Tab", "Release Tab"])
        let contents = try #require(groups.first { $0.id == .contents })
        #expect(contents.items.first { $0.matchesKey("Option Shift →") }?.id == "Option Shift →")
        #expect(contents.items.first { $0.matchesKey("Option →") }?.id == "Option →")
        let files = try #require(groups.first { $0.id == .files })
        let quickOpen = try #require(files.items.first { $0.matchesKey("Z") })
        for folder in ["Documents", "Downloads", "Desktop"] { #expect(quickOpen.action.contains(folder)) }
    }
}
