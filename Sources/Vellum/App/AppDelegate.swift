@preconcurrency import AppKit
import VellumCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var appState: AppState?
    private lazy var updateChecker = SparkleUpdateController(prepareToTerminate: { [weak self] in
        self?.prepareToTerminate() ?? true
    })
    private var settingsWindowController: SettingsWindowController?
    private var checkForUpdatesObserver: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        UserDefaults.standard.set(false, forKey: "NSQuitAlwaysKeepsWindows")
        checkForUpdatesObserver = NotificationCenter.default.addObserver(
            forName: VellumAppNotification.checkForUpdatesRequested,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkForUpdates()
            }
        }
        updateChecker.start()
        DispatchQueue.main.async {
            self.closeDuplicateMainWindows()
        }
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            sender.windows.first?.makeKeyAndOrderFront(nil)
        }
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        false
    }

    private func prepareToTerminate() -> Bool {
        appState?.prepareToTerminate() ?? true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        prepareToTerminate() ? .terminateNow : .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        appState?.finishClosingReaders()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        OpenURLRelay.shared.open(urls)
    }

    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        OpenURLRelay.shared.open([URL(fileURLWithPath: filename)])
        return true
    }

    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        OpenURLRelay.shared.open(filenames.map(URL.init(fileURLWithPath:)))
        sender.reply(toOpenOrPrint: .success)
    }

    @objc func checkForUpdates() {
        updateChecker.checkForUpdates()
    }

    func openSettings(page: SettingsPage? = nil) {
        if settingsWindowController == nil {
            settingsWindowController = SettingsWindowController { [weak self] in
                self?.settingsWindowController = nil
            }
        }
        settingsWindowController?.show(page: page)
    }

    private func closeDuplicateMainWindows() {
        let mainWindows = NSApp.windows.filter { window in
            window.title == "Vellum" && window.isVisible && !(window is NSPanel)
        }

        for window in mainWindows.dropFirst() {
            window.close()
        }
    }

    deinit {
        if let checkForUpdatesObserver {
            NotificationCenter.default.removeObserver(checkForUpdatesObserver)
        }
    }
}
