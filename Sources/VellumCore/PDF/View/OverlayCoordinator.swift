@preconcurrency import AppKit
import PDFKit

@MainActor
final class OverlayCoordinator {
    let aiInteraction = AIInteractionState()
    var aiOrigin: ReaderFocusBookmark?
    var dictionaryOrigin: ReaderFocusBookmark?
    var pageOverviewController: PageOverviewController? {
        didSet {
            let reader = (pageOverviewController ?? oldValue)?.overlay.superview as? VellumPDFView
            reader?.updateSelectionEndpointOverlay()
        }
    }
    var finishingPageOverviewGeneration: Int?
    private(set) var wordJumpController: PDFWordJumpController?
    var referenceController: PDFReferenceController?
    var dictionaryAccessTask: Task<Void, Never>?
    var dictionaryAccessCompletion: (() -> Void)?
    var dictionaryTrail: DictionaryLookupTrail?
    var dictionaryOverlay: NSView?
    var dictionaryPreferredHeight: CGFloat = 160
    nonisolated(unsafe) var dictionaryDismissMonitor: Any?
    nonisolated(unsafe) var dictionaryLifecycleObservers: [NSObjectProtocol] = []

    deinit {
        dictionaryAccessTask?.cancel()
        if let dictionaryDismissMonitor { NSEvent.removeMonitor(dictionaryDismissMonitor) }
        dictionaryLifecycleObservers.forEach(NotificationCenter.default.removeObserver)
    }

    // Only work that survives suspension can pin a reader. An overview still
    // needs PDFKit for one turn after its controller releases the selection.
    var needsAttachedDocument: Bool {
        aiInteraction.isActive || aiInteraction.requestTask != nil
            || pageOverviewController != nil || finishingPageOverviewGeneration != nil
    }

    func suspend(in reader: VellumPDFView) {
        reader.dismissDictionaryPopover(restoreFocus: false)
        reader.cancelLinkPreview()
        reader.cancelWordJump()
    }

    func close(in reader: VellumPDFView) {
        suspend(in: reader)
        referenceController = nil
        wordJumpController = nil
        reader.endAIInteraction()
        aiInteraction.clearSuppressedHover()
        reader.cancelPageOverview()
    }

    func prepareForAIHover(in reader: VellumPDFView) -> Bool {
        guard !reader.isDictionaryInteractionActive else { return false }
        if (aiInteraction.activeExplanationModel != nil || aiInteraction.activeConversationModel != nil),
           aiInteraction.hoveredAnnotation == nil { return false }
        if reader.isWordJumpActive || reader.isMouseSelectingText
            || reader.currentSelection != nil || NSEvent.pressedMouseButtons != 0 {
            reader.endAIInteraction()
            return false
        }
        return true
    }

    func prepareForAI(in reader: VellumPDFView) -> Bool {
        guard let window = reader.window else { return false }
        let origin = aiOrigin ?? ReaderFocusBookmark(window: window, state: reader.appState)
        reader.endAIInteraction()
        reader.dismissDictionaryPopover(restoreFocus: false)
        aiOrigin = origin
        return true
    }

    func prepareForReadingOverlay(in reader: VellumPDFView) {
        reader.stopScrollAnimation()
        reader.stopZoomState()
        reader.endAIInteraction()
    }

    func prepareForPageOverview(in reader: VellumPDFView) {
        prepareForReadingOverlay(in: reader)
        reader.cancelPageOverview()
    }

    func cancelDictionaryLookup(in reader: VellumPDFView) {
        reader.cancelWordJump()
        reader.dismissDictionaryPopover(restoreFocus: false)
    }

    func prepareForDictionaryLookup(in reader: VellumPDFView) {
        reader.cancelWordJump()
        reader.cancelLinkPreview()
        prepareForReadingOverlay(in: reader)
        cancelDictionaryAccess()
    }

    func cancelDictionaryAccess() {
        dictionaryAccessTask?.cancel()
        dictionaryAccessTask = nil
        dictionaryAccessCompletion = nil
    }

    func beginWordJump(_ mode: PDFWordJumpController.Mode, in reader: VellumPDFView) {
        defer { reader.updateSelectionEndpointOverlay() }
        wordJumpController?.cancel()
        guard let document = reader.document else { return }
        reader.cancelLinkPreview()
        reader.beginInteractionAtReadingPosition()
        prepareForReadingOverlay(in: reader)
        reader.focus()
        if wordJumpController == nil { wordJumpController = PDFWordJumpController(pdfView: reader) }
        wordJumpController?.begin(mode: mode, document: document)
    }

    func showReference(_ content: PDFReferenceContent, sourceRect: NSRect?, in reader: VellumPDFView) {
        if referenceController == nil { referenceController = PDFReferenceController(reader: reader) }
        referenceController?.show(content, sourceRect: sourceRect)
    }
}
