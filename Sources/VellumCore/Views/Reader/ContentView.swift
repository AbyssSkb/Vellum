@preconcurrency import AppKit
import SwiftUI

public struct ContentView: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage(AppPreferenceKeys.appLanguage) private var appLanguage = AppUILanguage.systemDefault().rawValue
    @AppStorage(AppPreferenceKeys.outlineWidth) private var preferredOutlineWidth: Double?
    @GestureState private var outlineDragOffset: CGFloat = 0

    public init() {}

    public var body: some View {
        GeometryReader { geometry in
            let emptyLayout = EmptyReaderLayout(size: geometry.size)
            let maximumWidth = min(520, geometry.size.width / 2)
            let clamped = { (width: CGFloat) in min(maximumWidth, max(200, width)) }
            let restingWidth = clamped(preferredOutlineWidth ?? 256)
            let outlineWidth = clamped(restingWidth + outlineDragOffset)

            ZStack {
                VStack(spacing: 0) {
                    if appState.hasOpenTabs {
                        TabStrip(edgeInset: emptyLayout.inset, outlineWidth: appState.isOutlineVisible ? outlineWidth : 0)
                    }

                    HStack(spacing: 0) {
                        if appState.isOutlineVisible, appState.hasOpenTabs {
                            OutlineSidebar(tab: appState.selectedTab)
                                .frame(width: outlineWidth)
                                .overlay(alignment: .trailing) {
                                    OutlineResizeGrip(width: outlineWidth, reset: { preferredOutlineWidth = nil }) { delta in
                                        preferredOutlineWidth = clamped(restingWidth + delta)
                                    }
                                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                                        .updating($outlineDragOffset) { value, offset, _ in
                                            offset = value.translation.width
                                        }
                                        .onEnded { value in
                                            preferredOutlineWidth = clamped(restingWidth + value.translation.width)
                                        })
                                }
                        }

                        ReaderStack(emptyScale: emptyLayout.scale)
                    }
                    .clipped()
                }
                .allowsHitTesting(appState.presentedReaderList?.blocksBackgroundInteraction != true)
                .accessibilityHidden(appState.presentedReaderList?.blocksBackgroundInteraction == true)

                ReaderListOverlay()
            }
            .overlay(alignment: .top) {
                TitlebarDragRegion(hasOpenTabs: appState.hasOpenTabs)
                    .frame(height: 46)
            }
            .foregroundStyle(VellumColors.foregroundColor)
            .tint(VellumColors.blueColor)
            .background(appState.hasOpenTabs ? VellumColors.panelColor : VellumColors.backgroundColor)
            .preferredColorScheme(.dark)
            .environment(\.appUILanguage, AppUILanguage.saved(rawValue: appLanguage))
            .background(WindowChromeConfigurator(appState: appState))
        }
        .ignoresSafeArea(.container, edges: .top)
        .onOpenURL { url in
            guard url.isFileURL else { return }
            OpenURLRelay.shared.open([url])
        }
        .onAppear {
            appState.restorePreviousTabsIfNeeded()
            appState.pdfQuickOpenSearch.startIndexing()
        }
    }
}

struct ReaderListOverlay: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        Group {
            switch appState.presentedReaderList {
            case .tabs:
                TabSwitcherOverlay().clipped().padding(.top, 46)
            case .conversationHistory:
                AIConversationHistorySwitcherOverlay()
            case .explanationHistory:
                AIExplanationHistorySwitcherOverlay()
            case .highlights:
                HighlightSwitcherOverlay()
            case .quickOpen:
                PDFQuickOpenOverlay(search: appState.pdfQuickOpenSearch)
            case nil:
                EmptyView()
            }
        }
        // Escape and the same shortcut can arrive before SwiftUI draws the closed state.
        .id(appState.readerListGeneration)
    }
}

private struct OutlineResizeGrip: View {
    @Environment(\.appUILanguage) private var language
    @State private var hovered = false
    let width: CGFloat
    let reset: () -> Void
    let adjust: (CGFloat) -> Void

    var body: some View {
        Color.clear
            .frame(width: 8)
            .overlay(alignment: .trailing) {
                Rectangle()
                    .fill(hovered ? VellumColors.blueColor : VellumColors.borderColor)
                    .frame(width: 1)
            }
            .contentShape(Rectangle())
            .pointerStyle(.columnResize)
            .onHover { hovered = $0 }
            .onTapGesture(count: 2, perform: reset)
            .help(language.text(.contentsWidthHint))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(language.text(.contentsWidth))
            .accessibilityValue(Text(verbatim: "\(Int(width.rounded()))"))
            .accessibilityAction(named: Text(language.text(.resetContentsWidth)), reset)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(24)
                case .decrement: adjust(-24)
                @unknown default: break
                }
            }
    }
}

struct WindowChromeConfigurator: NSViewRepresentable {
    weak var appState: AppState?

    func makeNSView(context: Context) -> ChromeView {
        let view = ChromeView()
        view.appState = appState
        return view
    }

    func updateNSView(_ nsView: ChromeView, context: Context) {
        nsView.appState = appState
        nsView.configureWindow()
    }

    class ChromeView: NSView {
        weak var appState: AppState?
        private var observedTrafficLightViews: [(view: NSView, postsChanges: Bool)] = []
        private var isTrafficLightLayoutScheduled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopObservingTrafficLightFrames()
            configureWindow()
        }

        override func layout() {
            super.layout()
            guard let window else { return }
            centerTrafficLights(in: window)
        }

        func configureWindow() {
            guard let window else { return }
            appState?.readerWindow = window

            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.toolbar = nil
            window.isMovableByWindowBackground = false
            window.isOpaque = false
            window.backgroundColor = .clear
            scheduleTrafficLightLayout()
        }

        @objc private func trafficLightFrameDidChange(_ notification: Notification) {
            scheduleTrafficLightLayout()
        }

        private func scheduleTrafficLightLayout() {
            // Native titlebar controls can reflow without the window being resized.
            guard !isTrafficLightLayoutScheduled else { return }
            isTrafficLightLayoutScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isTrafficLightLayoutScheduled = false
                guard let window = self.window else { return }
                self.centerTrafficLights(in: window)
            }
        }

        private func stopObservingTrafficLightFrames() {
            for (view, postsChanges) in observedTrafficLightViews {
                NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: view)
                view.postsFrameChangedNotifications = postsChanges
            }
            observedTrafficLightViews.removeAll()
        }

        private func centerTrafficLights(in window: NSWindow) {
            let buttons = [
                window.standardWindowButton(.closeButton),
                window.standardWindowButton(.miniaturizeButton),
                window.standardWindowButton(.zoomButton)
            ].compactMap { $0 }
            guard let referenceButton = buttons.first else { return }
            if let titlebar = referenceButton.superview, let container = titlebar.superview {
                let views = [titlebar, container] + buttons
                if !observedTrafficLightViews.map(\.view).elementsEqual(views, by: { $0 === $1 }) {
                    stopObservingTrafficLightFrames()
                    for view in views {
                        observedTrafficLightViews.append((view, view.postsFrameChangedNotifications))
                        view.postsFrameChangedNotifications = true
                        NotificationCenter.default.addObserver(
                            self, selector: #selector(trafficLightFrameDidChange),
                            name: NSView.frameDidChangeNotification, object: view
                        )
                    }
                }
            }
            let containerHeight = referenceButton.superview?.bounds.height ?? referenceButton.frame.maxY

            let targetCenterFromTop: CGFloat = 23
            let leftInset: CGFloat = 22
            let y = containerHeight - targetCenterFromTop - referenceButton.frame.height / 2

            for index in buttons.indices {
                let origin = NSPoint(x: leftInset + CGFloat(index) * 20, y: y)
                if buttons[index].frame.origin != origin {
                    buttons[index].setFrameOrigin(origin)
                }
            }
        }
    }
}
