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
    case readerSettingsGroup
    case referenceGroup
    case preferencesGroup
    case troubleshootingGroup
    case openingDocumentsGroup
    case selectionAndAnnotationGroup
    case dictionaryFilesGroup
    case pronunciationGroup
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
    case ai
    case aiChatAssistant
    case aiChatContext
    case aiChatPlaceholder
    case aiChatSend
    case aiChatThinking
    case aiChatUser
    case aiConversation
    case aiConversationHistory
    case aiConversationHeaderSubtitle
    case aiExplanation
    case aiExplanationHistory
    case aiExplanationHeaderSubtitle
    case aiExplanationLoadingRequesting
    case aiExplanationLoadingStage
    case aiExplanationPronunciation
    case aiExplanationPronunciationAccent
    case aiExplanationAutoPronunciation
    case aiExplanationAutoPronunciationSubtitle
    case aiHeaderSubtitle
    case aiLogsOpened
    case aiLogsCleared
    case aiLogsFailed(String)
    case aiRequestLogs
    case aiRequestLogsSubtitle
    case logAIRequestContent
    case logAIRequestContentSubtitle
    case aiProviders
    case aiProvidersHeaderSubtitle
    case apiKey
    case appLanguage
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
    case currentModel
    case currentTab
    case currentVersion
    case defaultHighlight
    case defaultHighlightSubtitle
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
    case modelChoicesHint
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
    case providerModelsHint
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
    case closeFileFailureDetails
    case aiLogOpenRejected
    case highlightWithoutText
    case selected
    case selectHighlightColorHint
    case settings
    case settingsMenu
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
        case .ai: return "AI"
        case .aiChatAssistant: return "Assistant"
        case .aiChatContext: return "Context"
        case .aiChatPlaceholder: return "Ask about the selected text"
        case .aiChatSend: return "Send"
        case .aiChatThinking: return "Thinking..."
        case .aiChatUser: return "You"
        case .aiConversation: return "AI Conversation"
        case .aiConversationHistory: return "AI Conversations"
        case .aiConversationHeaderSubtitle: return "Choose the provider, model, and prompt used by selected-text chat."
        case .aiExplanation: return "AI Explanation"
        case .aiExplanationHistory: return "AI Explanations"
        case .aiExplanationHeaderSubtitle: return "Choose the provider, model, and prompt used by selected-text explanations."
        case .aiExplanationLoadingRequesting: return "Requesting response"
        case .aiExplanationLoadingStage: return "Stage"
        case .aiExplanationPronunciation: return "Pronunciation"
        case .aiExplanationPronunciationAccent: return "Accent"
        case .aiExplanationAutoPronunciation: return "Auto Pronunciation"
        case .aiExplanationAutoPronunciationSubtitle: return "Automatically speak the selected word or term after an AI explanation is shown."
        case .aiHeaderSubtitle: return "Choose a provider, enter its key, then pick the model Vellum should use."
        case .aiLogsOpened: return "AI request log opened."
        case .aiLogsCleared: return "AI request log cleared."
        case .aiLogsFailed(let error): return "Log action failed: \(error)"
        case .aiRequestLogs: return "AI Request Logs"
        case .aiRequestLogsSubtitle: return "By default, logs contain only metadata such as status codes, durations, and error categories."
        case .logAIRequestContent: return "Include AI Request and Response Excerpts"
        case .logAIRequestContentSubtitle: return "Excerpts may contain private document text and chat messages. Turning this off leaves existing entries in the log. Review the log before sharing."
        case .aiProviders: return "AI Providers"
        case .aiProvidersHeaderSubtitle: return "Configure shared endpoints, API keys, and local provider access."
        case .apiKey: return "API Key"
        case .appLanguage: return "App Language"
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
        case .currentModel: return "Current Model"
        case .currentTab: return "Current Tab"
        case .currentVersion: return "Current Version"
        case .defaultHighlight: return "Default Highlight"
        case .defaultHighlightSubtitle: return "Pick the highlight color used by new markings."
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
        case .dictionaryPasscodeRequired: return "Enter credentials in Settings → Local Dictionary"
        case .dictionaryPasscodeInvalid: return "Invalid dictionary credentials or damaged file"
        case .dictionaryAutoPronunciation: return "Auto Pronunciation"
        case .dictionaryAutoPronunciationSubtitle: return "Play the dictionary's recording automatically when a word opens."
        case .dictionaryPronunciationAccent: return "Accent"
        case .dictionaryLoading: return "Loading dictionary…"
        case .dictionaryNoSelection: return "Select a word to look it up."
        case .dictionaryNotFound(let word): return "No entry for “\(word)”"
        case .dictionaryUnavailable: return "Choose a dictionary in Settings → Local Dictionary"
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
        case .generalHeaderSubtitle: return "Set interface, startup, and diagnostic preferences."
        case .aboutVellum: return "About Vellum"
        case .aboutAndUpdates: return "About & Updates"
        case .readerSettingsGroup: return "Reader"
        case .referenceGroup: return "Reference"
        case .preferencesGroup: return "Interface & startup"
        case .troubleshootingGroup: return "Troubleshooting"
        case .openingDocumentsGroup: return "Opening documents"
        case .selectionAndAnnotationGroup: return "Selection & annotation"
        case .dictionaryFilesGroup: return "Dictionary files"
        case .pronunciationGroup: return "Pronunciation"
        case .providerAndModelGroup: return "Provider & model"
        case .currentReleaseNotes: return "What’s New"
        case .localReleaseNotesUnavailable: return "Release notes are not included in this build."
        case .developmentBuild: return "Development"
        case .readingHeaderSubtitle: return "Set how PDFs open and respond while reading."
        case .dictionaryHeaderSubtitle: return "Manage local dictionaries and pronunciation preferences."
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
        case .modelChoicesHint: return "Fetched models will appear as choices for Current Model."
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
        case .openFileZoom: return "Open File Zoom"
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
        case .providerModelsHint: return "Fetch models to verify this provider and preview available choices."
        case .promptReset: return "Reset Prompt"
        case .promptTargetLanguage: return "Target Output Language"
        case .promptTemplate: return "Template"
        case .promptVariables: return "Variables"
        case .promptVariablesHint: return "Use variables like {{selectedText}} and {{targetLanguage}}."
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
        case .searchHighlights: return "Search highlighted text or page…"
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
        case .fileBatchOpenFailed(let opened, let failed): return "Opened \(opened) files; \(failed) files could not be opened"
        case .fileSessionRestoreFailed(let restored, let failed): return "Restored \(restored) tabs; \(failed) tabs could not be restored"
        case .closeFileFailureDetails: return "Close"
        case .aiLogOpenRejected: return "The system could not open the log file"
        case .highlightWithoutText: return "Highlight without extractable text"
        case .selected: return "Selected"
        case .selectHighlightColorHint: return "Select this highlight color"
        case .settings: return "Settings"
        case .settingsMenu: return "Settings..."
        case .shortcuts: return "Shortcuts"
        case .shortcutsHeaderSubtitle: return "Keyboard commands for reading, navigation, and settings."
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
        case .ai: return "AI"
        case .aiChatAssistant: return "助手"
        case .aiChatContext: return "上下文"
        case .aiChatPlaceholder: return "询问选中文本"
        case .aiChatSend: return "发送"
        case .aiChatThinking: return "思考中..."
        case .aiChatUser: return "你"
        case .aiConversation: return "AI 对话"
        case .aiConversationHistory: return "AI 对话"
        case .aiConversationHeaderSubtitle: return "选择选中文本对话使用的服务商、模型和提示词。"
        case .aiExplanation: return "AI 解释"
        case .aiExplanationHistory: return "AI 解释"
        case .aiExplanationHeaderSubtitle: return "选择选中文本解释使用的服务商、模型和提示词。"
        case .aiExplanationLoadingRequesting: return "正在请求模型"
        case .aiExplanationLoadingStage: return "阶段"
        case .aiExplanationPronunciation: return "发音"
        case .aiExplanationPronunciationAccent: return "口音"
        case .aiExplanationAutoPronunciation: return "自动发音"
        case .aiExplanationAutoPronunciationSubtitle: return "AI 解释显示后，自动朗读选中的单词或术语。"
        case .aiHeaderSubtitle: return "选择服务商，填写密钥，然后选择 Vellum 使用的模型。"
        case .aiLogsOpened: return "AI 请求日志已打开。"
        case .aiLogsCleared: return "AI 请求日志已清除。"
        case .aiLogsFailed(let error): return "日志操作失败：\(error)"
        case .aiRequestLogs: return "AI 请求日志"
        case .aiRequestLogsSubtitle: return "默认只记录状态码、耗时和错误类别等元数据。"
        case .logAIRequestContent: return "在日志中包含 AI 请求和回答片段"
        case .logAIRequestContentSubtitle: return "片段可能包含私密的文档内容和聊天消息。关闭后，已记录的片段仍会保留。分享前请检查日志。"
        case .aiProviders: return "AI 服务商"
        case .aiProvidersHeaderSubtitle: return "配置共享端点、API 密钥和本地服务商访问方式。"
        case .apiKey: return "API 密钥"
        case .appLanguage: return "应用语言"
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
        case .currentModel: return "当前模型"
        case .currentTab: return "当前标签页"
        case .currentVersion: return "当前版本"
        case .defaultHighlight: return "默认高亮"
        case .defaultHighlightSubtitle: return "选择新标注默认使用的高亮颜色。"
        case .defaultOpenMode: return "默认打开方式"
        case .defaultOpenModeSubtitle: return "选择打开命令把 PDF 放到哪里。"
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
        case .dictionaryPasscodeRequired: return "请在设置 → 本地词典中输入凭据"
        case .dictionaryPasscodeInvalid: return "词典凭据无效或文件已损坏"
        case .dictionaryAutoPronunciation: return "自动发音"
        case .dictionaryAutoPronunciationSubtitle: return "打开词条后自动播放词典自带的录音。"
        case .dictionaryPronunciationAccent: return "口音"
        case .dictionaryLoading: return "正在加载词典…"
        case .dictionaryNoSelection: return "请先选中要查询的单词。"
        case .dictionaryNotFound(let word): return "没有“\(word)”的词条"
        case .dictionaryUnavailable: return "请在设置 → 本地词典中选择词典"
        case .dictionaryFileUnavailable: return "无法访问词典文件"
        case .dictionaryUnsupportedFormat: return "不支持此词典格式"
        case .dictionaryDamaged: return "无法读取词典文件"
        case .dictionaryFailed(let message): return "查词失败：\(message)"
        case .dictionaryAudioUnavailable: return "此发音录音不可用。"
        case .dictionaryBack: return "返回上一词条"
        case .dictionaryClose: return "关闭词典"
        case .doubleClickAction: return "双击动作"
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
        case .generalHeaderSubtitle: return "设置界面、启动和诊断偏好。"
        case .aboutVellum: return "关于 Vellum"
        case .aboutAndUpdates: return "关于与更新"
        case .readerSettingsGroup: return "阅读器"
        case .referenceGroup: return "参考"
        case .preferencesGroup: return "界面与启动"
        case .troubleshootingGroup: return "故障排查"
        case .openingDocumentsGroup: return "打开文档"
        case .selectionAndAnnotationGroup: return "选择与批注"
        case .dictionaryFilesGroup: return "词典文件"
        case .pronunciationGroup: return "发音"
        case .providerAndModelGroup: return "服务商与模型"
        case .currentReleaseNotes: return "本次更新"
        case .localReleaseNotesUnavailable: return "此构建未附带更新说明。"
        case .developmentBuild: return "开发版"
        case .readingHeaderSubtitle: return "设置 PDF 的打开方式与阅读交互。"
        case .dictionaryHeaderSubtitle: return "管理本地词典并设置发音偏好。"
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
        case .modelChoicesHint: return "获取到的模型会作为当前模型的可选项显示。"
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
        case .openFileZoom: return "打开文件缩放"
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
        case .providerModelsHint: return "获取模型可以验证该服务商，并预览可用模型。"
        case .promptReset: return "重置提示词"
        case .promptTargetLanguage: return "目标输出语言"
        case .promptTemplate: return "模板"
        case .promptVariables: return "变量"
        case .promptVariablesHint: return "可以使用 {{selectedText}} 和 {{targetLanguage}} 这类变量。"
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
        case .searchHighlights: return "搜索高亮原文或页码…"
        case .noMatchingHighlights: return "没有匹配的高亮"
        case .noHighlightsInFile: return "当前 PDF 没有高亮"
        case .noTextToHighlight: return "请先选择要高亮的文字"
        case .noHighlightableText: return "选区内没有可高亮的文字"
        case .noHighlightsInSelection: return "所选范围内没有高亮"
        case .noTextToCopy: return "请先选择要复制的文字"
        case .noTextToSearch: return "请先选择要搜索的文字"
        case .noPreviousTextSelection: return "没有可恢复的选区"
        case .textCopied: return "已复制所选文字"
        case .textCopyFailed: return "剪贴板无法写入所选文字"
        case .noSearchQuery: return "尚未开始搜索"
        case .noSearchMatch: return "没有可选中的搜索结果"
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
        case .fileBatchOpenFailed(let opened, let failed): return "已打开 \(opened) 个文件，另有 \(failed) 个无法打开"
        case .fileSessionRestoreFailed(let restored, let failed): return "已恢复 \(restored) 个标签页，另有 \(failed) 个无法恢复"
        case .closeFileFailureDetails: return "关闭"
        case .aiLogOpenRejected: return "系统无法打开日志文件"
        case .highlightWithoutText: return "无可提取文字的高亮"
        case .selected: return "已选"
        case .selectHighlightColorHint: return "选择这个高亮颜色"
        case .settings: return "设置"
        case .settingsMenu: return "设置..."
        case .shortcuts: return "快捷键"
        case .shortcutsHeaderSubtitle: return "阅读、导航与设置的按键操作。"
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
