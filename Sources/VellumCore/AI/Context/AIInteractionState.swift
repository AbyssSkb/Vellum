@preconcurrency import AppKit
import PDFKit

@MainActor
final class AIInteractionState {
    var explanationOverlay: NSView?
    var activeExplanationModel: AIExplanationPopoverModel?
    var conversationOverlay: NSView?
    var activeConversationModel: AIConversationPopoverModel?
    var activeSelection: PDFSelection?
    private(set) var requestTask: Task<Void, Never>?
    private var requestID: UUID?
    weak var activeWebView: AIExplanationWebView?
    var continuousScrollKey: String?
    var continuousScrollKeyCode: UInt16?
    var pendingPopoverContentHeight: CGFloat?
    var popoverHeightUpdateWorkItem: DispatchWorkItem?
    weak var hoveredAnnotation: PDFAnnotation?
    var hoveredText: String?
    var hoveredKey: String?
    var suppressedHoverKey: String?
    weak var suppressedHoverAnnotation: PDFAnnotation?
    var suppressedHoverText: String?
    var hoverPopoverHideWorkItem: DispatchWorkItem?
    var floatingOverlayDismissMonitor: Any?
    var floatingOverlayLifecycleObservers: [NSObjectProtocol] = []

    var isActive: Bool {
        explanationOverlay?.superview != nil
            || activeExplanationModel != nil
            || conversationOverlay?.superview != nil
            || activeConversationModel != nil
    }

    func startRequest(_ perform: @escaping @MainActor (UUID) async -> Void) {
        requestTask?.cancel()
        let id = UUID()
        requestID = id
        requestTask = Task { [weak self] in
            guard !Task.isCancelled, self?.ownsRequest(id) == true else { return }
            await perform(id)
            guard let self, ownsRequest(id) else { return }
            requestID = nil
            requestTask = nil
        }
    }

    func ownsRequest(_ id: UUID) -> Bool {
        requestID == id
    }

    func cancelRequest() {
        requestID = nil
        requestTask?.cancel()
        requestTask = nil
        if let model = activeConversationModel, model.isSending {
            if let last = model.messages.last, last.role == .assistant, last.content.isEmpty {
                model.messages.removeLast()
                model.refreshPreferredHeight()
            }
            model.isSending = false
        }
    }

    func clearPopoverState() {
        activeSelection = nil
        popoverHeightUpdateWorkItem?.cancel()
        popoverHeightUpdateWorkItem = nil
        pendingPopoverContentHeight = nil
        if let floatingOverlayDismissMonitor {
            NSEvent.removeMonitor(floatingOverlayDismissMonitor)
        }
        floatingOverlayDismissMonitor = nil
        floatingOverlayLifecycleObservers.forEach(NotificationCenter.default.removeObserver)
        floatingOverlayLifecycleObservers = []
        explanationOverlay?.removeFromSuperview()
        explanationOverlay = nil
        activeExplanationModel = nil
        conversationOverlay?.removeFromSuperview()
        conversationOverlay = nil
        activeConversationModel = nil
        activeWebView = nil
        hoveredAnnotation = nil
        hoveredText = nil
        hoveredKey = nil
    }

    func clearSuppressedHover() {
        suppressedHoverKey = nil
        suppressedHoverAnnotation = nil
        suppressedHoverText = nil
    }
}
