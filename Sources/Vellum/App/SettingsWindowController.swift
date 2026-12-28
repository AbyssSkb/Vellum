@preconcurrency import AppKit
import SwiftUI
import VellumCore

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let navigation = SettingsNavigation()
    private let onClose: () -> Void

    private static let contentSize = NSSize(width: 820, height: 610)

    init(checkForUpdates: @escaping () -> Void, onClose: @escaping () -> Void) {
        self.onClose = onClose
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.contentSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = AppUILanguage.saved().text(.settings)
        window.isReleasedWhenClosed = false
        window.standardWindowButton(.zoomButton)?.isEnabled = true

        SettingsRootView(navigation: navigation, checkForUpdates: checkForUpdates).install(in: window)

        super.init(window: window)
        window.delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        navigation.windowClosing()
        onClose()
    }

    required init?(coder: NSCoder) {
        nil
    }

    func show(page: SettingsPage? = nil) {
        guard let window else { return }
        navigation.prepareToShow(page: page)
        if !window.isVisible { window.center() }
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
