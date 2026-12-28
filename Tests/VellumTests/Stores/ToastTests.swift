import AppKit
import SwiftUI
import Testing
@testable import VellumCore

@MainActor
struct ToastTests {
    @Test(arguments: [false, true])
    func toastRendersAboveSwiftUIContent(fullSizeContent: Bool) async throws {
        let window = makeWindow()
        defer { window.close() }
        if fullSizeContent { window.styleMask.insert(.fullSizeContentView) }
        let host = NSHostingView(rootView: Color.white)
        window.contentView = host
        window.orderFront(nil)
        #expect(host.bounds.width > 100 && host.bounds.height > 100)
        VellumToast.show("No links in view", in: window)
        try await Task.sleep(for: .milliseconds(250))
        let toast = try #require(currentToast(in: window))
        #expect(toast.frame.width > 100)
        #expect(toast.alphaValue > 0.9)
        #expect(toast.layer?.cornerRadius == toast.bounds.height / 2)
        #expect(host.bounds.contains(host.convert(toast.bounds, from: toast)))
        let frameView = try #require(host.superview)
        let bitmap = try #require(frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds))
        frameView.cacheDisplay(in: frameView.bounds, to: bitmap)
        let point = frameView.convert(NSPoint(x: 4, y: toast.bounds.midY), from: toast)
        let x = Int(point.x * CGFloat(bitmap.pixelsWide) / frameView.bounds.width)
        let y = Int((frameView.bounds.height - point.y) * CGFloat(bitmap.pixelsHigh) / frameView.bounds.height)
        let pixel = try #require(bitmap.colorAt(x: x, y: y))
        let rgb = try #require(pixel.usingColorSpace(.sRGB))
        #expect(rgb.redComponent < 0.4 && rgb.greenComponent < 0.4 && rgb.blueComponent < 0.4)
        let corner = frameView.convert(NSPoint(x: 4, y: 4), from: toast)
        let cornerPixel = try #require(bitmap.colorAt(
            x: Int(corner.x * CGFloat(bitmap.pixelsWide) / frameView.bounds.width),
            y: Int((frameView.bounds.height - corner.y) * CGFloat(bitmap.pixelsHigh) / frameView.bounds.height)
        )?.usingColorSpace(.sRGB))
        #expect(cornerPixel.redComponent > 0.8 && cornerPixel.greenComponent > 0.8 && cornerPixel.blueComponent > 0.8)

        window.setContentSize(NSSize(width: 320, height: 480))
        frameView.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(50))
        let resizedFrame = host.convert(toast.bounds, from: toast)
        #expect(host.bounds.width == 320)
        #expect(resizedFrame.width > 100 && resizedFrame.width <= 288)
        #expect(host.bounds.contains(resizedFrame))
        let centeringErrorInPixels = abs(resizedFrame.midX - host.bounds.midX) * window.backingScaleFactor
        #expect(centeringErrorInPixels <= 0.5)
        #expect(toast.layer?.cornerRadius == toast.bounds.height / 2)
    }

    @Test
    func messagesStayInTheirWindowAndLeaveKeyboardFocusAlone() throws {
        let first = makeWindow()
        let second = makeWindow()
        defer { first.close(); second.close() }
        let field = NSTextField(string: "typing")
        first.contentView?.addSubview(field)
        first.makeFirstResponder(field)
        let responder = first.firstResponder

        VellumToast.show("No links", in: first)

        let toast = try #require(currentToast(in: first))
        #expect(currentToast(in: second) == nil)
        #expect(first.firstResponder === responder)
        #expect(toast.hitTest(toast.frame.origin) == nil)
        #expect(!toast.acceptsFirstResponder)
        #expect(toast.frame.width > 50 && toast.frame.height >= 40)
        #expect(toast.frame.width <= 500)
        let contentView = try #require(first.contentView)
        #expect(toast.frame.maxY > contentView.bounds.midY)
    }

    @Test
    func replacementCancelsOldExpiryAndNewMessageExpires() async throws {
        let window = makeWindow()
        defer { window.close() }
        VellumToast.show("first", in: window)
        let first = try #require(currentToast(in: window))
        first.scheduleDismiss(after: 0.01)
        VellumToast.show("second", in: window)
        let second = try #require(currentToast(in: window))
        #expect(first.superview == nil)
        try await Task.sleep(for: .milliseconds(200))
        #expect(currentToast(in: window) === second)

        second.scheduleDismiss(after: 0.01)
        try await waitForTestCondition("The replacement toast did not finish dismissing", timeout: .seconds(1)) {
            currentToast(in: window) == nil
        }
    }

    @Test
    func detailActionDismissesAndRunsOnceWithoutTruncatingItsButton() throws {
        let window = makeWindow(width: 320)
        defer { window.close() }
        var actions = 0
        VellumToast.show(String(repeating: "A useful error message. ", count: 20), kind: .error,
                         in: window, actionTitle: "Details") { actions += 1 }
        let toast = try #require(currentToast(in: window))
        let button = try #require(toast.subviews.compactMap { $0 as? NSButton }.first)
        let icon = try #require(toast.subviews.compactMap { $0 as? NSImageView }.first)
        let label = try #require(toast.subviews.compactMap { $0 as? NSTextField }.first)
        let outline = try #require(toast.layer?.shadowPath)
        #expect(label.frame.height > button.frame.height)
        for x in [label.frame.minX, label.frame.maxX] {
            for y in [label.frame.minY, label.frame.maxY] {
                #expect(outline.contains(CGPoint(x: x, y: y)))
            }
        }
        #expect(abs(icon.frame.midY - toast.bounds.midY) < 0.5)
        #expect(toast.frame.width > 100)
        #expect(toast.frame.width <= 288)
        #expect(toast.bounds.contains(button.frame))
        #expect(button.frame.width >= button.intrinsicContentSize.width)
        button.performClick(nil)
        button.performClick(nil)
        #expect(actions == 1)
        #expect(toast.superview == nil)
    }

    @Test
    func warningUsesItsOwnSemanticSymbolAndColor() throws {
        let window = makeWindow()
        defer { window.close() }
        VellumToast.show("No matching word", kind: .warning, in: window)

        let toast = try #require(currentToast(in: window))
        let icon = try #require(toast.subviews.compactMap { $0 as? NSImageView }.first)
        #expect(toast.kind == .warning)
        #expect(ToastKind.warning.symbol == "exclamationmark.triangle.fill")
        #expect(icon.contentTintColor == NSColor.systemOrange)
        #expect(toast.accessibilityLabel() == "No matching word")
    }

    @Test(arguments: [CGFloat(320), CGFloat(800)])
    func longFeedbackRespectsLayoutLimitsAndKeepsItsFullDetails(windowWidth: CGFloat) throws {
        let window = makeWindow(width: windowWidth)
        defer { window.close() }
        let message = String(repeating: "A useful error message. ", count: 20)
        VellumToast.show(message, kind: .error, in: window)

        let toast = try #require(currentToast(in: window))
        let label = try #require(toast.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(toast.frame.width <= min(500, windowWidth - 32))
        #expect(toast.frame.height >= 40 && toast.frame.height <= 122)
        #expect(label.maximumNumberOfLines == 5)
        #expect(label.stringValue == message)
        #expect(label.toolTip == message)
        #expect(toast.toolTip == message)
        #expect(toast.accessibilityLabel() == message)
    }

    @Test
    func aLongErrorOffersTheCompleteSelectableReportOnlyOnRequest() throws {
        let window = makeWindow()
        defer {
            if let sheet = window.attachedSheet { window.endSheet(sheet) }
            window.close()
        }
        let message = "File could not be read\n" + String(repeating: "Full diagnostic. ", count: 65)
        VellumToast.show(message, kind: .error, in: window)
        #expect(window.attachedSheet == nil)
        let toast = try #require(currentToast(in: window))
        let button = try #require(toast.subviews.compactMap { $0 as? NSButton }.first)
        button.performClick(nil)
        #expect(currentToast(in: window) == nil)
        let content = try #require(window.attachedSheet?.contentView)
        content.layoutSubtreeIfNeeded()
        func textView(_ view: NSView) -> NSTextView? {
            if let editor = view as? NSTextView { return editor }
            for child in view.subviews {
                if let editor = textView(child) { return editor }
            }
            return nil
        }
        let text = try #require(textView(content))
        #expect(text.isSelectable && !text.isEditable)
        #expect(text.string == message)
    }

    @Test
    func identicalPassiveFeedbackKeepsItsOriginalExpiry() async throws {
        let window = makeWindow()
        defer { window.close() }
        VellumToast.show("No selection", in: window)
        let first = try #require(currentToast(in: window))
        first.scheduleDismiss(after: 0.2)
        try await Task.sleep(for: .milliseconds(50))
        VellumToast.show("No selection", in: window)
        #expect(currentToast(in: window) === first)
        // Check the original timer separately from AppKit's asynchronous fade completion.
        try await waitForTestCondition("The original timer did not start dismissing the repeated toast",
                                       timeout: .seconds(1)) { first.alphaValue == 0 }
        try await waitForTestCondition("The dismissed toast did not leave the window", timeout: .seconds(1)) {
            currentToast(in: window) == nil
        }
    }

    @Test
    func persistentFeedbackWaitsForExplicitDismissal() async throws {
        let window = makeWindow()
        defer { window.close() }
        #expect(VellumToast.hint("Choose a letter", in: nil) == nil)
        let toast = try #require(VellumToast.hint("Choose a letter", in: window))

        try await Task.sleep(for: .milliseconds(3500))

        #expect(currentToast(in: window) === toast)
        #expect(toast.alphaValue > 0.9)
        #expect(VellumToast.hint("Choose a letter", in: window) === toast)
        toast.dismiss(animated: false)
        #expect(currentToast(in: window) == nil)
    }

    @Test(arguments: [false, true])
    func aModeHintAndAResultRemainLegibleAndDismissIndependently(hintFirst: Bool) throws {
        let window = makeWindow()
        defer { window.close() }
        if !hintFirst { VellumToast.show("Could not save", kind: .error, in: window) }
        let hint = try #require(VellumToast.hint("Choose a letter", in: window))
        if hintFirst { VellumToast.show("Could not save", kind: .error, in: window) }
        let host = try #require(window.contentView?.superview)
        let timed = host.subviews.compactMap { $0 as? ToastView }.first { $0.autoDismiss }
        let result = try #require(timed)
        #expect(hint.superview === host && result.superview === host)
        #expect(!hint.frame.intersects(result.frame))
        #expect(result.message == "Could not save")
        let initialTop = hint.frame.maxY
        hint.dismiss(animated: false)
        host.layoutSubtreeIfNeeded()
        #expect(currentToast(in: window) === result)
        #expect(abs(result.frame.maxY - initialTop) < 1)
    }

    @Test
    func ordinaryResultsCannotDisplaceAnErrorAndOnlyTheLatestWaits() async throws {
        let window = makeWindow()
        defer { window.close() }
        VellumToast.show("Save failed", kind: .error, in: window)
        let failure = try #require(currentToast(in: window))
        failure.scheduleDismiss(after: 0.1)
        VellumToast.show("No links", kind: .warning, in: window)
        VellumToast.show("Copied", kind: .success, in: window)
        #expect(currentToast(in: window) === failure)
        try await waitForTestCondition("The most recent result appears after the error", timeout: .seconds(1)) {
            currentToast(in: window)?.message == "Copied"
        }
    }

    @Test
    func actingOnAnErrorReleasesTheUnrelatedResultWaitingBehindIt() throws {
        let window = makeWindow()
        defer { window.close() }
        var opened = false
        VellumToast.show("Save failed", kind: .error, in: window, actionTitle: "Details") { opened = true }
        let action = try #require(currentToast(in: window)?.subviews.compactMap { $0 as? NSButton }.first)
        VellumToast.show("Copied", kind: .success, in: window)
        action.performClick(nil)
        #expect(opened)
        #expect(currentToast(in: window)?.message == "Copied")
    }

    @Test
    func anInvalidatedResultDoesNotReappearOrRemoveAnUnrelatedNotice() throws {
        let window = makeWindow()
        defer { window.close() }
        let first = ToastMessage("Could not load", kind: .error)
        let second = ToastMessage("Updated", kind: .success)
        VellumToast.show(first, in: window)
        VellumToast.show(second, in: window)
        VellumToast.invalidate(second.id, in: window)
        #expect(currentToast(in: window)?.message == first.text)
        VellumToast.invalidate(first.id, in: window)
        #expect(currentToast(in: window) == nil)
    }

    @Test
    func repeatedActionMessageReplacesItsHandler() throws {
        let window = makeWindow()
        defer { window.close() }
        var value = 0
        VellumToast.show("Error", in: window, actionTitle: "Details") { value = 1 }
        let first = try #require(currentToast(in: window))
        VellumToast.show("Error", in: window, actionTitle: "Details") { value = 2 }
        let second = try #require(currentToast(in: window))
        #expect(first === second)
        let button = try #require(second.subviews.compactMap { $0 as? NSButton }.first)
        button.performClick(nil)
        #expect(value == 2)
    }

    @Test
    func startupErrorRetainsItsActionWhenLowerPriorityFeedbackArrives() throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let state = makeTestAppState(defaults: preferences.defaults)
        var opened = false
        state.showNotification(ToastMessage("Restore failed", kind: .error, actionTitle: "Details") { opened = true })
        state.showNotification(.loading, kind: .info)
        let window = makeWindow()
        defer { window.close() }
        state.readerWindow = window
        state.showPendingNotification()
        let error = try #require(currentToast(in: window))
        #expect(error.message == "Restore failed")
        let details = try #require(error.subviews.compactMap { $0 as? NSButton }.first)
        details.performClick(nil)
        #expect(opened)
    }

    @Test
    func startupFeedbackWaitsForItsReaderWindow() async throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let state = makeTestAppState(defaults: preferences.defaults)
        state.showNotification(ToastMessage("Restore failed", kind: .error))
        #expect(state.pendingNotification?.text == "Restore failed")
        let window = makeWindow()
        defer { window.close() }
        state.readerWindow = window
        try await Task.sleep(for: .milliseconds(50))
        #expect(currentToast(in: window)?.message == "Restore failed")
        #expect(currentToast(in: window)?.kind == .error)
        #expect(state.pendingNotification == nil)
    }

    private func currentToast(in window: NSWindow) -> ToastView? {
        window.contentView?.superview?.subviews.compactMap { $0 as? ToastView }.first
    }

    private func makeWindow(width: CGFloat = 800) -> NSWindow {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 600),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }
}
