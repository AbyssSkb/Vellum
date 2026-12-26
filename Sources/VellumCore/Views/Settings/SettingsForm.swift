import SwiftUI

extension EnvironmentValues {
    @Entry var settingsHighlight: SettingsAnchor?
}

private struct SettingsDestinationModifier: ViewModifier {
    let anchor: SettingsAnchor
    @Environment(\.settingsHighlight) var highlighted

    func body(content: Content) -> some View {
        content
            .background {
                if highlighted == anchor {
                    RoundedRectangle(cornerRadius: 7).fill(VellumColors.selectionColor.opacity(0.8))
                        .padding(.horizontal, -9).allowsHitTesting(false)
                }
            }
            .id(anchor)
    }
}

extension View {
    func settingsAnchor(_ anchor: SettingsAnchor) -> some View {
        modifier(SettingsDestinationModifier(anchor: anchor))
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !title.isEmpty {
                Text(title).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(VellumColors.mutedColor).accessibilityAddTraits(.isHeader)
                    .padding(.bottom, 5)
            }
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id { VellumDivider(axis: .horizontal) }
                    row
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsFormRow<Control: View>: View {
    let title: String
    let subtitle: String
    let issue: String?
    let control: Control

    init(_ title: String, subtitle: String = "", issue: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.subtitle = subtitle
        self.issue = issue
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 22) {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: title).font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
                if let issue {
                    FeedbackLabel(issue, kind: .error)
                } else if !subtitle.isEmpty {
                    Text(verbatim: subtitle).font(.system(size: 12)).foregroundStyle(VellumColors.mutedColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control.layoutPriority(1)
        }
        .frame(maxWidth: .infinity, minHeight: 32)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }
}

struct SettingsOptionRow: View {
    let option: SettingOption
    @ObservedObject var navigation: SettingsNavigation
    @Environment(\.appUILanguage) private var language

    init(_ option: SettingOption, navigation: SettingsNavigation) {
        self.option = option
        self.navigation = navigation
    }

    var body: some View {
        let title = option.title(language)
        let current = navigation.preferences.value(option)
        Group {
            if option.isBoolean {
                SettingsToggleRow(title: title, subtitle: option.subtitle(language),
                                  isOn: Binding(get: { current == "true" }, set: { select(String($0)) }))
            } else {
                let choices = navigation.preferences.choices(option, language: language)
                SettingsFormRow(title, subtitle: option.subtitle(language)) {
                    if choices.count == 2 {
                        SettingsSegments(title: title, choices: choices, value: current, select: select)
                            .frame(width: 194)
                    } else {
                        SettingsChoiceMenu(title: title, choices: choices, value: current,
                                           showsSwatches: option == .highlight, select: select)
                    }
                }
            }
        }
        .settingsAnchor(.option(option))
    }

    private func select(_ value: String) { navigation.set(option, value: value) }
}

private struct SettingsToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    @State private var hovered = false
    @FocusState private var focused: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            SettingsFormRow(title, subtitle: subtitle) {
                Capsule().fill(isOn ? VellumColors.blueColor : VellumColors.panelElevatedColor)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(isOn ? VellumColors.backgroundColor : VellumColors.foregroundColor)
                            .frame(width: 14, height: 14).padding(3)
                    }
                    .overlay(Capsule().strokeBorder(hovered || focused ? VellumColors.foregroundColor : VellumColors.borderColor))
                    .frame(width: 35, height: 20)
                    .animation(.easeOut(duration: 0.12), value: isOn)
                    .frame(width: 39, height: 32)
            }
        }
        .buttonStyle(.plain)
        .focusable(true, interactions: .edit).focused($focused).focusEffectDisabled()
        .onKeyPress(keys: [.return, .space]) { _ in isOn.toggle(); return .handled }
        .onHover { hovered = $0 }
        .accessibilityRepresentation { Toggle(title, isOn: $isOn).toggleStyle(.switch) }
    }
}

struct SettingsSegments: View {
    let title: String
    let choices: [SettingChoice]
    let value: String
    let select: (String) -> Void
    @FocusState private var focused: Bool
    @State private var hovered: String?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(choices, id: \.value) { choice in
                let current = value == choice.value
                Button {
                    focused = true
                    if !current { select(choice.value) }
                } label: {
                    Text(verbatim: choice.title)
                        .font(.system(size: 12, weight: current ? .medium : .regular)).lineLimit(1)
                        .foregroundStyle(current || hovered == choice.value ? VellumColors.foregroundColor : VellumColors.mutedColor)
                        .frame(maxWidth: .infinity, minHeight: 26)
                        .background(current ? VellumColors.selectionColor : hovered == choice.value ? VellumColors.panelElevatedColor : .clear,
                                    in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(current ? VellumColors.blueColor.opacity(0.35) : .clear))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusable(false)
                .accessibilityAddTraits(current ? .isSelected : [])
                .onHover { inside in
                    if inside { hovered = choice.value } else if hovered == choice.value { hovered = nil }
                }
            }
        }
        .padding(3)
        .background(VellumColors.backgroundDeepColor, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? VellumColors.blueColor : VellumColors.borderColor))
        .focusable(true, interactions: .edit).focused($focused).focusEffectDisabled()
        .accessibilityElement(children: .contain).accessibilityLabel(title)
        .onMoveCommand { direction in
            guard direction == .left || direction == .right,
                  let current = choices.firstIndex(where: { $0.value == value }) else { return }
            let next = current + (direction == .right ? 1 : -1)
            if choices.indices.contains(next) { select(choices[next].value) }
        }
    }
}

struct SettingsChoiceMenu: View {
    let title: String
    let choices: [SettingChoice]
    let value: String
    var showsSwatches = false
    var width: CGFloat? = 194
    let select: (String) -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false
    @FocusState private var focused: Bool

    var body: some View {
        let caption = choices.first(where: { $0.value == value })?.title ?? (value.isEmpty ? title : value)
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 8) {
            if showsSwatches, let color = HighlightColor(rawValue: value) {
                Circle().fill(color.swatchColor).frame(width: 11, height: 11)
            }
            Text(verbatim: caption).lineLimit(1).truncationMode(.middle)
            if width != nil { Spacer(minLength: 2) }
            Image(systemName: width == nil ? "chevron.down" : "chevron.up.chevron.down")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(VellumColors.mutedColor)
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 11).frame(width: width, height: 32)
        .background(hovered ? VellumColors.panelElevatedColor : VellumColors.panelColor, in: shape)
        .overlay(shape.strokeBorder(focused || hovered ? VellumColors.blueColor : VellumColors.borderColor))
        .accessibilityHidden(true)
        .overlay {
            PopUp(title: title, choices: choices, value: value, showsSwatches: showsSwatches, select: select)
                .focused($focused)
        }
        .fixedSize()
        .opacity(enabled ? 1 : 0.45)
        .onHover { hovered = $0 && enabled }
        .help(caption)
    }

    // AppKit provides native menu tracking, type selection and accessibility.
    // SwiftUI's macOS Menu flattens custom labels and discards the color swatch.
    private struct PopUp: NSViewRepresentable {
        let title: String
        let choices: [SettingChoice]
        let value: String
        let showsSwatches: Bool
        let select: (String) -> Void

        func makeNSView(context: Context) -> Button {
            let button = Button(frame: .zero, pullsDown: false)
            button.isTransparent = true
            button.focusRingType = .none
            button.autoenablesItems = false
            button.target = button
            button.action = #selector(Button.choose)
            return button
        }

        func updateNSView(_ button: Button, context: Context) {
            button.isEnabled = context.environment.isEnabled
            button.setAccessibilityLabel(title)
            button.selectChoice = select
            if button.choices != choices {
                button.choices = choices
                button.removeAllItems()
                for choice in choices {
                    let item = NSMenuItem(title: choice.title, action: nil, keyEquivalent: "")
                    if showsSwatches, let color = HighlightColor(rawValue: choice.value) {
                        item.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
                            color.displayColor.setFill()
                            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
                            return true
                        }
                    }
                    button.menu?.addItem(item)
                }
            }
            let index = choices.firstIndex { $0.value == value } ?? -1
            if button.indexOfSelectedItem != index { button.selectItem(at: index) }
        }

        func sizeThatFits(_ proposal: ProposedViewSize, nsView: Button, context: Context) -> CGSize? {
            proposal.replacingUnspecifiedDimensions()
        }

        final class Button: NSPopUpButton {
            var choices: [SettingChoice] = []
            var selectChoice: ((String) -> Void)?
            override var acceptsFirstResponder: Bool { isEnabled }
            override var canBecomeKeyView: Bool { isEnabled && !isHiddenOrHasHiddenAncestor }

            @objc func choose() {
                if indexOfSelectedItem >= 0 { selectChoice?(choices[indexOfSelectedItem].value) }
            }

            override func keyDown(with event: NSEvent) {
                if event.charactersIgnoringModifiers == "\r" || event.specialKey == .enter {
                    performClick(nil)
                } else {
                    super.keyDown(with: event)
                }
            }
        }
    }
}
