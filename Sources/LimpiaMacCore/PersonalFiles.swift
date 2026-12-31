import Foundation
import Darwin

// Shared metadata walk. Consumers decide which snapshots to keep; only duplicates read content.
struct PersonalFiles {
    private static let packageExtensions: Set<String> = [
        "app", "bundle", "framework", "plugin", "photoslibrary", "photolibrary", "aplibrary",
        "musiclibrary", "imovielibrary", "fcpbundle", "logicx", "band", "sparsebundle", "vmwarevm", "pvm", "pkg", "mpkg",
        "backupbundle", "backupdb", "utm", "vmbundle", "sparseimage", "xcodeproj", "xcworkspace"
    ]
    private static let excludedNames: Set<String> = ["node_modules", "vendor", "build", "deriveddata", "library",
        "applications", "system", "users", "backups.backupdb", "mobile backups", "lost+found", "venv", "__pycache__",
        "anaconda3", "miniconda3", "miniforge3"]

    private(set) var issues: [ScanIssue] = []
    private(set) var skipped = 0
    private(set) var reviewed = 0
    private var seen = Set<NodeIdentity>()
    private var visitedDirectories = Set<NodeIdentity>()
    private var lastReport: TimeInterval = -.infinity

    mutating func scan(roots: [URL], cancellation: CancellationFlag, minimumBytes: Int64 = 0,
                       progress: @Sendable (WorkProgress) -> Void, visit: (CleanupFile) -> Bool) {
        #if RUST_ENGINE
        let session = RustSession()
        #endif
        for root in roots {
            if cancellation.isCancelled { break }
            guard Self.allowedDirectory(root) else {
                issues.append(ScanIssue(path: root.path, message: "Carpeta protegida o fuera del alcance."))
                continue
            }
            let fd = CleanupEngine.openDirectory(root.path)
            guard fd >= 0 else { issues.append(ScanIssue(root)); continue }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0 else { issues.append(ScanIssue(root)); continue }
            guard info.st_flags & UInt32(SF_DATALESS | UF_HIDDEN) == 0,
                  outsidePackages(root) else { skipped += 1; continue }
            let chain = [DirectoryStamp(name: "", identity: CleanupEngine.identity(info))]
            #if RUST_ENGINE
            let output = session.walk(fd: fd, root: root, chain: chain, minimum: minimumBytes,
                cancellation: cancellation, accept: { name, url in
                    Self.allowedComponent(name) && isPlainFolder(url)
                }, progress: { url, visited, _ in
                    progress(WorkProgress(label: "Revisando \(url.lastPathComponent) · \(visited) entradas",
                                          completed: 0, total: 0))
                }, visit: visit)
            reviewed += Int(output.totals.observed)
            issues += output.issues
            skipped += Int(output.totals.skipped)
            #else
            collect(fd: fd, root: root, current: root, chain: chain, cancellation: cancellation,
                    minimumBytes: minimumBytes, progress: progress, visit: visit)
            #endif
        }
    }

    private mutating func collect(fd: Int32, root: URL, current: URL, chain: [DirectoryStamp],
                                  cancellation: CancellationFlag, minimumBytes: Int64,
                                  progress: @Sendable (WorkProgress) -> Void,
                                  visit: (CleanupFile) -> Bool) {
        guard chain.count < 128 else {
            issues.append(ScanIssue(path: current.path, message: "Limite de profundidad alcanzado.")); return
        }
        guard let directory = chain.last, visitedDirectories.insert(directory.identity).inserted else { return }
        let copiedFD = dup(fd)
        guard copiedFD >= 0 else { issues.append(ScanIssue(current)); return }
        guard let stream = fdopendir(copiedFD) else { issues.append(ScanIssue(current)); close(copiedFD); return }
        defer { closedir(stream) }
        report(current, progress)
        while !cancellation.isCancelled {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { issues.append(ScanIssue(current)) }
                break
            }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(validatingUTF8: $0) }
            }
            guard let name, !name.hasPrefix(".") else { continue }
            #if SWIFT_BASELINE
            let child = current.appendingPathComponent(name, isDirectory: false)
            #else
            lazy var child = current.appendingPathComponent(name, isDirectory: false)
            #endif
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { issues.append(ScanIssue(child)); continue }
            guard info.st_dev == chain[0].identity.device, info.st_uid == getuid(),
                  info.st_flags & UInt32(SF_DATALESS | UF_HIDDEN) == 0 else { skipped += 1; continue }
            if info.st_mode & S_IFMT == S_IFDIR {
                guard Self.allowedComponent(name), isPlainFolder(child) else {
                    skipped += 1; continue
                }
                let next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { issues.append(ScanIssue(child)); continue }
                defer { close(next) }
                var opened = stat()
                guard fstat(next, &opened) == 0 else { issues.append(ScanIssue(child)); continue }
                guard CleanupEngine.identity(opened) == CleanupEngine.identity(info) else {
                    issues.append(ScanIssue(path: child.path, message: "La carpeta cambio durante el analisis.")); continue
                }
                collect(fd: next, root: root, current: child,
                        chain: chain + [DirectoryStamp(name: name, identity: CleanupEngine.identity(info))],
                        cancellation: cancellation, minimumBytes: minimumBytes, progress: progress, visit: visit)
            } else if Self.eligible(info) {
                reviewed += 1
                if reviewed % 512 == 0 { report(current, progress) }
                #if !SWIFT_BASELINE
                if Int64(info.st_blocks) * 512 < minimumBytes { continue }
                #endif
                let identity = CleanupEngine.identity(info)
                guard !seen.contains(identity) else { continue }
                if visit(CleanupFile(url: child, allocatedBytes: max(0, Int64(info.st_blocks) * 512),
                                     root: root, directories: chain, stamp: CleanupEngine.stamp(info))) {
                    seen.insert(identity)
                }
            } else { skipped += 1 }
        }
    }

    private mutating func report(_ folder: URL, _ progress: @Sendable (WorkProgress) -> Void) {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastReport >= 0.2 else { return }
        lastReport = now
        progress(WorkProgress(label: "Revisando \(folder.lastPathComponent) · \(reviewed) archivos",
                              completed: 0, total: 0))
    }

    private static func allowedComponent(_ name: String) -> Bool {
        !name.hasPrefix(".") && !excludedNames.contains(name.lowercased())
            && !packageExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    static func allowedDirectory(_ url: URL) -> Bool {
        guard url.isFileURL, url.path.hasPrefix("/"), url.path != "/", url.path.lowercased() != "/volumes" else { return false }
        let path = url.path.lowercased()
        let blocked = ["/usr", "/bin", "/sbin", "/dev", "/private/var", "/private/etc", "/opt", "/cores", "/network"]
        guard path != "/users", !blocked.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return false }
        let parts = url.pathComponents
        if path.hasPrefix("/users/") {
            let account = FileSystemPath.physical(FileManager.default.homeDirectoryForCurrentUser).path.lowercased()
            guard [account, "/users/shared"].contains(where: { path == $0 || path.hasPrefix($0 + "/") }) else { return false }
            return parts.dropFirst(2).allSatisfy(allowedComponent)
        }
        return parts.dropFirst().allSatisfy(allowedComponent)
    }

    private mutating func isPlainFolder(_ url: URL) -> Bool {
        do {
            return try url.resourceValues(forKeys: [.isPackageKey]).isPackage == false
        } catch {
            issues.append(ScanIssue(url, error: error))
            return false
        }
    }

    private mutating func outsidePackages(_ root: URL) -> Bool {
        var folder = root
        while folder.path != "/" {
            guard isPlainFolder(folder) else { return false }
            folder.deleteLastPathComponent()
        }
        return true
    }

    static func eligible(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_nlink == 1 && info.st_uid == getuid() && info.st_size > 0
            && (info.st_flags & ~UInt32(UF_COMPRESSED)) == 0
    }

    static func openVerified(_ snapshot: CleanupFile) throws -> Int32 {
        var parent = CleanupEngine.openDirectory(snapshot.root.path)
        guard parent >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        defer { close(parent) }
        var info = stat()
        guard let root = snapshot.directories.first, fstat(parent, &info) == 0,
              CleanupEngine.identity(info) == root.identity else { throw PersonalFileError.changed }
        for directory in snapshot.directories.dropFirst() {
            let next = openat(parent, directory.name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
            close(parent); parent = next
            guard fstat(parent, &info) == 0, CleanupEngine.identity(info) == directory.identity else { throw PersonalFileError.changed }
        }
        let name = snapshot.url.lastPathComponent
        guard fstatat(parent, name, &info, AT_SYMLINK_NOFOLLOW) == 0, eligible(info),
              CleanupEngine.stamp(info) == snapshot.stamp else { throw PersonalFileError.changed }
        let fd = openat(parent, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard fstat(fd, &info) == 0, eligible(info), CleanupEngine.stamp(info) == snapshot.stamp,
              Int64(info.st_blocks) * 512 == snapshot.allocatedBytes else {
            close(fd)
            throw PersonalFileError.changed
        }
        return fd
    }
}

private enum PersonalFileError: LocalizedError {
    case changed
    var errorDescription: String? { "El archivo o su carpeta cambió desde el análisis. Se conserva." }
}
