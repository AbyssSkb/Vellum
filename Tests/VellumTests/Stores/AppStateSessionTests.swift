@preconcurrency import AppKit
import PDFKit
import Testing
@testable import VellumCore

@MainActor
@Suite("App state session")
struct AppStateSessionTests {
    @Test(arguments: [true, false])
    func externalOpenLoadsReadableFilesInOrderOnce(queuedBeforeLaunch: Bool) throws {
        let preferences = try TestPreferences()
        defer { preferences.cleanup() }
        let relay = OpenURLRelay(currentTime: { 100 })
        let first = URL(fileURLWithPath: "/tmp/first.pdf").standardizedFileURL
        let second = URL(fileURLWithPath: "/tmp/second.pdf").standardizedFileURL
        let missing = URL(fileURLWithPath: "/tmp/missing.pdf").standardizedFileURL
        let urls = [first, missing, second]
        let loader = SessionPDFTabLoader(loadableURLs: [first, second])

        if queuedBeforeLaunch { relay.open(urls) }
        let state = AppState(
            sessionDefaults: preferences.defaults,
            tabLoader: loader,
            keyboardController: KeyboardController(installsKeyMonitor: false),
            openURLRelay: relay
        )
        if !queuedBeforeLaunch { relay.open(urls) }
        relay.open(urls)

        #expect(loader.requestedURLs == urls)
        #expect(state.tabs.map(\.url) == [first, second])
        #expect(state.tabs.allSatisfy { $0.snapshot == .initial })
        #expect(state.selectedTab?.url == second)
    }

    @Test(arguments: [true, false])
    func externalOpenPreservesPreviousSession(queuedBeforeLaunch: Bool) throws {
        let first = URL(fileURLWithPath: "/tmp/vellum-session-first.pdf")
        let second = URL(fileURLWithPath: "/tmp/vellum-session-second.pdf")
        let external = URL(fileURLWithPath: "/tmp/vellum-session-external.pdf")
        let session = PersistedAppSession(tabs: [
            PersistedPDFTab(path: first.path, snapshot: snapshot(page: 4)),
            PersistedPDFTab(path: second.path, snapshot: snapshot(page: 9))
        ], selectedURLPath: first.path)
        let (defaults, suiteName) = try sessionDefaults(session)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let relay = OpenURLRelay(currentTime: { 100 })
        let loader = SessionPDFTabLoader(loadableURLs: [first, second, external])
        if queuedBeforeLaunch { relay.open([second, external]) }
        let state = AppState(sessionDefaults: defaults, tabLoader: loader,
                             keyboardController: KeyboardController(installsKeyMonitor: false),
                             openURLRelay: relay)
        if !queuedBeforeLaunch { relay.open([second, external]) }
        state.restorePreviousTabsIfNeeded()

        #expect(state.tabs.map(\.url) == [first, second, external])
        #expect(state.tabs.map(\.snapshot) == [snapshot(page: 4), snapshot(page: 9), .initial])
        #expect(state.selectedTab?.url == external)
        #expect(loader.requestedURLs == [first, second, external])
        #expect(AppSessionPersistence.load(defaults: defaults)?.tabs == session.tabs + [
            PersistedPDFTab(path: external.path, snapshot: .initial)
        ])
    }

    @Test
    func startupRestoreClampsShorterFile() throws {
        let url = URL(fileURLWithPath: "/tmp/vellum-session-shortened.pdf")
        var expected = snapshot(page: 9)
        let session = PersistedAppSession(tabs: [
            PersistedPDFTab(path: url.path, snapshot: expected)
        ], selectedURLPath: url.path)
        let (defaults, suiteName) = try sessionDefaults(session)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let loader = SessionPDFTabLoader(loadableURLs: [url])
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        document.insert(PDFPage(), at: 1)
        loader.document = document
        let state = appState(defaults: defaults, loader: loader)
        expected.pageIndex = 1
        expected.scrollOrigin = nil

        state.restorePreviousTabsIfNeeded()
        state.saveCurrentSession()

        #expect(state.selectedTab?.snapshot == expected)
        #expect(AppSessionPersistence.load(defaults: defaults)?.tabs.first?.snapshot == expected)
    }

    @Test
    func failedRestoreEntriesKeepSnapshotsAndSelectionAfterEmptySave() throws {
        let first = URL(fileURLWithPath: "/tmp/vellum-session-first.pdf")
        let second = URL(fileURLWithPath: "/tmp/vellum-session-second.pdf")
        let session = PersistedAppSession(tabs: [
            PersistedPDFTab(path: first.path, snapshot: snapshot(page: 4)),
            PersistedPDFTab(path: second.path, snapshot: snapshot(page: 9))
        ], selectedURLPath: second.path)
        let (defaults, suiteName) = try sessionDefaults(session)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let loader = SessionPDFTabLoader()
        let state = appState(defaults: defaults, loader: loader)

        state.restorePreviousTabsIfNeeded()
        state.saveCurrentSession()

        #expect(state.tabs.isEmpty)
        #expect(loader.requestedURLs == [first, second])
        #expect(AppSessionPersistence.load(defaults: defaults) == session)
    }

    @Test
    func failedRestoreEntrySurvivesSnapshotAndLastTabClose() throws {
        let readable = URL(fileURLWithPath: "/tmp/vellum-session-readable.pdf")
        let missing = URL(fileURLWithPath: "/tmp/vellum-session-missing.pdf")
        let missingTab = PersistedPDFTab(path: missing.path, snapshot: snapshot(page: 9))
        let session = PersistedAppSession(tabs: [
            PersistedPDFTab(path: readable.path, snapshot: snapshot(page: 4)),
            missingTab
        ], selectedURLPath: missing.path)
        let (defaults, suiteName) = try sessionDefaults(session)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let state = appState(defaults: defaults, loader: SessionPDFTabLoader(loadableURLs: [readable]))

        state.restorePreviousTabsIfNeeded()
        let restoredTab = try #require(state.selectedTab)
        #expect(restoredTab.snapshot == snapshot(page: 4))
        let updatedSnapshot = snapshot(page: 7)
        state.saveSnapshot(updatedSnapshot, for: restoredTab.id)

        #expect(AppSessionPersistence.load(defaults: defaults) == PersistedAppSession(tabs: [
            PersistedPDFTab(path: readable.path, snapshot: updatedSnapshot),
            missingTab
        ], selectedURLPath: readable.path))

        state.closeSelectedTab()

        #expect(state.tabs.isEmpty)
        #expect(AppSessionPersistence.load(defaults: defaults) == PersistedAppSession(
            tabs: [missingTab], selectedURLPath: missing.path
        ))
    }

    @Test(arguments: [false, true])
    func recoveredCanonicalFileRestoresSnapshotAndDoesNotReturnAfterExplicitClose(newTabs: Bool) throws {
        let recovered = URL(fileURLWithPath: "/tmp/vellum-session-recovered.pdf")
        let alias = URL(fileURLWithPath: "/tmp/subdirectory/../vellum-session-recovered.pdf")
        let missing = URL(fileURLWithPath: "/tmp/vellum-session-still-missing.pdf")
        let missingTab = PersistedPDFTab(path: missing.path, snapshot: snapshot(page: 9))
        let session = PersistedAppSession(tabs: [
            PersistedPDFTab(path: recovered.path, snapshot: snapshot(page: 4)),
            missingTab
        ], selectedURLPath: missing.path)
        let (defaults, suiteName) = try sessionDefaults(session)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let loader = SessionPDFTabLoader()
        let state = appState(defaults: defaults, loader: loader)

        state.restorePreviousTabsIfNeeded()
        loader.loadableURLs = [recovered]
        reopen(state, url: alias, newTabs: newTabs)
        #expect(state.tabs.count == 1)
        #expect(state.selectedTab?.snapshot == snapshot(page: 4))
        let savedSession = try #require(AppSessionPersistence.load(defaults: defaults))
        #expect(savedSession.tabs == [
            PersistedPDFTab(path: alias.standardizedFileURL.path, snapshot: snapshot(page: 4)),
            missingTab
        ])
        #expect(state.unresolvedSession?.tabs == [missingTab])

        let restoredState = appState(defaults: defaults, loader: loader)
        restoredState.restorePreviousTabsIfNeeded()
        #expect(restoredState.selectedTab?.snapshot == snapshot(page: 4))

        state.closeSelectedTab()

        #expect(state.tabs.isEmpty)
        #expect(AppSessionPersistence.load(defaults: defaults) == PersistedAppSession(
            tabs: [missingTab], selectedURLPath: missing.path
        ))
    }

    @Test(arguments: [false, true])
    func failedRecoveryAttemptRetainsPendingSnapshot(newTabs: Bool) throws {
        let missing = URL(fileURLWithPath: "/tmp/vellum-session-missing.pdf")
        let alias = URL(fileURLWithPath: "/tmp/subdirectory/../vellum-session-missing.pdf")
        let session = PersistedAppSession(tabs: [
            PersistedPDFTab(path: missing.path, snapshot: snapshot(page: 9))
        ], selectedURLPath: missing.path)
        let (defaults, suiteName) = try sessionDefaults(session)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let state = appState(defaults: defaults, loader: SessionPDFTabLoader())

        state.restorePreviousTabsIfNeeded()
        reopen(state, url: alias, newTabs: newTabs)
        state.saveCurrentSession()

        #expect(state.tabs.isEmpty)
        #expect(state.unresolvedSession == session)
        #expect(AppSessionPersistence.load(defaults: defaults) == session)
    }

    @Test
    func rejectedCurrentTabReplacementKeepsPendingSnapshot() throws {
        let recovered = URL(fileURLWithPath: "/tmp/vellum-session-recovered.pdf")
        let session = PersistedAppSession(tabs: [
            PersistedPDFTab(path: recovered.path, snapshot: snapshot(page: 4))
        ], selectedURLPath: recovered.path)
        let (defaults, suiteName) = try sessionDefaults(session)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let loader = SessionPDFTabLoader()
        let state = appState(defaults: defaults, loader: loader)
        state.restorePreviousTabsIfNeeded()
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        let current = PDFTab(url: nil, document: document)
        _ = state.tabStore.openInNewTabs([current])
        let persistence = PDFAnnotationPersistence(url: URL(fileURLWithPath: "/tmp/vellum-missing-\(UUID().uuidString).pdf"))
        PDFAnnotationPersistence.register(document, state: persistence)
        persistence.save(document) {}
        persistence.flush()
        try #require(persistence.hasUnprotectedChanges)
        persistence.isPresentingRecovery = true
        loader.loadableURLs = [recovered]

        state.openInCurrentTab(url: recovered)

        #expect(state.selectedTabID == current.id)
        #expect(state.unresolvedSession == session)
        #expect(AppSessionPersistence.load(defaults: defaults) == session)
    }

    @Test(arguments: [false, true])
    func recoveredShorterFileClampsPageAndRetainsZoom(newTabs: Bool) throws {
        let recovered = URL(fileURLWithPath: "/tmp/vellum-session-recovered.pdf")
        var expected = snapshot(page: 9)
        let session = PersistedAppSession(tabs: [
            PersistedPDFTab(path: recovered.path, snapshot: expected)
        ], selectedURLPath: recovered.path)
        let (defaults, suiteName) = try sessionDefaults(session)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let loader = SessionPDFTabLoader()
        let state = appState(defaults: defaults, loader: loader)
        state.restorePreviousTabsIfNeeded()
        let document = PDFDocument()
        document.insert(PDFPage(), at: 0)
        document.insert(PDFPage(), at: 1)
        loader.document = document
        loader.loadableURLs = [recovered]
        expected.pageIndex = 1
        expected.scrollOrigin = nil

        reopen(state, url: recovered, newTabs: newTabs)

        #expect(state.selectedTab?.snapshot == expected)
        #expect(AppSessionPersistence.load(defaults: defaults)?.tabs.first?.snapshot == expected)
    }

    @Test
    func legacyCanonicalDuplicatesLoadOnceAndKeepFirstSnapshot() throws {
        let readable = URL(fileURLWithPath: "/tmp/vellum-session-readable.pdf")
        let duplicate = URL(fileURLWithPath: "/tmp/subdirectory/../vellum-session-readable.pdf")
        let missing = URL(fileURLWithPath: "/tmp/vellum-session-missing.pdf")
        let missingDuplicate = URL(fileURLWithPath: "/tmp/subdirectory/../vellum-session-missing.pdf")
        let session = PersistedAppSession(tabs: [
            PersistedPDFTab(path: readable.path, snapshot: snapshot(page: 4)),
            PersistedPDFTab(path: duplicate.path, snapshot: snapshot(page: 7)),
            PersistedPDFTab(path: missing.path, snapshot: snapshot(page: 9)),
            PersistedPDFTab(path: missingDuplicate.path, snapshot: nil)
        ], selectedURLPath: duplicate.path)
        let (defaults, suiteName) = try sessionDefaults(session)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let loader = SessionPDFTabLoader(loadableURLs: [readable])
        let state = appState(defaults: defaults, loader: loader)

        state.restorePreviousTabsIfNeeded()
        state.restorePreviousTabsIfNeeded()
        state.saveCurrentSession()

        #expect(loader.requestedURLs == [readable, missing])
        #expect(state.tabs.count == 1)
        #expect(state.selectedTab?.url == readable)
        #expect(state.selectedTab?.snapshot == snapshot(page: 4))
        #expect(AppSessionPersistence.load(defaults: defaults)?.tabs == [session.tabs[0], session.tabs[2]])
    }

    private func sessionDefaults(_ session: PersistedAppSession) throws -> (UserDefaults, String) {
        let suiteName = "Vellum.AppStateSessionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.set(true, forKey: AppPreferenceKeys.restorePreviousTabs)
        defaults.set(try JSONEncoder().encode(session), forKey: "VellumPreviousSession")
        return (defaults, suiteName)
    }

    private func reopen(_ state: AppState, url: URL, newTabs: Bool) {
        if newTabs {
            state.openInNewTabs(urls: [url])
        } else {
            state.openInCurrentTab(url: url)
        }
    }

    private func appState(defaults: UserDefaults, loader: SessionPDFTabLoader) -> AppState {
        AppState(
            sessionDefaults: defaults,
            tabLoader: loader,
            keyboardController: KeyboardController(
                installsKeyMonitor: false,
                notificationCenter: NotificationCenter()
            )
        )
    }

    private func snapshot(page: Int) -> ReaderSnapshot {
        ReaderSnapshot(
            pageIndex: page,
            pointOnPage: NSPoint(x: 12, y: 34),
            scrollOrigin: NSPoint(x: 2, y: 8),
            scaleFactor: 1.5,
            autoScales: false
        )
    }
}

private final class SessionPDFTabLoader: PDFTabLoading {
    var loadableURLs: [URL]
    var document: PDFDocument?
    private(set) var requestedURLs: [URL] = []

    init(loadableURLs: [URL] = []) {
        self.loadableURLs = loadableURLs
    }

    func tab(for url: URL) -> PDFTab? {
        requestedURLs.append(url)
        guard loadableURLs.contains(where: {
            $0.standardizedFileURL.resolvingSymlinksInPath() == url.standardizedFileURL.resolvingSymlinksInPath()
        }) else { return nil }
        return PDFTab(url: url, document: document, snapshot: .initial)
    }
}
