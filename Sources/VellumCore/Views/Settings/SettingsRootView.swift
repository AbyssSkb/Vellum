import SwiftUI

public struct SettingsRootView: View {
    @AppStorage(AppPreferenceKeys.appLanguage) private var appLanguage = AppUILanguage.systemDefault().rawValue
    @ObservedObject private var navigation: SettingsNavigation

    public init(navigation: SettingsNavigation = SettingsNavigation()) {
        self.navigation = navigation
    }

    public var body: some View {
        HStack(spacing: 0) {
            settingsSidebar

            VellumDivider(axis: .vertical)

            Group {
                switch navigation.page {
                case .general:
                    GeneralSettingsView(page: .general)
                case .reading:
                    GeneralSettingsView(page: .reading)
                case .dictionary:
                    GeneralSettingsView(page: .dictionary)
                case .aiProviders:
                    AIProviderSettingsDetailView()
                case .aiExplanation:
                    AISettingsDetailView(page: .explanation)
                case .aiConversation:
                    AISettingsDetailView(page: .conversation)
                case .shortcuts:
                    ShortcutSettingsView()
                case .about:
                    AboutSettingsView()
                }
            }
            // The outgoing tree may still update while the next page registers the same row IDs.
            .environment(\.settingsContentPage, navigation.page)
            .id(navigation.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VellumColors.backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .foregroundStyle(VellumColors.foregroundColor)
        .tint(VellumColors.blueColor)
        .preferredColorScheme(.dark)
        .environment(\.appUILanguage, language)
        .environmentObject(navigation)
        .settingsKeyboardNavigation(navigation)
        .ignoresSafeArea()
    }

    private var language: AppUILanguage {
        AppUILanguage.saved(rawValue: appLanguage)
    }

    private var settingsSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                Text(language.text(.settings))
                    .font(.system(size: 16, weight: .medium))
            }
            .padding(.leading, 16)
            .padding(.top, 38)
            .padding(.bottom, 20)

            VStack(alignment: .leading, spacing: 21) {
                sidebarGroup(.readerSettingsGroup, [.general, .reading, .dictionary])
                sidebarGroup(.ai, [.aiProviders, .aiExplanation, .aiConversation])
                sidebarGroup(.referenceGroup, [.shortcuts, .about])
            }
            .padding(.horizontal, 8)
            Spacer(minLength: 12)
        }
        .frame(width: 176, alignment: .leading)
        .background(VellumColors.backgroundDeepColor)
        .ignoresSafeArea()
    }

    private func sidebarGroup(_ label: AppText, _ pages: [SettingsPage]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(language.text(label))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(VellumColors.mutedColor)
                .padding(.horizontal, 10)
                .padding(.bottom, 3)
                .accessibilityAddTraits(.isHeader)
            ForEach(pages) { page in
                SettingsSidebarRow(
                    section: page,
                    isSelected: navigation.page == page,
                    isFocused: navigation.isSidebarFocused && navigation.page == page
                ) {
                    navigation.selectPage(page)
                    navigation.focusSidebar()
                }
            }
        }
    }

}

struct SettingsPageBody<Header: View, Content: View>: View {
    @ViewBuilder let header: Header
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            header
                .modifier(SettingsColumn())
                .padding(.top, 25)
                .padding(.bottom, 18)
                .contentShape(Rectangle())
                .gesture(WindowDragGesture())
            SettingsHeaderDivider()
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 26) {
                    content
                }
                .modifier(SettingsColumn())
                .padding(.top, 21)
                .padding(.bottom, 32)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(VellumColors.backgroundColor)
    }
}

private struct SettingsHeaderDivider: View {
    @EnvironmentObject private var navigation: SettingsNavigation

    var body: some View {
        VellumDivider(axis: .horizontal)
            .overlay {
                if navigation.level == .reading {
                    Capsule().fill(VellumColors.blueColor)
                        .frame(width: 22, height: 2)
                        .modifier(SettingsColumn())
                }
            }
            .accessibilityHidden(true)
    }
}

private struct SettingsColumn: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 25)
            .frame(maxWidth: .infinity)
    }
}

struct SettingsHeader: View {
    let title: String
    let subtitle: String
    var systemImage: String? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(VellumColors.mutedColor)
                    .frame(width: 20, height: 24)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(VellumColors.foregroundColor)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(VellumColors.mutedColor)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsPanel<Content: View>: View {
    let title: String
    var systemImage: String? = nil
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .foregroundStyle(VellumColors.mutedColor)
                        .frame(width: 16)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(VellumColors.mutedColor)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

@available(*, deprecated, renamed: "SettingsRootView")
public typealias AISettingsView = SettingsRootView

public enum SettingsPage: String, CaseIterable, Identifiable {
    case general
    case reading
    case dictionary
    case aiProviders
    case aiExplanation
    case aiConversation
    case shortcuts
    case about

    public var id: String { rawValue }

    func title(language: AppUILanguage) -> String {
        switch self {
        case .general:
            return language.text(.general)
        case .reading:
            return language.text(.reading)
        case .dictionary:
            return language.text(.localDictionary)
        case .about:
            return language.text(.aboutAndUpdates)
        case .aiProviders:
            return language.text(.aiProviders)
        case .aiExplanation:
            return language.text(.aiExplanation)
        case .aiConversation:
            return language.text(.aiConversation)
        case .shortcuts:
            return language.text(.shortcuts)
        }
    }

    var systemImage: String {
        switch self {
        case .general:
            return "gearshape"
        case .reading:
            return "book"
        case .dictionary:
            return "character.book.closed"
        case .about:
            return "info.circle"
        case .aiProviders:
            return "building.2"
        case .aiExplanation:
            return "sparkles"
        case .aiConversation:
            return "bubble.left.and.bubble.right"
        case .shortcuts:
            return "keyboard"
        }
    }
}

private struct SettingsSidebarRow: View {
    @Environment(\.appUILanguage) private var language
    @EnvironmentObject private var navigation: SettingsNavigation
    let section: SettingsPage
    let isSelected: Bool
    let isFocused: Bool
    let action: () -> Void
    @State private var isHovered = false
    @FocusState private var hasKeyboardFocus: Bool

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: section.systemImage)
                    .font(.system(size: 13, weight: .regular))
                    .frame(width: 17)
                    .foregroundStyle(isSelected ? VellumColors.foregroundColor : VellumColors.mutedColor)

                Text(section.title(language: language))
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? VellumColors.foregroundColor : VellumColors.mutedColor)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 32)
            .background(
                isSelected ? VellumColors.selectionColor : (isHovered ? VellumColors.panelColor : .clear),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(alignment: .leading) {
                if isFocused {
                    Capsule().fill(VellumColors.blueColor)
                        .frame(width: 2, height: 14)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .focusable()
        .focused($hasKeyboardFocus)
        .focusEffectDisabled()
        .settingsSidebarItem(section, focused: $hasKeyboardFocus)
        .onChange(of: hasKeyboardFocus) { _, focused in
            if focused { navigation.didFocusSidebar(section) }
        }
        .onHover { isHovered = $0 }
    }
}
