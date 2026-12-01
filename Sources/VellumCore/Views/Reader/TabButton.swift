@preconcurrency import AppKit
import SwiftUI

struct TabButton: View {
    @Environment(\.appUILanguage) private var language
    @EnvironmentObject private var appState: AppState
    let tab: PDFTab
    let isSelected: Bool
    let width: CGFloat
    @State private var isHovered = false
    @State private var isCloseHovered = false

    var body: some View {
        let surface = UnevenRoundedRectangle(topLeadingRadius: 7, topTrailingRadius: 7, style: .continuous)
        let showsCloseButton = isSelected || isHovered

        HStack(spacing: width < 70 ? 4 : 7) {
            ClippedTabTitle(title: tab.title, isSelected: isSelected, isHovered: isHovered)
                .frame(maxWidth: .infinity, alignment: .leading)
                .clipped()

            if width >= 90 {
                Button {
                    appState.closeTab(tab.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(isCloseHovered ? VellumColors.foregroundColor : VellumColors.mutedColor)
                        .frame(width: 24, height: 24)
                        .background(isCloseHovered ? VellumColors.panelElevatedColor : .clear,
                                    in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(showsCloseButton ? 1 : 0)
                .disabled(!showsCloseButton)
                .accessibilityHidden(!showsCloseButton)
                .help(language.text(.closeTab))
                .accessibilityLabel(language.text(.closeTabNamed(tab.title)))
                .onHover { isCloseHovered = $0 }
            }
        }
        .padding(.leading, width < 70 ? 6 : 12)
        .padding(.trailing, width >= 90 ? 8 : (width < 70 ? 6 : 12))
        .frame(width: width, height: 46)
        .contentShape(Rectangle())
        .onTapGesture {
            if !isSelected {
                appState.selectTab(tab.id)
            }
        }
        .background(
            TabMiddleClickMonitor {
                appState.closeTab(tab.id)
            }
        )
        .help(tab.title)
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction {
            appState.selectTab(tab.id)
        }
        .background {
            surface
                .fill(isSelected ? VellumColors.panelColor : isHovered ? VellumColors.panelColor.opacity(0.5) : .clear)
                .padding(.top, 5)
                .allowsHitTesting(false)
        }
        .onHover { isHovered = $0 }
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .animation(.easeInOut(duration: 0.1), value: isCloseHovered)
    }
}

private struct TabMiddleClickMonitor: NSViewRepresentable {
    let onMiddleClick: () -> Void

    func makeNSView(context: Context) -> TabMiddleClickMonitorView {
        let view = TabMiddleClickMonitorView()
        view.onMiddleClick = onMiddleClick
        return view
    }

    func updateNSView(_ view: TabMiddleClickMonitorView, context: Context) {
        view.onMiddleClick = onMiddleClick
    }

    static func dismantleNSView(_ view: TabMiddleClickMonitorView, coordinator: ()) {
        view.stopMonitoring()
    }
}

private final class TabMiddleClickMonitorView: NSView {
    var onMiddleClick: (() -> Void)?
    private var eventMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        startMonitoring()
    }

    func startMonitoring() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown]) { [weak self] event in
            self?.handle(event) ?? event
        }
    }

    func stopMonitoring() {
        if let eventMonitor {
            NSEvent.removeMonitor(eventMonitor)
        }
        eventMonitor = nil
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard event.buttonNumber == 2,
              let window,
              event.window === window else {
            return event
        }

        let point = convert(event.locationInWindow, from: nil)
        guard bounds.contains(point) else { return event }

        onMiddleClick?()
        return nil
    }
}
