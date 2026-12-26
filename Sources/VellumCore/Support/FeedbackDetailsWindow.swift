import AppKit
import SwiftUI

/// Only opened by a Details action. Build the full report once, on demand.
@MainActor
final class FeedbackDetailsWindow: NSWindow {
    init(title: String, populate: (NSTextStorage) -> Void) {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 12, height: 12)
        text.layoutManager?.allowsNonContiguousLayout = true
        let storage = text.textStorage!
        storage.beginEditing()
        populate(storage)
        storage.endEditing()

        let width: CGFloat = 520
        let bodyHeight = storage.length > 1_000 ? 260 : min(260, max(92, 28 + ceil(storage.boundingRect(
            with: NSSize(width: width - 110, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height)))
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: bodyHeight + 126),
                   styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        self.title = title
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        appearance = NSAppearance(named: .darkAqua)
        isReleasedWhenClosed = false
        backgroundColor = VellumColors.background
        let host = NSHostingView(rootView: Report(title: title, scroll: scroll) { [weak self] in
            self?.closeReport()
        })
        host.safeAreaRegions = []
        host.sizingOptions = []
        contentView = host
    }

    private func closeReport() {
        sheetParent?.endSheet(self, returnCode: .OK)
    }

    override func cancelOperation(_ sender: Any?) { closeReport() }

    private struct Report: View {
        let title: String
        let scroll: NSScrollView
        let close: () -> Void

        var body: some View {
            VStack(alignment: .leading, spacing: 15) {
                HStack(spacing: 8) {
                    Image(systemName: ToastKind.error.symbol)
                        .foregroundStyle(Color(nsColor: ToastKind.error.color)).accessibilityHidden(true)
                    Text(verbatim: title).accessibilityAddTraits(.isHeader)
                }
                .font(.system(size: 16, weight: .medium))
                ReportText(scroll: scroll)
                    .background(VellumColors.panelColor, in: RoundedRectangle(cornerRadius: 6))
                HStack {
                    Spacer()
                    Button(AppUILanguage.saved().text(.closeFileFailureDetails), action: close)
                        .buttonStyle(SettingsButtonStyle(primary: true)).keyboardShortcut(.cancelAction)
                }
            }
            .padding(22)
            .foregroundStyle(VellumColors.foregroundColor)
            .background(VellumColors.backgroundColor)
        }
    }

    private struct ReportText: NSViewRepresentable {
        let scroll: NSScrollView
        func makeNSView(context: Context) -> NSScrollView { scroll }
        func updateNSView(_ view: NSScrollView, context: Context) {
            (view.documentView as? NSTextView)?.textColor = VellumColors.foreground
        }
    }
}
