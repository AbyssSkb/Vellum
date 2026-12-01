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
        private struct OpenFile {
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

        fileprivate func verified(at url: URL, for check: Check) -> Self? {
            guard let file = try? OpenFile(url),
                  info.st_dev == file.info.st_dev, info.st_ino == file.info.st_ino,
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

    // PDFKit deep-copies annotationKeyValues without copying the annotation object or its page.
    private struct Snapshot: @unchecked Sendable {
        let highlights: [[(bounds: CGRect, properties: [AnyHashable: Any])]]
        let encryptedData: Data?

        @MainActor
        init(document: PDFDocument) throws {
            if document.isEncrypted {
                // shortcut: Serialize on the main actor until PDFKit copies preserve edits without sharing live state.
                guard !document.isLocked, let data = document.dataRepresentation() else { throw SaveError.unreadable }
                encryptedData = data
                highlights = []
                return
            }
            encryptedData = nil
            // ponytail: Vellum edits highlights only; expand this snapshot when another annotation editor is added.
            highlights = try (0..<document.pageCount).map { index in
                guard let page = document.page(at: index) else { throw SaveError.unreadable }
                return page.annotations.filter { $0.type == "Highlight" }.map { annotation in
                    (bounds: annotation.bounds, properties: annotation.annotationKeyValues)
                }
            }
        }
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
    private var copiedRevision = 0
    private var lastError: SaveError?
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

    func hasFileChanged(at url: URL) -> Bool {
        queue.sync {
            guard let diskSignature else { return true }
            return url.standardizedFileURL.resolvingSymlinksInPath() != self.url
                || diskSignature.verified(at: self.url, for: .navigation) == nil
        }
    }

    @MainActor
    func save(_ document: PDFDocument, onFailure: @escaping @MainActor @Sendable () -> Void) {
        let currentRevision = lock.withLock {
            revision += 1
            return revision
        }
        let snapshot: Snapshot
        do {
            snapshot = try Snapshot(document: document)
        } catch {
            queue.async { [self] in
                lock.withLock { lastError = .unreadable }
                if lock.withLock({ revision == currentRevision }) {
                    Task { @MainActor in onFailure() }
                }
            }
            return
        }
        queue.async { [self] in
            guard lock.withLock({ revision == currentRevision }) else { return }
            write(snapshot, revision: currentRevision)
            if lock.withLock({ lastError != nil && revision == currentRevision }) {
                Task { @MainActor in onFailure() }
            }
        }
    }

    func flush() {
        queue.sync {}
    }

    @MainActor
    func retry(_ document: PDFDocument) {
        do {
            let snapshot = try Snapshot(document: document)
            let currentRevision = lock.withLock { revision }
            queue.sync { write(snapshot, revision: currentRevision) }
        } catch {
            flush()
            lock.withLock { lastError = .unreadable }
        }
    }

    @MainActor
    func saveCopy(_ document: PDFDocument, to destination: URL) throws {
        flush()
        let destination = destination.standardizedFileURL.resolvingSymlinksInPath()
        guard destination != url else { throw SaveError.fileChanged }
        let currentRevision = lock.withLock { revision }
        let targetSignature = try? FileSignature(url: destination)
        _ = try Self.writeAtomically(to: destination, replacing: targetSignature) { temporary in
            guard document.write(to: temporary) else { throw SaveError.writeFailed("") }
        }
        lock.withLock { copiedRevision = currentRevision }
    }

    private func write(_ snapshot: Snapshot, revision currentRevision: Int) {
        do {
            guard let diskSignature else { throw SaveError.unreadable }
            guard diskSignature.verified(at: url, for: .preflight) != nil else { throw SaveError.fileChanged }
            let writeTemporary: (URL) throws -> Void
            if let encryptedData = snapshot.encryptedData {
                writeTemporary = { try encryptedData.write(to: $0) }
            } else {
                guard let independentDocument = PDFDocument(url: url),
                      !independentDocument.isLocked,
                      independentDocument.pageCount == snapshot.highlights.count else { throw SaveError.unreadable }
                for (index, highlights) in snapshot.highlights.enumerated() {
                    guard let page = independentDocument.page(at: index) else { throw SaveError.unreadable }
                    for annotation in page.annotations where annotation.type == "Highlight" { page.removeAnnotation(annotation) }
                    for annotation in highlights {
                        // PDFKit can omit copied annotations when saving a reopened document.
                        let copy = PDFAnnotation(bounds: annotation.bounds, forType: .highlight, withProperties: annotation.properties)
                        page.addAnnotation(copy)
                    }
                }
                writeTemporary = { temporary in
                    guard independentDocument.write(to: temporary) else { throw SaveError.writeFailed("") }
                }
            }
            self.diskSignature = try Self.writeAtomically(to: url, replacing: diskSignature, write: writeTemporary)
            lock.withLock {
                savedRevision = currentRevision
                lastError = nil
            }
        } catch {
            lock.withLock { lastError = (error as? SaveError) ?? .writeFailed(error.localizedDescription) }
        }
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
