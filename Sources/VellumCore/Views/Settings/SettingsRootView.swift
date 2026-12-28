import SwiftUI

private let settingsSidebarWidth: CGFloat = 194

extension NSHostingView: ToastLayout where Content == SettingsRootView {
    var toastOffset: NSPoint { NSPoint(x: settingsSidebarWidth / 2, y: 10) }
}

public struct SettingsRootView: View {
    @ObservedObject private var navigation: SettingsNavigation

    private let checkForUpdates: () -> Void

    public init(navigation: SettingsNavigation, checkForUpdates: @escaping () -> Void) {
        self.navigation = navigation
        self.checkForUpdates = checkForUpdates
    }

    public func install(in window: NSWindow) {
        navigation.configuration.settingsWindow = window
        let host = NSHostingView(rootView: self)
        // AppKit owns the frame. A SwiftUI minimum would add the transparent title bar a second time.
        host.safeAreaRegions = []
        host.sizingOptions = []
        host.autoresizingMask = [.width, .height]
        window.contentMinSize = NSSize(width: 720, height: 560)
        window.contentView = host
    }

    public var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(navigation: navigation)
                .frame(width: settingsSidebarWidth)
                .background(VellumColors.backgroundDeepColor)
            VellumDivider(axis: .vertical)
            SettingsDetail(navigation: navigation, checkForUpdates: checkForUpdates)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VellumColors.backgroundColor)
        .background(WindowChromeConfigurator(appState: nil))
        .foregroundStyle(VellumColors.foregroundColor)
        .font(.system(size: 13))
        .tint(VellumColors.blueColor)
        .preferredColorScheme(.dark)
        .environment(\.appUILanguage, navigation.language)
        .onChange(of: navigation.language) { _, language in
            navigation.window?.title = language.text(.settings)
        }
        .onExitCommand {
            if !navigation.query.isEmpty { navigation.cancelSearch() }
            else { navigation.window?.performClose(nil) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct SettingsSidebar: View {
    @ObservedObject var navigation: SettingsNavigation
    @Environment(\.appUILanguage) private var language
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool
    @State private var hovered: SettingsPage?

    var body: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 48).contentShape(Rectangle()).gesture(WindowDragGesture())
            search.padding(.horizontal, 14).padding(.bottom, 14)
            if navigation.query.isEmpty {
                VStack(spacing: 3) {
                    ForEach(SettingsPage.sidebar) { page in
                        if page == .about { Spacer(minLength: 16) }
                        category(page)
                    }
                }
                .focusable(true, interactions: .edit)
                .focused($listFocused)
                .focusEffectDisabled()
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down,
                          let current = SettingsPage.sidebar.firstIndex(of: navigation.page.category) else { return }
                    let next = current + (direction == .down ? 1 : -1)
                    if SettingsPage.sidebar.indices.contains(next) { navigation.show(SettingsPage.sidebar[next]) }
                }
                .padding(.horizontal, 11).padding(.bottom, 15)
            } else {
                results
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var search: some View {
        let label = language.text(.settingsSearch)
        return HStack(spacing: 5) {
            Button(action: navigation.focusSearch) {
                Image(systemName: "magnifyingglass").frame(width: 19, height: 28)
            }
            .accessibilityLabel(label).buttonStyle(.plain).focusable(false)
            .keyboardShortcut("f", modifiers: .command)
            ListSearchField(text: Binding(get: { navigation.query }, set: { navigation.updateSearch($0) }),
                            placeholder: label, font: .systemFont(ofSize: 13), canFocus: nil,
                            onMoveUp: { navigation.moveResult(by: -1) }, onMoveDown: { navigation.moveResult(by: 1) },
                            onCommit: navigation.openResult, onCancel: navigation.cancelSearch,
                            onCreate: { [weak navigation] in navigation?.searchField = $0 })
                .accessibilityLabel(label)
                .focused($searchFocused)
                .frame(maxWidth: .infinity).frame(height: 28)
            if !navigation.query.isEmpty {
                Button(action: navigation.cancelSearch) {
                    Image(systemName: "xmark.circle.fill").frame(width: 22, height: 28)
                }
                .buttonStyle(SettingsPlainButtonStyle()).focusable(false)
                .accessibilityLabel(language.text(.settingsClearSearch))
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(VellumColors.mutedColor)
        .padding(.horizontal, 7).frame(height: 32)
        .background(VellumColors.panelColor, in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(searchFocused ? VellumColors.blueColor : VellumColors.borderColor))
    }

    private func category(_ page: SettingsPage) -> some View {
        let selected = navigation.page.category == page
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Button {
            listFocused = true
            if !selected { navigation.show(page) }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: page.systemImage)
                    .font(.system(size: 14)).frame(width: 19)
                    .foregroundStyle(selected ? VellumColors.blueColor : VellumColors.mutedColor)
                    .accessibilityHidden(true)
                Text(page.categoryTitle(language)).font(.system(size: 13, weight: selected ? .medium : .regular))
            }
            .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .background(selected ? VellumColors.selectionColor : hovered == page ? VellumColors.panelColor : .clear, in: shape)
            .overlay(shape.strokeBorder(selected && listFocused ? VellumColors.blueColor.opacity(0.48) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            if inside { hovered = page } else if hovered == page { hovered = nil }
        }
    }

    @ViewBuilder private var results: some View {
        if navigation.results.isEmpty {
            Text(language.text(.settingsNoResults))
                .font(.system(size: 12)).foregroundStyle(VellumColors.mutedColor)
                .padding(.top, 10).frame(maxHeight: .infinity, alignment: .top)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(navigation.results) { hit in
                            let selected = hit.id == navigation.selectedDestination
                            Button { navigation.show(hit.id.page, anchor: hit.id.anchor) } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: hit.title).font(.system(size: 12.5, weight: .medium))
                                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                    if !hit.subtitle.isEmpty {
                                        Text(verbatim: hit.subtitle).font(.system(size: 11)).foregroundStyle(VellumColors.mutedColor)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                                .background(selected ? VellumColors.selectionColor : .clear, in: RoundedRectangle(cornerRadius: 6))
                            }
                            .buttonStyle(SettingsPlainButtonStyle())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                            .help(hit.title)
                            .id(hit.id)
                        }
                    }
                    .padding(.horizontal, 11).padding(.bottom, 14)
                }
                .onChange(of: navigation.selectedResult) { _, index in
                    if navigation.results.indices.contains(index) { proxy.scrollTo(navigation.results[index].id) }
                }
                .onChange(of: navigation.query) { _, _ in
                    if let first = navigation.results.first { proxy.scrollTo(first.id, anchor: .top) }
                }
            }
        }
    }
}

private struct SettingsDetail: View {
    @ObservedObject var navigation: SettingsNavigation
    let checkForUpdates: () -> Void
    @Environment(\.appUILanguage) private var language
    @State private var highlighted: SettingsAnchor?
    private var page: SettingsPage { navigation.page }

    var body: some View {
        VStack(spacing: 0) {
            header
            diagnostics
            if page.category == .aiProviders {
                assistantTabs
                    .frame(width: 336)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 30).padding(.top, 10).padding(.bottom, 16)
                    .settingsColumn(maxWidth: 790)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        panel
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 30).padding(.top, 10).padding(.bottom, 28)
                    .settingsColumn(maxWidth: 790)
                    .environment(\.settingsHighlight, highlighted)
                }
                .id(page)
                .task(id: navigation.revealToken) {
                    highlighted = navigation.destination
                    guard let target = highlighted else { return }
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    if case .shortcut = target { proxy.scrollTo(target, anchor: .center) }
                    else { proxy.scrollTo(target, anchor: .top) }
                    do { try await Task.sleep(for: .milliseconds(1800)) } catch { return }
                    highlighted = nil
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: page.systemImage).font(.system(size: 18))
                .foregroundStyle(VellumColors.mutedColor).frame(width: 22, height: 25).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(page.categoryTitle(language)).font(.system(size: 20, weight: .medium)).accessibilityAddTraits(.isHeader)
                Text(page.summary(language)).font(.system(size: 12.5)).foregroundStyle(VellumColors.mutedColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 30).padding(.top, 28).padding(.bottom, 22)
        .settingsColumn(maxWidth: 790)
        .contentShape(Rectangle()).gesture(WindowDragGesture())
    }

    @ViewBuilder
    private var diagnostics: some View {
        let configuration = navigation.configuration
        if let issue = configuration.issue {
            diagnostic(issue.message + " " + language.text(.configLastValid), destination: .advanced, anchor: .files)
        } else if let message = configuration.prompts.issue(for: .explanation), page != .aiExplanation {
            diagnostic(message, destination: .aiExplanation, anchor: .ai(.prompt))
        } else if let message = configuration.prompts.issue(for: .conversation), page != .aiConversation {
            diagnostic(message, destination: .aiConversation, anchor: .ai(.prompt))
        }
    }

    private func diagnostic(_ message: String, destination: SettingsPage, anchor: SettingsAnchor) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            FeedbackLabel(message, kind: .error)
            Spacer(minLength: 0)
            if destination != page {
                Button(destination == .advanced ? language.text(.settingsAdvanced) : language.text(.viewDetails)) {
                    navigation.show(destination, anchor: anchor)
                }
                .buttonStyle(SettingsButtonStyle()).fixedSize()
            }
        }
        .padding(.horizontal, 30).padding(.bottom, 10).settingsColumn(maxWidth: 790)
    }

    private var assistantTabs: some View {
        SettingsSegments(title: language.text(.settingsAssistant),
                         choices: [SettingChoice(value: SettingsPage.aiProviders.rawValue, title: language.text(.aiProviderTab)),
                                   SettingChoice(value: SettingsPage.aiExplanation.rawValue, title: language.text(.aiExplanationTab)),
                                   SettingChoice(value: SettingsPage.aiConversation.rawValue, title: language.text(.aiConversationTab))],
                         value: page.rawValue) { value in
            if let next = SettingsPage(rawValue: value) { navigation.show(next) }
        }
    }

    @ViewBuilder private var panel: some View {
        switch page {
        case .general:
            SettingsSection(language.text(.interfaceGroup)) {
                SettingsOptionRow(.language, navigation: navigation)
            }
            SettingsSection(language.text(.startupGroup)) {
                SettingsOptionRow(.restore, navigation: navigation)
            }
        case .reading:
            SettingsSection(language.text(.openDocumentGroup)) {
                SettingsOptionRow(.openMode, navigation: navigation)
                SettingsOptionRow(.zoom, navigation: navigation)
            }
            SettingsSection(language.text(.interactionGroup)) {
                SettingsOptionRow(.doubleClick, navigation: navigation)
                SettingsOptionRow(.highlight, navigation: navigation)
            }
        case .appearance: SettingsAppearancePanel(navigation: navigation)
        case .dictionary: SettingsDictionaryPanel(navigation: navigation)
        case .shortcuts: SettingsShortcutsPanel(navigation: navigation)
        case .aiProviders, .aiExplanation, .aiConversation:
            AISettingsPanel(navigation: navigation, page: page)
        case .advanced: SettingsAdvancedPanel(navigation: navigation)
        case .about: SettingsAboutPanel(navigation: navigation, checkForUpdates: checkForUpdates)
        }
    }
}
