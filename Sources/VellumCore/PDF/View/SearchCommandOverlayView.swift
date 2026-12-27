@preconcurrency import AppKit

@MainActor
final class SearchCommandOverlayView: NSView, NSTextFieldDelegate {
    private enum Presentation {
        case editing
        case mini
    }

    enum Status {
        case hint(String)
        case searching(current: Int?, total: Int)
        case noMatch(String)
        case count(current: Int, total: Int)

        var text: String {
            switch self {
            case .hint(let text), .noMatch(let text):
                return text
            case .searching(let current, let total):
                return current.map { "\($0) / \(total)" } ?? ""
            case .count(let current, let total):
                return "\(current) / \(total)"
            }
        }

        var isSearching: Bool {
            if case .searching = self { return true }
            return false
        }

        var color: NSColor {
            if case .noMatch = self { return ToastKind.warning.color }
            return VellumColors.muted
        }
    }

    var onReopen: (() -> Void)?
    var onQueryChanged: ((String) -> Void)?
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?
    var canFocus: (() -> Bool)?

    var ownsFocus: Bool {
        guard let responder = window?.firstResponder else { return false }
        return responder === textField || responder === textField.currentEditor()
    }

    private let container = NSVisualEffectView()
    private let iconView = NSImageView()
    private let textField = SearchCommandTextField()
    private let queryLabel = NSTextField(labelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()
    private var presentation: Presentation = .editing
    private var currentStatus: Status = .hint("")
    private var savedSelection: NSRange?

    init(query: String) {
        super.init(frame: .zero)
        configureContainer()
        configureLabels()
        configureTextField(query: query)

        addSubview(container)
        container.addSubview(iconView)
        container.addSubview(textField)
        container.addSubview(queryLabel)
        container.addSubview(statusLabel)
        container.addSubview(progressIndicator)
        updatePresentation()
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func layout() {
        super.layout()

        let availableWidth = max(0, bounds.width - 40)
        let progressWidth: CGFloat = currentStatus.isSearching ? 20 : 0
        // Neither composing text nor changing result counts should move the field editor.
        let editing = presentation == .editing
        // AppKit also insets the glyphs inside the query cell's drawing rect.
        let compactQueryWidth = ceil(queryLabel.intrinsicContentSize.width) + 16
        let width = min(editing ? 520 : min(340, max(224, 32 + compactQueryWidth + 10 + 76 + 12)), availableWidth)
        let preferredStatusWidth = editing ? min(140, width * 0.35)
            : max(76, measuredWidth(currentStatus.text, font: statusLabel.font) + 24)
        let height: CGFloat = 36
        container.frame = NSRect(x: bounds.midX - width / 2, y: 24, width: width, height: height)
        container.layer?.cornerRadius = height / 2

        iconView.frame = NSRect(x: 12, y: (height - 12) / 2, width: 12, height: 12)
        let statusWidth = min(preferredStatusWidth, max(0, width - 96))
        let statusMinX = width - statusWidth - 12
        let progressSlotWidth = min(progressWidth, statusWidth)
        statusLabel.frame = NSRect(x: statusMinX + progressSlotWidth, y: (height - 22) / 2,
                                   width: statusWidth - progressSlotWidth, height: 22)
        let textFrame = NSRect(x: 32, y: (height - 24) / 2,
                               width: max(0, statusMinX - 42), height: 24)
        textField.frame = textFrame
        queryLabel.frame = textFrame
        progressIndicator.frame = NSRect(
            x: statusMinX + 3,
            y: (height - 14) / 2, width: 14, height: 14
        )
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = container.convert(point, from: superview)
        guard container.bounds.contains(local) else { return nil }
        let radius = min(container.bounds.width, container.bounds.height) / 2
        let centerX = min(max(local.x, radius), container.bounds.width - radius)
        guard hypot(local.x - centerX, local.y - container.bounds.midY) <= container.bounds.height / 2 else { return nil }
        return presentation == .mini ? self : super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) {
        if presentation == .mini { onReopen?() }
    }

    func focus() {
        let selection = savedSelection
        presentation = .editing
        updatePresentation()
        layoutSubtreeIfNeeded()

        let expectedResponder = window?.firstResponder
        DispatchQueue.main.async { [weak self, weak expectedResponder] in
            guard let self, self.presentation == .editing,
                  self.superview != nil, let window = self.window,
                  self.canFocus?() != false,
                  NSApp.modalWindow == nil, window.attachedSheet == nil,
                  NSApp.keyWindow == nil || window.isKeyWindow,
                  window.firstResponder === expectedResponder || self.ownsFocus else { return }
            window.makeFirstResponder(self.textField)
            self.textField.currentEditor()?.selectedRange = selection ?? NSRange(
                location: self.textField.stringValue.utf16.count,
                length: 0
            )
        }
    }

    func update(status: Status) {
        currentStatus = status
        statusLabel.stringValue = status.text
        statusLabel.textColor = status.color
        progressIndicator.isHidden = !status.isSearching
        if status.isSearching {
            progressIndicator.startAnimation(nil)
        } else {
            progressIndicator.stopAnimation(nil)
        }
        updateBorder()
        needsLayout = true
    }

    func showMini(query: String) {
        if presentation == .editing { savedSelection = textField.currentEditor()?.selectedRange }
        queryLabel.stringValue = query
        presentation = .mini
        updatePresentation()
    }

    func controlTextDidChange(_ notification: Notification) {
        onQueryChanged?(textField.stringValue)
    }

    func control(
        _ control: NSControl,
        textView: NSTextView,
        doCommandBy commandSelector: Selector
    ) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch SearchCommandEditingCommand.action(for: commandSelector) {
        case .commit:
            onCommit?()
            return true
        case .cancel:
            onCancel?()
            return true
        case nil:
            return false
        }
    }

    private func configureContainer() {
        container.identifier = NSUserInterfaceItemIdentifier("pdf-search-bar")
        container.material = .hudWindow
        container.blendingMode = .withinWindow
        container.state = .active
        container.wantsLayer = true
        container.layer?.backgroundColor = VellumColors.background.withAlphaComponent(0.92).cgColor
        container.layer?.borderWidth = 0.75
        container.layer?.cornerCurve = .circular
        container.layer?.masksToBounds = true
    }

    private func configureLabels() {
        iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular)
        iconView.contentTintColor = VellumColors.muted

        queryLabel.identifier = NSUserInterfaceItemIdentifier("pdf-search-query")
        statusLabel.identifier = NSUserInterfaceItemIdentifier("pdf-search-status")
        for label in [queryLabel, statusLabel] {
            label.cell = VerticallyCenteredTextFieldCell(textCell: "")
            label.isBordered = false
            label.isBezeled = false
            label.drawsBackground = false
            label.isEditable = false
            label.isSelectable = false
            label.maximumNumberOfLines = 1
            label.cell?.usesSingleLineMode = true
        }
        queryLabel.font = .systemFont(ofSize: 13, weight: .regular)
        queryLabel.textColor = VellumColors.foreground
        queryLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusLabel.alignment = .right
        statusLabel.textColor = VellumColors.muted
        statusLabel.lineBreakMode = .byClipping

        progressIndicator.identifier = NSUserInterfaceItemIdentifier("pdf-search-progress")
        progressIndicator.style = .spinning
        progressIndicator.controlSize = .small
        progressIndicator.isDisplayedWhenStopped = false
        progressIndicator.isHidden = true
    }

    private func configureTextField(query: String) {
        textField.identifier = NSUserInterfaceItemIdentifier("pdf-search-input")
        textField.cell = VerticallyCenteredTextFieldCell(textCell: "")
        textField.stringValue = query
        textField.font = .systemFont(ofSize: 13, weight: .regular)
        textField.textColor = VellumColors.foreground
        textField.placeholderAttributedString = NSAttributedString(
            string: AppUILanguage.saved().text(.search),
            attributes: [
                .foregroundColor: VellumColors.muted,
                .font: NSFont.systemFont(ofSize: 13, weight: .regular)
            ]
        )
        textField.isBordered = false
        textField.isBezeled = false
        textField.drawsBackground = false
        textField.isEditable = true
        textField.isSelectable = true
        textField.isEnabled = true
        textField.focusRingType = .none
        textField.cell?.usesSingleLineMode = true
        textField.cell?.wraps = false
        textField.cell?.isScrollable = true
        textField.delegate = self
        textField.onCommit = { [weak self] in
            self?.onCommit?()
        }
        textField.onCancel = { [weak self] in
            self?.onCancel?()
        }
    }

    private func updatePresentation() {
        let isEditing = presentation == .editing
        textField.isHidden = !isEditing
        queryLabel.isHidden = isEditing
        updateBorder()
        needsLayout = true
    }

    private func updateBorder() {
        let color = presentation == .editing
            ? VellumColors.blue.withAlphaComponent(0.32)
            : VellumColors.border
        container.layer?.borderColor = color.cgColor
    }

    private func measuredWidth(_ text: String, font: NSFont?) -> CGFloat {
        ceil(text.size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 13)]).width)
    }
}

enum SearchCommandEditingAction: Equatable {
    case commit
    case cancel
}

enum SearchCommandEditingCommand {
    static func action(for selector: Selector) -> SearchCommandEditingAction? {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)),
             #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            return .commit
        case #selector(NSResponder.cancelOperation(_:)):
            return .cancel
        default:
            return nil
        }
    }
}

private final class VerticallyCenteredTextFieldCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        verticallyCenteredRect(super.drawingRect(forBounds: rect))
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(
            withFrame: verticallyCenteredRect(rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            event: event
        )
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText, delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(
            withFrame: verticallyCenteredRect(rect),
            in: controlView,
            editor: textObj,
            delegate: delegate,
            start: selStart,
            length: selLength
        )
    }

    private func verticallyCenteredRect(_ rect: NSRect) -> NSRect {
        let font = font ?? NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let textHeight = ceil(font.boundingRectForFont.height) + 2
        let height = min(rect.height, textHeight)
        return NSRect(
            x: rect.minX,
            y: rect.midY - height / 2,
            width: rect.width,
            height: height
        )
    }
}

private final class SearchCommandTextField: NSTextField {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if let editor = currentEditor() as? NSTextView, editor.hasMarkedText() {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 36, 76:
            onCommit?()
        case 53:
            onCancel?()
        default:
            super.keyDown(with: event)
        }
    }
}
