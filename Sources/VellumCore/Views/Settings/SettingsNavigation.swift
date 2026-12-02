@preconcurrency import AppKit
import SwiftUI

@MainActor
public final class SettingsNavigation: ObservableObject {
    enum Level { case sidebar, rows, controls, reading }

    @Published public var page: SettingsPage = .general {
        didSet {
            guard page != oldValue else { return }
            level = .sidebar
            rowID = rememberedRows[page]
            controlID = nil
            pendingG = false
        }
    }
    @Published private(set) var level: Level = .sidebar
    @Published private(set) var rowID: String?
    @Published private(set) var controlID: String?
    private var rememberedRows: [SettingsPage: String] = [:]
    private var rememberedTargets: [SettingsPage: String] = [:]
    private var anchors: [AnchorID: WeakSettingsAnchor] = [:]
    fileprivate var rowOrder: [String] = []
    weak var keyboardView: NSView?
    fileprivate var pendingG = false
    fileprivate var interactionRevision = 0

    public init() {}

    var isSidebarFocused: Bool { level == .sidebar }

    var focusedControlID: String? {
        level == .rows || level == .controls ? controlID : nil
    }

    var focusedRowID: String? {
        guard level == .rows || level == .reading, focusedControlID == nil else { return nil }
        return rowID
    }

    public func selectPage(_ page: SettingsPage) {
        self.page = page
    }

    public func focusSidebar() {
        pendingG = false
        level = .sidebar
        controlID = nil
        if let item = anchor(.sidebar(page)) {
            item.focus?()
        } else {
            keyboardView?.window?.makeFirstResponder(keyboardView)
        }
    }

    func didFocusSidebar(_ page: SettingsPage) {
        if self.page != page || level != .sidebar { pendingG = false }
        selectPage(page)
        level = .sidebar
        controlID = nil
    }

    fileprivate enum AnchorID: Hashable {
        case sidebar(SettingsPage)
        case row(SettingsPage, String)
        case control(SettingsPage, String, String)
    }

    fileprivate func register(_ view: SettingsAnchorView, as id: AnchorID) {
        guard view.registeredID != id || view.navigation !== self else { return }
        view.navigation?.unregister(view)
        view.registeredID = id
        view.navigation = self
        anchors[id] = WeakSettingsAnchor(view)
    }

    fileprivate func unregister(_ view: SettingsAnchorView) {
        if let id = view.registeredID, anchors[id]?.view === view { anchors[id] = nil }
        view.registeredID = nil
    }

    private func anchor(_ id: AnchorID) -> SettingsAnchorView? {
        guard let view = anchors[id]?.view, view.window != nil, view.enabled,
              !view.isHiddenOrHasHiddenAncestor else { return nil }
        return view
    }

    func controlBecameUnavailable(_ anchor: SettingsAnchorView) {
        guard level != .sidebar, controlID == anchor.id,
              let rowID = anchor.parentID, self.rowID == rowID else { return }
        let page = page
        let revision = interactionRevision
        let window = anchor.window
        // SwiftUI relocates native focus when disabling a button; keep it in the same setting.
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, window?.isKeyWindow == true, self.page == page, self.level != .sidebar,
                  self.interactionRevision == revision,
                  let row = self.anchor(.row(page, rowID)) else { return }
            self.focusRow(row)
        }
    }

    private var currentRow: SettingsAnchorView? {
        rowID.flatMap { anchor(.row(page, $0)) }
    }

    private var currentControl: SettingsAnchorView? {
        guard let rowID, let controlID else { return nil }
        return anchor(.control(page, rowID, controlID))
    }

    private func control(in row: SettingsAnchorView, id: String) -> SettingsAnchorView? {
        anchor(.control(page, row.id, id))
    }

    private func canNavigate(to row: SettingsAnchorView) -> Bool {
        row.role == .reading || row.optionOrder.contains { control(in: row, id: $0) != nil }
    }

    fileprivate func didFocus(_ anchor: SettingsAnchorView, editing: Bool = false) {
        guard anchor.page == page else { return }
        let parent = anchor.parentID ?? anchor.id
        let target = anchor.role == .control || anchor.role == .field ? anchor.id : nil
        if rowID != parent || controlID != target || (anchor.role == .field && editing) { pendingG = false }
        rowID = parent
        rememberedRows[page] = parent
        if anchor.role == .row || anchor.role == .reading {
            rememberedTargets[page] = nil
            controlID = nil
            level = anchor.role == .reading ? .reading : .rows
        } else {
            rememberedTargets[page] = anchor.id
            controlID = anchor.id
            level = anchor.role == .field && editing ? .controls : .rows
        }
    }

    private func focusRow(_ row: SettingsAnchorView, restoring: Bool = false) {
        if restoring, let id = rememberedTargets[page], let option = control(in: row, id: id) {
            focusControl(option)
            return
        }
        var first: SettingsAnchorView?
        for id in row.optionOrder {
            guard let option = control(in: row, id: id) else { continue }
            if option.isSelected == true { focusControl(option); return }
            if first == nil { first = option }
        }
        if let first {
            focusControl(first)
            return
        }
        didFocus(row)
        row.window?.makeFirstResponder(row)
        reveal(row)
    }

    private func focusControl(_ control: SettingsAnchorView) {
        didFocus(control)
        if control.role == .field { control.window?.makeFirstResponder(control) }
        else { control.focus?() }
        reveal(control)
    }

    /// A step traverses semantic siblings, never a line of a wrapped group.
    private func moveRow(_ delta: Int, from index: Int) {
        var next = index + delta
        while rowOrder.indices.contains(next) {
            if let row = anchor(.row(page, rowOrder[next])), canNavigate(to: row) {
                focusRow(row)
                return
            }
            next += delta
        }
    }

    private func jump(toLast last: Bool) {
        switch level {
        case .sidebar:
            let pages = SettingsPage.allCases
            if let target = last ? pages.last : pages.first {
                selectPage(target)
                focusSidebar()
            }
        case .rows:
            moveRow(last ? -1 : 1, from: last ? rowOrder.endIndex : -1)
        case .reading:
            guard let scroll = currentRow?.enclosingScrollView else { return }
            let clip = scroll.contentView
            let rect = clip.documentRect
            let y = (last == clip.isFlipped) ? rect.maxY - clip.bounds.height : rect.minY
            scrollVertically(to: y, in: scroll)
        case .controls:
            break
        }
    }

    private func move(_ delta: Int) {
        switch level {
        case .sidebar:
            let pages = SettingsPage.allCases
            guard let index = pages.firstIndex(of: page) else { return }
            selectPage(pages[min(max(index + delta, 0), pages.count - 1)])
            focusSidebar()
        case .rows, .reading:
            if level == .reading, let scroll = currentRow?.enclosingScrollView {
                let clip = scroll.contentView
                let y = clip.bounds.minY + (clip.isFlipped ? 48 : -48) * CGFloat(delta)
                if scrollVertically(to: y, in: scroll) { return }
            }
            if let rowID, let index = rowOrder.firstIndex(of: rowID) { moveRow(delta, from: index) }
        case .controls:
            break
        }
    }

    private func enter() {
        switch level {
        case .sidebar:
            if let id = rememberedRows[page], let row = anchor(.row(page, id)), canNavigate(to: row) {
                focusRow(row, restoring: true)
            } else {
                moveRow(1, from: -1)
            }
        case .rows:
            guard let control = currentControl else { return }
            if control.role == .field {
                level = .controls
                control.focus?()
            } else if control.role == .control { control.action?() }
        case .controls, .reading:
            break
        }
    }

    private func moveControl(_ delta: Int) {
        guard level != .sidebar else {
            if delta > 0 { enter() }
            return
        }
        if let row = currentRow, let controlID, let index = row.optionOrder.firstIndex(of: controlID) {
            var next = index + delta
            while row.optionOrder.indices.contains(next) {
                if let option = control(in: row, id: row.optionOrder[next]) { focusControl(option); return }
                next += delta
            }
        }
        if delta < 0 { focusSidebar() }
    }

    private func back() {
        if level == .controls, let control = currentControl { focusControl(control) }
        else { focusSidebar() }
    }

    fileprivate func mouseDown(_ event: NSEvent) {
        let targets = anchors.values.lazy.compactMap(\.view).filter {
            $0.page == self.page && $0.window === event.window && $0.enabled && !$0.isHiddenOrHasHiddenAncestor
                && $0.bounds.intersection($0.visibleRect).contains($0.convert(event.locationInWindow, from: nil))
        }
        if let control = targets.first(where: { $0.role == .control || $0.role == .field }) {
            didFocus(control, editing: control.role == .field)
        } else if let row = targets.filter({ $0.role == .row || $0.role == .reading })
            .min(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }) {
            if row.role == .reading {
                row.window?.makeFirstResponder(row)
            } else {
                focusRow(row)
            }
        }
    }

    @discardableResult
    func handle(_ event: NSEvent, in window: NSWindow) -> Bool {
        let hadG = pendingG
        pendingG = false
        guard event.window === window, window.isKeyWindow else { return false }
        interactionRevision += 1
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if let editor = window.firstResponder as? NSTextView, editor.isEditable {
            guard modifiers.isEmpty, event.keyCode == 53, !editor.hasMarkedText(),
                  level == .controls, currentControl?.role == .field else { return false }
            back()
            return true
        }
        if let field = window.firstResponder as? NSTextField, field.isEditable { return false }
        if level == .controls {
            guard modifiers.isEmpty, event.keyCode == 53 else { return false }
            back()
            return true
        }
        if event.characters == "G", modifiers.subtracting(.shift).isEmpty {
            jump(toLast: true)
            return true
        }
        guard modifiers.isEmpty else { return false }
        switch event.keyCode {
        case 53: back()
        case 123: moveControl(-1)
        case 124: moveControl(1)
        case 125: move(1)
        case 126: move(-1)
        case 36, 76:
            if !event.isARepeat { enter() }
        case 49:
            if !event.isARepeat, currentControl?.role != .field { enter() }
        default:
            switch event.charactersIgnoringModifiers {
            case "j": move(1)
            case "k": move(-1)
            case "h": moveControl(-1)
            case "l": moveControl(1)
            case "g":
                if !event.isARepeat {
                    if hadG { jump(toLast: false) } else { pendingG = true }
                } else { pendingG = hadG }
            case "i":
                guard level == .rows, currentControl?.role == .field else { return false }
                if !event.isARepeat { enter() }
            default: return false
            }
        }
        return true
    }

    private func reveal(_ anchor: SettingsAnchorView) {
        guard let scroll = anchor.enclosingScrollView, let document = scroll.documentView else { return }
        let rect = anchor.convert(anchor.bounds, to: document).insetBy(dx: 0, dy: -8)
        let visible = scroll.documentVisibleRect
        if rect.height > visible.height {
            scrollVertically(to: document.isFlipped ? rect.minY : rect.maxY - visible.height, in: scroll)
        } else if rect.minY < visible.minY {
            scrollVertically(to: rect.minY, in: scroll)
        } else if rect.maxY > visible.maxY {
            scrollVertically(to: rect.maxY - visible.height, in: scroll)
        }
    }

    @discardableResult
    private func scrollVertically(to y: CGFloat, in scroll: NSScrollView) -> Bool {
        let clip = scroll.contentView
        var bounds = clip.bounds
        bounds.origin.y = y
        let origin = clip.constrainBoundsRect(bounds).origin
        guard abs(origin.y - clip.bounds.minY) > 0.5 else { return false }
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
        return true
    }
}

private final class WeakSettingsAnchor {
    weak var view: SettingsAnchorView?
    init(_ view: SettingsAnchorView) { self.view = view }
}

@MainActor
final class SettingsAnchorView: NSView {
    enum Role { case sidebar, row, control, field, reading }
    fileprivate var registeredID: SettingsNavigation.AnchorID?
    var parentID: String?
    var optionOrder: [String] = []
    var id = ""
    var page = SettingsPage.general
    var role = Role.row
    var enabled = true
    var isSelected: Bool?
    var action: (() -> Void)?
    var focus: (() -> Void)?
    weak var navigation: SettingsNavigation?

    override var acceptsFirstResponder: Bool { role == .row || role == .field || role == .reading }
    override var canBecomeKeyView: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func becomeFirstResponder() -> Bool {
        navigation?.didFocus(self)
        return true
    }
}

extension EnvironmentValues {
    @Entry var settingsContentPage: SettingsPage? = nil
}

private struct SettingsParentRow: EnvironmentKey {
    static let defaultValue: String? = nil
}

private extension EnvironmentValues {
    var settingsParentRow: String? {
        get { self[SettingsParentRow.self] }
        set { self[SettingsParentRow.self] = newValue }
    }
}

// SwiftUI reduces preferences in declaration order, including options on a wrapped line.
private enum RowOrder: PreferenceKey {
    static let defaultValue: [String] = []
    static func reduce(value: inout [String], nextValue: () -> [String]) { value += nextValue() }
}

private enum OptionOrder: PreferenceKey {
    static let defaultValue: [String] = []
    static func reduce(value: inout [String], nextValue: () -> [String]) { value += nextValue() }
}

private struct SettingsAnchor: NSViewRepresentable {
    @EnvironmentObject private var navigation: SettingsNavigation
    @Environment(\.isEnabled) private var enabled
    @Environment(\.settingsParentRow) private var parent
    @Environment(\.settingsContentPage) private var contentPage
    let id: String
    let role: SettingsAnchorView.Role
    var optionOrder: [String] = []
    var isSelected: Bool? = nil
    var action: (() -> Void)? = nil
    var focus: (() -> Void)? = nil

    func makeNSView(context: Context) -> SettingsAnchorView { SettingsAnchorView() }
    static func dismantleNSView(_ view: SettingsAnchorView, coordinator: ()) {
        view.navigation?.unregister(view)
    }
    func updateNSView(_ view: SettingsAnchorView, context: Context) {
        let becameDisabled = view.enabled && !enabled
        view.id = id
        view.page = contentPage ?? navigation.page
        view.role = role
        view.enabled = enabled
        view.isSelected = isSelected
        view.action = action
        view.focus = focus
        view.parentID = parent
        view.optionOrder = optionOrder
        switch role {
        case .sidebar:
            if let page = SettingsPage(rawValue: id) { navigation.register(view, as: .sidebar(page)) }
        case .row, .reading:
            navigation.register(view, as: .row(view.page, id))
        case .control, .field:
            if let parent { navigation.register(view, as: .control(view.page, parent, id)) }
        }
        if becameDisabled { navigation.controlBecameUnavailable(view) }
    }
}

private struct SettingsRowModifier: ViewModifier {
    @EnvironmentObject private var navigation: SettingsNavigation
    let id: String
    var reading = false

    func body(content: Content) -> some View {
        content
            .environment(\.settingsParentRow, id)
            .backgroundPreferenceValue(OptionOrder.self) { options in
                SettingsAnchor(id: id, role: reading ? .reading : .row, optionOrder: options)
            }
            .preference(key: RowOrder.self, value: [id])
            .overlay {
                if !reading && navigation.focusedRowID == id {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(VellumColors.blueColor.opacity(0.65), lineWidth: 1)
                        .padding(-4)
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct SettingsControlModifier: ViewModifier {
    @EnvironmentObject private var navigation: SettingsNavigation
    @Environment(\.settingsParentRow) private var parent
    @FocusState private var focused: Bool
    let id: String
    let isSelected: Bool?
    let action: () -> Void

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .background(SettingsAnchor(id: id, role: .control, isSelected: isSelected, action: action, focus: { focused = true }))
            .preference(key: OptionOrder.self, value: [id])
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(navigation.rowID == parent && navigation.focusedControlID == id ? VellumColors.blueColor : .clear, lineWidth: 1)
                    .padding(-2)
                    .allowsHitTesting(false)
            }
            .onChange(of: focused) { _, value in
                if value { navigation.focusedControl(id, in: parent) }
            }
            .simultaneousGesture(TapGesture().onEnded { focused = true; navigation.focusedControl(id, in: parent) })
    }
}

private struct SettingsFieldModifier: ViewModifier {
    @EnvironmentObject private var navigation: SettingsNavigation
    @Environment(\.settingsParentRow) private var parent
    let id: String
    let focused: FocusState<Bool>.Binding

    func body(content: Content) -> some View {
        content
            .focused(focused)
            .background(SettingsAnchor(id: id, role: .field, focus: { focused.wrappedValue = true }))
            .preference(key: OptionOrder.self, value: [id])
            .onChange(of: focused.wrappedValue) { _, value in
                if value { navigation.focusedControl(id, in: parent, editing: true) }
            }
    }
}

private extension SettingsNavigation {
    func focusedControl(_ id: String, in parent: String?, editing: Bool = false) {
        if let parent, let anchor = anchor(.control(page, parent, id)) {
            didFocus(anchor, editing: editing && anchor.window?.firstResponder !== anchor)
        }
    }
}

extension View {
    func settingsKeyboardNavigation(_ navigation: SettingsNavigation) -> some View {
        backgroundPreferenceValue(RowOrder.self) { order in
            SettingsKeyboardBridge(navigation: navigation, rowOrder: order)
        }
    }

    func settingsSidebarItem(_ page: SettingsPage, focused: FocusState<Bool>.Binding) -> some View {
        background(SettingsAnchor(id: page.rawValue, role: .sidebar, focus: { focused.wrappedValue = true }))
    }
    func settingsRow(_ id: String) -> some View { modifier(SettingsRowModifier(id: id)) }
    func settingsReadingArea(_ id: String) -> some View { modifier(SettingsRowModifier(id: id, reading: true)) }
    func settingsControl(_ id: String, isSelected: Bool? = nil, action: @escaping () -> Void) -> some View {
        modifier(SettingsControlModifier(id: id, isSelected: isSelected, action: action))
    }
    func settingsField(_ id: String, focused: FocusState<Bool>.Binding) -> some View { modifier(SettingsFieldModifier(id: id, focused: focused)) }
}

private struct SettingsKeyboardBridge: NSViewRepresentable {
    let navigation: SettingsNavigation
    let rowOrder: [String]

    func makeNSView(context: Context) -> KeyboardView { KeyboardView(navigation: navigation) }
    func updateNSView(_ nsView: KeyboardView, context: Context) { navigation.rowOrder = rowOrder }

    final class KeyboardView: NSView {
        private let navigation: SettingsNavigation
        nonisolated(unsafe) private var monitor: Any?
        private weak var observedWindow: NSWindow?

        init(navigation: SettingsNavigation) {
            self.navigation = navigation
            super.init(frame: .zero)
            navigation.keyboardView = self
        }
        required init?(coder: NSCoder) { nil }
        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            if let observedWindow { NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: observedWindow) }
            observedWindow = window
            interruptSequence()
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey(_:)), name: NSWindow.didResignKeyNotification, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .scrollWheel, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                let handled = MainActor.assumeIsolated {
                    guard let self, let window = self.window, event.window === window else { return false }
                    if event.type != .keyDown {
                        self.interruptSequence()
                        if event.type == .leftMouseDown { self.navigation.mouseDown(event) }
                        return false
                    }
                    return self.navigation.handle(event, in: window)
                }
                return handled ? nil : event
            }
        }

        @objc private func windowResignedKey(_ notification: Notification) { interruptSequence() }

        private func interruptSequence() {
            navigation.pendingG = false
            navigation.interactionRevision += 1
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
