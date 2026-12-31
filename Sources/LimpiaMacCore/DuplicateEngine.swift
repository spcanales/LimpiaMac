import Foundation
import CryptoKit
import Darwin

public struct DuplicateEngine: Sendable {
    public init() {}

    public func validatedPreviewURL(for file: DuplicateFile) throws -> URL {
        guard file.supportsPreview else { throw DuplicateError.unsupportedPreview }
        let fd = try openVerified(file)
        close(fd)
        return file.url
    }
    private static let chunkSize = 1024 * 1024

    public func scan(roots: [URL], kinds: Set<DuplicateKind>, cancellation: CancellationFlag,
                     progress: @escaping @Sendable (WorkProgress) -> Void = { _ in }) -> DuplicateScan {
        let reporter = DuplicateProgressReporter(callback: progress)
        let report: @Sendable (WorkProgress) -> Void = { reporter.report($0) }
        var files: [DuplicateFile] = []
        var walker = PersonalFiles()
        var kindsByExtension: [String: DuplicateKind] = [:]
        for kind in kinds {
            for ext in kind.extensions { kindsByExtension[ext] = kind }
        }
        walker.scan(roots: roots, cancellation: cancellation, progress: report) { file in
            guard let kind = kindsByExtension[file.url.pathExtension.lowercased()] else { return false }
            files.append(DuplicateFile(kind: kind, snapshot: file))
            return true
        }
        var issues = walker.issues
        var hashed = 0
        let sizeGroups = Dictionary(grouping: files, by: \.size).values.filter { $0.count > 1 }
        let candidates = sizeGroups.flatMap { $0 }.sorted { $0.url.path < $1.url.path }
        var hashes: [String: [DuplicateFile]] = [:]
        for (index, file) in candidates.enumerated() {
            if cancellation.isCancelled { break }
            report(WorkProgress(label: "SHA-256: " + file.url.lastPathComponent, completed: index, total: candidates.count))
            do {
                let digest = try hash(file, cancellation: cancellation)
                hashes[digest, default: []].append(file)
                hashed += 1
            } catch {
                if cancellation.isCancelled { break }
                issues.append(ScanIssue(file.url, error: error))
            }
        }
        // Incomplete results are informational only and cannot be used for deletion.
        let groups = hashes.compactMap { hash, copies -> DuplicateGroup? in
            guard copies.count > 1 else { return nil }
            return DuplicateGroup(hash: hash, files: copies.sorted { $0.url.path < $1.url.path })
        }.sorted {
            $0.recoverableBytes == $1.recoverableBytes ? $0.hash < $1.hash : $0.recoverableBytes > $1.recoverableBytes
        }
        return DuplicateScan(groups: groups, scannedFiles: files.count, hashedFiles: hashed,
                             skippedFiles: walker.skipped, issues: issues, cancelled: cancellation.isCancelled)
    }

    static func allowedDirectory(_ url: URL) -> Bool { PersonalFiles.allowedDirectory(url) }

    private func openVerified(_ file: DuplicateFile) throws -> Int32 {
        let fd = try PersonalFiles.openVerified(file.snapshot)
        do {
            // A resource fork is content outside the main byte stream; do not discard it on a hash-only comparison.
            errno = 0
            let resourceSize = fgetxattr(fd, "com.apple.ResourceFork", nil, 0, 0, 0)
            if resourceSize < 0 && errno != ENOATTR { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            guard resourceSize <= 0 else { throw DuplicateError.resourceFork }
            return fd
        } catch { close(fd); throw error }
    }

    private func verify(_ fd: Int32, _ file: DuplicateFile) throws {
        var info = stat()
        guard fstat(fd, &info) == 0, PersonalFiles.eligible(info), CleanupEngine.stamp(info) == file.snapshot.stamp else {
            throw DuplicateError.changed
        }
    }

    private func hash(_ file: DuplicateFile, cancellation: CancellationFlag) throws -> String {
        let fd = try openVerified(file)
        defer { close(fd) }
        #if RUST_ENGINE
        let digest = try RustSession.hash(fd: fd, size: file.size, cancellation: cancellation)
        try verify(fd, file)
        return digest.map { String(format: "%02x", $0) }.joined()
        #else
        var hasher = SHA256()
        var data = [UInt8](repeating: 0, count: Self.chunkSize)
        var count: Int64 = 0
        while true {
            if cancellation.isCancelled { throw DuplicateError.cancelled }
            let bytesRead = Darwin.read(fd, &data, data.count)
            if bytesRead < 0 {
                if errno == EINTR { continue }
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            if bytesRead == 0 { break }
            count += Int64(bytesRead)
            guard count <= file.size else { throw DuplicateError.changed }
            data.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0.prefix(bytesRead))) }
        }
        try verify(fd, file)
        guard count == file.size else { throw DuplicateError.changed }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
        #endif
    }

    public func moveToTrash(_ scan: DuplicateScan, selected: Set<String>, cancellation: CancellationFlag,
                            progress: @escaping @Sendable (WorkProgress) -> Void = { _ in }) -> DuplicateTrashResult {
        let reporter = DuplicateProgressReporter(callback: progress)
        return moveToTrash(scan, selected: selected, cancellation: cancellation, progress: { reporter.report($0) }) { url in
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    func moveToTrash(_ scan: DuplicateScan, selected: Set<String>, cancellation: CancellationFlag,
                     progress: @Sendable (WorkProgress) -> Void = { _ in },
                     trashItem: (URL) throws -> Void) -> DuplicateTrashResult {
        guard !scan.cancelled else {
            return DuplicateTrashResult(movedCount: 0, movedBytes: 0,
                issues: [ScanIssue(path: "", message: "Repite el analisis cancelado antes de mover duplicados.")], cancelled: true)
        }
        var moved = 0, completed = 0
        var bytes: Int64 = 0
        var issues: [ScanIssue] = []
        let total = scan.groups.flatMap(\.files).filter { selected.contains($0.id) }.count
        for group in scan.groups {
            if cancellation.isCancelled { break }
            let targets = group.files.filter { selected.contains($0.id) }
            guard !targets.isEmpty else { continue }
            guard let keeper = group.files.first(where: { !selected.contains($0.id) }) else {
                issues.append(ScanIssue(path: group.files[0].url.path, message: "Debes conservar al menos una copia del grupo."))
                continue
            }
            do {
                guard try hash(keeper, cancellation: cancellation) == group.hash else { throw DuplicateError.changed }
            } catch {
                if cancellation.isCancelled { break }
                issues.append(ScanIssue(path: keeper.url.path, message: "La copia a conservar ya no es valida. " + error.localizedDescription))
                continue
            }
            for file in targets {
                if cancellation.isCancelled { break }
                progress(WorkProgress(label: "Verificando: " + file.url.lastPathComponent, completed: completed, total: total))
                defer { completed += 1 }
                do {
                    guard try hash(file, cancellation: cancellation) == group.hash else { throw DuplicateError.changed }
                    let keeperFD = try openVerified(keeper)
                    defer { close(keeperFD) }
                    let targetFD = try openVerified(file)
                    defer { close(targetFD) }
                    if cancellation.isCancelled { break }
                    try trashItem(file.url)
                    moved += 1; bytes += file.allocatedBytes
                } catch {
                    if cancellation.isCancelled { break }
                    issues.append(ScanIssue(path: file.url.path, message: error.localizedDescription))
                }
            }
        }
        return DuplicateTrashResult(movedCount: moved, movedBytes: bytes, issues: issues, cancelled: cancellation.isCancelled)
    }

}

private final class DuplicateProgressReporter: @unchecked Sendable {
    private let lock = NSLock()
    private var last: TimeInterval = -.infinity
    private let callback: @Sendable (WorkProgress) -> Void
    init(callback: @escaping @Sendable (WorkProgress) -> Void) { self.callback = callback }
    func report(_ progress: WorkProgress) {
        lock.lock()
        let now = ProcessInfo.processInfo.systemUptime
        let shouldReport = now - last >= 0.15
        if shouldReport { last = now }
        lock.unlock()
        if shouldReport { callback(progress) }
    }
}

private enum DuplicateError: LocalizedError {
    case changed, resourceFork, cancelled, unsupportedPreview
    var errorDescription: String? {
        switch self {
        case .changed: return "Archivo modificado, reemplazado o inaccesible; se conserva."
        case .resourceFork: return "El archivo tiene contenido adicional o atributos que no se pudieron verificar; se conserva."
        case .cancelled: return "Operacion cancelada."
        case .unsupportedPreview: return "La vista previa solo esta disponible para imagenes y videos."
        }
    }
}
