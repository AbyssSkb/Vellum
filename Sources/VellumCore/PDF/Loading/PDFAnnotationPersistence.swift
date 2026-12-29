@preconcurrency import PDFKit
import Foundation
import Darwin
import CryptoKit
import ObjectiveC

final class PDFAnnotationPersistence: @unchecked Sendable {
    enum SaveError: Error, Equatable, Sendable {
        case fileChanged
        case preservedConflict(URL)
        case unreadable
        case writeFailed(String)

        var message: String {
            let language = AppUILanguage.saved()
            switch self {
            case .fileChanged:
                return language.text(.annotationSaveConflict)
            case .preservedConflict(let url):
                return language.text(.annotationConflictCopy(url.path))
            case .unreadable:
                return language.text(.annotationSaveUnreadable)
            case .writeFailed(let detail):
                return language.text(.annotationSaveWriteFailed) + (detail.isEmpty ? "" : "\n\n" + detail)
            }
        }
    }

    struct FileSignature {
        fileprivate enum Check { case navigation, preflight, commit }

        private enum Contents {
            case generation(UInt32)
            case digest(SHA256.Digest)
        }

        // Query identity and contents through one descriptor: the path can change between reads.
        struct OpenFile {
            let handle: FileHandle
            let info: stat

            init(_ url: URL) throws {
                let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
                handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                var info = stat()
                guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG else { throw SaveError.unreadable }
                self.info = info
            }

            var generation: UInt32? {
                // The Darwin write generation tracks data-fork writes, not renames or chmod.
                // Zero means unavailable (including filesystems without this attribute).
                var request = attrlist()
                request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
                request.commonattr = attrgroup_t(ATTR_CMN_GEN_COUNT)
                var result: (length: UInt32, generation: UInt32) = (0, 0)
                let size = MemoryLayout.size(ofValue: result)
                guard fgetattrlist(handle.fileDescriptor, &request, &result, size, UInt32(FSOPT_ATTR_CMN_EXTENDED)) == 0,
                      result.length == size, result.generation != 0 else { return nil }
                return result.generation
            }

            func digest() throws -> SHA256.Digest {
                var hash = SHA256()
                while let data = try handle.read(upToCount: 1 << 20), !data.isEmpty {
                    hash.update(data: data)
                }
                return hash.finalize()
            }
        }

        private let info: stat
        private let contents: Contents

        init(url: URL) throws {
            let file = try OpenFile(url)
            info = file.info
            if let generation = file.generation {
                contents = .generation(generation)
            } else {
                contents = .digest(try file.digest())
            }
        }

        private init(info: stat, contents: Contents) {
            self.info = info
            self.contents = contents
        }

        func matches(_ url: URL) -> Bool {
            verified(at: url, for: .navigation) != nil
        }

        fileprivate func verified(at url: URL, for check: Check) -> Self? {
            guard let file = try? OpenFile(url) else { return nil }
            return verified(file, for: check)
        }

        fileprivate func verified(_ file: OpenFile, for check: Check) -> Self? {
            guard info.st_dev == file.info.st_dev, info.st_ino == file.info.st_ino,
                  info.st_size == file.info.st_size,
                  Self.equal(info.st_mtimespec, file.info.st_mtimespec) else { return nil }
            switch contents {
            case .generation(let expected):
                guard file.generation == expected else { return nil }
            case .digest(let expected):
                let sameChangeTime = Self.equal(info.st_ctimespec, file.info.st_ctimespec)
                // ctime is a cheap reload/preflight hint, never proof at the atomic boundary.
                if check == .navigation {
                    guard sameChangeTime else { return nil }
                } else if check == .commit || !sameChangeTime {
                    guard (try? file.digest()) == expected else { return nil }
                }
            }
            return Self(info: file.info, contents: contents)
        }

        private static func equal(_ lhs: timespec, _ rhs: timespec) -> Bool {
            lhs.tv_sec == rhs.tv_sec && lhs.tv_nsec == rhs.tv_nsec
        }
    }

    // PDFKit cannot recreate a linked /Popup and /Parent pair on a reopened page.
    // Keep the native pair on the writer, including when replaying an undo
    // against the original open document instead of the now-deleted pair on disk.
    private struct PopupOwner: Hashable, Sendable {
        private var name: String?
        let bounds: CGRect
        let popupBounds: CGRect

        // The Quartz full-page writer omits /NM. Only accept an unnamed match
        // when the native pair has unique geometry on the same verified page.
        var unnamed: Self {
            var owner = self
            owner.name = nil
            return owner
        }

        init?(_ annotation: PDFAnnotation) {
            guard let popup = annotation.popup else { return nil }
            name = annotation.value(forAnnotationKey: .name) as? String
            bounds = annotation.bounds
            popupBounds = popup.bounds
        }
    }

    private struct Highlight {
        let bounds: CGRect
        let properties: [AnyHashable: Any]
        let popupOwner: PopupOwner?
        let popupAuthor: String?

        @MainActor
        init(_ annotation: PDFAnnotation) {
            bounds = annotation.bounds
            popupOwner = PopupOwner(annotation)
            popupAuthor = popupOwner == nil ? nil : annotation.userName
            // Reopened annotations populate private keys lazily. Read them before
            // asking for the dictionary, including when a different mark was edited.
            _ = AIExplanationAnnotation.answer(in: annotation)
            _ = AIExplanationAnnotation.hasLiteralNote(annotation)
            _ = HighlightAnnotationMetadata.groupID(for: annotation)
            var values = annotation.annotationKeyValues
            for key in [PDFAnnotationKey.popup, .page] where values[key.rawValue] != nil {
                values.removeValue(forKey: key.rawValue)
            }
            properties = values
        }

        static func apply(_ captured: [Highlight], to page: PDFPage) throws {
            var linked: [PopupOwner: PDFAnnotation] = [:]
            for annotation in page.annotations where annotation.type == "Highlight" {
                if let owner = PopupOwner(annotation) {
                    // An ambiguous native relationship must not be silently reassigned.
                    guard linked.updateValue(annotation, forKey: owner) == nil else { throw SaveError.unreadable }
                } else {
                    page.removeAnnotation(annotation)
                }
            }
            for snapshot in captured {
                let value = PDFAnnotation(bounds: snapshot.bounds, forType: .highlight, withProperties: snapshot.properties)
                guard let owner = snapshot.popupOwner else {
                    page.addAnnotation(value)
                    continue
                }
                guard let original = linked.removeValue(forKey: owner) ?? linked.removeValue(forKey: owner.unnamed) else {
                    throw SaveError.unreadable
                }
                AIExplanationAnnotation.Fields(value).apply(to: original)
                if original.userName != snapshot.popupAuthor { original.userName = snapshot.popupAuthor }
                if original.color != value.color { original.color = value.color }
            }
            for annotation in linked.values {
                // Removing the parent first can leave an orphan in the serialized /Annots.
                if let popup = annotation.popup { page.removeAnnotation(popup) }
                page.removeAnnotation(annotation)
            }
        }
    }

    private typealias PageChanges = [Int: [Highlight]]
    private typealias FailureHandler = @MainActor @Sendable () -> Void

    private struct Request: Sendable {
        let batch: Int
        let revision: Int
        let pageCount: Int
        let needsLiveSnapshot: Bool
        let popupSource: PDFReadSource?
        let incomplete: Bool
        let onFailure: FailureHandler?
    }

    private nonisolated(unsafe) static var associatedKey: UInt8 = 0

    static func register(_ document: PDFDocument, state: PDFAnnotationPersistence) {
        objc_setAssociatedObject(
            document,
            &associatedKey,
            state,
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
    }

    static func existing(for document: PDFDocument) -> PDFAnnotationPersistence? {
        objc_getAssociatedObject(document, &associatedKey) as? PDFAnnotationPersistence
    }

    static func state(for document: PDFDocument) -> PDFAnnotationPersistence? {
        if let existing = existing(for: document) { return existing }
        guard let url = document.documentURL else { return nil }
        register(document, state: PDFAnnotationPersistence(url: url))
        return existing(for: document)
    }

    private let url: URL
    private let queue = DispatchQueue(label: "Vellum.annotation-writer", qos: .utility)
    private let lock = NSLock()
    private var revision = 0
    private var savedRevision = 0
    private var popupRestorationRevision = 0
    private var copiedRevision = 0
    private var lastError: SaveError?
    // Protected by lock. New edits replace only their pages, even while an earlier write is running.
    private var pending: Request?
    private var pendingPages: PageChanges = [:]
    private var serializingLiveDocument = false
    @MainActor private var editedPages = IndexSet()
    @MainActor private var missingPages = IndexSet()
    @MainActor private weak var liveDocument: PDFDocument?
    @MainActor var onPrepareToClose: (@MainActor () -> Void)?
    @MainActor var isPresentingRecovery = false
    // Accessed only by queue.
    private var diskSignature: FileSignature?

    init(url: URL) {
        self.url = url.standardizedFileURL.resolvingSymlinksInPath()
        diskSignature = try? FileSignature(url: self.url)
    }

    var hasUnprotectedChanges: Bool {
        lock.withLock { revision > max(savedRevision, copiedRevision) }
    }

    var hasUnsavedChanges: Bool {
        lock.withLock { revision > savedRevision }
    }

    var failure: SaveError? {
        lock.withLock { lastError }
    }

    @MainActor
    func coldSource(at url: URL, pageCount: Int) -> ColdPDFSource? {
        // Never flush or attempt recovery merely to reclaim memory. The
        // provider keeps the exact file descriptor checked by the writer.
        guard !hasUnsavedChanges, !isPresentingRecovery, url == self.url,
              let file = try? FileSignature.OpenFile(url),
              let revision = queue.sync(execute: { diskSignature?.verified(file, for: .navigation) })
        else { return nil }
        return ColdPDFSource(file: file, pageCount: pageCount, revision: revision)
    }

    func hasFileChanged(at url: URL) -> Bool {
        flush()
        return queue.sync {
            guard let diskSignature else { return true }
            return url.standardizedFileURL.resolvingSymlinksInPath() != self.url
                || diskSignature.verified(at: self.url, for: .navigation) == nil
        }
    }

    @MainActor
    func save(
        _ document: PDFDocument,
        changedPages: IndexSet? = nil,
        restoringPopup: Bool = false,
        onFailure: @escaping @MainActor @Sendable () -> Void
    ) {
        guard changedPages?.isEmpty != true else { return }
        enqueue(document, changedPages: changedPages, restoringPopup: restoringPopup, onFailure: onFailure)
    }

    @MainActor
    private func enqueue(
        _ document: PDFDocument, changedPages: IndexSet?, restoringPopup: Bool = false, onFailure: FailureHandler?
    ) {
        let encrypted = document.isEncrypted
        let count = document.pageCount
        var changes: PageChanges = [:]
        liveDocument = document
        if !encrypted {
            var indexes = (changedPages ?? IndexSet(integersIn: 0..<count)).union(missingPages)
            editedPages.formUnion(indexes)
            // A reattached popup can be visible in PDFKit but missing from its
            // serialized /Annots. The untouched open source still has the native
            // pair. Replay *all* edited pages so undo cannot revert earlier saves.
            if restoringPopup, PDFReadSource.existing(for: document) != nil { indexes = editedPages }
            missingPages.removeAll()
            for index in indexes {
                // An empty array is a real change: the last highlight was deleted.
                if let highlights = Self.capture(document, index: index, pageCount: count) {
                    changes[index] = highlights
                } else {
                    missingPages.insert(index)
                }
            }
        }

        let batch = lock.withLock { () -> Int? in
            // A synchronous retry neither creates an edit nor requests another recovery alert.
            if onFailure != nil { revision += 1 }
            if restoringPopup { popupRestorationRevision = revision }
            let restoring = popupRestorationRevision > savedRevision
            let source = restoring ? PDFReadSource.existing(for: document) : nil
            let first = pending == nil
            let batch = pending?.batch ?? revision
            if pendingPages.isEmpty {
                pendingPages = changes
            } else {
                pendingPages.merge(changes) { _, newer in newer }
            }
            pending = Request(
                batch: batch, revision: revision, pageCount: count,
                needsLiveSnapshot: encrypted || (restoring && source == nil), popupSource: source,
                incomplete: !missingPages.isEmpty, onFailure: onFailure
            )
            return first ? batch : nil
        }
        guard let batch, onFailure != nil else { return }

        // One bounded coalescing window per burst. Running this on the writer also ensures
        // the previous full buffer has been released before we serialize another one.
        queue.asyncAfter(deadline: .now() + .milliseconds(150)) { [self] in writePendingPages(batch: batch) }
    }

    @MainActor
    private static func capture(_ document: PDFDocument, index: Int, pageCount: Int) -> [Highlight]? {
        autoreleasepool {
            guard index < pageCount, let page = document.page(at: index) else { return nil }
            return page.annotations.compactMap { $0.type == "Highlight" ? Highlight($0) : nil }
        }
    }

    // Called on the writer. Take the entire delta atomically, leaving room for new edits.
    private func writePendingPages(batch: Int? = nil) {
        let next = lock.withLock { () -> (Request, PageChanges)? in
            guard let pending, batch == nil || batch == pending.batch else { return nil }
            if pending.needsLiveSnapshot {
                DispatchQueue.main.async { [weak self] in self?.submitLiveSnapshot(batch: pending.batch) }
                return nil
            }
            self.pending = nil
            // A later edit may still need to replay the whole restoration
            // while this write is in flight. Release it only on commit.
            defer { if pending.popupSource == nil { pendingPages = [:] } }
            return (pending, pendingPages)
        }
        guard let (request, pages) = next else { return }
        autoreleasepool { write(request, pages: pages) }
    }

    @MainActor
    private func submitLiveSnapshot(batch: Int? = nil) {
        let request = lock.withLock { () -> Request? in
            guard let pending, pending.needsLiveSnapshot, batch == nil || batch == pending.batch else { return nil }
            self.pending = nil
            serializingLiveDocument = true
            return pending
        }
        guard let request else { return }
        if batch == nil { queue.sync {} }
        let data: Data? = autoreleasepool {
            guard let liveDocument, !liveDocument.isLocked else { return nil }
            return liveDocument.dataRepresentation()
        }
        // PDFKit write notifications can deliver another edit during serialization. A newer
        // live snapshot is self-contained, so never queue the now-obsolete full buffer.
        if lock.withLock({ revision == request.revision }) {
            let owners = lock.withLock { pendingPages.mapValues { $0.compactMap(\.popupOwner) } }
            queue.async { [self] in autoreleasepool { write(request, liveData: data, popups: owners) } }
        }
        lock.withLock { serializingLiveDocument = false }
    }

    @MainActor
    private func flushLiveSnapshots() {
        while lock.withLock({ pending?.needsLiveSnapshot == true }) { submitLiveSnapshot() }
    }

    func flush() {
        // An off-main flush can race the gap between taking the request and submitting its data.
        if lock.withLock({ pending?.needsLiveSnapshot == true || serializingLiveDocument }) {
            if Thread.isMainThread {
                MainActor.assumeIsolated { flushLiveSnapshots() }
            } else {
                DispatchQueue.main.sync { flushLiveSnapshots() }
            }
        }
        queue.sync { writePendingPages() }
    }

    @MainActor
    func retry(_ document: PDFDocument) {
        flush()
        guard hasUnsavedChanges else { return }
        // Keep successful captures from a partial failure, retry only the missing ones.
        enqueue(document, changedPages: [], onFailure: nil)
        flush()
    }

    @MainActor
    func saveCopy(_ document: PDFDocument, to destination: URL) throws {
        flush()
        let destination = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard destination != url else { throw SaveError.fileChanged }
        let (currentRevision, pages, restored) = lock.withLock { (revision, pendingPages, popupRestorationRevision != 0) }
        let targetSignature = try? FileSignature(url: destination)
        _ = try Self.writeAtomically(to: destination, replacing: targetSignature) { temporary in
            if restored, let source = PDFReadSource.existing(for: document) {
                var replay = pages
                let count = document.pageCount
                for index in editedPages where replay[index] == nil {
                    guard let highlights = Self.capture(document, index: index, pageCount: count) else { throw SaveError.unreadable }
                    replay[index] = highlights
                }
                try Self.stageChanges(replay, in: source.withDocument { $0 }, pageCount: count, at: temporary)
            } else {
                try Self.stage(document, pages: pages, at: temporary)
            }
        }
        lock.withLock { copiedRevision = currentRevision }
    }

    private func write(
        _ request: Request, pages: PageChanges = [:], liveData: Data? = nil, popups: [Int: [PopupOwner]] = [:]
    ) {
        do {
            guard !request.incomplete, let diskSignature else { throw SaveError.unreadable }
            guard diskSignature.verified(at: url, for: .preflight) != nil else { throw SaveError.fileChanged }
            self.diskSignature = try Self.writeAtomically(to: url, replacing: diskSignature) { temporary in
                if request.needsLiveSnapshot {
                    guard let liveData else { throw SaveError.unreadable }
                    try liveData.write(to: temporary)
                    try Self.validatePopups(popups, at: temporary)
                    return
                }
                let writer: PDFDocument?
                if let source = request.popupSource {
                    writer = source.withDocument { $0 }
                } else {
                    writer = PDFDocument(url: url)
                }
                try Self.stageChanges(pages, in: writer, pageCount: request.pageCount, at: temporary)
            }
            lock.withLock {
                savedRevision = request.revision
                if request.needsLiveSnapshot || request.popupSource != nil, request.revision == revision {
                    pendingPages.removeAll()
                }
                lastError = nil
            }
        } catch {
            lock.withLock {
                // A later edit on the same page wins; edits on other pages still need saving.
                if pendingPages.isEmpty {
                    pendingPages = pages
                } else {
                    pendingPages.merge(pages) { newer, _ in newer }
                }
                lastError = (error as? SaveError) ?? .writeFailed(error.localizedDescription)
            }
            guard let onFailure = request.onFailure else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lock.withLock({
                    self.revision == request.revision && self.lastError != nil && self.copiedRevision < self.revision
                }) else { return }
                onFailure()
            }
        }
    }

    private static func stageChanges(_ pages: PageChanges, in document: PDFDocument?, pageCount: Int, at url: URL) throws {
        guard let document, !document.isLocked, document.pageCount == pageCount else { throw SaveError.unreadable }
        for (index, highlights) in pages {
            guard let page = document.page(at: index) else { throw SaveError.unreadable }
            try Highlight.apply(highlights, to: page)
        }
        try stage(document, pages: pages, at: url)
    }

    private static func stage(_ document: PDFDocument, pages: PageChanges, at url: URL) throws {
        guard document.write(to: url) else { throw SaveError.writeFailed("") }
        guard !document.isEncrypted, pages.values.contains(where: { $0.contains { $0.popupOwner != nil } }) else { return }
        try validatePopups(pages.mapValues { $0.compactMap(\.popupOwner) }, at: url)
    }

    private static func validatePopups(_ popups: [Int: [PopupOwner]], at url: URL) throws {
        guard popups.values.contains(where: { !$0.isEmpty }) else { return }
        func intact() -> Bool {
            autoreleasepool {
                guard let saved = PDFDocument(url: url) else { return false }
                for (index, owners) in popups {
                    let expected = owners.map(\.unnamed)
                    guard !expected.isEmpty else { continue }
                    guard let page = saved.page(at: index) else { return false }
                    let actual = page.annotations.compactMap { $0.type == "Highlight" ? PopupOwner($0)?.unnamed : nil }
                    guard actual.count == expected.count, Set(actual) == Set(expected) else { return false }
                }
                return true
            }
        }
        guard !intact() else { return }
        try QuartzPopupLinks.repair(in: url)
        guard intact() else { throw SaveError.unreadable }
    }

    private static func writeAtomically(
        to destination: URL,
        replacing expected: FileSignature?,
        write: (URL) throws -> Void
    ) throws -> FileSignature {
        let manager = FileManager.default
        if manager.fileExists(atPath: destination.path), !manager.isWritableFile(atPath: destination.path) {
            throw SaveError.writeFailed(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteNoPermissionError).localizedDescription)
        }
        let directory = destination.deletingLastPathComponent().appendingPathComponent("Vellum Recovery \(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let temporary = directory.appendingPathComponent(destination.lastPathComponent)
        var keepDisplacedFile = false
        defer {
            if !keepDisplacedFile { try? manager.removeItem(at: temporary) }
            _ = rmdir(directory.path)
        }
        try write(temporary)
        if let expected {
            guard expected.verified(at: destination, for: .preflight) != nil else { throw SaveError.fileChanged }
            let modificationDate = try temporary.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            guard let modificationDate else { throw SaveError.unreadable }
            guard copyfile(destination.path, temporary.path, nil, copyfile_flags_t(COPYFILE_METADATA | COPYFILE_NOFOLLOW)) == 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            try manager.setAttributes([.modificationDate: modificationDate], ofItemAtPath: temporary.path)
        }
        do {
            return try commit(temporary, to: destination, replacing: expected)
        } catch SaveError.preservedConflict(let url) {
            keepDisplacedFile = true
            throw SaveError.preservedConflict(url)
        }
    }

    // Compare the file actually displaced, not just the path observed before the rename.
    static func commit(_ staged: URL, to destination: URL, replacing expected: FileSignature?) throws -> FileSignature {
        let written = try FileSignature(url: staged)
        let flags = expected == nil ? RENAME_EXCL : RENAME_SWAP
        guard renamex_np(staged.path, destination.path, UInt32(flags)) == 0 else {
            let code = errno
            if code == EEXIST || code == ENOENT { throw SaveError.fileChanged }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
        }
        if let expected, expected.verified(at: staged, for: .commit) == nil {
            // Roll back only while our version is current. A second swap also retains
            // any racing third writer's file; never delete an unverified displaced file.
            guard written.verified(at: destination, for: .commit) != nil,
                  renamex_np(staged.path, destination.path, UInt32(RENAME_SWAP)) == 0,
                  written.verified(at: staged, for: .commit) != nil else {
                throw SaveError.preservedConflict(staged)
            }
            throw SaveError.fileChanged
        }
        guard let current = written.verified(at: destination, for: .commit) else { throw SaveError.fileChanged }
        return current
    }
}
