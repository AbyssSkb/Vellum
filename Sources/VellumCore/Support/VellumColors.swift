@preconcurrency import AppKit
import Observation
import SwiftUI
import Synchronization

public enum VellumColors {
    // SwiftUI tracks palette reads in each view body. HTML renderers can read
    // the same immutable snapshot off the main actor.
    private final class Palette: Observable, Sendable {
        private let observation = ObservationRegistrar()
        private let storage = Mutex(SettingsTheme.standard)

        var theme: SettingsTheme {
            observation.access(self, keyPath: \.theme)
            return storage.withLock { $0 }
        }

        @MainActor
        func apply(_ theme: SettingsTheme) {
            guard storage.withLock({ $0 != theme }) else { return }
            observation.withMutation(of: self, keyPath: \.theme) {
                storage.withLock { $0 = theme }
            }
        }
    }

    private static let palette = Palette()
    static var theme: SettingsTheme { palette.theme }

    @MainActor
    static func apply(_ theme: SettingsTheme) {
        palette.apply(theme)
    }

    public static var background: NSColor { theme[.background] }
    public static var backgroundDeep: NSColor { theme[.backgroundDeep] }
    public static var panel: NSColor { theme[.panel] }
    public static var panelElevated: NSColor { theme[.panelElevated] }
    public static var selection: NSColor { theme[.selection] }
    public static var border: NSColor { theme[.border] }
    public static var foreground: NSColor { theme[.foreground] }
    public static var muted: NSColor { theme[.muted] }
    public static var blue: NSColor { theme[.blue] }
    public static var cyan: NSColor { color(0x7DCFFF) }
    public static var purple: NSColor { color(0xBB9AF7) }
    public static var red: NSColor { color(0xF7768E) }

    public static var backgroundColor: Color { Color(nsColor: background) }
    public static var backgroundDeepColor: Color { Color(nsColor: backgroundDeep) }
    public static var panelColor: Color { Color(nsColor: panel) }
    public static var panelElevatedColor: Color { Color(nsColor: panelElevated) }
    public static var selectionColor: Color { Color(nsColor: selection) }
    public static var borderColor: Color { Color(nsColor: border) }
    public static var foregroundColor: Color { Color(nsColor: foreground) }
    public static var mutedColor: Color { Color(nsColor: muted) }
    public static var blueColor: Color { Color(nsColor: blue) }
    public static var cyanColor: Color { Color(nsColor: cyan) }
    public static var redColor: Color { Color(nsColor: red) }

    static func cssHex(_ color: NSColor) -> String {
        let rgb = color.usingColorSpace(.sRGB)!
        return String(format: "#%02X%02X%02X",
                      Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()),
                      Int((rgb.blueComponent * 255).rounded()))
    }

    static func color(_ hex: Int) -> NSColor {
        NSColor(
            calibratedRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}

struct VellumDivider: View {
    enum Axis {
        case horizontal
        case vertical
    }

    let axis: Axis

    var body: some View {
        Rectangle()
            .fill(VellumColors.borderColor.opacity(0.6))
            .frame(
                width: axis == .vertical ? 1 : nil,
                height: axis == .horizontal ? 1 : nil
            )
    }
}
