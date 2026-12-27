@preconcurrency import AppKit

extension NSColor {
    func persistentHighlightColor() -> NSColor {
        guard let rgb = usingColorSpace(.deviceRGB) else {
            return withAlphaComponent(1)
        }

        // PDFKit writes these components directly to /C and reads them back
        // as DeviceRGB. Use that same space before and after a file round trip.
        let sourceOpacity: CGFloat = 0.42
        return NSColor(
            deviceRed: rgb.redComponent * sourceOpacity + (1 - sourceOpacity),
            green: rgb.greenComponent * sourceOpacity + (1 - sourceOpacity),
            blue: rgb.blueComponent * sourceOpacity + (1 - sourceOpacity),
            alpha: 1
        )
    }
}
