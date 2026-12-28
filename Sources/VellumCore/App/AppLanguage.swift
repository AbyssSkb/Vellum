import Foundation
import SwiftUI

public enum AppUILanguage: String, CaseIterable, Identifiable, Sendable {
    case english = "en"
    case chinese = "zh-Hans"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .english:
            return "English"
        case .chinese:
            return "中文"
        }
    }

    public var systemImage: String {
        switch self {
        case .english:
            return "textformat.abc"
        case .chinese:
            return "character.book.closed"
        }
    }

    public static func saved(in defaults: UserDefaults = .standard) -> AppUILanguage {
        if let rawValue = defaults.string(forKey: AppPreferenceKeys.appLanguage),
           let language = AppUILanguage(rawValue: rawValue) {
            return language
        }
        return systemDefault()
    }

    public static func saved(rawValue: String) -> AppUILanguage {
        AppUILanguage(rawValue: rawValue) ?? systemDefault()
    }

    public static func systemDefault(preferredLanguages: [String] = Locale.preferredLanguages) -> AppUILanguage {
        let firstLanguage = preferredLanguages.first?.lowercased() ?? ""
        return firstLanguage.hasPrefix("zh") ? .chinese : .english
    }

    public func text(_ key: AppText) -> String {
        key.localized(in: self)
    }

    func paletteName(_ key: SettingsTheme.Key) -> String {
        switch key {
        case .background: self == .english ? "Background" : "背景"
        case .backgroundDeep: self == .english ? "Sidebar" : "侧栏"
        case .panel: self == .english ? "Reading canvas" : "阅读画布"
        case .panelElevated: self == .english ? "Controls" : "控件"
        case .selection: self == .english ? "Selection" : "选中区域"
        case .border: self == .english ? "Borders" : "边框"
        case .foreground: self == .english ? "Text" : "正文"
        case .muted: self == .english ? "Secondary text" : "辅助文字"
        case .blue: self == .english ? "Accent" : "强调色"
        }
    }

    func description(of variable: AIPromptVariableDescription) -> String {
        switch variable {
        case .targetLanguage: self == .english ? "Output language set in Settings." : "设置的输出语言。"
        case .selectedText: self == .english ? "The exact selected text." : "选中的原文。"
        case .fileName: self == .english ? "Current PDF file name." : "当前 PDF 文件名。"
        case .directoryName: self == .english ? "Parent folder name, if available." : "所在文件夹名称（如有）。"
        case .outlineTitle: self == .english ? "Nearest outline title, if available." : "最近的大纲标题（如有）。"
        case .pageNumbers: self == .english ? "Pages covered by the selection." : "选区涉及的页码。"
        case .previousParagraph: self == .english ? "Paragraph before the selection." : "选区前一段。"
        case .currentParagraph: self == .english ? "Paragraph containing the selection." : "选区所在段落。"
        case .nextParagraph: self == .english ? "Paragraph after the selection." : "选区后一段。"
        case .nearbyText: self == .english ? "Nearby text used to resolve ambiguity." : "用于消除歧义的附近文本。"
        case .anchoredContext: self == .english
            ? "Surrounding text with the selection marked as <selected>...</selected>, if available."
            : "选区上下文；如可用，以 <selected>...</selected> 标记选中的位置。"
        }
    }
}

public enum AppText {
    case aboutVellum
    case aboutAndUpdates
    case currentReleaseNotes
    case localReleaseNotesUnavailable
    case providerAndModelGroup
    case developmentBuild
    case readingHeaderSubtitle
    case dictionaryHeaderSubtitle
    case aiInvalidBaseURL
    case aiMissingModel
    case aiMissingAPIKey
    case aiMissingCodexExecutable
    case aiNoSelection
    case aiNoHighlightedText
    case aiEmptyResponse
    case aiResponseTruncated
    case aiStreamEndedPrematurely
    case aiExplanationFailed
    case aiConversationFailed
    case aiSavedExplanation
    case aiConnectionFailed(String)
    case aiRequestFailed(status: Int?, message: String?, details: String?)
    case aiEndpointNoModels
    case aiEndpointModels(Int)
    case aiModelResponded
    case aiModelEmptyResponse
    case aiCodexNoHTTPRequest
    case codexAvailableNoModels
    case codexAvailableModels(Int)
    case codexResponded
    case codexMissingThreadID
    case codexRequestTimedOut
    case codexRequestIncomplete
    case codexNotExecutable(String)
    case codexStartFailed(String)
    case codexConnectionClosed
    case codexInvalidCompletionStatus
    case outlinePage(Int)
    case outlinePageCount(Int)
    case sidebarOpen
    case sidebarClosed
    case manualUpdateInstallDetail
    case annotationSaveFailed(String)
    case annotationSaveConflict
    case annotationConflictCopy(String)
    case annotationSaveUnreadable
    case annotationSaveWriteFailed
    case annotationSaveRetry
    case annotationSaveCopy
    case annotationSaveCopyFailed
    case aiChatAssistant
    case aiChatContext
    case aiChatPlaceholder
    case aiChatSend
    case aiChatThinking
    case aiChatUser
    case aiConversation
    case aiConversationHistory
    case aiExplanation
    case aiExplanationHistory
    case aiExplanationLoadingRequesting
    case aiExplanationLoadingStage
    case aiExplanationPronunciation
    case aiExplanationPronunciationAccent
    case aiExplanationAutoPronunciation
    case aiExplanationAutoPronunciationSubtitle
    case aiHeaderSubtitle
    case aiLogsCleared
    case aiLogsFailed(String)
    case aiRequestLogs
    case aiRequestLogsSubtitle
    case logAIRequestContent
    case logAIRequestContentSubtitle
    case aiProviders
    case aiProviderSummary(String)
    case aiEditorRetry
    case aiConnectionGroup
    case aiChecksGroup
    case aiCheckPassed
    case aiCheckFailed
    case aiEdit
    case aiKeyHint
    case aiUseDefault
    case aiBrowseModels
    case aiAddressHint
    case aiKeyOrigin(String)
    case aiEditModelID
    case aiPickerHint
    case aiCopyModelHint
    case aiCopyModelID
    case aiModelCopied(String)
    case aiOfflineSample
    case aiPromptReload
    case aiPromptReloadConfirmation
    case aiPromptTitle
    case aiPromptPreview
    case aiPromptResetConfirmation
    case apiKey
    case appLanguage
    case settingEnabled
    case settingDisabled
    case settingCustomProvider
    case settingProviderUsage
    case settingAccentUsage
    case settingRequiresCodex
    case settingInvalidValue(String)
    case settingNeedsLanguage
    case americanEnglish
    case askingTarget(String)
    case automaticallyCheck
    case automaticallyCheckSubtitle
    case baseURL
    case britishEnglish
    case cancel
    case checkNow
    case checkForUpdatesMenu
    case checkingForUpdates
    case checkingCodex
    case checkingEndpoint
    case chooseFile
    case clearLog
    case closeTab
    case closeTabNamed(String)
    case codex
    case command
    case connectedNoModels
    case contents
    case contentsWidth
    case contentsWidthHint
    case resetContentsWidth
    case currentModel
    case currentTab
    case currentVersion
    case defaultHighlight
    case defaultHighlightSubtitle
    case configFiles
    case configFileHint
    case promptFiles
    case configEdit
    case configEditor
    case configTerminal
    case configTheme
    case configEditTheme
    case configSystem
    case configDefault
    case configThemeHint
    case configEditorHint
    case configMapHint
    case configMappings
    case mappingHint
    case mappingKey
    case mappingAction
    case mappingChooseAction
    case mappingAdd
    case mappingReplace
    case mappingRemove(String)
    case mappingDisable
    case mappingPrefix
    case mappingOpen
    case mappingScrollDown
    case mappingScrollUp
    case mappingScrollLeft
    case mappingScrollRight
    case mappingLargeDown
    case mappingLargeUp
    case mappingExtraLargeDown
    case mappingExtraLargeUp
    case mappingPageDown
    case mappingPageUp
    case mappingFirstPage
    case mappingLastPage
    case mappingNextMatch
    case mappingPreviousMatch
    case mappingZoomIn
    case mappingZoomOut
    case mappingNextHighlight
    case mappingPreviousHighlight
    case mappingNextWord
    case mappingWordEnd
    case mappingLineStart
    case mappingLineEnd
    case mappingDictionary
    case shortcutOpenSettings
    case shortcutSearchSettings
    case shortcutFocusControls
    case shortcutSelectResult
    case shortcutOpenResult
    case shortcutDismissSearch
    case shortcutHoldTab
    case shortcutReleaseTab
    case configInvalidMap
    case configInvalidTheme
    case configReadOnlyTheme
    case configMissingTheme(String)
    case configLastValid
    case configOpenTextEdit
    case themeUnknownColor(String)
    case themeExpectedColor(String)
    case externalEditorUnreadable
    case externalEditorMissing(String)
    case externalEditorMissingNeovim
    case externalEditorLaunchFailed(String, String)
    case promptFileHint
    case promptFileInvalid
    case promptFileRemoved
    case promptFileConflict
    case readingNotes
    case editReadingNotes
    case editHighlightNote
    case noReadingNotes
    case noteOpenFailed(String)
    case noteReadFailed
    case selectOneHighlight
    case highlightNoteConflict
    case annotationUndoConflict
    case highlightDraftDiffers
    case openNoteDraft
    case configConflict
    case configRemoved
    case configFileError(String)
    case configLineError(Int, String)
    case configUnknownKey
    case configDuplicate(String)
    case configExpected(String, String)
    case configReload
    case configReloaded
    case configReveal
    case configRevealFailed
    case configExternal
    case configHighlightNotSaved
    case defaultOpenMode
    case defaultOpenModeSubtitle
    case defaultStatus
    case diagnostics
    case diagnosticsModels
    case diagnosticsRequest
    case localDictionary
    case dictionaryTitle
    case dictionaryFile
    case dictionaryFileSubtitle
    case dictionaryAdd
    case dictionaryNotAdded
    case dictionaryMoveUp
    case dictionaryMoveDown
    case dictionaryRemove
    case dictionaryPasscode
    case dictionaryPasscodeSubtitle
    case dictionaryPasscodeUserID
    case dictionaryPasscodeCode
    case dictionaryPasscodeApply
    case dictionaryPasscodeSet
    case dictionaryPasscodeRequired
    case dictionaryPasscodeInvalid
    case dictionaryAutoPronunciation
    case dictionaryAutoPronunciationSubtitle
    case dictionaryPronunciationAccent
    case dictionaryLoading
    case dictionaryNoSelection
    case dictionaryNotFound(String)
    case dictionaryUnavailable
    case dictionaryFileUnavailable
    case dictionaryUnsupportedFormat
    case dictionaryDamaged
    case dictionaryFailed(String)
    case dictionaryAudioUnavailable
    case dictionaryBack
    case dictionaryClose
    case doubleClickAction
    case doubleClickNone
    case doubleClickTranslate
    case doubleClickTranslateSubtitle
    case downloadAndInstall
    case downloadedBytes(String)
    case downloadingVersion(String)
    case updateAndRestart
    case extractingUpdate
    case endpoint
    case executable
    case fetchModels
    case fetching
    case fetchingModels
    case fetchingModelsFrom(String)
    case filesAndTabs
    case fitPage
    case fitWidth
    case general
    case generalHeaderSubtitle
    case highlightsAndAI
    case installingVersion(String)
    case installingDetail
    case jumpBackwardForward
    case language
    case later
    case loading
    case loadingModels
    case model
    case modelOverride
    case modelsLoaded(Int)
    case modelOverrideHint
    case reasoningDepth
    case reasoningEffortValue(String)
    case reasoningEffortUnsupported(String)
    case navigate
    case newTabs
    case nextTab
    case noContents
    case noDocument
    case noMatchingAIConversations
    case noMatchingAIExplanations
    case noAIConversationsInFile
    case noAIExplanationsInFile
    case noMatchingTabs
    case notChecked
    case notSet
    case openFileZoom
    case openGitHub
    case openDiskImage
    case openLog
    case openMenu
    case openPDF
    case quickOpenPDF
    case searchPDFFiles
    case noMatchingPDFFiles
    case loadingPDFFiles
    case pdfIndexUnavailable
    case pdfSearchFailed(String)
    case fzfRequired
    case pdfFolderAccessUnavailable
    case openReleases
    case pageOverview
    case pageOverviewPosition(Int, Int)
    case preparingDownload
    case previousTab
    case profile
    case prompt
    case provider
    case promptReset
    case promptTargetLanguage
    case promptTemplate
    case promptVariables
    case promptVariablesHint
    case quitVellum
    case reading
    case releaseNotesFallback
    case restorePreviousTabs
    case restorePreviousTabsSubtitle
    case search
    case searchAIConversations
    case searchAIExplanations
    case searchNoMatch
    case searchOpenTabs
    case wordJump
    case wordJumpTypeHint
    case wordJumpNoText
    case wordJumpNoMatch
    case linkJump
    case linkJumpTypeHint
    case linkJumpNoLinks
    case linkJumpNoMatch
    case linkPreview
    case linkPreviewNoLinks
    case pagePreviewUnavailable
    case figurePreview(String)
    case tablePreview(String)
    case algorithmPreview(String)
    case equationPreview(String)
    case sectionPreview(String)
    case referenceUnavailable
    case referencePage(Int)
    case highlights
    case searchHighlights
    case filterHighlightColor
    case allHighlightColors
    case highlightNote
    case exportHighlights
    case highlightsExported(Int)
    case highlightExportFailed(String)
    case highlightExportRestricted
    case selectInnerWord
    case selectInnerParagraph
    case previousParagraph
    case nextParagraph
    case pickerCommands
    case pickerMove
    case pickerConfirm
    case pickerCancel
    case pickerColor
    case undoAnnotation
    case redoAnnotation
    case noMatchingHighlights
    case noHighlightsInFile
    case noTextToHighlight
    case noHighlightableText
    case noHighlightsInSelection
    case noTextToCopy
    case noTextToSearch
    case noPreviousTextSelection
    case textCopied
    case textCopyFailed
    case noSearchQuery
    case noSearchMatch
    case searchMatchUnavailable
    case pronunciationUnavailable
    case noEarlierReadingPosition
    case noLaterReadingPosition
    case pageNumberOutOfRange(Int)
    case noClosedTabs
    case fileMissing
    case filePermissionDenied
    case fileUnparseable
    case fileCannotRead
    case fileOpenFailed(name: String, reason: String)
    case fileReloadFailed(name: String, reason: String)
    case fileRestoreFailed(name: String, reason: String)
    case fileBatchOpenFailed(opened: Int, failed: Int)
    case fileSessionRestoreFailed(restored: Int, failed: Int)
    case viewDetails
    case errorDetails
    case fileFailureReport
    case fileFailureDetails
    case closeFileFailureDetails
    case aiLogOpenRejected
    case highlightWithoutText
    case selected
    case selectHighlightColorHint
    case settings
    case settingsMenu
    case settingsSearch
    case settingsClearSearch
    case settingsAppearance
    case settingsAssistant
    case settingsAdvanced
    case appearanceHeaderSubtitle
    case advancedHeaderSubtitle
    case interfaceGroup
    case startupGroup
    case openDocumentGroup
    case interactionGroup
    case openFileZoomSubtitle
    case themeChoiceHint
    case themeCustom
    case themeColors
    case themeReset
    case themeResetConfirmation
    case editingGroup
    case aiProviderTab
    case aiExplanationTab
    case aiConversationTab
    case settingsApply
    case settingsClearConfirm
    case settingsRemoveConfirm
    case settingsEmptyLog
    case settingsOpenExternal
    case settingsNoResults
    case shortcuts
    case shortcutsHeaderSubtitle
    case speakAmericanPronunciation
    case speakBritishPronunciation
    case testCodex
    case testEndpoint
    case testModel
    case testing
    case textSelection
    case toggleContents
    case toggleContentsSidebar
    case toggleContentsHint
    case uiLanguage
    case untitled
    case unableToCheckUpdates
    case unableToCheckUpdatesDetail
    case unableToDownloadUpdate
    case unableToDownloadUpdateDetail(String)
    case unableToInstallUpdate
    case unableToInstallUpdateDetail(String)
    case updateAvailableTitle(String)
    case updateAvailableInstallDetail(current: String)
    case updateAvailableGitHubDetail(current: String)
    case updateReadyTitle(String)
    case updateReadyInstallDetail(current: String)
    case restartAndUpdate
    case closeUpdate
    case retryUpdate
    case updateError
    case updateDetails
    case updateErrorCode(domain: String, code: Int)
    case updateNewVersion
    case updateWindowTitle
    case updates
    case useCodexDefault
    case useDefaultProfile
    case upToDate
    case upToDateDetail(current: String, latest: String)
    case validation
    case view
    case whatsNew
    case yellowHighlight
    case greenHighlight
    case cyanHighlight
    case purpleHighlight
    case pinkHighlight
}

public extension AppText {
    func localized(in language: AppUILanguage) -> String {
        switch language {
        case .english:
            return english
        case .chinese:
            return chinese
        }
    }

    private var english: String {
        switch self {
        case .aiInvalidBaseURL: return "Enter an HTTPS service URL, or an HTTP loopback URL for a server on this Mac."
        case .aiMissingModel: return "No AI model name is configured."
        case .aiMissingAPIKey: return "No AI API key is configured."
        case .aiMissingCodexExecutable: return "No Codex executable path is configured."
        case .aiNoSelection: return "No text is selected."
        case .aiNoHighlightedText: return "No highlights in the selection."
        case .aiEmptyResponse: return "AI returned no usable explanation."
        case .aiResponseTruncated: return "The server truncated the AI response. The content may be incomplete."
        case .aiStreamEndedPrematurely: return "The AI response stream ended early. The content may be incomplete."
        case .aiExplanationFailed: return "Explanation failed"
        case .aiConversationFailed: return "Conversation failed"
        case .aiSavedExplanation: return "Saved explanation"
        case .aiConnectionFailed(let message): return "AI connection failed: \(message)"
        case .aiRequestFailed(let status, let message, let details):
            let prefix = status.map { "AI request failed, HTTP \($0)" } ?? "AI request failed"
            guard let message else { return "\(prefix)." }
            return "\(prefix): \(message)" + (details.map { " (\($0))" } ?? "")
        case .aiEndpointNoModels: return "Endpoint responded. No models returned."
        case .aiEndpointModels(let count): return "Endpoint responded. \(count) models available."
        case .aiModelResponded: return "Model responded"
        case .aiModelEmptyResponse: return "Model responded, but returned empty text."
        case .aiCodexNoHTTPRequest: return "The local Codex provider does not use HTTP requests."
        case .codexAvailableNoModels: return "Codex App Server is available. No models returned."
        case .codexAvailableModels(let count): return "Codex App Server available. \(count) models available."
        case .codexResponded: return "Codex responded"
        case .codexMissingThreadID: return "Codex App Server did not return a thread ID."
        case .codexRequestTimedOut: return "Codex App Server request timed out."
        case .codexRequestIncomplete: return "Codex App Server request did not complete."
        case .codexNotExecutable(let path): return "Codex App Server is not executable: \(path)"
        case .codexStartFailed(let message): return "Codex App Server failed to start: \(message)"
        case .codexConnectionClosed: return "Codex App Server connection closed."
        case .codexInvalidCompletionStatus: return "Codex App Server returned an invalid completion status."
        case .outlinePage(let number): return "Page \(number)"
        case .outlinePageCount(let count): return count == 1 ? "1 page" : "\(count) pages"
        case .sidebarOpen: return "Open"
        case .sidebarClosed: return "Closed"
        case .manualUpdateInstallDetail: return "The update was downloaded, but Vellum could not replace the installed app. Open the disk image and install it manually."
        case .annotationSaveFailed(let name): return "Unable to save annotations in \(name)"
        case .annotationSaveConflict: return "The PDF changed on disk. Save a copy to preserve your annotations without overwriting the changed file."
        case .annotationConflictCopy(let path): return "The PDF changed during saving. A conflicting version was preserved at:\n\(path)\n\nSave your annotations to a separate copy."
        case .annotationSaveUnreadable: return "The original PDF is unavailable. Your annotations remain open; retry or save a copy."
        case .annotationSaveWriteFailed: return "Your annotations remain open. Retry saving or save a copy before closing."
        case .annotationSaveRetry: return "Retry"
        case .annotationSaveCopy: return "Save a Copy…"
        case .annotationSaveCopyFailed: return "Unable to save the copy"
        case .aiChatAssistant: return "Assistant"
        case .aiChatContext: return "Context"
        case .aiChatPlaceholder: return "Ask about the selected text"
        case .aiChatSend: return "Send"
        case .aiChatThinking: return "Thinking..."
        case .aiChatUser: return "You"
        case .aiConversation: return "AI Conversation"
        case .aiConversationHistory: return "AI Conversations"
        case .aiExplanation: return "AI Explanation"
        case .aiExplanationHistory: return "AI Explanations"
        case .aiExplanationLoadingRequesting: return "Requesting response"
        case .aiExplanationLoadingStage: return "Stage"
        case .aiExplanationPronunciation: return "Pronunciation"
        case .aiExplanationPronunciationAccent: return "Accent"
        case .aiExplanationAutoPronunciation: return "Auto Pronunciation"
        case .aiExplanationAutoPronunciationSubtitle: return "Automatically speak the selected word or term after an AI explanation is shown."
        case .aiHeaderSubtitle: return "Optional, experimental tools for explaining and discussing selected text."
        case .aiLogsCleared: return "AI request log cleared."
        case .aiLogsFailed(let error): return "Log action failed: \(error)"
        case .aiRequestLogs: return "AI Request Logs"
        case .aiRequestLogsSubtitle: return "By default, logs contain only metadata such as status codes, durations, and error categories."
        case .logAIRequestContent: return "Include AI Request and Response Excerpts"
        case .logAIRequestContentSubtitle: return "Excerpts may contain private document text and chat messages. Turning this off leaves existing entries in the log. Review the log before sharing."
        case .aiProviders: return "AI Providers"
        case .aiProviderSummary(let id): return AIProviderPreset.preset(for: id).summary
        case .aiEditorRetry: return "Try Again"
        case .aiConnectionGroup: return "Connection"
        case .aiChecksGroup: return "Connection checks"
        case .aiCheckPassed: return "Last check passed"
        case .aiCheckFailed: return "Last check failed"
        case .aiEdit: return "Edit…"
        case .aiKeyHint: return "Keys are stored in Keychain for each server."
        case .aiUseDefault: return "Use Default"
        case .aiBrowseModels: return "Browse…"
        case .aiAddressHint: return "Use HTTPS or a local loopback URL. A different origin uses a separate API key."
        case .aiKeyOrigin(let origin): return "Keychain · \(origin)  —  Clear the field and apply to remove this key."
        case .aiEditModelID: return "Edit Model ID"
        case .aiPickerHint: return "Fetch the list to choose a model for this profile."
        case .aiCopyModelHint: return "Browse and copy model IDs without changing either profile."
        case .aiCopyModelID: return "Copy model ID"
        case .aiModelCopied(let id): return "Copied: \(id)"
        case .aiOfflineSample: return "Built-in sample · No request sent"
        case .aiPromptReload: return "Reload"
        case .aiPromptReloadConfirmation: return "Discard your edits and reload the latest template?"
        case .aiPromptTitle: return "Prompt Template"
        case .aiPromptPreview: return "Preview Prompt"
        case .aiPromptResetConfirmation: return "Replace your draft with the default template? Choose Apply to save it. The target language won’t change."
        case .apiKey: return "API Key"
        case .appLanguage: return "App Language"
        case .settingEnabled: return "On"
        case .settingDisabled: return "Off"
        case .settingCustomProvider: return "Custom"
        case .settingProviderUsage: return "Choose a provider to configure. Explanation and chat each have their own provider."
        case .settingAccentUsage: return "Used when automatic pronunciation is on."
        case .settingRequiresCodex: return "Select Codex as the provider to change reasoning depth."
        case .settingInvalidValue(let name): return "Invalid value for \(name)."
        case .settingNeedsLanguage: return "Enter an output language."
        case .americanEnglish: return "US"
        case .askingTarget(let target): return "Asking \(target)..."
        case .automaticallyCheck: return "Automatically Check"
        case .automaticallyCheckSubtitle: return "Check after launch and download updates in the background. Ask before restarting."
        case .baseURL: return "Base URL"
        case .britishEnglish: return "UK"
        case .cancel: return "Cancel"
        case .checkNow: return "Check Now"
        case .checkForUpdatesMenu: return "Check for Updates..."
        case .checkingForUpdates: return "Checking for updates"
        case .checkingCodex: return "Checking Codex..."
        case .checkingEndpoint: return "Checking endpoint..."
        case .chooseFile: return "Choose File"
        case .clearLog: return "Clear Log"
        case .closeTab: return "Close Tab"
        case .closeTabNamed(let title): return "Close \(title)"
        case .codex: return "Codex"
        case .command: return "Command"
        case .connectedNoModels: return "Connected. No models returned."
        case .contents: return "Contents"
        case .contentsWidth: return "Contents sidebar width"
        case .contentsWidthHint: return "Drag to resize. Double-click to restore the default width."
        case .resetContentsWidth: return "Reset Sidebar Width"
        case .currentModel: return "Current Model"
        case .currentTab: return "Current Tab"
        case .currentVersion: return "Current Version"
        case .defaultHighlight: return "Default Highlight"
        case .defaultHighlightSubtitle: return "Pick the highlight color used by new markings."
        case .configFiles: return "Configuration files"
        case .configFileHint: return "Optional. Edits to vellum.conf sync with Settings when you save."
        case .promptFiles: return "Prompt files"
        case .configEdit: return "Edit Configuration…"
        case .configEditor: return "External Editor"
        case .configTerminal: return "Neovim Terminal"
        case .configTheme: return "Theme"
        case .configEditTheme: return "Edit Theme File…"
        case .configSystem: return "System default"
        case .configDefault: return "Built-in"
        case .configThemeHint: return "Use default or the name of a file in themes/ without .conf. Set theme custom to use themes/custom.conf."
        case .configEditorHint: return "Save to reload. Open Settings with ⌘, to change preferences in Vellum."
        case .configMapHint: return "Reader mappings: map a key to a built-in shortcut or none. Example: q closes the current tab."
        case .configMappings: return "Reader Key Mappings"
        case .mappingHint: return "Enter one letter, punctuation mark, or symbol. Case matters. Actions use the built-in shortcuts, not other mappings."
        case .mappingKey: return "Key"
        case .mappingAction: return "Reader action"
        case .mappingChooseAction: return "Choose an action"
        case .mappingAdd: return "Add"
        case .mappingReplace: return "Replace"
        case .mappingRemove(let key): return "Remove mapping for \(key)"
        case .mappingDisable: return "Disable key"
        case .mappingPrefix: return "Start a g sequence"
        case .mappingOpen: return "Open PDF or swap selection endpoint"
        case .mappingScrollDown: return "Scroll down"
        case .mappingScrollUp: return "Scroll up"
        case .mappingScrollLeft: return "Scroll left"
        case .mappingScrollRight: return "Scroll right"
        case .mappingLargeDown: return "Scroll down more or delete highlight"
        case .mappingLargeUp: return "Scroll up more"
        case .mappingExtraLargeDown: return "Scroll down far"
        case .mappingExtraLargeUp: return "Scroll up far"
        case .mappingPageDown: return "Next page"
        case .mappingPageUp: return "Previous page or previous word"
        case .mappingFirstPage: return "First or numbered page"
        case .mappingLastPage: return "Last or numbered page"
        case .mappingNextMatch: return "Next search result"
        case .mappingPreviousMatch: return "Previous search result"
        case .mappingZoomIn: return "Zoom in"
        case .mappingZoomOut: return "Zoom out"
        case .mappingNextHighlight: return "Next highlight"
        case .mappingPreviousHighlight: return "Previous highlight"
        case .mappingNextWord: return "Next word"
        case .mappingWordEnd: return "End of word"
        case .mappingLineStart: return "First text on line"
        case .mappingLineEnd: return "End of line"
        case .mappingDictionary: return "Look up word"
        case .shortcutOpenSettings: return "Open Settings"
        case .shortcutSearchSettings: return "Search all settings and shortcuts"
        case .shortcutFocusControls: return "Move between controls"
        case .shortcutSelectResult: return "Select a search result"
        case .shortcutOpenResult: return "Open the selected result"
        case .shortcutDismissSearch: return "Dismiss search"
        case .shortcutHoldTab: return "Hold Tab"
        case .shortcutReleaseTab: return "Release Tab"
        case .configInvalidMap: return "Use map <key> <shortcut> with one visible non-digit key and a built-in reader shortcut or none."
        case .configInvalidTheme: return "Use a theme name with letters, digits, hyphens or underscores."
        case .configReadOnlyTheme: return "Choose a custom theme to edit its colors."
        case .configMissingTheme(let name): return "Couldn’t find themes/\(name).conf. Use Edit Theme File to create it."
        case .configLastValid: return "The last valid settings are still in use."
        case .configOpenTextEdit: return "Open in TextEdit"
        case .configRevealFailed: return "Could not open the configuration folder in Finder."
        case .themeUnknownColor(let names): return "Unknown theme color. Choose from: \(names)."
        case .themeExpectedColor(let name): return "Use \(name) followed by a color in #RRGGBB format."
        case .externalEditorUnreadable: return "Choose a readable local text file."
        case .externalEditorMissing(let name): return "Couldn’t find \(name). Install it or choose a different editor in Settings → Advanced."
        case .externalEditorMissingNeovim: return "Couldn’t find nvim. Install Neovim with Homebrew or add it to Vellum’s PATH."
        case .externalEditorLaunchFailed(let name, let reason): return "Couldn’t open the file with \(name). \(reason)"
        case .promptFileHint: return "Edit the prompt and preview it with sample text."
        case .promptFileInvalid: return "Use nonempty UTF-8 text without null characters."
        case .promptFileRemoved: return "File removed. The last valid template is still in use."
        case .promptFileConflict: return "The template changed on disk. Reload it before saving."
        case .readingNotes: return "Reading Notes"
        case .editReadingNotes: return "Edit Reading Notes…"
        case .editHighlightNote: return "Edit Highlight Note…"
        case .noReadingNotes: return "No reading notes yet."
        case .noteOpenFailed(let reason): return "Could not open the note: \(reason)"
        case .noteReadFailed: return "Could not read the note. Save a UTF-8 file up to 1 MiB."
        case .selectOneHighlight: return "Select text in one highlight first."
        case .highlightNoteConflict: return "The highlight changed or was removed. Your Markdown draft is still on disk."
        case .annotationUndoConflict: return "This annotation changed. Undo history has been cleared."
        case .highlightDraftDiffers: return "The draft differs from the PDF note. Open the draft? Only new edits you save will replace the PDF note."
        case .openNoteDraft: return "Open Draft"
        case .configConflict: return "The file changed on disk. Reload before trying again."
        case .configRemoved: return "vellum.conf is missing. Choose Edit Configuration to recreate it from active settings."
        case .configFileError(let reason): return "vellum.conf: \(reason)"
        case .configLineError(let line, let reason): return "Line \(line): \(reason)"
        case .configUnknownKey: return "Unknown option. Use a setting name followed by a space and its value."
        case .configDuplicate(let name): return "Duplicate option: \(name)."
        case .configExpected(let name, let choices): return "\(name) expects one of: \(choices)."
        case .configReload: return "Reload Configuration"
        case .configReloaded: return "Configuration reloaded."
        case .configReveal: return "Show in Finder"
        case .configExternal: return "Open in Editor"
        case .configHighlightNotSaved: return "Color changed for this session. Check vellum.conf to save it."
        case .defaultOpenMode: return "Default Open Mode"
        case .defaultOpenModeSubtitle: return "Choose where the Open command places PDFs."
        case .defaultStatus: return "Default"
        case .diagnostics: return "Diagnostics"
        case .diagnosticsModels: return "Models"
        case .diagnosticsRequest: return "Request"
        case .localDictionary: return "Local Dictionary"
        case .dictionaryTitle: return "Dictionary"
        case .dictionaryFile: return "Dictionaries"
        case .dictionaryFileSubtitle: return "Add MDX files and arrange their lookup order. Keep each dictionary's MDD and companion files together."
        case .dictionaryAdd: return "Add Dictionaries"
        case .dictionaryNotAdded: return "No dictionary added"
        case .dictionaryMoveUp: return "Move Up"
        case .dictionaryMoveDown: return "Move Down"
        case .dictionaryRemove: return "Remove Dictionary"
        case .dictionaryPasscode: return "Dictionary Credentials"
        case .dictionaryPasscodeSubtitle: return "For protected dictionaries, enter the registration code and user ID. Credentials are kept only for this session."
        case .dictionaryPasscodeUserID: return "User ID (email or device ID; may be empty)"
        case .dictionaryPasscodeCode: return "Registration code (32 hexadecimal characters)"
        case .dictionaryPasscodeApply: return "Set Credentials"
        case .dictionaryPasscodeSet: return "Dictionary credentials set for this session"
        case .dictionaryPasscodeRequired: return "Enter credentials in Settings → Dictionary"
        case .dictionaryPasscodeInvalid: return "Invalid dictionary credentials or damaged file"
        case .dictionaryAutoPronunciation: return "Auto Pronunciation"
        case .dictionaryAutoPronunciationSubtitle: return "Play the dictionary's recording automatically when a word opens."
        case .dictionaryPronunciationAccent: return "Accent"
        case .dictionaryLoading: return "Loading dictionary…"
        case .dictionaryNoSelection: return "Select a word to look it up."
        case .dictionaryNotFound(let word): return "No entry for “\(word)”"
        case .dictionaryUnavailable: return "Choose a dictionary in Settings → Dictionary"
        case .dictionaryFileUnavailable: return "Cannot access the dictionary file"
        case .dictionaryUnsupportedFormat: return "Unsupported dictionary format"
        case .dictionaryDamaged: return "Cannot read the dictionary file"
        case .dictionaryFailed(let message): return "Dictionary lookup failed: \(message)"
        case .dictionaryAudioUnavailable: return "This pronunciation recording is unavailable."
        case .dictionaryBack: return "Back to previous entry"
        case .dictionaryClose: return "Close dictionary"
        case .doubleClickAction: return "Double-Click Action"
        case .doubleClickNone: return "Off"
        case .doubleClickTranslate: return "Double-Click Translate"
        case .doubleClickTranslateSubtitle: return "Translate the selected word after a text double-click."
        case .downloadAndInstall: return "Download and Install"
        case .downloadedBytes(let bytes): return "\(bytes) downloaded"
        case .downloadingVersion(let version): return "Downloading Vellum \(version)"
        case .updateAndRestart: return "Update and Restart"
        case .extractingUpdate: return "Preparing the update"
        case .endpoint: return "Endpoint"
        case .executable: return "Executable"
        case .fetchModels: return "Fetch Models"
        case .fetching: return "Fetching"
        case .fetchingModels: return "Fetching models..."
        case .fetchingModelsFrom(let provider): return "Loading models from \(provider)..."
        case .filesAndTabs: return "Files and Tabs"
        case .fitPage: return "Fit Page"
        case .fitWidth: return "Fit Width"
        case .general: return "General"
        case .generalHeaderSubtitle: return "Choose the app language and what opens at launch."
        case .aboutVellum: return "About Vellum"
        case .aboutAndUpdates: return "Review what’s new and choose how Vellum checks for updates."
        case .providerAndModelGroup: return "Provider & model"
        case .currentReleaseNotes: return "What’s New"
        case .localReleaseNotesUnavailable: return "Release notes are not included in this build."
        case .developmentBuild: return "Development"
        case .readingHeaderSubtitle: return "Set how PDFs open and respond while reading."
        case .dictionaryHeaderSubtitle: return "Manage local dictionaries, their lookup order and pronunciation."
        case .highlightsAndAI: return "Highlights and AI"
        case .installingVersion(let version): return "Installing Vellum \(version)"
        case .installingDetail: return "Vellum will quit, update itself, and reopen."
        case .jumpBackwardForward: return "Jump backward or forward"
        case .language: return "Language"
        case .later: return "Later"
        case .loading: return "Loading"
        case .loadingModels: return "Loading models"
        case .model: return "Model"
        case .modelOverride: return "Model Override"
        case .modelsLoaded(let count): return "\(count) models loaded."
        case .modelOverrideHint: return "Leave Model Override empty to use Codex default."
        case .reasoningDepth: return "Reasoning Depth"
        case .reasoningEffortValue(let effort):
            switch effort {
            case "none": return "None"
            case "minimal": return "Minimal"
            case "low": return "Low"
            case "medium": return "Medium"
            case "high": return "High"
            case "xhigh": return "Extra High"
            case "max": return "Maximum"
            case "ultra": return "Ultra"
            default: return effort
            }
        case .reasoningEffortUnsupported(let effort): return "This model does not support \(effort). Choose a supported depth or change the model."
        case .navigate: return "Navigate"
        case .newTabs: return "New Tabs"
        case .nextTab: return "Next Tab"
        case .noContents: return "No contents"
        case .noDocument: return "No document"
        case .noMatchingAIConversations: return "No matching conversations"
        case .noMatchingAIExplanations: return "No matching explanations"
        case .noAIConversationsInFile: return "No AI conversations in this file yet"
        case .noAIExplanationsInFile: return "No AI explanations in this file yet"
        case .noMatchingTabs: return "No matching tabs"
        case .notChecked: return "Not checked"
        case .notSet: return "Not set"
        case .openFileZoom: return "Initial Zoom"
        case .openGitHub: return "Open GitHub"
        case .openDiskImage: return "Open Disk Image"
        case .openLog: return "Open Log"
        case .openMenu: return "Open..."
        case .openPDF: return "Open a PDF"
        case .quickOpenPDF: return "Quick Open PDF"
        case .searchPDFFiles: return "Search PDFs in your home folder"
        case .noMatchingPDFFiles: return "No matching PDF files"
        case .loadingPDFFiles: return "Finding PDFs…"
        case .pdfIndexUnavailable: return "PDF search is unavailable. Try opening a file directly."
        case .pdfSearchFailed(let reason): return "PDF search failed: \(reason)"
        case .fzfRequired: return "Install fzf to search PDF files: brew install fzf"
        case .pdfFolderAccessUnavailable: return "Some folders are unavailable. Allow access in System Settings → Privacy & Security → Files & Folders, then restart Vellum."
        case .openReleases: return "Open Releases"
        case .pageOverview: return "Page Overview"
        case .pageOverviewPosition(let number, let count): return "Page \(number) of \(count)"
        case .preparingDownload: return "Preparing download..."
        case .previousTab: return "Previous Tab"
        case .profile: return "Profile"
        case .prompt: return "Prompt"
        case .provider: return "Provider"
        case .promptReset: return "Reset Prompt"
        case .promptTargetLanguage: return "Target Output Language"
        case .promptTemplate: return "Template"
        case .promptVariables: return "Insert Variable"
        case .promptVariablesHint: return "Insert a variable at the cursor."
        case .quitVellum: return "Quit Vellum"
        case .reading: return "Reading"
        case .releaseNotesFallback: return "Release notes are still syncing. Open GitHub to view the full changelog."
        case .restorePreviousTabs: return "Restore Previous Tabs"
        case .restorePreviousTabsSubtitle: return "Reopen PDFs and reading positions from the last session."
        case .search: return "Search"
        case .searchAIConversations: return "Search AI conversations"
        case .searchAIExplanations: return "Search AI explanations"
        case .searchNoMatch: return "no match"
        case .searchOpenTabs: return "Search open tabs"
        case .wordJump: return "Select word"
        case .wordJumpTypeHint: return "Type a word prefix"
        case .wordJumpNoText: return "No selectable text on screen"
        case .wordJumpNoMatch: return "No match · Word selection ended"
        case .linkJump: return "Follow link"
        case .linkJumpTypeHint: return "Type a label"
        case .linkJumpNoLinks: return "No links in view"
        case .linkJumpNoMatch: return "No match · Link selection ended"
        case .linkPreview: return "Link Preview"
        case .linkPreviewNoLinks: return "No previewable links in view"
        case .pagePreviewUnavailable: return "Page preview unavailable"
        case .figurePreview(let number): return "Figure \(number)"
        case .tablePreview(let number): return "Table \(number)"
        case .algorithmPreview(let number): return "Algorithm \(number)"
        case .equationPreview(let number): return "Equation \(number)"
        case .sectionPreview(let number): return "Section \(number)"
        case .referenceUnavailable: return "Reference target unavailable"
        case .referencePage(let number): return "PDF page \(number)"
        case .highlights: return "Highlights"
        case .searchHighlights: return "Search highlights"
        case .filterHighlightColor: return "Filter by color"
        case .allHighlightColors: return "All colors"
        case .highlightNote: return "Note"
        case .exportHighlights: return "Export matching highlights as Markdown"
        case .highlightsExported(let count): return "Exported \(count) " + (count == 1 ? "highlight" : "highlights")
        case .highlightExportFailed(let reason): return "Could not export highlights: \(reason)"
        case .highlightExportRestricted: return "This PDF does not allow copying text."
        case .selectInnerWord: return "Select the current word"
        case .selectInnerParagraph: return "Select the current paragraph"
        case .previousParagraph: return "Move to the previous paragraph"
        case .nextParagraph: return "Move to the next paragraph"
        case .pickerCommands: return "Search Lists"
        case .pickerMove: return "Move through tabs, PDFs, highlights or AI history without opening a result"
        case .pickerConfirm: return "Open the selected result"
        case .pickerCancel: return "Close the list and restore focus"
        case .pickerColor: return "Filter highlights by color (0 shows all colors)"
        case .undoAnnotation: return "Undo an annotation edit"
        case .redoAnnotation: return "Redo an annotation edit"
        case .noMatchingHighlights: return "No matching highlights"
        case .noHighlightsInFile: return "No highlights in this PDF"
        case .noTextToHighlight: return "Select text to highlight"
        case .noHighlightableText: return "No highlightable text in selection"
        case .noHighlightsInSelection: return "No highlights in selection"
        case .noTextToCopy: return "Select text to copy"
        case .noTextToSearch: return "Select text to search"
        case .noPreviousTextSelection: return "No previous text selection"
        case .textCopied: return "Selected text copied"
        case .textCopyFailed: return "Could not copy text to clipboard"
        case .noSearchQuery: return "No active search"
        case .noSearchMatch: return "No search match to select"
        case .searchMatchUnavailable: return "This search result is no longer available"
        case .pronunciationUnavailable: return "No text to pronounce"
        case .noEarlierReadingPosition: return "No earlier reading position"
        case .noLaterReadingPosition: return "No later reading position"
        case .pageNumberOutOfRange(let count): return "Page out of range · \(count) pages"
        case .noClosedTabs: return "No closed tabs to restore"
        case .fileMissing: return "The file does not exist"
        case .filePermissionDenied: return "Permission to read the file was denied"
        case .fileUnparseable: return "The file's PDF content could not be parsed"
        case .fileCannotRead: return "The file could not be read"
        case .fileOpenFailed(let name, let reason): return "Could not open “\(name)”: \(reason)"
        case .fileReloadFailed(let name, let reason): return "Could not reload “\(name)”: \(reason). The previously opened version is still displayed."
        case .fileRestoreFailed(let name, let reason): return "Could not restore “\(name)”: \(reason)"
        case .fileBatchOpenFailed(let opened, let failed):
            let failure = "Could not open \(failed) " + (failed == 1 ? "file" : "files")
            return opened == 0 ? failure : "Opened \(opened) " + (opened == 1 ? "file" : "files") + ". " + failure
        case .fileSessionRestoreFailed(let restored, let failed):
            let failure = "Could not restore \(failed) " + (failed == 1 ? "tab" : "tabs")
            return restored == 0 ? failure : "Restored \(restored) " + (restored == 1 ? "tab" : "tabs") + ". " + failure
        case .viewDetails: return "View Details"
        case .errorDetails: return "Error Details"
        case .fileFailureReport: return "File Opening Errors"
        case .fileFailureDetails: return AppUILanguage.english.text(.fileFailureReport) + "…"
        case .closeFileFailureDetails: return "Close"
        case .aiLogOpenRejected: return "The system could not open the log file"
        case .highlightWithoutText: return "Highlight without extractable text"
        case .selected: return "Selected"
        case .selectHighlightColorHint: return "Select this highlight color"
        case .settings: return "Settings"
        case .settingsMenu: return "Settings…"
        case .settingsSearch: return "Search settings"
        case .settingsClearSearch: return "Clear search"
        case .settingsAppearance: return "Appearance"
        case .settingsAssistant: return "AI Assistant"
        case .settingsAdvanced: return "Advanced"
        case .appearanceHeaderSubtitle: return "Choose a theme and adjust the interface colors. PDF highlights stay the same."
        case .advancedHeaderSubtitle: return "Choose an external editor, manage configuration files and review diagnostics."
        case .interfaceGroup: return "Interface"
        case .startupGroup: return "Startup"
        case .openDocumentGroup: return "Opening documents"
        case .interactionGroup: return "Text interaction"
        case .openFileZoomSubtitle: return "Choose the initial zoom for newly opened PDFs."
        case .themeChoiceHint: return "Choose Custom to edit the colors below."
        case .themeCustom: return "Custom"
        case .themeColors: return "Interface colors"
        case .themeReset: return "Reset Colors"
        case .themeResetConfirmation: return "Replace this theme’s colors with the built-in palette?"
        case .editingGroup: return "External editing"
        case .aiProviderTab: return "Providers"
        case .aiExplanationTab: return "Explanation"
        case .aiConversationTab: return "Conversation"
        case .settingsApply: return "Apply"
        case .settingsClearConfirm: return "Permanently clear all local AI request logs?"
        case .settingsRemoveConfirm: return "Remove this dictionary from Vellum? Its files will stay on disk."
        case .settingsEmptyLog: return "There are no AI request logs yet."
        case .settingsOpenExternal: return "Open in external app"
        case .settingsNoResults: return "No matching settings"
        case .shortcuts: return "Shortcuts"
        case .shortcutsHeaderSubtitle: return "Customize reader keys and look up shortcuts by key or action."
        case .speakAmericanPronunciation: return "Speak American pronunciation"
        case .speakBritishPronunciation: return "Speak British pronunciation"
        case .testCodex: return "Test Codex"
        case .testEndpoint: return "Test Endpoint"
        case .testModel: return "Test Model"
        case .testing: return "Testing"
        case .textSelection: return "Text Selection"
        case .toggleContents: return "Toggle Contents"
        case .toggleContentsSidebar: return "Toggle Contents Sidebar"
        case .toggleContentsHint: return "Shows or hides the document outline"
        case .uiLanguage: return "UI Language"
        case .untitled: return "Untitled"
        case .unableToCheckUpdates: return "Unable to check for updates"
        case .unableToCheckUpdatesDetail: return "GitHub may be unreachable or rate-limited right now. You can open the releases page and try again later."
        case .unableToDownloadUpdate: return "Unable to download the update"
        case .unableToDownloadUpdateDetail(let error): return "\(error)\n\nOpen the release page to download it manually."
        case .unableToInstallUpdate: return "Unable to install the update"
        case .unableToInstallUpdateDetail(let error): return "\(error)\n\nThe installer was downloaded. Open the disk image and install it manually."
        case .updateAvailableTitle(let version): return "Vellum \(version) is available"
        case .updateAvailableInstallDetail(let current): return "You are currently using Vellum \(current). Download and install the latest version now."
        case .updateAvailableGitHubDetail(let current): return "You are currently using Vellum \(current). Open GitHub to download the latest version."
        case .updateReadyTitle(let version): return "Vellum \(version) is ready"
        case .updateReadyInstallDetail: return "The update is downloaded. Restart now, or it will install when you quit Vellum."
        case .restartAndUpdate: return "Restart and Update"
        case .closeUpdate: return "Close"
        case .retryUpdate: return "Try Again"
        case .updateError: return "Update interrupted"
        case .updateDetails: return "Details"
        case .updateErrorCode(let domain, let code): return "Error code: \(domain) (\(code))"
        case .updateNewVersion: return "New version"
        case .updateWindowTitle: return "Vellum Update"
        case .updates: return "Updates"
        case .useCodexDefault: return "Use Codex default"
        case .useDefaultProfile: return "Use default profile"
        case .upToDate: return "Vellum is up to date"
        case .upToDateDetail(let current, let latest): return "You are using Vellum \(current). The latest release found is \(latest)."
        case .validation: return "Validation"
        case .view: return "View"
        case .whatsNew: return "What's new"
        case .yellowHighlight: return "Yellow highlight"
        case .greenHighlight: return "Green highlight"
        case .cyanHighlight: return "Cyan highlight"
        case .purpleHighlight: return "Purple highlight"
        case .pinkHighlight: return "Pink highlight"
        }
    }

    private var chinese: String {
        switch self {
        case .aiInvalidBaseURL: return "请输入 HTTPS 服务地址；本机服务也可使用 HTTP 回环地址。"
        case .aiMissingModel: return "未配置 AI 模型名称。"
        case .aiMissingAPIKey: return "未配置 AI API 密钥。"
        case .aiMissingCodexExecutable: return "未配置 Codex 可执行文件路径。"
        case .aiNoSelection: return "未选中文字。"
        case .aiNoHighlightedText: return "选区内没有高亮。"
        case .aiEmptyResponse: return "AI 没有返回可用解释。"
        case .aiResponseTruncated: return "AI 输出被服务端截断，内容可能不完整。"
        case .aiStreamEndedPrematurely: return "AI 流式响应提前结束，内容可能不完整。"
        case .aiExplanationFailed: return "解释失败"
        case .aiConversationFailed: return "对话失败"
        case .aiSavedExplanation: return "已保存的解释"
        case .aiConnectionFailed(let message): return "AI 连接失败：\(message)"
        case .aiRequestFailed(let status, let message, let details):
            let prefix = status.map { "AI 请求失败，HTTP \($0)" } ?? "AI 请求失败"
            guard let message else { return "\(prefix)。" }
            return "\(prefix)：\(message)" + (details.map { "（\($0)）" } ?? "")
        case .aiEndpointNoModels: return "端点已响应，未返回模型。"
        case .aiEndpointModels(let count): return "端点已响应，\(count) 个模型可用。"
        case .aiModelResponded: return "模型已响应"
        case .aiModelEmptyResponse: return "模型已响应，但返回了空文本。"
        case .aiCodexNoHTTPRequest: return "Codex 本地 provider 不使用 HTTP 请求。"
        case .codexAvailableNoModels: return "Codex App Server 可用，未返回模型。"
        case .codexAvailableModels(let count): return "Codex App Server 可用，\(count) 个模型可用。"
        case .codexResponded: return "Codex 已响应"
        case .codexMissingThreadID: return "Codex App Server 没有返回 thread id。"
        case .codexRequestTimedOut: return "Codex App Server 请求超时。"
        case .codexRequestIncomplete: return "Codex App Server 请求未完成。"
        case .codexNotExecutable(let path): return "Codex App Server 不可执行：\(path)"
        case .codexStartFailed(let message): return "Codex App Server 启动失败：\(message)"
        case .codexConnectionClosed: return "Codex App Server 连接已关闭。"
        case .codexInvalidCompletionStatus: return "Codex App Server 返回了无效的完成状态。"
        case .outlinePage(let number): return "第 \(number) 页"
        case .outlinePageCount(let count): return "\(count) 页"
        case .sidebarOpen: return "已展开"
        case .sidebarClosed: return "已收起"
        case .manualUpdateInstallDetail: return "更新已下载，但 Vellum 无法替换已安装的应用。请打开磁盘映像手动安装。"
        case .annotationSaveFailed(let name): return "无法保存 \(name) 中的批注"
        case .annotationSaveConflict: return "磁盘上的 PDF 已被修改。请另存副本，以保留批注并避免覆盖已更改的文件。"
        case .annotationConflictCopy(let path): return "PDF 在保存期间发生了更改。发生冲突的版本保存在：\n\(path)\n\n请将当前批注另存为副本。"
        case .annotationSaveUnreadable: return "原始 PDF 暂时无法读取。批注仍保留在当前标签中，请重试或另存副本。"
        case .annotationSaveWriteFailed: return "批注仍保留在当前标签中。请重试保存或另存副本后再关闭。"
        case .annotationSaveRetry: return "重试"
        case .annotationSaveCopy: return "另存副本…"
        case .annotationSaveCopyFailed: return "无法保存副本"
        case .aiChatAssistant: return "助手"
        case .aiChatContext: return "上下文"
        case .aiChatPlaceholder: return "询问选中文本"
        case .aiChatSend: return "发送"
        case .aiChatThinking: return "思考中..."
        case .aiChatUser: return "你"
        case .aiConversation: return "AI 对话"
        case .aiConversationHistory: return "AI 对话"
        case .aiExplanation: return "AI 解释"
        case .aiExplanationHistory: return "AI 解释"
        case .aiExplanationLoadingRequesting: return "正在请求模型"
        case .aiExplanationLoadingStage: return "阶段"
        case .aiExplanationPronunciation: return "发音"
        case .aiExplanationPronunciationAccent: return "口音"
        case .aiExplanationAutoPronunciation: return "自动发音"
        case .aiExplanationAutoPronunciationSubtitle: return "AI 解释显示后，自动朗读选中的单词或术语。"
        case .aiHeaderSubtitle: return "可选的实验功能，用于解释选中的文字或围绕选文对话。"
        case .aiLogsCleared: return "AI 请求日志已清除。"
        case .aiLogsFailed(let error): return "日志操作失败：\(error)"
        case .aiRequestLogs: return "AI 请求日志"
        case .aiRequestLogsSubtitle: return "默认只记录状态码、耗时和错误类别等元数据。"
        case .logAIRequestContent: return "在日志中包含 AI 请求和回答片段"
        case .logAIRequestContentSubtitle: return "片段可能包含私密的文档内容和聊天消息。关闭后，已记录的片段仍会保留。分享前请检查日志。"
        case .aiProviders: return "AI 服务商"
        case .aiProviderSummary(let id):
            switch id {
            case "openai": return "OpenAI 官方 API。"
            case "deepseek": return "DeepSeek API。"
            case "siliconflow": return "硅基流动 API。"
            case "anthropic": return "Claude 官方 API。"
            case "codex-cli": return "本地 Codex。"
            default: return "任意 OpenAI 兼容端点。"
            }
        case .aiEditorRetry: return "重试"
        case .aiConnectionGroup: return "连接"
        case .aiChecksGroup: return "连接检查"
        case .aiCheckPassed: return "上次检查通过"
        case .aiCheckFailed: return "上次检查失败"
        case .aiEdit: return "编辑…"
        case .aiKeyHint: return "不同服务器的密钥分别保存在钥匙串中。"
        case .aiUseDefault: return "使用默认值"
        case .aiBrowseModels: return "浏览…"
        case .aiAddressHint: return "请使用 HTTPS 或本机回环地址。不同来源的地址使用独立的 API 密钥。"
        case .aiKeyOrigin(let origin): return "钥匙串 · \(origin)  —  清空输入框并应用即可移除此密钥。"
        case .aiEditModelID: return "编辑模型 ID"
        case .aiPickerHint: return "获取列表后，为当前配置选择模型。"
        case .aiCopyModelHint: return "浏览并复制模型 ID，不会更改解释或对话所用的模型。"
        case .aiCopyModelID: return "复制模型 ID"
        case .aiModelCopied(let id): return "已复制：\(id)"
        case .aiOfflineSample: return "内置示例 · 不发送请求"
        case .aiPromptReload: return "重新载入"
        case .aiPromptReloadConfirmation: return "要放弃当前修改并重新载入最新模板吗？"
        case .aiPromptTitle: return "提示词模板"
        case .aiPromptPreview: return "预览提示词"
        case .aiPromptResetConfirmation: return "要用默认模板替换当前草稿吗？选择“应用”后保存，目标语言不变。"
        case .apiKey: return "API 密钥"
        case .appLanguage: return "应用语言"
        case .settingEnabled: return "开启"
        case .settingDisabled: return "关闭"
        case .settingCustomProvider: return "自定义"
        case .settingProviderUsage: return "选择要配置的服务商。解释和对话使用的服务商需分别设置。"
        case .settingAccentUsage: return "开启自动发音后使用此口音。"
        case .settingRequiresCodex: return "请先将服务商设为 Codex，再修改思考深度。"
        case .settingInvalidValue(let name): return "\(name) 的值无效。"
        case .settingNeedsLanguage: return "请输入输出语言。"
        case .americanEnglish: return "美式"
        case .askingTarget(let target): return "正在请求 \(target)..."
        case .automaticallyCheck: return "自动检查"
        case .automaticallyCheckSubtitle: return "启动后检查新版本并在后台下载，重启更新前会询问你。"
        case .baseURL: return "Base URL"
        case .britishEnglish: return "英式"
        case .cancel: return "取消"
        case .checkNow: return "立即检查"
        case .checkForUpdatesMenu: return "检查更新..."
        case .checkingForUpdates: return "正在检查更新"
        case .checkingCodex: return "正在检查 Codex..."
        case .checkingEndpoint: return "正在检查端点..."
        case .chooseFile: return "选择文件"
        case .clearLog: return "清除日志"
        case .closeTab: return "关闭标签页"
        case .closeTabNamed(let title): return "关闭 \(title)"
        case .codex: return "Codex"
        case .command: return "命令"
        case .connectedNoModels: return "已连接，但没有返回模型。"
        case .contents: return "目录"
        case .contentsWidth: return "目录宽度"
        case .contentsWidthHint: return "拖动调整宽度，双击恢复默认宽度。"
        case .resetContentsWidth: return "重置目录宽度"
        case .currentModel: return "当前模型"
        case .currentTab: return "当前标签页"
        case .currentVersion: return "当前版本"
        case .defaultHighlight: return "默认高亮颜色"
        case .defaultHighlightSubtitle: return "选择新标注默认使用的高亮颜色。"
        case .configFiles: return "配置文件"
        case .configFileHint: return "可选。保存 vellum.conf 后，改动会自动同步到设置。"
        case .promptFiles: return "提示词文件"
        case .configEdit: return "编辑配置文件…"
        case .configEditor: return "外部编辑器"
        case .configTerminal: return "Neovim 终端"
        case .configTheme: return "主题"
        case .configEditTheme: return "编辑主题文件…"
        case .configSystem: return "系统默认"
        case .configDefault: return "内置"
        case .configThemeHint: return "填写 default 或 themes/ 下的文件名（省略 .conf）。设为 theme custom 即可使用 themes/custom.conf。"
        case .configEditorHint: return "保存后自动重载。也可以按 ⌘, 在 Vellum 设置中直接修改。"
        case .configMapHint: return "正文按键映射：将一个键映射到内置快捷键，或用 none 禁用。下面的例子用 q 关闭当前标签页。"
        case .configMappings: return "正文按键映射"
        case .mappingHint: return "输入单个字母、标点或符号，区分大小写。操作始终使用内置快捷键，不受其他映射影响。"
        case .mappingKey: return "按键"
        case .mappingAction: return "正文操作"
        case .mappingChooseAction: return "选择操作"
        case .mappingAdd: return "添加"
        case .mappingReplace: return "替换"
        case .mappingRemove(let key): return "移除 \(key) 的映射"
        case .mappingDisable: return "禁用按键"
        case .mappingPrefix: return "开始输入 g 组合键"
        case .mappingOpen: return "打开 PDF 或切换选区端点"
        case .mappingScrollDown: return "向下滚动"
        case .mappingScrollUp: return "向上滚动"
        case .mappingScrollLeft: return "向左滚动"
        case .mappingScrollRight: return "向右滚动"
        case .mappingLargeDown: return "大幅向下滚动或删除高亮"
        case .mappingLargeUp: return "大幅向上滚动"
        case .mappingExtraLargeDown: return "超大幅向下滚动"
        case .mappingExtraLargeUp: return "超大幅向上滚动"
        case .mappingPageDown: return "下一页"
        case .mappingPageUp: return "上一页或上一个单词"
        case .mappingFirstPage: return "首页或指定页"
        case .mappingLastPage: return "末页或指定页"
        case .mappingNextMatch: return "下一个搜索结果"
        case .mappingPreviousMatch: return "上一个搜索结果"
        case .mappingZoomIn: return "放大"
        case .mappingZoomOut: return "缩小"
        case .mappingNextHighlight: return "下一条高亮"
        case .mappingPreviousHighlight: return "上一条高亮"
        case .mappingNextWord: return "下一个单词"
        case .mappingWordEnd: return "单词末尾"
        case .mappingLineStart: return "行首文字"
        case .mappingLineEnd: return "行尾"
        case .mappingDictionary: return "查词"
        case .shortcutOpenSettings: return "打开设置"
        case .shortcutSearchSettings: return "搜索全部设置和快捷键"
        case .shortcutFocusControls: return "在控件之间移动焦点"
        case .shortcutSelectResult: return "选择搜索结果"
        case .shortcutOpenResult: return "打开选中的结果"
        case .shortcutDismissSearch: return "退出搜索"
        case .shortcutHoldTab: return "长按 Tab"
        case .shortcutReleaseTab: return "松开 Tab"
        case .configInvalidMap: return "请使用 map <按键> <快捷键>，按键须为单个可见的非数字字符，目标须为内置阅读快捷键或 none。"
        case .configInvalidTheme: return "主题名仅支持英文字母、数字、短横线和下划线。"
        case .configReadOnlyTheme: return "请选择自定义主题来编辑颜色。"
        case .configMissingTheme(let name): return "找不到 themes/\(name).conf。可以用「编辑主题文件」创建。"
        case .configLastValid: return "仍在使用上次有效的配置。"
        case .configOpenTextEdit: return "用文本编辑打开"
        case .configRevealFailed: return "无法在访达中打开配置文件夹。"
        case .themeUnknownColor(let names): return "未知主题颜色。可选颜色：\(names)。"
        case .themeExpectedColor(let name): return "请在 \(name) 后填写 #RRGGBB 格式的颜色值。"
        case .externalEditorUnreadable: return "请选择可读取的本地文本文件。"
        case .externalEditorMissing(let name): return "找不到 \(name)。请安装该应用，或在「设置 → 高级」中选择其他编辑器。"
        case .externalEditorMissingNeovim: return "找不到 nvim。请使用 Homebrew 安装 Neovim，或将其添加到 Vellum 的 PATH。"
        case .externalEditorLaunchFailed(let name, let reason): return "无法使用 \(name) 打开文件。\(reason)"
        case .promptFileHint: return "编辑提示词，使用示例文本预览效果。"
        case .promptFileInvalid: return "请输入不含空字符的非空 UTF-8 文本。"
        case .promptFileRemoved: return "文件已移除，仍在使用上次有效的模板。"
        case .promptFileConflict: return "磁盘上的模板已更改，请重新载入后再保存。"
        case .readingNotes: return "阅读笔记"
        case .editReadingNotes: return "编辑阅读笔记…"
        case .editHighlightNote: return "编辑高亮批注…"
        case .noReadingNotes: return "还没有阅读笔记。"
        case .noteOpenFailed(let reason): return "无法打开笔记：\(reason)"
        case .noteReadFailed: return "无法读取笔记。请保存为不超过 1 MiB 的 UTF-8 文件。"
        case .selectOneHighlight: return "请先选中一处高亮中的文字。"
        case .highlightNoteConflict: return "高亮已更改或删除，Markdown 草稿仍保存在磁盘上。"
        case .annotationUndoConflict: return "批注已发生变化，已清除撤销记录。"
        case .highlightDraftDiffers: return "草稿与 PDF 批注不同。要打开草稿吗？只有新保存的更改才会替换 PDF 批注。"
        case .openNoteDraft: return "打开草稿"
        case .configConflict: return "磁盘文件已更改，请重新载入后再试。"
        case .configRemoved: return "找不到 vellum.conf。选择「编辑配置文件」即可根据生效配置重建。"
        case .configFileError(let reason): return "vellum.conf：\(reason)"
        case .configLineError(let line, let reason): return "第 \(line) 行：\(reason)"
        case .configUnknownKey: return "未知设置项。每行填写设置名称和取值，中间用空格隔开。"
        case .configDuplicate(let name): return "重复的设置项：\(name)。"
        case .configExpected(let name, let choices): return "\(name) 可选值：\(choices)。"
        case .configReload: return "重新载入配置"
        case .configReloaded: return "已重新载入配置。"
        case .configReveal: return "在访达中显示"
        case .configExternal: return "用编辑器打开"
        case .configHighlightNotSaved: return "本次会话已切换高亮颜色。请检查 vellum.conf 后再保存。"
        case .defaultOpenMode: return "默认打开方式"
        case .defaultOpenModeSubtitle: return "选择打开 PDF 时使用的标签页。"
        case .defaultStatus: return "默认"
        case .diagnostics: return "诊断"
        case .diagnosticsModels: return "模型"
        case .diagnosticsRequest: return "请求"
        case .localDictionary: return "本地词典"
        case .dictionaryTitle: return "词典"
        case .dictionaryFile: return "词典文件"
        case .dictionaryFileSubtitle: return "添加 MDX 文件并调整查词顺序；将每部词典的 MDD 和配套文件放在同一目录。"
        case .dictionaryAdd: return "添加词典"
        case .dictionaryNotAdded: return "尚未添加词典"
        case .dictionaryMoveUp: return "上移"
        case .dictionaryMoveDown: return "下移"
        case .dictionaryRemove: return "移除词典"
        case .dictionaryPasscode: return "词典凭据"
        case .dictionaryPasscodeSubtitle: return "受保护词典需要注册码和用户身份。凭据仅在本次运行期间保存在内存中。"
        case .dictionaryPasscodeUserID: return "用户身份（邮箱或设备 ID，可留空）"
        case .dictionaryPasscodeCode: return "注册码（32 位十六进制字符）"
        case .dictionaryPasscodeApply: return "设置凭据"
        case .dictionaryPasscodeSet: return "词典凭据已设置，仅本次运行有效"
        case .dictionaryPasscodeRequired: return "请在设置 → 词典中输入凭据"
        case .dictionaryPasscodeInvalid: return "词典凭据无效或文件已损坏"
        case .dictionaryAutoPronunciation: return "自动发音"
        case .dictionaryAutoPronunciationSubtitle: return "打开词条后自动播放词典自带的录音。"
        case .dictionaryPronunciationAccent: return "口音"
        case .dictionaryLoading: return "正在加载词典…"
        case .dictionaryNoSelection: return "请先选中要查询的单词。"
        case .dictionaryNotFound(let word): return "没有“\(word)”的词条"
        case .dictionaryUnavailable: return "请在设置 → 词典中选择词典"
        case .dictionaryFileUnavailable: return "无法访问词典文件"
        case .dictionaryUnsupportedFormat: return "不支持此词典格式"
        case .dictionaryDamaged: return "无法读取词典文件"
        case .dictionaryFailed(let message): return "查词失败：\(message)"
        case .dictionaryAudioUnavailable: return "此发音录音不可用。"
        case .dictionaryBack: return "返回上一词条"
        case .dictionaryClose: return "关闭词典"
        case .doubleClickAction: return "双击文字"
        case .doubleClickNone: return "关闭"
        case .doubleClickTranslate: return "双击翻译"
        case .doubleClickTranslateSubtitle: return "双击选中单词后自动翻译。"
        case .downloadAndInstall: return "下载并安装"
        case .downloadedBytes(let bytes): return "已下载 \(bytes)"
        case .downloadingVersion(let version): return "正在下载 Vellum \(version)"
        case .updateAndRestart: return "更新并重启"
        case .extractingUpdate: return "正在准备更新"
        case .endpoint: return "端点"
        case .executable: return "可执行文件"
        case .fetchModels: return "获取模型"
        case .fetching: return "获取中"
        case .fetchingModels: return "正在获取模型..."
        case .fetchingModelsFrom(let provider): return "正在从 \(provider) 加载模型..."
        case .filesAndTabs: return "文件与标签页"
        case .fitPage: return "适合整页"
        case .fitWidth: return "适合宽度"
        case .general: return "通用"
        case .generalHeaderSubtitle: return "选择界面语言和启动时打开的内容。"
        case .aboutVellum: return "关于 Vellum"
        case .aboutAndUpdates: return "查看版本变化，设置自动检查更新的方式。"
        case .providerAndModelGroup: return "服务商与模型"
        case .currentReleaseNotes: return "本次更新"
        case .localReleaseNotesUnavailable: return "此构建未附带更新说明。"
        case .developmentBuild: return "开发版"
        case .readingHeaderSubtitle: return "设置 PDF 的打开方式与阅读交互。"
        case .dictionaryHeaderSubtitle: return "管理本地词典，调整查询顺序和发音偏好。"
        case .highlightsAndAI: return "高亮与 AI"
        case .installingVersion(let version): return "正在安装 Vellum \(version)"
        case .installingDetail: return "Vellum 会退出、更新自己，然后重新打开。"
        case .jumpBackwardForward: return "向后或向前跳转"
        case .language: return "语言"
        case .later: return "稍后"
        case .loading: return "加载中"
        case .loadingModels: return "正在加载模型"
        case .model: return "模型"
        case .modelOverride: return "模型覆盖"
        case .modelsLoaded(let count): return "已加载 \(count) 个模型。"
        case .modelOverrideHint: return "留空则使用 Codex 默认模型。"
        case .reasoningDepth: return "思考深度"
        case .reasoningEffortValue(let effort):
            switch effort {
            case "none": return "无"
            case "minimal": return "极低"
            case "low": return "低"
            case "medium": return "中"
            case "high": return "高"
            case "xhigh": return "极高"
            case "max": return "最高"
            case "ultra": return "Ultra"
            default: return effort
            }
        case .reasoningEffortUnsupported(let effort): return "当前模型不支持 \(effort)。请选择支持的深度或更换模型。"
        case .navigate: return "导航"
        case .newTabs: return "新标签页"
        case .nextTab: return "下一个标签页"
        case .noContents: return "没有目录"
        case .noDocument: return "没有文档"
        case .noMatchingAIConversations: return "没有匹配的对话"
        case .noMatchingAIExplanations: return "没有匹配的解释"
        case .noAIConversationsInFile: return "当前文件还没有 AI 对话"
        case .noAIExplanationsInFile: return "当前文件还没有 AI 解释"
        case .noMatchingTabs: return "没有匹配的标签页"
        case .notChecked: return "未检查"
        case .notSet: return "未设置"
        case .openFileZoom: return "打开时缩放"
        case .openGitHub: return "打开 GitHub"
        case .openDiskImage: return "打开磁盘镜像"
        case .openLog: return "打开日志"
        case .openMenu: return "打开..."
        case .openPDF: return "打开 PDF"
        case .quickOpenPDF: return "快速打开 PDF"
        case .searchPDFFiles: return "搜索主目录下的 PDF 文件"
        case .noMatchingPDFFiles: return "没有匹配的 PDF 文件"
        case .loadingPDFFiles: return "正在查找 PDF…"
        case .pdfIndexUnavailable: return "暂时无法搜索 PDF，请直接选择文件打开。"
        case .pdfSearchFailed(let reason): return "PDF 搜索失败：\(reason)"
        case .fzfRequired: return "搜索 PDF 需要安装 fzf：brew install fzf"
        case .pdfFolderAccessUnavailable: return "部分文件夹无法访问。请在系统设置 → 隐私与安全性 → 文件与文件夹中开启权限，然后重新启动 Vellum。"
        case .openReleases: return "打开发布页面"
        case .pageOverview: return "页面概览"
        case .pageOverviewPosition(let number, let count): return "第 \(number) 页 / 共 \(count) 页"
        case .preparingDownload: return "正在准备下载..."
        case .previousTab: return "上一个标签页"
        case .profile: return "Profile"
        case .prompt: return "提示词"
        case .provider: return "服务商"
        case .promptReset: return "重置提示词"
        case .promptTargetLanguage: return "目标输出语言"
        case .promptTemplate: return "模板"
        case .promptVariables: return "插入变量"
        case .promptVariablesHint: return "在光标处插入变量。"
        case .quitVellum: return "退出 Vellum"
        case .reading: return "阅读"
        case .releaseNotesFallback: return "更新日志仍在同步。打开 GitHub 查看完整变更。"
        case .restorePreviousTabs: return "恢复上次标签页"
        case .restorePreviousTabsSubtitle: return "重新打开上次会话的 PDF 和阅读位置。"
        case .search: return "搜索"
        case .searchAIConversations: return "搜索 AI 对话"
        case .searchAIExplanations: return "搜索 AI 解释"
        case .searchNoMatch: return "无匹配"
        case .searchOpenTabs: return "搜索已打开的标签页"
        case .wordJump: return "定位单词"
        case .wordJumpTypeHint: return "输入单词开头"
        case .wordJumpNoText: return "屏幕内没有可选文字"
        case .wordJumpNoMatch: return "无匹配，已退出选词"
        case .linkJump: return "打开链接"
        case .linkJumpTypeHint: return "输入标签"
        case .linkJumpNoLinks: return "当前视野内没有链接"
        case .linkJumpNoMatch: return "无匹配，已退出链接选择"
        case .linkPreview: return "链接预览"
        case .linkPreviewNoLinks: return "当前视野内没有可预览的链接"
        case .pagePreviewUnavailable: return "无法预览此页"
        case .figurePreview(let number): return "图 \(number)"
        case .tablePreview(let number): return "表 \(number)"
        case .algorithmPreview(let number): return "算法 \(number)"
        case .equationPreview(let number): return "公式 \(number)"
        case .sectionPreview(let number): return "章节 \(number)"
        case .referenceUnavailable: return "参考目标已失效"
        case .referencePage(let number): return "PDF 第 \(number) 页"
        case .highlights: return "高亮"
        case .searchHighlights: return "搜索高亮"
        case .filterHighlightColor: return "按颜色筛选"
        case .allHighlightColors: return "全部颜色"
        case .highlightNote: return "批注"
        case .exportHighlights: return "将筛选出的高亮导出为 Markdown"
        case .highlightsExported(let count): return "已导出 \(count) 条高亮"
        case .highlightExportFailed(let reason): return "高亮导出失败：\(reason)"
        case .highlightExportRestricted: return "此 PDF 不允许复制文字。"
        case .selectInnerWord: return "选中当前单词"
        case .selectInnerParagraph: return "选中当前段落"
        case .previousParagraph: return "移到上一段"
        case .nextParagraph: return "移到下一段"
        case .pickerCommands: return "搜索列表"
        case .pickerMove: return "在标签页、PDF、高亮和 AI 历史列表中移动，不打开结果"
        case .pickerConfirm: return "打开选中项"
        case .pickerCancel: return "关闭列表并恢复原焦点"
        case .pickerColor: return "按颜色筛选高亮（0 显示全部颜色）"
        case .undoAnnotation: return "撤销批注编辑"
        case .redoAnnotation: return "重做批注编辑"
        case .noMatchingHighlights: return "没有匹配的高亮"
        case .noHighlightsInFile: return "当前 PDF 没有高亮"
        case .noTextToHighlight: return "请先选择要高亮的文字"
        case .noHighlightableText: return "选区内没有可高亮的文字"
        case .noHighlightsInSelection: return "所选范围内没有高亮"
        case .noTextToCopy: return "请先选择要复制的文字"
        case .noTextToSearch: return "请先选择要搜索的文字"
        case .noPreviousTextSelection: return "没有可恢复的选区"
        case .textCopied: return "已复制所选文字"
        case .textCopyFailed: return "无法将文字复制到剪贴板"
        case .noSearchQuery: return "尚未开始搜索"
        case .noSearchMatch: return "没有可选中的搜索结果"
        case .searchMatchUnavailable: return "无法定位这条搜索结果"
        case .pronunciationUnavailable: return "没有可朗读的文字"
        case .noEarlierReadingPosition: return "没有更早的阅读位置"
        case .noLaterReadingPosition: return "没有更新的阅读位置"
        case .pageNumberOutOfRange(let count): return "页码超出范围 · 共 \(count) 页"
        case .noClosedTabs: return "没有已关闭的标签页"
        case .fileMissing: return "文件不存在"
        case .filePermissionDenied: return "没有读取文件的权限"
        case .fileUnparseable: return "无法解析文件的 PDF 内容"
        case .fileCannotRead: return "无法读取文件"
        case .fileOpenFailed(let name, let reason): return "无法打开「\(name)」：\(reason)"
        case .fileReloadFailed(let name, let reason): return "无法重新载入「\(name)」：\(reason)，当前仍显示先前打开的版本"
        case .fileRestoreFailed(let name, let reason): return "无法恢复「\(name)」：\(reason)"
        case .fileBatchOpenFailed(let opened, let failed):
            return opened == 0 ? "无法打开 \(failed) 个文件" : "已打开 \(opened) 个文件，另有 \(failed) 个无法打开"
        case .fileSessionRestoreFailed(let restored, let failed):
            return restored == 0 ? "无法恢复 \(failed) 个标签页" : "已恢复 \(restored) 个标签页，另有 \(failed) 个无法恢复"
        case .viewDetails: return "查看详情"
        case .errorDetails: return "错误详情"
        case .fileFailureReport: return "文件打开失败详情"
        case .fileFailureDetails: return AppUILanguage.chinese.text(.fileFailureReport) + "…"
        case .closeFileFailureDetails: return "关闭"
        case .aiLogOpenRejected: return "系统无法打开日志文件"
        case .highlightWithoutText: return "无可提取文字的高亮"
        case .selected: return "已选"
        case .selectHighlightColorHint: return "选择这个高亮颜色"
        case .settings: return "设置"
        case .settingsMenu: return "设置…"
        case .settingsSearch: return "搜索设置"
        case .settingsClearSearch: return "清除搜索"
        case .settingsAppearance: return "外观"
        case .settingsAssistant: return "AI 助手"
        case .settingsAdvanced: return "高级"
        case .appearanceHeaderSubtitle: return "选择主题并调整界面颜色。PDF 高亮颜色保持不变。"
        case .advancedHeaderSubtitle: return "选择外部编辑器，管理配置文件和诊断日志。"
        case .interfaceGroup: return "界面"
        case .startupGroup: return "启动"
        case .openDocumentGroup: return "打开文档"
        case .interactionGroup: return "文本交互"
        case .openFileZoomSubtitle: return "为新打开的 PDF 选择初始缩放方式。"
        case .themeChoiceHint: return "选择「自定义」即可调整下方的颜色。"
        case .themeCustom: return "自定义"
        case .themeColors: return "界面颜色"
        case .themeReset: return "还原配色"
        case .themeResetConfirmation: return "将当前主题的颜色还原为内置配色？"
        case .editingGroup: return "外部编辑"
        case .aiProviderTab: return "服务商"
        case .aiExplanationTab: return "解释"
        case .aiConversationTab: return "对话"
        case .settingsApply: return "应用"
        case .settingsClearConfirm: return "永久清除本地所有 AI 请求日志？"
        case .settingsRemoveConfirm: return "从 Vellum 移除此词典？磁盘上的文件会保留。"
        case .settingsEmptyLog: return "暂无 AI 请求日志。"
        case .settingsOpenExternal: return "用外部应用打开"
        case .settingsNoResults: return "没有匹配的设置"
        case .shortcuts: return "快捷键"
        case .shortcutsHeaderSubtitle: return "自定义阅读按键，按键名或操作名称查找快捷键。"
        case .speakAmericanPronunciation: return "朗读美式发音"
        case .speakBritishPronunciation: return "朗读英式发音"
        case .testCodex: return "测试 Codex"
        case .testEndpoint: return "测试端点"
        case .testModel: return "测试模型"
        case .testing: return "测试中"
        case .textSelection: return "文本选择"
        case .toggleContents: return "切换目录"
        case .toggleContentsSidebar: return "切换目录侧边栏"
        case .toggleContentsHint: return "显示或隐藏文档目录"
        case .uiLanguage: return "界面语言"
        case .untitled: return "未命名"
        case .unableToCheckUpdates: return "无法检查更新"
        case .unableToCheckUpdatesDetail: return "GitHub 现在可能无法访问或触发了限流。你可以打开发布页面稍后再试。"
        case .unableToDownloadUpdate: return "无法下载更新"
        case .unableToDownloadUpdateDetail(let error): return "\(error)\n\n请打开发布页面手动下载。"
        case .unableToInstallUpdate: return "无法安装更新"
        case .unableToInstallUpdateDetail(let error): return "\(error)\n\n安装器已下载。请打开磁盘镜像手动安装。"
        case .updateAvailableTitle(let version): return "Vellum \(version) 可用"
        case .updateAvailableInstallDetail(let current): return "你当前正在使用 Vellum \(current)。现在可以下载并安装最新版本。"
        case .updateAvailableGitHubDetail(let current): return "你当前正在使用 Vellum \(current)。请打开 GitHub 下载最新版本。"
        case .updateReadyTitle(let version): return "Vellum \(version) 已下载"
        case .updateReadyInstallDetail: return "更新已下载。现在重启即可安装；也会在正常退出 Vellum 时自动安装。"
        case .restartAndUpdate: return "重启并更新"
        case .closeUpdate: return "关闭"
        case .retryUpdate: return "重试"
        case .updateError: return "更新已中断"
        case .updateDetails: return "详细信息"
        case .updateErrorCode(let domain, let code): return "错误代码：\(domain)（\(code)）"
        case .updateNewVersion: return "新版本"
        case .updateWindowTitle: return "Vellum 更新"
        case .updates: return "更新"
        case .useCodexDefault: return "使用 Codex 默认值"
        case .useDefaultProfile: return "使用默认 Profile"
        case .upToDate: return "Vellum 已是最新版本"
        case .upToDateDetail(let current, let latest): return "你正在使用 Vellum \(current)。检测到的最新版本是 \(latest)。"
        case .validation: return "验证"
        case .view: return "视图"
        case .whatsNew: return "更新内容"
        case .yellowHighlight: return "黄色高亮"
        case .greenHighlight: return "绿色高亮"
        case .cyanHighlight: return "青色高亮"
        case .purpleHighlight: return "紫色高亮"
        case .pinkHighlight: return "粉色高亮"
        }
    }
}

private struct AppUILanguageEnvironmentKey: EnvironmentKey {
    static let defaultValue = AppUILanguage.saved()
}

public extension EnvironmentValues {
    var appUILanguage: AppUILanguage {
        get { self[AppUILanguageEnvironmentKey.self] }
        set { self[AppUILanguageEnvironmentKey.self] = newValue }
    }
}
