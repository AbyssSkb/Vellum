@preconcurrency import PDFKit
import Foundation
import Darwin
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

    struct FileSignature: Equatable {
        let size: UInt64
        let modifiedAt: Date
        let fileNumber: UInt64
        let volumeNumber: UInt64

        init(url: URL) throws {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard let size = attributes[.size] as? NSNumber,
                  let modifiedAt = attributes[.modificationDate] as? Date,
                  let fileNumber = attributes[.systemFileNumber] as? NSNumber,
                  let volumeNumber = attributes[.systemNumber] as? NSNumber else {
                throw SaveError.unreadable
            }
            self.size = size.uint64Value
            self.modifiedAt = modifiedAt
            self.fileNumber = fileNumber.uint64Value
            self.volumeNumber = volumeNumber.uint64Value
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
                || (try? FileSignature(url: self.url)) != diskSignature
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
            guard (try? FileSignature(url: url)) == diskSignature else { throw SaveError.fileChanged }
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
        if expected != nil {
            guard (try? FileSignature(url: destination)) == expected else { throw SaveError.fileChanged }
            let modificationDate = try FileSignature(url: temporary).modifiedAt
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
        if let expected, (try? FileSignature(url: staged)) != expected {
            // Roll back only while our version is current. A second swap also retains
            // any racing third writer's file; never delete an unverified displaced file.
            guard (try? FileSignature(url: destination)) == written,
                  renamex_np(staged.path, destination.path, UInt32(RENAME_SWAP)) == 0,
                  (try? FileSignature(url: staged)) == written else {
                throw SaveError.preservedConflict(staged)
            }
            throw SaveError.fileChanged
        }
        guard (try? FileSignature(url: destination)) == written else { throw SaveError.fileChanged }
        return written
    }
}
