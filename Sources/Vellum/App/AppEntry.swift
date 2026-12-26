import SwiftUI
import VellumCore

@main
struct VellumApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @AppStorage(AppPreferenceKeys.appLanguage) private var appLanguage = AppUILanguage.systemDefault().rawValue
    @StateObject private var appState = AppState()

    var body: some Scene {
        Window("Vellum", id: "main") {
            ContentView()
                .environmentObject(appState)
                .frame(minWidth: 900, minHeight: 620)
                .onAppear { appDelegate.appState = appState }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button(language.text(.aboutVellum)) {
                    appDelegate.openSettings(page: .about)
                }
                Divider()
                Button(language.text(.checkForUpdatesMenu)) {
                    appDelegate.checkForUpdates()
                }
            }

            CommandGroup(replacing: .appTermination) {
                Button(language.text(.quitVellum)) {
                    NSApp.terminate(nil)
                }
                .keyboardShortcut("q", modifiers: [.command])
            }

            CommandGroup(replacing: .appSettings) {
                Button(language.text(.settingsMenu)) { appDelegate.openSettings() }
                    .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .newItem) {
                Button(language.text(.openMenu)) {
                    appState.openPanel(mode: AppPreferences.defaultPDFOpenMode())
                }
                .keyboardShortcut("o", modifiers: [.command])

                Button(language.text(.quickOpenPDF)) {
                    appState.showPDFQuickOpen()
                }
                if appState.hasFileFailureDetails {
                    Button(language.text(.fileFailureDetails)) {
                        appState.showFileFailureDetails()
                    }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                }
                Divider()
                Button(language.text(.editReadingNotes)) { appState.editReadingNotes() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(!appState.canEditReadingNotes)
                Button(language.text(.readingNotes)) { appState.showReadingNotes() }
                    .keyboardShortcut("n", modifiers: [.command, .option])
                    .disabled(!appState.canEditReadingNotes)
                Button(language.text(.editHighlightNote)) { appState.editHighlightNote() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .disabled(!appState.canEditHighlightNote)
            }

            CommandGroup(after: .newItem) {
                Button(language.text(.closeTab)) {
                    appState.closeCurrentWindow()
                }
                .keyboardShortcut("w", modifiers: [.command])
            }

            CommandMenu(language.text(.navigate)) {
                Button(language.text(.nextTab)) {
                    appState.selectNextTab()
                }
                .keyboardShortcut("]", modifiers: [.command])

                Button(language.text(.previousTab)) {
                    appState.selectPreviousTab()
                }
                .keyboardShortcut("[", modifiers: [.command])
            }
        }
    }

    private var language: AppUILanguage {
        AppUILanguage.saved(rawValue: appLanguage)
    }
}
