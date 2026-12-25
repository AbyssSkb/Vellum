import Darwin
import Foundation

@MainActor
final class SettingsFile {
    enum Failure: Error { case conflict }

    let url: URL
    private static let sizeLimit = 1 << 20
    private var watches: [Watch] = []
    private var pending: Task<Void, Never>?

    init(url: URL) {
        self.url = url
    }

    deinit { pending?.cancel() }

    static func defaultURL(bundleID: String? = Bundle.main.bundleIdentifier) -> URL {
        let manager = FileManager.default
        if bundleID == "com.abyssskb.vellum" {
            return manager.homeDirectoryForCurrentUser.appending(path: ".config/vellum/vellum.conf", directoryHint: .notDirectory)
        }
        let name = bundleID.flatMap { $0.isEmpty || $0 == "." || $0 == ".." || $0.contains("/") ? nil : $0 } ?? "VellumDebug"
        return manager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(component: name, directoryHint: .isDirectory)
            .appending(component: "vellum.conf", directoryHint: .notDirectory)
    }

    func read() throws -> String? {
        guard let file = try contents(at: target()) else { return nil }
        guard let text = String(validating: file.bytes, as: UTF8.self) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return text
    }

    /// Check the other input to a save (including a configuration that did not exist).
    func checkUnchanged(_ expected: String?) throws {
        let current = try contents(at: target())
        if let expected {
            guard current?.bytes.elementsEqual(expected.utf8) == true else { throw Failure.conflict }
        } else if current != nil {
            throw Failure.conflict
        }
    }

    private func contents(at file: URL) throws -> (bytes: Data, mode: mode_t)? {
        // Check the opened object, not just its path. Even a FIFO substituted mid-read must not block the UI.
        let fd = open(file.path, O_RDONLY | O_CLOEXEC | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else {
            if errno == ENOENT { return nil }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw CocoaError(.fileReadUnknown) }
        guard info.st_size <= Self.sizeLimit else { throw CocoaError(.fileReadTooLarge) }
        let bytes = try handle.read(upToCount: Int(info.st_size) + 1) ?? Data()
        guard bytes.count == info.st_size else { throw Failure.conflict }
        return (bytes, info.st_mode & 0o777)
    }

    // Resolve even a dangling final link, e.g. while an editor has moved its target aside.
    private func target(visitDirectory: ((URL) -> Void)? = nil) throws -> URL {
        var file = url
        for _ in 0..<32 {
            let directory = file.deletingLastPathComponent()
            visitDirectory?(directory)
            guard let link = try? FileManager.default.destinationOfSymbolicLink(atPath: file.path) else { return file }
            file = URL(fileURLWithPath: link, isDirectory: false, relativeTo: directory.resolvingSymlinksInPath()).absoluteURL
        }
        throw POSIXError(.ELOOP)
    }

    func write(_ text: String, replacing expected: String?) throws {
        guard text.utf8.count <= Self.sizeLimit else { throw POSIXError(.EFBIG) }
        let destination = try target()
        let directory = destination.deletingLastPathComponent()
        var mode: mode_t = 0o600
        if let expected {
            guard let old = try contents(at: destination), old.bytes.elementsEqual(expected.utf8) else { throw Failure.conflict }
            guard FileManager.default.isWritableFile(atPath: destination.path) else { throw CocoaError(.fileWriteNoPermission) }
            mode = old.mode
        } else {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        let staged = directory.appending(component: ".vellum-\(UUID())", directoryHint: .notDirectory)
        let fd = open(staged.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        var discard = true
        defer { if discard { unlink(staged.path) } }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        let bytes = Data(text.utf8)
        try handle.write(contentsOf: bytes)
        guard fchmod(fd, mode) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        try handle.close()

        guard try target() == destination else { throw Failure.conflict }
        let flags = expected == nil ? RENAME_EXCL : RENAME_SWAP
        guard renamex_np(staged.path, destination.path, UInt32(flags)) == 0 else {
            if errno == EEXIST || errno == ENOENT { throw Failure.conflict }
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        guard let expected else {
            discard = false
            return
        }
        // Check the actual displaced bytes. Restore a racing edit only while our version is still current.
        if (try? contents(at: staged))?.bytes.elementsEqual(expected.utf8) != true {
            discard = (try? contents(at: destination))?.bytes == bytes
                && renamex_np(staged.path, destination.path, UInt32(RENAME_SWAP)) == 0
                && (try? contents(at: staged))?.bytes == bytes
            throw Failure.conflict
        }
    }

    func observe(_ change: @escaping @MainActor () -> Void) {
        stopObserving()
        // The vnode catches in-place edits; directories catch atomic replacement, removal and reappearance.
        var paths = Set<URL>()
        if let file = try? target(visitDirectory: { paths.insert($0) }) { paths.insert(file) }
        watches = paths.compactMap { path in
            Watch(path) { [weak self] in
                guard let self, self.pending == nil else { return }
                self.pending = Task { [weak self] in
                    do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                    guard let self else { return }
                    self.pending = nil
                    self.observe(change)
                    change()
                }
            }
        }
    }

    func stopObserving() {
        pending?.cancel()
        pending = nil
        watches.removeAll()
    }

    private final class Watch {
        private let source: any DispatchSourceFileSystemObject

        init?(_ url: URL, changed: @escaping @MainActor () -> Void) {
            var path = url
            var descriptor = open(path.path, O_EVTONLY | O_CLOEXEC)
            // If an entire settings directory disappeared, follow its nearest surviving ancestor.
            while descriptor < 0, errno == ENOENT, path.hasDirectoryPath, path.path != "/" {
                path.deleteLastPathComponent()
                descriptor = open(path.path, O_EVTONLY | O_CLOEXEC)
            }
            guard descriptor >= 0 else { return nil }
            let fd = descriptor
            source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .extend, .attrib, .delete, .rename, .revoke], queue: .main
            )
            source.setEventHandler { MainActor.assumeIsolated { changed() } }
            source.setCancelHandler { close(fd) }
            source.activate()
        }

        deinit { source.cancel() }
    }
}
