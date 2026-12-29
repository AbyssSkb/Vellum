import AppKit
import SwiftUI

public enum ToastKind: Equatable, Sendable {
    case info, success, warning, error

    var symbol: String {
        switch self {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "exclamationmark.circle.fill"
        }
    }

    var color: NSColor {
        switch self {
        case .info: VellumColors.blue
        case .success: .systemGreen
        case .warning: .systemOrange
        case .error: VellumColors.red
        }
    }
}

struct ToastMessage: Identifiable, Equatable {
    let id: UUID
    let text: String
    let kind: ToastKind
    let actionTitle: String?
    let action: (@MainActor () -> Void)?

    init(_ text: String, kind: ToastKind = .info, id: UUID = UUID(), actionTitle: String? = nil, action: (@MainActor () -> Void)? = nil) {
        self.id = id
        self.text = text
        self.kind = kind
        self.actionTitle = actionTitle
        self.action = action
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }

    func canReplace(_ current: ToastMessage?) -> Bool {
        current?.kind != .error || kind == .error
    }
}

extension NSPasteboard {
    @MainActor
    func copyText(_ text: String, confirmation: AppText, language: AppUILanguage) -> ToastMessage {
        clearContents()
        guard setString(text, forType: .string) else {
            return ToastMessage(language.text(.textCopyFailed), kind: .error)
        }
        return ToastMessage(language.text(confirmation), kind: .success)
    }
}

/// Persistent problems and progress belong with their controls, not in the result queue.
struct FeedbackLabel: View {
    let message: String
    let kind: ToastKind

    init(_ message: String, kind: ToastKind) {
        self.message = message
        self.kind = kind
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: kind.symbol)
                .foregroundStyle(Color(nsColor: kind.color))
                .accessibilityHidden(true)
            Text(verbatim: message)
                .foregroundStyle(VellumColors.foregroundColor)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12.5, weight: .medium))
        .accessibilityElement(children: .combine)
    }
}

/// A split surface can place results relative to its working area rather than its sidebar.
@MainActor
protocol ToastLayout {
    var toastOffset: NSPoint { get }
}

@MainActor
public enum VellumToast {
    @discardableResult
    public static func show(
        _ message: String,
        kind: ToastKind = .info,
        in window: NSWindow?,
        actionTitle: String? = nil,
        action: (@MainActor () -> Void)? = nil
    ) -> UUID {
        let event = ToastMessage(message, kind: kind, actionTitle: actionTitle, action: action)
        show(event, in: window)
        return event.id
    }

    static func hint(_ message: String, in window: NSWindow?) -> ToastView? {
        show(ToastMessage(message), in: window, autoDismiss: false)
    }

    @discardableResult
    static func show(_ event: ToastMessage, in window: NSWindow?, autoDismiss: Bool = true,
                     replacing previousID: UUID? = nil) -> ToastView? {
        guard let window, let content = window.contentView, let host = content.superview else { return nil }
        // A keyboard mode owns its hint until the interaction ends. Only operation results
        // compete for the timed slot; keep at most the latest result behind an error.
        var other: ToastView?
        var replacing = false
        for case let current as ToastView in host.subviews {
            guard current.autoDismiss == autoDismiss else { other = current; continue }
            if !current.isDismissing {
                if current.renewAction(for: event) { return current }
                // SwiftUI can coalesce a retry's start and completion. Only the same
                // result source can supersede its own error with a successful retry.
                if current.event.id != previousID, !event.canReplace(current.event) {
                    current.deferred = event
                    return nil
                }
            }
            replacing = !current.isDismissing
            current.dismiss(animated: false)
        }
        let availableWidth = min(500, content.bounds.width - 32)
        let toast = ToastView(event: event, autoDismiss: autoDismiss, availableWidth: availableWidth)
        toast.translatesAutoresizingMaskIntoConstraints = false
        // SwiftUI owns its hosting view's child layout; keep the banner beside that content.
        host.addSubview(toast, positioned: .above, relativeTo: content)
        let offset = (content as? ToastLayout)?.toastOffset
            ?? NSPoint(x: 0, y: window.styleMask.contains(.fullSizeContentView) ? 58 : 16)
        let top = toast.topAnchor.constraint(equalTo: content.topAnchor, constant: offset.y)
        if autoDismiss { top.priority = .defaultHigh }
        if let other {
            let result = autoDismiss ? toast : other
            let hint = autoDismiss ? other : toast
            result.topAnchor.constraint(greaterThanOrEqualTo: hint.bottomAnchor, constant: 8).isActive = true
        }
        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: content.centerXAnchor, constant: offset.x),
            top,
            toast.widthAnchor.constraint(lessThanOrEqualToConstant: 500),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: 16),
            toast.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -16)
        ])
        host.layoutSubtreeIfNeeded()
        ToastCapsule.reveal(toast, offset: replacing ? 0 : 5)
        if autoDismiss { toast.scheduleDismiss(after: event.kind == .error ? 5 : 3.2) }
        NSAccessibility.post(element: toast, notification: .announcementRequested, userInfo: [
            .announcement: event.text,
            .priority: NSAccessibilityPriorityLevel.medium.rawValue
        ])
        return toast
    }

    public static func invalidate(_ id: UUID, in window: NSWindow?) {
        guard let host = window?.contentView?.superview else { return }
        for case let toast as ToastView in host.subviews {
            if toast.event.id == id { toast.finish() }
            else if toast.deferred?.id == id { toast.deferred = nil }
        }
    }
}

@MainActor
protocol ReaderFeedback: AnyObject {
    var readerLanguage: AppUILanguage { get }
    func showNotification(_ event: ToastMessage)
}

extension ReaderFeedback {
    func showNotification(_ key: AppText, kind: ToastKind) {
        showNotification(ToastMessage(readerLanguage.text(key), kind: kind))
    }
}

extension VellumPDFView: ReaderFeedback {
    var readerLanguage: AppUILanguage { appState?.readerLanguage ?? .saved() }

    func showNotification(_ event: ToastMessage) {
        VellumToast.show(event, in: window)
    }
}

extension AppState: ReaderFeedback {
    var readerLanguage: AppUILanguage { .saved(in: sessionDefaults) }

    func showNotification(_ event: ToastMessage) {
        guard let readerWindow else {
            if event.canReplace(pendingNotification) { pendingNotification = event }
            return
        }
        VellumToast.show(event, in: readerWindow)
    }

    func showPendingNotification() {
        guard let notification = pendingNotification, let readerWindow else { return }
        pendingNotification = nil
        VellumToast.show(notification, in: readerWindow)
    }
}

/// One ink surface for transient feedback and persistent document search.
@MainActor
struct ToastCapsule {
    static let height: CGFloat = 40
    static let leading: CGFloat = 16
    static let trailing: CGFloat = 18
    static let iconSize: CGFloat = 18
    static let iconSpacing: CGFloat = 7
    static let textInset = leading + iconSize + iconSpacing
    static let font = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let easeOut = CAMediaTimingFunction(controlPoints: 0.22, 0.75, 0.22, 1)
    private let highlight = CAGradientLayer()

    static func rim(increasedContrast: Bool) -> (color: NSColor, width: CGFloat) {
        (VellumColors.foreground.withAlphaComponent(increasedContrast ? 0.58 : 0.17),
         increasedContrast ? 1 : 0.75)
    }

    func install(on view: NSView, shadowHost: NSView? = nil) {
        let workspace = NSWorkspace.shared
        let contrast = workspace.accessibilityDisplayShouldIncreaseContrast
        let useMaterial = view is NSVisualEffectView && !contrast && !workspace.accessibilityDisplayShouldReduceTransparency
        view.wantsLayer = true
        view.layer?.cornerCurve = .circular
        view.layer?.backgroundColor = VellumColors.background.withAlphaComponent(useMaterial ? 0.94 : 1).cgColor
        let rim = Self.rim(increasedContrast: contrast)
        view.layer?.borderWidth = rim.width
        view.layer?.borderColor = rim.color.cgColor
        highlight.anchorPoint = .zero
        highlight.masksToBounds = true
        highlight.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        highlight.colors = [NSColor.clear.cgColor, VellumColors.foreground.withAlphaComponent(0.055).cgColor]
        view.layer?.addSublayer(highlight)

        // The search material clips at the rim, so its shadow belongs to the overlay instead.
        let host = shadowHost ?? view
        host.wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.19)
        shadow.shadowBlurRadius = 9
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        host.shadow = shadow
    }

    func updateOutline(of view: NSView, shadowHost: NSView? = nil) {
        let rect = shadowHost == nil ? view.bounds : view.frame
        // A full semicircle would cut into the first and last lines of a long message.
        let radius = rect.height > Self.height + 4 ? 15 : min(rect.width, rect.height) / 2
        view.layer?.cornerRadius = radius
        highlight.cornerRadius = radius
        (shadowHost ?? view).layer?.shadowPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }

    func place(_ surface: NSVisualEffectView, at rect: NSRect, movingTrailingView trailing: NSView?) {
        guard let host = surface.superview, let layer = surface.layer else { return }
        let delta = trailing == nil ? 0 : (layer.presentation() ?? layer).bounds.width - rect.width
        let oldOutline = delta == 0 ? nil : (host.layer?.presentation() ?? host.layer)?.shadowPath
        surface.frame = rect
        updateOutline(of: surface, shadowHost: host)

        // Move the two ends independently. Scaling the whole layer would squeeze glyphs,
        // and animating the field's actual frame would move its insertion point and IME.
        guard let trailing, let oldOutline, surface.window != nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        Self.animate(layer, "bounds.size.width", from: delta)
        Self.animate(highlight, "bounds.size.width", from: delta)
        Self.animate(layer, "position.x", from: delta * (layer.anchorPoint.x - 0.5))
        Self.animate(trailing.layer, "position.x", from: delta)
        Self.animate(host.layer, "shadowPath", from: oldOutline, additive: false)
    }

    static func reveal(_ view: NSView, offset: CGFloat) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // A replacement is already in the reader's line of sight. Don't replay the entrance.
        animate(view.layer, "opacity", from: offset == 0 ? -0.24 : -1.0)
        if offset != 0 {
            animate(view.layer, "transform.translation.y", from: view.superview?.isFlipped == true ? -offset : offset)
        }
    }

    private static func animate(_ layer: CALayer?, _ key: String, from: Any, additive: Bool = true) {
        let animation = CABasicAnimation(keyPath: key)
        animation.isAdditive = additive
        animation.fromValue = from
        if additive { animation.toValue = 0 }
        animation.duration = 0.19
        animation.timingFunction = easeOut
        layer?.add(animation, forKey: key)
    }
}

@MainActor
final class ToastView: NSView {
    private(set) var event: ToastMessage
    var message: String { event.text }
    var kind: ToastKind { event.kind }
    let autoDismiss: Bool
    fileprivate var deferred: ToastMessage?
    fileprivate private(set) var isDismissing = false
    private var dismissalTask: Task<Void, Never>?
    private let capsule = ToastCapsule()
    private var actionButton: NSButton?

    init(event: ToastMessage, autoDismiss: Bool, availableWidth: CGFloat) {
        self.event = event
        self.autoDismiss = autoDismiss
        super.init(frame: .zero)
        capsule.install(on: self)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(message)
        toolTip = message

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: autoDismiss ? kind.symbol : "keyboard", accessibilityDescription: nil)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        icon.imageScaling = .scaleProportionallyDown
        icon.contentTintColor = kind.color
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.setAccessibilityElement(false)
        let label = NSTextField(wrappingLabelWithString: message)
        label.font = ToastCapsule.font
        label.textColor = VellumColors.foreground
        label.maximumNumberOfLines = 5
        label.lineBreakMode = .byWordWrapping
        label.cell?.truncatesLastVisibleLine = true
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setAccessibilityElement(false)
        label.toolTip = message
        addSubview(icon)
        addSubview(label)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ToastCapsule.leading),
            // Let the image cell center its symbol even when wrapped text gives a 1x window an odd height.
            icon.topAnchor.constraint(equalTo: topAnchor),
            icon.bottomAnchor.constraint(equalTo: bottomAnchor),
            icon.widthAnchor.constraint(equalToConstant: ToastCapsule.iconSize),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: ToastCapsule.iconSpacing),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -11),
            heightAnchor.constraint(greaterThanOrEqualToConstant: ToastCapsule.height)
        ])
        var actionTitle = event.actionTitle
        let textWidth = availableWidth - ToastCapsule.textInset - ToastCapsule.trailing
        if kind == .error, event.action == nil,
           message.contains(where: \.isNewline) || label.attributedStringValue.size().width > 2 * textWidth {
            actionTitle = AppUILanguage.saved().text(.viewDetails)
        }
        if let actionTitle {
            let button = ToastActionButton(title: actionTitle, target: self, action: #selector(performAction))
            button.isBordered = false
            button.attributedTitle = NSAttributedString(string: actionTitle, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: VellumColors.foreground
            ])
            button.translatesAutoresizingMaskIntoConstraints = false
            button.addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow], owner: button))
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            addSubview(button)
            actionButton = button
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 12),
                button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -7),
                button.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        } else {
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -ToastCapsule.trailing).isActive = true
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        capsule.updateOutline(of: self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let actionButton, let hit = super.hitTest(point),
              hit === actionButton || hit.isDescendant(of: actionButton) else { return nil }
        return hit
    }

    // Repeating a result may change what Details opens, but not when it expires.
    fileprivate func renewAction(for next: ToastMessage) -> Bool {
        guard message == next.text, kind == next.kind, event.actionTitle == next.actionTitle else { return false }
        event = next
        return true
    }

    func scheduleDismiss(after delay: TimeInterval) {
        dismissalTask?.cancel()
        dismissalTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss(animated: Bool = true) {
        dismissalTask?.cancel()
        dismissalTask = nil
        isDismissing = true
        guard animated else { removeFromSuperview(); return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            alphaValue = 0
            finish()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor in self?.finish() }
        }
    }

    fileprivate func finish() {
        guard let owner = window else { return }
        dismiss(animated: false)
        if let deferred { VellumToast.show(deferred, in: owner) }
    }

    @objc private func performAction() {
        guard let owner = window, !isDismissing else { return }
        finish()
        if let action = event.action {
            action()
        } else {
            let details = FeedbackDetailsWindow(title: AppUILanguage.saved().text(.errorDetails)) { storage in
                storage.append(NSAttributedString(string: message, attributes: [
                    .font: NSFont.systemFont(ofSize: 13), .foregroundColor: VellumColors.foreground
                ]))
            }
            owner.beginSheet(details)
        }
    }

    deinit { dismissalTask?.cancel() }
}

private final class ToastActionButton: NSButton {
    private var hovered = false
    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(attributedTitle.size().width) + 24, height: 32)
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let active = hovered || isHighlighted || window?.firstResponder === self
        let pill = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 3), xRadius: 13, yRadius: 13)
        VellumColors.foreground.withAlphaComponent(isHighlighted ? 0.21 : active ? 0.15 : 0.08).setFill()
        pill.fill()
        VellumColors.blue.withAlphaComponent(active ? 0.45 : 0.18).setStroke()
        pill.lineWidth = 0.75
        pill.stroke()
        let size = attributedTitle.size()
        attributedTitle.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }
}

extension View {
    func toast(_ message: ToastMessage?) -> some View {
        background(ToastWindowBridge(message: message).frame(width: 0, height: 0))
    }
}

private struct ToastWindowBridge: NSViewRepresentable {
    let message: ToastMessage?

    func makeNSView(context: Context) -> BridgeView { BridgeView() }

    func updateNSView(_ view: BridgeView, context: Context) {
        view.message = message
        view.presentIfNeeded()
    }

    final class BridgeView: NSView {
        var message: ToastMessage?
        private var presentedID: UUID?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            presentIfNeeded()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow !== window, let presentedID {
                VellumToast.invalidate(presentedID, in: window)
                self.presentedID = nil
            }
            super.viewWillMove(toWindow: newWindow)
        }

        func presentIfNeeded() {
            guard let window, message?.id != presentedID else { return }
            if let message {
                VellumToast.show(message, in: window, replacing: presentedID)
            } else if let presentedID {
                VellumToast.invalidate(presentedID, in: window)
            }
            presentedID = message?.id
        }
    }
}
