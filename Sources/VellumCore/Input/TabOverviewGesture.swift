@preconcurrency import AppKit

@MainActor
final class TabOverviewGesture {
    private enum Phase { case idle, armed, active }
    private var phase = Phase.idle
    private let delay: TimeInterval
    private weak var reader: ReaderController?
    private var origin: ReaderFocusBookmark?
    private var cancelledRelease = false
    private weak var cancelledWindow: NSWindow?
    nonisolated(unsafe) private var timer: Timer?

    var inProgress: Bool { phase != .idle }

    init(delay: TimeInterval) { self.delay = delay }

    deinit { timer?.invalidate() }

    func handle(_ key: String, event: NSEvent, delegate: KeyboardControllerDelegate?,
                activate: @escaping @MainActor () -> Void) -> Bool {
        if key == "\u{1b}", event.type == .keyDown, inProgress {
            let target = origin
            cancelledRelease = true
            cancelledWindow = event.window
            cancel()
            target?.restore(in: event.window, state: delegate as? AppState)
            return true
        }
        if key == "\t" {
            switch event.type {
            case .keyDown:
                guard !event.isARepeat, !inProgress else { return true }
                cancelledRelease = false
                cancelledWindow = nil
                phase = .armed
                reader = delegate?.activeReaderController
                origin = ReaderFocusBookmark(window: event.window, state: delegate as? AppState)
                let timer = Timer(timeInterval: delay, repeats: false) { _ in
                    MainActor.assumeIsolated { activate() }
                }
                self.timer = timer
                RunLoop.main.add(timer, forMode: .common)
                return true
            case .keyUp:
                if cancelledRelease {
                    cancelledRelease = false
                    return event.window === cancelledWindow
                }
                guard inProgress else { return false }
                let commit = phase == .active
                let owner = reader
                reset()
                if commit {
                    owner?.finishPageOverview()
                    delegate?.focusReaderContent()
                } else {
                    delegate?.switchReadingFocus()
                }
                return true
            default: return false
            }
        }
        guard inProgress else { return false }
        if event.type == .keyDown, let navigation = Self.navigation(key) {
            if phase == .armed { activate() }
            if phase == .active { _ = reader?.movePageOverview(navigation) }
        }
        return true
    }

    func begin() -> Bool {
        guard phase == .armed else { return false }
        timer?.invalidate()
        timer = nil
        guard reader?.beginPageOverview() == true else { reset(); return false }
        phase = .active
        return true
    }

    func cancel() {
        let owner = phase == .active ? reader : nil
        reset()
        owner?.cancelPageOverview()
    }

    private func reset() {
        timer?.invalidate()
        timer = nil
        phase = .idle
        reader = nil
        origin = nil
    }

    private static func navigation(_ key: String) -> PageOverviewNavigation? {
        switch key.lowercased() {
        case "h": .previous
        case "l": .next
        case "k": .previousRow
        case "j": .nextRow
        default: nil
        }
    }
}
