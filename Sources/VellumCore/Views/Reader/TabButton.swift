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
            if isSelected {
                JoinedTabShape()
                    .fill(VellumColors.panelColor)
                    .padding(.top, 5)
                    .padding(.bottom, TabStrip.canvasLipHeight)
                    .allowsHitTesting(false)
            } else if isHovered {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(VellumColors.panelColor.opacity(0.5))
                    .padding(.horizontal, 2)
                    .padding(.vertical, 6)
                    .allowsHitTesting(false)
            }
        }
        .onHover { isHovered = $0 }
        .animation(.easeInOut(duration: 0.12), value: isHovered)
        .animation(.easeInOut(duration: 0.1), value: isCloseHovered)
    }
}

/// Only the painted shoulders extend into the gutter; tab hit areas stay rectangular.
private struct JoinedTabShape: Shape {
    func path(in rect: CGRect) -> Path {
        let r = min(7, rect.width / 3, rect.height / 2)
        let (left, right, top, bottom) = (rect.minX, rect.maxX, rect.minY, rect.maxY)
        var p = Path()
        p.move(to: CGPoint(x: left - r, y: bottom))
        p.addQuadCurve(to: CGPoint(x: left, y: bottom - r), control: CGPoint(x: left, y: bottom))
        p.addLine(to: CGPoint(x: left, y: top + r))
        p.addQuadCurve(to: CGPoint(x: left + r, y: top), control: CGPoint(x: left, y: top))
        p.addLine(to: CGPoint(x: right - r, y: top))
        p.addQuadCurve(to: CGPoint(x: right, y: top + r), control: CGPoint(x: right, y: top))
        p.addLine(to: CGPoint(x: right, y: bottom - r))
        p.addQuadCurve(to: CGPoint(x: right + r, y: bottom), control: CGPoint(x: right, y: bottom))
        p.closeSubpath()
        return p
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
