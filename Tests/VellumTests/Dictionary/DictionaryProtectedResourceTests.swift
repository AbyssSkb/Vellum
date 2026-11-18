import AppKit
import Testing
@preconcurrency import WebKit
@testable import VellumCore

@Suite("Dictionary protected resources", .serialized)
@MainActor
struct DictionaryProtectedResourceTests {
    @Test(.timeLimit(.minutes(1)))
    func reportsOnlyProtectedResourceErrorsForTheCurrentDocument() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mdx = directory.appendingPathComponent("sample.mdx")
        try MDictFixture(entries: [("hello", Data("hello".utf8))]).data.write(to: mdx)
        let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures")
        try FileManager.default.copyItem(at: fixtures.appendingPathComponent("v2-header-1.mdd"),
                                         to: directory.appendingPathComponent("sample.mdd"))
        await DictionaryStore.shared.forgetAllDictionaries()
        defer { Task { await DictionaryStore.shared.forgetAllDictionaries() } }

        let handler = DictionaryResourceHandler()
        let webView = WKWebView(frame: .zero)
        let documentURL = DictionaryPage.entryURL(id: UUID())
        handler.setDocument("hello", at: documentURL, location: mdx)
        var reports: [(DictionaryError, URL)] = []
        handler.onPasscodeError = { error, document in reports.append((error, document)) }
        let resourceURL = try #require(URL(string: "vellum-dictionary://dictionary/resource.mp3"))
        let missing = ProtectedResourceSchemeTask(url: resourceURL)
        handler.webView(webView, start: missing)
        try await waitForTestCondition("Protected resource requires credentials", dispatchAppKitEvents: true) { missing.error != nil }
        #expect(missing.error as? DictionaryError == .dictionaryPasscodeRequired)
        #expect(reports.count == 1)
        #expect(reports.first?.0 == .dictionaryPasscodeRequired)
        #expect(reports.first?.1 == documentURL)

        try await DictionaryStore.shared.setPasscode(registrationCode: "0123456789abcdeffedcba9876543211", userID: "user@example.com", at: mdx)
        let wrong = ProtectedResourceSchemeTask(url: resourceURL)
        handler.webView(webView, start: wrong)
        try await waitForTestCondition("Protected resource rejects wrong credentials", dispatchAppKitEvents: true) { wrong.error != nil }
        #expect(wrong.error as? DictionaryError == .invalidDictionaryPasscode)
        #expect(reports.count == 2)
        #expect(reports.last?.0 == .invalidDictionaryPasscode)

        handler.webView(webView, start: ProtectedResourceSchemeTask(url: resourceURL))
        let newDocument = DictionaryPage.entryURL(id: UUID())
        handler.setDocument("replacement", at: newDocument, location: mdx)
        try await Task.sleep(for: .milliseconds(50))
        #expect(reports.count == 2, "Canceled requests from the previous document must not report errors")
        handler.stop()
        await DictionaryStore.shared.forgetAllDictionaries()
    }

    @Test(.timeLimit(.minutes(1)))
    func missingUnprotectedResourceDoesNotReportCredentialsError() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let mdx = directory.appendingPathComponent("sample.mdx")
        try MDictFixture(entries: [("hello", Data("hello".utf8))]).data.write(to: mdx)
        await DictionaryStore.shared.forgetAllDictionaries()
        defer { Task { await DictionaryStore.shared.forgetAllDictionaries() } }
        let handler = DictionaryResourceHandler()
        let webView = WKWebView(frame: .zero)
        handler.setDocument("hello", at: DictionaryPage.entryURL(id: UUID()), location: mdx)
        var reports = 0
        handler.onPasscodeError = { _, _ in reports += 1 }
        let task = ProtectedResourceSchemeTask(url: try #require(URL(string: "vellum-dictionary://dictionary/missing.png")))
        handler.webView(webView, start: task)
        try await waitForTestCondition("Missing resource is reported", dispatchAppKitEvents: true) { task.error != nil }
        #expect((task.error as? URLError)?.code == .fileDoesNotExist)
        #expect(reports == 0)
        handler.stop()
        await DictionaryStore.shared.forgetAllDictionaries()
    }
}

@MainActor
private final class ProtectedResourceSchemeTask: NSObject, @preconcurrency WKURLSchemeTask {
    let request: URLRequest
    private(set) var error: Error?
    init(url: URL) { request = URLRequest(url: url) }
    func didReceive(_ response: URLResponse) {}
    func didReceive(_ data: Data) {}
    func didFinish() {}
    func didFailWithError(_ error: Error) { self.error = error }
}
