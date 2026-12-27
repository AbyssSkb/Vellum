@preconcurrency import AppKit
import PDFKit

final class VellumPDFView: PDFView {
    static let textSelectionNavigationKeys: Set<String> = ["h", "j", "k", "l", "w", "b", "e", "^", "$"]

    weak var appState: AppState?
    var saveBeforeDismantle: (() -> Void)?
    lazy var session = ReaderSession()
    let viewport = ViewportController()
    let overlays = OverlayCoordinator()
    let annotations = AnnotationController()
    lazy var selectionController = SelectionController(view: self)
    var searchController: PDFSearchController?
    weak var parkedDocument: PDFDocument?
    var explanationTrackingArea: NSTrackingArea?
    var isMouseSelectingText = false {
        didSet { updateSelectionEndpointOverlay() }
    }
    weak var configuredPDFScrollView: NSScrollView?
    var selectionEndpointOverlay: SelectionEndpointOverlay?
    private var textSelectionObservers: [NSObjectProtocol] = []

    func releaseTextLayoutCaches() {
        selectionController.cache.clear()
        selectionController.mouse.clearCache()
    }

    override var acceptsFirstResponder: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        observeTextSelection()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        observeTextSelection()
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            DispatchQueue.main.async { [weak self] in self?.updateSelectionEndpointOverlay() }
        }
        return accepted
    }

    deinit {
        textSelectionObservers.forEach(NotificationCenter.default.removeObserver)
    }

    private func observeTextSelection() {
        if #available(macOS 26, *) {
            // PDFKit's own visible-page observer starts Vision form recognition
            // and retains closed readers until that work drains. This is a reader:
            // keep native PDF widgets and our own observers, skip inferred forms.
            NotificationCenter.default.removeObserver(self, name: .PDFViewVisiblePagesChanged, object: self)
        }
        textSelectionObservers = [Notification.Name.PDFViewSelectionChanged, .PDFViewDocumentChanged,
                                  .PDFViewScaleChanged, .PDFViewVisiblePagesChanged].map { name in
            NotificationCenter.default.addObserver(forName: name, object: self, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if name == .PDFViewDocumentChanged {
                        self.dismissDictionaryPopover(restoreFocus: false)
                        self.clearPDFReferences()
                        self.selectionController.saved = nil
                        self.selectionController.navigation = nil
                        self.releaseTextLayoutCaches()
                    } else if name == .PDFViewSelectionChanged {
                        self.selectionController.selectionDidChange()
                    }
                    self.updateSelectionEndpointOverlay()
                }
            }
        }
    }

    var isAIInteractionActive: Bool {
        overlays.aiInteraction.isActive
    }

    var hasNavigableTextSelection: Bool {
        guard let selection = currentSelection else { return false }
        if selection.string?.isEmpty == false {
            return true
        }

        return selection.pages.contains { page in
            !selection.bounds(for: page).isEmpty
        }
    }

    var hasSearchTextTarget: Bool {
        searchController?.hasTextTarget == true
    }

    var hasAnyTextSelection: Bool {
        currentSelection != nil
    }

    var isPageOverviewActive: Bool {
        overlays.pageOverviewController != nil
    }

    var documentKey: String? {
        document?.documentURL?.standardizedFileURL.path
    }

    func handleTextSelectionKeyEvent(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
              let rawKey = event.charactersIgnoringModifiers,
              !rawKey.isEmpty else {
            return false
        }

        return handleTextSelectionKey(rawKey, eventType: event.type)
    }

    func handleTextSelectionKey(_ rawKey: String, eventType: NSEvent.EventType) -> Bool {
        handleTextSelectionKey(rawKey, eventType: eventType, count: 1)
    }

    func handleTextSelectionKey(_ rawKey: String, eventType: NSEvent.EventType, count: Int) -> Bool {
        guard rawKey != "K" else { return false }
        let key = rawKey.lowercased()

        if key == "\u{1b}" {
            let canHandleSearchEscape = searchController?.canHandleEscape == true
            guard hasAnyTextSelection || canHandleSearchEscape else { return false }
            if eventType == .keyDown {
                if overlays.dictionaryAccessTask != nil || overlays.dictionaryAccessCompletion != nil {
                    dismissDictionaryPopover(restoreFocus: false)
                }
                if hasAnyTextSelection {
                    clearTextSelectionForVimNavigation()
                } else if searchController?.handleEscape() == true {
                    focus()
                }
            }
            return true
        }

        guard Self.textSelectionNavigationKeys.contains(key), hasNavigableTextSelection else { return false }

        switch eventType {
        case .keyDown:
            beginInteractionAtReadingPosition()
            stopScrollAnimation()
            stopZoomState()
            let previous = readingDestination()
            _ = vimNavigateTextSelection(key, count: count)
            scheduleReadingPositionReport(userNavigated: readingPositionChanged(from: previous))
            return true
        case .keyUp:
            return true
        default:
            return false
        }
    }

    func clearTextSelectionForVimNavigation() {
        stopScrollAnimation()
        selectionController.navigation = nil
        clearSelection()
        needsDisplay = true
        focus()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            clearPDFReferences()
            dismissDictionaryPopover(restoreFocus: false)
        }
        cancelWordJump()
        window?.acceptsMouseMovedEvents = true
        configurePDFScrollers()
        updateExplanationTrackingArea()
        selectionController.mouse.resetGesture()
        if appState?.isOutlineVisible != true {
            focus()
        }
        DispatchQueue.main.async { [weak self] in
            self?.configurePDFScrollers()
            self?.scheduleReadingPositionReport()
        }
    }

    override func layout() {
        super.layout()
        overlays.wordJumpController?.cancelIfViewportChanged()
        configurePDFScrollersIfNeeded()
        updateAIFloatingOverlayFrames()
        updateDictionaryOverlayFrame()
        overlays.referenceController?.layoutPreview()
        updateSelectionEndpointOverlay()
        scheduleReadingPositionReport()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateExplanationTrackingArea()
    }

    func focus() {
        guard appState == nil || appState?.activeReaderController === self,
              appState?.hasBlockingReaderPresentation != true, let window else { return }
        appState?.recordReadingFocusIntent(outline: false)
        window.makeFirstResponder(self)
        updateSelectionEndpointOverlay()
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned {
            cancelLinkPreview()
            cancelWordJump()
            appState?.keyboardController.cancelInput()
            selectionEndpointOverlay?.isHidden = true
        }
        return resigned
    }

    func vimCopySelection() {
        let selectionText = currentSelection?.string?.nilIfEmpty
        guard let selectedText = selectionText ?? searchController?.activeSearchSelection?.string?.nilIfEmpty else {
            showNotification(AppUILanguage.saved().text(.noTextToCopy), kind: .warning)
            return
        }

        let result = NSPasteboard.general.copyText(selectedText, confirmation: .textCopied, language: .saved())
        if result.kind == .success, selectionText != nil {
            clearTextSelectionForVimNavigation()
        }
        VellumToast.show(result, in: window)
    }

    override func keyDown(with event: NSEvent) {
        if appState?.handleKeyEvent(event) == true {
            return
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if appState?.handleKeyEvent(event) == true {
            return
        }
        super.keyUp(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateHoveredAIExplanation(for: event)
    }

    override func mouseDown(with event: NSEvent) {
        cancelWordJump()
        appState?.keyboardController.cancelInput()
        focus()
        beginInteractionAtReadingPosition()
        stopScrollAnimation()
        stopZoomState()
        isMouseSelectingText = true
        selectionController.mouse.doubleClickPoint = doubleClickTextSelectionPoint(for: event)
        selectionController.mouse.horizontalOrigin = clickHorizontalOriginToPreserve(for: event)
        selectionController.mouse.handledDoubleClick = false
        selectionController.mouse.didDrag = false
        searchController?.markReaderNavigated()
        selectionController.navigation = nil
        endAIInteraction()
        let navigationLink = linkAnnotation(at: convert(event.locationInWindow, from: nil))
        let clickedInternalLink = recordJumpSourceIfNeededForLinkClick(with: event)
        if clickedInternalLink {
            invalidatePendingViewportNavigation()
        }
        if handleDoubleClickTextSelectionMouseDown(with: event) {
            return
        }
        if selectionController.trackMouseTextSelection(from: event) {
            return
        }
        let previous = readingDestination()
        super.mouseDown(with: event)
        restoreHorizontalOrigin(selectionController.mouse.horizontalOrigin)
        if clickedInternalLink, let navigationLink {
            let generation = viewport.generation
            DispatchQueue.main.async { [weak self, weak navigationLink] in
                guard let self, let navigationLink else { return }
                self.reportInternalLinkNavigation(navigationLink, from: previous, generation: generation)
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        selectionController.prepareMouseTextSelectionDrag()
        super.mouseDragged(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        cancelWordJump()
        beginInteractionAtReadingPosition()
        stopScrollAnimation()
        stopZoomState()

        if explainSelectedTextIfNeededForMiddleClick(with: event) {
            return
        }

        super.otherMouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        cancelWordJump()
        let pointInView = convert(event.locationInWindow, from: nil)
        let menu = super.menu(for: event) ?? NSMenu()

        guard let selection = currentSelection,
              selection.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false,
              selectionCovers(pointInView, selection: selection) else {
            return menu
        }

        if menu.items.isEmpty == false {
            menu.addItem(.separator())
        }

        let language = AppUILanguage.saved()
        let chatItem = NSMenuItem(
            title: language.text(.aiConversation),
            action: #selector(openAIConversationFromContextMenu),
            keyEquivalent: "i"
        )
        chatItem.target = self
        chatItem.image = NSImage(systemSymbolName: "bubble.left.and.bubble.right", accessibilityDescription: nil)
        menu.addItem(chatItem)

        return menu
    }

    override func scrollWheel(with event: NSEvent) {
        cancelWordJump()
        guard !isPageOverviewActive else { return }
        beginInteractionAtReadingPosition(cancelNativeScroll: false)
        stopScrollAnimation()
        stopZoomState()
        searchController?.markReaderNavigated()
        let previous = readingDestination()
        super.scrollWheel(with: event)
        scheduleReadingPositionReport(userNavigated: readingPositionChanged(from: previous))
    }

    override func magnify(with event: NSEvent) {
        cancelWordJump()
        guard !isPageOverviewActive else { return }
        beginInteractionAtReadingPosition()
        stopScrollAnimation()
        stopZoomState()
        searchController?.markReaderNavigated()
        super.magnify(with: event)
    }

    override func smartMagnify(with event: NSEvent) {
        cancelWordJump()
        guard !isPageOverviewActive else { return }
        beginInteractionAtReadingPosition()
        stopScrollAnimation()
        stopZoomState()
        searchController?.markReaderNavigated()
        super.smartMagnify(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        let handledDoubleClick = selectionController.mouse.handledDoubleClick
        self.selectionController.mouse.handledDoubleClick = false
        if !handledDoubleClick {
            super.mouseUp(with: event)
        }
        finishMouseSelectionSequence()
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if overlays.aiInteraction.hoveredAnnotation != nil {
            scheduleHoverPopoverHide()
        }
    }

    func updateExplanationTrackingArea() {
        if let explanationTrackingArea {
            removeTrackingArea(explanationTrackingArea)
            self.explanationTrackingArea = nil
        }

        guard window != nil else { return }

        let trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        explanationTrackingArea = trackingArea
    }

    func configurePDFScrollers() {
        guard let scrollView = pdfScrollView else { return }
        PDFOverlayScrollerStyleLock.install(on: scrollView)
        if scrollView.scrollerStyle != .overlay {
            scrollView.scrollerStyle = .overlay
        }
        if scrollView.scrollerKnobStyle != .default {
            scrollView.scrollerKnobStyle = .default
        }
        if !scrollView.autohidesScrollers {
            scrollView.autohidesScrollers = true
        }
        if !scrollView.hasVerticalScroller {
            scrollView.hasVerticalScroller = true
        }
        if !scrollView.hasHorizontalScroller {
            scrollView.hasHorizontalScroller = true
        }
        if scrollView.drawsBackground {
            scrollView.drawsBackground = false
        }
        if scrollView.backgroundColor != .clear {
            scrollView.backgroundColor = .clear
        }
        scrollView.verticalScrollElasticity = .automatic
        scrollView.usesPredominantAxisScrolling = true
        configuredPDFScrollView = scrollView
        viewport.persistence.observe(scrollView, in: self)
    }

    func configurePDFScrollersIfNeeded() {
        guard let scrollView = pdfScrollView else { return }
        guard configuredPDFScrollView !== scrollView else {
            viewport.persistence.observe(scrollView, in: self)
            return
        }
        configurePDFScrollers()
    }

}

extension VellumPDFView: ReaderController {}
