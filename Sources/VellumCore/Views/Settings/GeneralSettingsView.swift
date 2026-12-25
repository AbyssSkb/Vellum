@preconcurrency import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct GeneralSettingsView: View {
    let page: SettingsPage
    @Environment(\.appUILanguage) private var language
    @AppStorage(AppPreferenceKeys.appLanguage) private var appLanguage = AppUILanguage.systemDefault().rawValue
    @AppStorage(AppPreferenceKeys.defaultPDFOpenMode) private var defaultPDFOpenMode = DefaultPDFOpenModePreference.currentTab.rawValue
    @AppStorage(AppPreferenceKeys.defaultHighlightColor) private var defaultHighlightColor = HighlightColor.yellow.rawValue
    @AppStorage(AppPreferenceKeys.doubleClickAction) private var doubleClickAction = AppPreferences.doubleClickAction().rawValue
    @AppStorage(AppPreferenceKeys.dictionaryPath) private var dictionaryPath = ""
    @AppStorage(AppPreferenceKeys.dictionaryPaths) private var dictionaryPathsJSON = ""
    @AppStorage(AppPreferenceKeys.dictionaryAutoPronunciationEnabled) private var dictionaryAutoPronunciation = true
    @AppStorage(AppPreferenceKeys.dictionaryPronunciationAccent) private var dictionaryPronunciationAccent = AIPronunciationAccentPreference.american.rawValue
    @AppStorage(AppPreferenceKeys.restorePreviousTabs) private var restorePreviousTabs = false
    @AppStorage(AppPreferenceKeys.openFileZoomBehavior) private var openFileZoomBehavior = OpenFileZoomPreference.fitWidth.rawValue
    @AppStorage(AppPreferenceKeys.logAIRequestContent) private var logAIRequestContent = false
    @State private var logNotification: ToastMessage?

    var body: some View {
        SettingsPageBody {
            SettingsHeader(title: page.title(language: language), subtitle: headerSubtitle, systemImage: page.systemImage)
        } content: {
            switch page {
            case .general:
                preferencesSection
                diagnosticsSection
            case .reading:
                readingSection
            case .dictionary:
                dictionarySection
            default:
                EmptyView()
            }
        }
        .toast(logNotification)
    }

    private var headerSubtitle: String {
        switch page {
        case .reading: return language.text(.readingHeaderSubtitle)
        case .dictionary: return language.text(.dictionaryHeaderSubtitle)
        default: return language.text(.generalHeaderSubtitle)
        }
    }

    private var preferencesSection: some View {
        SettingsPanel(title: language.text(.preferencesGroup)) {
            VStack(spacing: 0) {
                GeneralOptionRow(id: "app-language", title: language.text(.appLanguage)) {
                    LanguageSegmentedControl(selection: $appLanguage)
                }
                VellumDivider(axis: .horizontal)
                GeneralToggleRow(
                    id: "restore-previous-tabs",
                    title: language.text(.restorePreviousTabs),
                    subtitle: language.text(.restorePreviousTabsSubtitle),
                    isOn: $restorePreviousTabs
                )
            }
        }
    }

    @ViewBuilder
    private var readingSection: some View {
        SettingsPanel(title: language.text(.openingDocumentsGroup)) {
            VStack(spacing: 0) {
                GeneralOptionRow(id: "default-open-mode", title: language.text(.defaultOpenMode), subtitle: language.text(.defaultOpenModeSubtitle)) {
                    GeneralSegmentedControl(
                        selection: $defaultPDFOpenMode,
                        options: DefaultPDFOpenModePreference.allCases,
                        language: language
                    )
                }
                VellumDivider(axis: .horizontal)
                GeneralOptionRow(id: "open-file-zoom", title: language.text(.openFileZoom)) {
                    OpenFileZoomSegmentedControl(selection: $openFileZoomBehavior, language: language)
                }
            }
        }

        SettingsPanel(title: language.text(.selectionAndAnnotationGroup)) {
            VStack(spacing: 0) {
                GeneralOptionRow(id: "double-click-action", title: language.text(.doubleClickAction)) {
                    HStack(spacing: 4) {
                        ForEach(DoubleClickActionPreference.allCases) { option in
                            GeneralSegmentButton(
                                id: option.rawValue,
                                title: option.title(language: language),
                                systemImage: option.systemImage,
                                isSelected: doubleClickAction == option.rawValue
                            ) {
                                doubleClickAction = option.rawValue
                            }
                        }
                    }
                    .padding(3)
                    .background(VellumColors.backgroundDeepColor.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                VellumDivider(axis: .horizontal)
                GeneralOptionRow(id: "default-highlight", title: language.text(.defaultHighlight), subtitle: language.text(.defaultHighlightSubtitle)) {
                    HighlightColorPicker(selection: $defaultHighlightColor, language: language)
                }
            }
        }
    }

    @ViewBuilder
    private var dictionarySection: some View {
        let locations = dictionaryLocations
        SettingsPanel(title: language.text(.dictionaryFilesGroup)) {
            VStack(spacing: 0) {
                GeneralOptionRow(
                    id: "dictionary-file",
                    title: language.text(.dictionaryFile),
                    subtitle: locations.isEmpty ? language.text(.dictionaryNotAdded) : language.text(.dictionaryFileSubtitle)
                ) {
                    Button(action: chooseDictionaryFile) {
                        Label(language.text(.dictionaryAdd), systemImage: "folder.badge.plus")
                    }
                    .buttonStyle(GeneralActionButtonStyle())
                    .settingsControl("choose-dictionary", action: chooseDictionaryFile)
                }

                ForEach(Array(locations.enumerated()), id: \.element) { index, location in
                    VellumDivider(axis: .horizontal)
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(location.deletingPathExtension().lastPathComponent)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(VellumColors.foregroundColor)
                                .lineLimit(1)
                            Text((location.path as NSString).abbreviatingWithTildeInPath)
                                .font(.system(size: 12))
                                .foregroundStyle(VellumColors.mutedColor)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help((location.path as NSString).abbreviatingWithTildeInPath)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        HStack(spacing: 0) {
                            dictionaryAction("arrow.up", .dictionaryMoveUp, id: "dictionary-up-\(location.path)", enabled: index > 0) {
                                moveDictionary(location, by: -1)
                            }
                            dictionaryAction("arrow.down", .dictionaryMoveDown, id: "dictionary-down-\(location.path)", enabled: index + 1 < locations.count) {
                                moveDictionary(location, by: 1)
                            }
                            dictionaryAction("key", .dictionaryPasscode, id: "dictionary-passcode-\(location.path)") {
                                setDictionaryPasscode(location)
                            }
                            dictionaryAction("trash", .dictionaryRemove, id: "dictionary-remove-\(location.path)") {
                                removeDictionary(location)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .settingsRow("dictionary-\(location.path)")
                }
            }
        }

        SettingsPanel(title: language.text(.pronunciationGroup)) {
            VStack(spacing: 0) {
                GeneralToggleRow(
                    id: "dictionary-auto-pronunciation",
                    title: language.text(.dictionaryAutoPronunciation),
                    subtitle: language.text(.dictionaryAutoPronunciationSubtitle),
                    isOn: $dictionaryAutoPronunciation
                )
                VellumDivider(axis: .horizontal)

                GeneralOptionRow(
                    id: "dictionary-pronunciation-accent",
                    title: language.text(.dictionaryPronunciationAccent)
                ) {
                    HStack(spacing: 4) {
                        ForEach(AIPronunciationAccentPreference.allCases) { option in
                            GeneralSegmentButton(
                                id: option.rawValue,
                                title: option.title(language: language),
                                systemImage: option.systemImage,
                                isSelected: dictionaryPronunciationAccent == option.rawValue
                            ) {
                                dictionaryPronunciationAccent = option.rawValue
                            }
                        }
                    }
                    .padding(3)
                    .background(VellumColors.backgroundDeepColor.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
            }
        }
    }

    private var dictionaryLocations: [URL] {
        AppPreferences.dictionaryLocations(pathsJSON: dictionaryPathsJSON, legacyPath: dictionaryPath)
    }

    private func dictionaryAction(_ symbol: String, _ title: AppText, id: String, enabled: Bool = true,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).accessibilityLabel(language.text(title)) }
            .buttonStyle(DictionaryActionButtonStyle())
            .help(language.text(title))
            .settingsControl(id, action: { if enabled { action() } })
            .disabled(!enabled)
            .opacity(enabled ? 1 : 0.4)
    }

    private func saveDictionaries(_ locations: [URL]) {
        dictionaryPathsJSON = AppPreferences.dictionaryPathsJSON(locations)
        DictionaryPopoverView.reusable = nil
    }

    private func moveDictionary(_ location: URL, by offset: Int) {
        var locations = dictionaryLocations
        guard let index = locations.firstIndex(of: location), locations.indices.contains(index + offset) else { return }
        locations.swapAt(index, index + offset)
        saveDictionaries(locations)
    }

    private func removeDictionary(_ location: URL) {
        saveDictionaries(dictionaryLocations.filter { $0 != location })
        Task { await DictionaryStore.shared.forgetDictionary(at: location) }
    }

    private func chooseDictionaryFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mdx") ?? .data]
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.title = language.text(.dictionaryFile)
        panel.begin { response in
            guard response == .OK else { return }
            Task { @MainActor in
                await Self.addDictionaries(panel.urls, to: dictionaryLocations, save: saveDictionaries) { url in
                    await DictionaryStore.shared.discardCachedArchive(at: url)
                }
            }
        }
    }

    static func addDictionaries(_ selection: [URL], to locations: [URL], save: ([URL]) -> Void,
                                refresh: @MainActor (URL) async -> Void) async {
        var updated = locations
        var cached: [URL] = []
        for url in selection.lazy.map(\.standardizedFileURL) {
            if updated.contains(url) {
                cached.append(url)
            } else {
                updated.append(url)
            }
        }
        // Commit additions before cache work can suspend and let the user edit the list.
        if updated.count != locations.count { save(updated) }
        for url in cached { await refresh(url) }
        if !cached.isEmpty { DictionaryPopoverView.reusable = nil }
    }

    private func setDictionaryPasscode(_ location: URL) {
        let alert = NSAlert()
        alert.messageText = language.text(.dictionaryPasscode)
        alert.informativeText = language.text(.dictionaryPasscodeSubtitle)
        alert.addButton(withTitle: language.text(.dictionaryPasscodeApply))
        alert.addButton(withTitle: language.text(.cancel))
        let userID = NSTextField()
        userID.placeholderString = language.text(.dictionaryPasscodeUserID)
        userID.setAccessibilityLabel(language.text(.dictionaryPasscodeUserID))
        let registrationCode = NSSecureTextField()
        registrationCode.placeholderString = language.text(.dictionaryPasscodeCode)
        registrationCode.setAccessibilityLabel(language.text(.dictionaryPasscodeCode))
        let fields = NSStackView(views: [userID, registrationCode])
        fields.orientation = .vertical
        fields.alignment = .leading
        fields.spacing = 8
        fields.frame = NSRect(x: 0, y: 0, width: 320, height: 54)
        userID.widthAnchor.constraint(equalToConstant: 320).isActive = true
        registrationCode.widthAnchor.constraint(equalToConstant: 320).isActive = true
        alert.accessoryView = fields
        alert.window.appearance = NSAppearance(named: .darkAqua)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let id = userID.stringValue
        let code = registrationCode.stringValue
        registrationCode.stringValue = ""
        Task { @MainActor in
            do {
                try await DictionaryStore.shared.setPasscode(registrationCode: code, userID: id, at: location)
                DictionaryPopoverView.reusable = nil
                logNotification = ToastMessage(language.text(.dictionaryPasscodeSet), kind: .success)
            } catch {
                logNotification = ToastMessage(language.text(.dictionaryPasscodeInvalid), kind: .error)
            }
        }
    }

    private var diagnosticsSection: some View {
        SettingsPanel(title: language.text(.troubleshootingGroup)) {
            VStack(spacing: 0) {
                GeneralToggleRow(
                    id: "log-ai-request-content",
                    title: language.text(.logAIRequestContent),
                    subtitle: language.text(.logAIRequestContentSubtitle),
                    isOn: $logAIRequestContent
                )
                VellumDivider(axis: .horizontal)
                GeneralOptionRow(id: "ai-request-logs", title: language.text(.aiRequestLogs), subtitle: language.text(.aiRequestLogsSubtitle)) {
                    HStack(spacing: 8) {
                        Button(action: openAIRequestLog) {
                            Label(language.text(.openLog), systemImage: "doc.text.magnifyingglass")
                        }
                        .buttonStyle(GeneralActionButtonStyle())
                        .settingsControl("open-log", action: openAIRequestLog)

                        Button(action: clearAIRequestLog) {
                            Label(language.text(.clearLog), systemImage: "trash")
                        }
                        .buttonStyle(GeneralActionButtonStyle())
                        .settingsControl("clear-log", action: clearAIRequestLog)
                    }
                }
            }
        }
    }

    private func openAIRequestLog() {
        do {
            try AIRequestLogger.shared.openLog()
            logNotification = ToastMessage(language.text(.aiLogsOpened), kind: .success)
        } catch {
            logNotification = ToastMessage(language.text(.aiLogsFailed(error.localizedDescription)), kind: .error)
        }
    }

    private func clearAIRequestLog() {
        do {
            try AIRequestLogger.shared.clearLog()
            logNotification = ToastMessage(language.text(.aiLogsCleared), kind: .success)
        } catch {
            logNotification = ToastMessage(language.text(.aiLogsFailed(error.localizedDescription)), kind: .error)
        }
    }
}

private struct DictionaryActionButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12))
            .foregroundStyle(isHovered ? VellumColors.foregroundColor : VellumColors.mutedColor)
            .frame(width: 30, height: 32)
            .background(
                configuration.isPressed ? VellumColors.selectionColor.opacity(0.72) : (isHovered ? VellumColors.panelColor : .clear),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}

private struct SettingsRowLabel: View {
    let title: String
    let subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(VellumColors.foregroundColor)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(VellumColors.mutedColor)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GeneralToggleRow: View {
    let id: String
    let title: String
    let subtitle: String
    @Binding var isOn: Bool
    @State private var isHovered = false

    var body: some View {
        Button {
            isOn.toggle()
        } label: {
            HStack(spacing: 12) {
                SettingsRowLabel(title: title, subtitle: subtitle)
                    .multilineTextAlignment(.leading)

                TogglePill(isOn: isOn)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 58)
            .background(isHovered ? VellumColors.panelColor : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .settingsControl(id, action: { isOn.toggle() })
        .settingsRow(id)
        .onHover { isHovered = $0 }
    }
}

struct GeneralOptionRow<Content: View>: View {
    let id: String
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content

    var body: some View {
        SettingsOptionBand {
            SettingsRowLabel(title: title, subtitle: subtitle)

            content
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.vertical, subtitle == nil ? 8 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsRow(id)
    }
}

// Keep the same control subtree when wrapping so resizing never interrupts focus.
struct SettingsOptionBand: Layout {
    let expandingField: Bool
    private let gap: CGFloat = 16

    init(expandingField: Bool = false) {
        self.expandingField = expandingField
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (label: CGSize, control: CGSize, inline: Bool) {
        if expandingField {
            let label = subviews[0].sizeThatFits(.init(width: width, height: nil))
            let remaining = width - label.width - gap
            let inline = remaining >= 200
            let field = subviews[1].sizeThatFits(.init(width: inline ? remaining : width, height: nil))
            return (label, field, inline)
        }
        let control = subviews[1].sizeThatFits(.unspecified)
        let idealLabel = subviews[0].sizeThatFits(.unspecified)
        let remaining = width - control.width - gap
        // Short descriptions may fit in less space; longer ones need a readable measure.
        let inline = remaining >= min(166, idealLabel.width)
        let label = subviews[0].sizeThatFits(.init(width: inline ? remaining : width, height: nil))
        return (label, control, inline)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
            ?? (subviews[0].sizeThatFits(.unspecified).width + gap + subviews[1].sizeThatFits(.unspecified).width)
        let band = arrange(width: width, subviews: subviews)
        return CGSize(width: width, height: band.inline ? max(band.label.height, band.control.height) : band.label.height + 8 + band.control.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let band = arrange(width: bounds.width, subviews: subviews)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: band.inline ? bounds.midY - band.label.height / 2 : bounds.minY),
                          proposal: ProposedViewSize(band.label))
        subviews[1].place(at: CGPoint(x: band.inline ? bounds.maxX - band.control.width : bounds.minX,
                                      y: band.inline ? bounds.midY - band.control.height / 2 : bounds.minY + band.label.height + 8),
                          proposal: ProposedViewSize(band.control))
    }
}

private struct GeneralSegmentedControl: View {
    @Binding var selection: String
    let options: [DefaultPDFOpenModePreference]
    let language: AppUILanguage

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options) { option in
                GeneralSegmentButton(
                    id: option.rawValue,
                    title: option.title(language: language),
                    systemImage: option.systemImage,
                    isSelected: selection == option.rawValue
                ) {
                    selection = option.rawValue
                }
            }
        }
        .padding(3)
        .background(VellumColors.backgroundDeepColor.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct OpenFileZoomSegmentedControl: View {
    @Binding var selection: String
    let language: AppUILanguage

    var body: some View {
        HStack(spacing: 4) {
            ForEach(OpenFileZoomPreference.allCases) { option in
                GeneralSegmentButton(
                    id: option.rawValue,
                    title: option.title(language: language),
                    systemImage: option.systemImage,
                    isSelected: selection == option.rawValue
                ) {
                    selection = option.rawValue
                }
            }
        }
        .padding(3)
        .background(VellumColors.backgroundDeepColor.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct LanguageSegmentedControl: View {
    @Binding var selection: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppUILanguage.allCases) { language in
                GeneralSegmentButton(
                    id: language.rawValue,
                    title: language.displayName,
                    systemImage: language.systemImage,
                    isSelected: selection == language.rawValue
                ) {
                    selection = language.rawValue
                }
            }
        }
        .labelStyle(.titleOnly)
        .padding(3)
        .background(VellumColors.backgroundDeepColor.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

struct GeneralSegmentButton: View {
    let id: String
    let title: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? VellumColors.foregroundColor : VellumColors.mutedColor)
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(background, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .settingsControl(id, isSelected: isSelected, action: action)
        .onHover { isHovered = $0 }
    }

    private var background: Color {
        if isSelected {
            return VellumColors.panelElevatedColor
        }
        return isHovered ? VellumColors.panelColor : .clear
    }
}

private struct HighlightColorPicker: View {
    @Binding var selection: String
    let language: AppUILanguage

    var body: some View {
        HStack(spacing: 7) {
            ForEach(HighlightColor.allCases) { color in
                HighlightColorButton(
                    color: color,
                    isSelected: selection == color.rawValue,
                    language: language
                ) {
                    selection = color.rawValue
                    NotificationCenter.default.post(
                        name: VellumAppNotification.highlightColorPreferenceChanged,
                        object: nil,
                        userInfo: ["color": color.rawValue]
                    )
                }
            }
        }
        .padding(.horizontal, 7)
        .frame(height: 34)
        .background(VellumColors.backgroundDeepColor.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

private struct HighlightColorButton: View {
    let color: HighlightColor
    let isSelected: Bool
    let language: AppUILanguage
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Circle()
                .fill(color.swatchColor)
                .frame(width: 18, height: 18)
                .overlay {
                    Circle()
                        .stroke(VellumColors.backgroundDeepColor.opacity(0.55), lineWidth: 1)
                }
                .padding(5)
                .background(
                    isSelected || isHovered ? VellumColors.selectionColor.opacity(isSelected ? 0.78 : 0.45) : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(isSelected ? VellumColors.foregroundColor.opacity(0.65) : .clear, lineWidth: 1)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .settingsControl(color.rawValue, isSelected: isSelected, action: action)
        .help(color.helpText(language: language))
        .onHover { isHovered = $0 }
    }
}

private struct TogglePill: View {
    let isOn: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(isOn ? VellumColors.blueColor : VellumColors.panelElevatedColor)
            .frame(width: 34, height: 20)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(isOn ? VellumColors.foregroundColor : VellumColors.mutedColor)
                    .frame(width: 14, height: 14)
                    .padding(3)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(isOn ? VellumColors.blueColor.opacity(0.65) : VellumColors.borderColor.opacity(0.7), lineWidth: 1)
            }
    }
}

struct GeneralActionButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .regular))
            .foregroundStyle(VellumColors.foregroundColor)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(
                configuration.isPressed
                ? VellumColors.selectionColor.opacity(0.72)
                : (isHovered ? VellumColors.panelColor : VellumColors.panelColor.opacity(0.35)),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(VellumColors.borderColor.opacity(isHovered ? 0.8 : 0.4), lineWidth: 1)
            }
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
    }
}
