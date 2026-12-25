import AppKit
import Observation
import PDFKit

@MainActor
final class ReadingNotesWindowController: NSWindowController, NSWindowDelegate {
    weak var sourceDocument: PDFDocument?
    private let file: SettingsFile
    private let onClose: () -> Void
    private let heading = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    let textView = NSTextView()
    private enum Display { case note, empty, readError }
    private var display = Display.empty

    init(document: PDFDocument, name: String, file: SettingsFile, onClose: @escaping () -> Void) {
        sourceDocument = document
        self.file = file
        self.onClose = onClose
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 560),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        super.init(window: window)
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.title = AppUILanguage.saved().text(.readingNotes) + " — " + name
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 360, height: 240)
        window.appearance = NSAppearance(named: .darkAqua)
        let content = NSView(frame: window.frame)
        window.contentView = content
        heading.stringValue = window.title
        heading.font = .systemFont(ofSize: 13, weight: .medium)
        heading.alignment = .center
        heading.lineBreakMode = .byTruncatingMiddle
        heading.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(heading)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            heading.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 80),
            heading.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -80),
            heading.centerYAnchor.constraint(equalTo: content.topAnchor, constant: 19),
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 38),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        content.layoutSubtreeIfNeeded()
        textView.frame = scroll.bounds
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.usesFindBar = true
        textView.layoutManager?.allowsNonContiguousLayout = true
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textContainerInset = NSSize(width: 18, height: 18)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView
        window.initialFirstResponder = textView
        window.center()
        file.observe { [weak self] in self?.reload() }
        reload()
        refreshTheme()
    }

    required init?(coder: NSCoder) { nil }

    private func refreshTheme() {
        withObservationTracking {
            window?.backgroundColor = VellumColors.background
            heading.textColor = VellumColors.muted
            scroll.backgroundColor = VellumColors.panel
            textView.backgroundColor = VellumColors.panel
            updateTextColor()
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in self?.refreshTheme() }
        }
    }

    private func updateTextColor() {
        switch display {
        case .note: textView.textColor = VellumColors.foreground
        case .empty: textView.textColor = VellumColors.muted
        case .readError: textView.textColor = VellumColors.red
        }
    }

    private func reload() {
        let previous = display
        let text: String
        do {
            let saved = try file.read() ?? ""
            text = saved.isEmpty ? AppUILanguage.saved().text(.noReadingNotes) : saved
            display = saved.isEmpty ? .empty : .note
        } catch {
            text = AppUILanguage.saved().text(.noteReadFailed)
            display = .readError
        }
        guard display != previous || !text.utf8.elementsEqual(textView.string.utf8) else { return }
        let selection = textView.selectedRange()
        let origin = scroll.contentView.bounds.origin
        textView.string = text
        updateTextColor()
        if NSMaxRange(selection) <= text.utf16.count { textView.setSelectedRange(selection) }
        let clip = scroll.contentView
        clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
    }

    func windowWillClose(_ notification: Notification) {
        file.stopObserving()
        onClose()
    }
}
