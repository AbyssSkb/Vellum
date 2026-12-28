import Foundation

struct PersistedAppSession: Codable, Equatable {
    var tabs: [PersistedPDFTab]
    var selectedURLPath: String?
}

struct PersistedPDFTab: Codable, Equatable {
    var path: String
    var snapshot: ReaderSnapshot?

    func matches(_ tab: PDFTab) -> Bool {
        path == tab.url?.path || path == tab.openedVia?.path
    }
}

enum AppSessionPersistence {
    private static let sessionKey = "VellumPreviousSession"

    static func save(
        tabs: [PDFTab],
        selectedTabID: PDFTab.ID?,
        unresolvedSession: PersistedAppSession? = nil,
        defaults: UserDefaults = .standard
    ) {
        // PDFTab owns the canonical URL. Saving a scroll position must not
        // resolve symlinks or retry access to files that failed to open.
        var persistedTabs: [PersistedPDFTab] = []
        persistedTabs.reserveCapacity(tabs.count + (unresolvedSession?.tabs.count ?? 0))
        var selectedURLPath = unresolvedSession?.selectedURLPath
        for tab in tabs {
            guard let path = tab.url?.path else { continue }
            persistedTabs.append(PersistedPDFTab(path: path, snapshot: tab.snapshot))
            if tab.id == selectedTabID { selectedURLPath = path }
        }
        if let unresolvedSession { persistedTabs.append(contentsOf: unresolvedSession.tabs) }

        guard !persistedTabs.isEmpty else {
            defaults.removeObject(forKey: sessionKey)
            return
        }

        let session = PersistedAppSession(tabs: persistedTabs, selectedURLPath: selectedURLPath)

        if let data = try? JSONEncoder().encode(session) {
            defaults.set(data, forKey: sessionKey)
        }
    }

    static func load(defaults: UserDefaults = .standard) -> PersistedAppSession? {
        guard let data = defaults.data(forKey: sessionKey) else { return nil }
        return try? JSONDecoder().decode(PersistedAppSession.self, from: data)
    }
}
