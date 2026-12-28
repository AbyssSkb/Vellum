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

        var isSearching: Bool {
            if case .searching = self { return true }
            return false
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

    private static let editingStatusWidth = SearchStatusLabel.measuredWidth("9999999 / 9999999")

    private let capsule = ToastCapsule()
    private let container = NSVisualEffectView()
    private let iconView = NSImageView()
    private let textField = SearchCommandTextField()
    private let queryLabel = NSTextField(labelWithString: "")
    private let statusLabel = SearchStatusLabel(labelWithString: "")
    private let progressIndicator = NSProgressIndicator()
    private var presentation: Presentation = .editing
    private var animateResize = false
    private var inputWidth: CGFloat = 0
    private var progressTask: Task<Void, Never>?
    private var savedSelection: NSRange?

    init(query: String, language: AppUILanguage) {
        super.init(frame: .zero)
        configureContainer()
        configureLabels()
        configureTextField(query: query, prompt: language.text(.search))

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

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { ToastCapsule.reveal(self, offset: -4) }
    }

    override func layout() {
        super.layout()

        let editing = presentation == .editing
        let height = ToastCapsule.height
        let textX = ToastCapsule.textInset
        let statusWidth = statusLabel.reservedWidth
        let gap: CGFloat = editing || statusWidth > 0 ? 8 : 0
        let insets = textX + gap + ToastCapsule.trailing
        // Keep the left edge stationary as results arrive. Only a committed query shrinks the capsule.
        let preferred = editing ? 352 : min(316, insets + ceil(queryLabel.intrinsicContentSize.width) + 4 + statusWidth)
        let width = min(preferred, max(0, bounds.width - 32))
        let frame = NSRect(x: bounds.midX - width / 2, y: 24, width: width, height: height)
        if container.frame != frame {
            capsule.place(container, at: frame, movingTrailingView: animateResize ? statusLabel : nil)
            window?.invalidateCursorRects(for: self)
        }
        animateResize = false

        let iconSize = ToastCapsule.iconSize
        iconView.frame = NSRect(x: ToastCapsule.leading, y: (height - iconSize) / 2, width: iconSize, height: iconSize)
        progressIndicator.frame = iconView.frame
        let available = max(0, width - insets)
        let counter: CGFloat
        if editing {
            // Short queries can reserve a full seven-digit count. Give that room back
            // to longer phrases while leaving a stable slot for ordinary counts.
            let reserve = min(Self.editingStatusWidth, max(64, available - inputWidth))
            counter = min(max(reserve, statusWidth), max(0, available - 44))
        } else {
            counter = min(statusWidth, available)
        }
        let textFrame = NSRect(x: textX, y: (height - 24) / 2, width: available - counter, height: 24)
        if editing {
            if textField.frame != textFrame {
                textField.frame = textFrame
                revealCaret()
            }
        } else {
            queryLabel.frame = textFrame
        }
        let visibleWidth = min(counter, statusWidth)
        statusLabel.frame = NSRect(x: width - ToastCapsule.trailing - visibleWidth, y: (height - 22) / 2,
                                   width: visibleWidth, height: 22)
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

    override func mouseEntered(with event: NSEvent) {
        if presentation == .mini { iconView.contentTintColor = VellumColors.foreground }
    }

    override func mouseExited(with event: NSEvent) {
        iconView.contentTintColor = ToastKind.info.color
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if presentation == .mini { addCursorRect(container.frame, cursor: .pointingHand) }
    }

    override func accessibilityFrame() -> NSRect {
        guard presentation == .mini, let window else { return super.accessibilityFrame() }
        return window.convertToScreen(convert(container.frame, to: nil))
    }

    override func accessibilityPerformPress() -> Bool {
        guard presentation == .mini, let onReopen else { return false }
        onReopen()
        return true
    }

    func focus() {
        let selection = savedSelection
        updatePresentation(.editing)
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
            self.revealCaret()
        }
    }

    func update(status: Status) {
        statusLabel.update(status)
        if presentation == .mini { setAccessibilityValue(statusLabel.stringValue) }
        showProgress(status.isSearching)
        needsLayout = true
    }

    private func showProgress(_ searching: Bool) {
        guard searching != (progressTask != nil) else { return }
        if searching {
            // Leave the magnifier in place during debounce and fast searches.
            progressTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(260))
                guard !Task.isCancelled, let self else { return }
                iconView.isHidden = true
                progressIndicator.isHidden = false
                progressIndicator.startAnimation(nil)
            }
        } else {
            progressTask?.cancel()
            progressTask = nil
            progressIndicator.stopAnimation(nil)
            progressIndicator.isHidden = true
            iconView.isHidden = false
        }
    }

    func showMini(query: String) {
        if presentation == .editing { savedSelection = textField.currentEditor()?.selectedRange }
        queryLabel.stringValue = query
        updatePresentation(.mini)
    }

    func controlTextDidChange(_ notification: Notification) {
        let query = textField.stringValue
        if (textField.currentEditor() as? NSTextView)?.hasMarkedText() != true {
            measureInput(query)
        }
        onQueryChanged?(query)
        revealCaret()
    }

    private func measureInput(_ text: String) {
        // A scrolling NSTextField doesn't report the field editor's live content width.
        inputWidth = ceil(text.size(withAttributes: [.font: ToastCapsule.font]).width) + 10
    }

    private func revealCaret() {
        guard let editor = textField.currentEditor() as? NSTextView,
              !editor.hasMarkedText(), editor.selectedRange.length == 0 else { return }
        editor.scrollRangeToVisible(editor.selectedRange)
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
        capsule.install(on: container, shadowHost: self)
        container.layer?.masksToBounds = true
        addSubview(container)
        container.addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
                                                 owner: self))
    }

    private func configureLabels() {
        iconView.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        iconView.contentTintColor = ToastKind.info.color
        iconView.setAccessibilityElement(false)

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
        queryLabel.font = ToastCapsule.font
        queryLabel.textColor = VellumColors.foreground
        queryLabel.lineBreakMode = .byTruncatingMiddle
        statusLabel.wantsLayer = true
        statusLabel.font = SearchStatusLabel.countFont
        statusLabel.alignment = .right
        statusLabel.textColor = VellumColors.muted
        statusLabel.lineBreakMode = .byClipping

        progressIndicator.identifier = NSUserInterfaceItemIdentifier("pdf-search-progress")
        progressIndicator.style = .spinning
        progressIndicator.controlSize = .small
        progressIndicator.isDisplayedWhenStopped = false
        progressIndicator.isHidden = true
    }

    private func configureTextField(query: String, prompt: String) {
        textField.identifier = NSUserInterfaceItemIdentifier("pdf-search-input")
        textField.cell = VerticallyCenteredTextFieldCell(textCell: "")
        textField.stringValue = query
        measureInput(query)
        textField.font = ToastCapsule.font
        textField.textColor = VellumColors.foreground
        textField.setAccessibilityLabel(prompt)
        textField.placeholderAttributedString = NSAttributedString(
            string: prompt,
            attributes: [.foregroundColor: VellumColors.muted, .font: ToastCapsule.font]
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

    private func updatePresentation(_ next: Presentation = .editing) {
        animateResize = next != presentation && !container.frame.isEmpty
        presentation = next
        let isEditing = presentation == .editing
        textField.isHidden = !isEditing
        queryLabel.isHidden = isEditing
        iconView.contentTintColor = ToastKind.info.color
        setAccessibilityElement(!isEditing)
        setAccessibilityRole(isEditing ? .group : .button)
        setAccessibilityLabel(isEditing ? nil : queryLabel.stringValue)
        setAccessibilityValue(isEditing ? nil : statusLabel.stringValue)
        window?.invalidateCursorRects(for: self)
        needsLayout = true
    }
}

private final class SearchStatusLabel: NSTextField {
    static let countFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
    // Attributed text takes its alignment from the paragraph, not the field's cell.
    private static let countStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.alignment = .right
        style.lineBreakMode = .byClipping
        return style
    }()
    private static let inset: CGFloat = 10
    private(set) var reservedWidth: CGFloat = 0
    private var resultTotal: Int?

    static func measuredWidth(_ text: String) -> CGFloat {
        ceil(text.size(withAttributes: [.font: countFont]).width) + 5 + inset
    }

    func update(_ status: SearchCommandOverlayView.Status) {
        switch status {
        case .count(let current, let total), .searching(let current?, let total):
            // Keep both the outline and the separator still when moving from hit 9 to 10.
            if resultTotal != total {
                resultTotal = total
                reservedWidth = Self.measuredWidth("\(total) / \(total)")
            }
            let index = String(current)
            let text = "\(index) / \(total)"
            guard stringValue != text else { return }
            let count = NSMutableAttributedString(string: text, attributes: [
                .font: Self.countFont, .paragraphStyle: Self.countStyle, .foregroundColor: VellumColors.muted
            ])
            count.addAttribute(.foregroundColor, value: VellumColors.foreground,
                               range: NSRange(location: 0, length: index.utf16.count))
            attributedStringValue = count
        case .noMatch(let text):
            show(text, color: ToastKind.warning.color)
        case .hint(let text):
            show(text, color: VellumColors.muted)
        case .searching(nil, _):
            show("", color: VellumColors.muted)
        }
    }

    private func show(_ text: String, color: NSColor) {
        resultTotal = nil
        stringValue = text
        textColor = color
        reservedWidth = text.isEmpty ? 0 : Self.measuredWidth(text)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard bounds.width > Self.inset else { return }
        VellumColors.muted.withAlphaComponent(0.4).setFill()
        NSRect(x: 0, y: bounds.midY - 6, width: 1 / (window?.backingScaleFactor ?? 1), height: 12).fill()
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
        let textHeight = cellSize(forBounds: rect).height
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
