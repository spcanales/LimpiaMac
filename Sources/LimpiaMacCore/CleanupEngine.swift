import Foundation
import Darwin

public struct CleanupEngine: Sendable {
    private let activity: @Sendable () -> ApplicationActivity
    private let activityRefreshInterval: TimeInterval
    private let progressInterval: TimeInterval

    public init(activity: @escaping @Sendable () -> ApplicationActivity = { .current() },
                activityRefreshInterval: TimeInterval = 0.25, progressInterval: TimeInterval = 0.25) {
        self.activity = activity
        self.activityRefreshInterval = max(0, activityRefreshInterval)
        self.progressInterval = max(0, progressInterval)
    }

    private struct ScanCounters {
        var observedBytes: Int64 = 0
        var observedFileCount = 0
        var visited = 0
        var excludedPaths: Set<String> = []
        var folderBytes: [URL: Int64] = [:]
        var lastReport = ProcessInfo.processInfo.systemUptime
    }

    private static let protectedNames: Set<String> = [
        "localhistory", "autorecovery", "autosave information", "officefilecache",
        "cookies", "indexeddb", "local storage", "session storage", "service worker", "wef",
        "cachestorage", "offlinecache", "persistentcache", "sessions", "origins", "backups",
        "autosave", "autosaves", "keychains", "login data", "bookmarks", "saved application state"
    ]

    public func scan(_ categories: [CleanupCategory], cancellation: CancellationFlag,
                     now: Date = Date(), progress: @Sendable (WorkProgress) -> Void = { _ in }) -> ScanResult {
        var results: [CategoryScan] = []
        #if RUST_ENGINE
        let session = RustSession()
        #else
        var seen = Set<NodeIdentity>()
        var observed = Set<NodeIdentity>()
        #endif
        for (index, category) in categories.enumerated() {
            if cancellation.isCancelled { break }
            progress(WorkProgress(label: category.title, completed: index, total: categories.count))
            var files: [CleanupFile] = []
            var issues: [ScanIssue] = []
            var skipped = 0
            var counters = ScanCounters(excludedPaths: Set(category.exclusions.map { $0.path.lowercased() }))
            let cutoff = Int(now.timeIntervalSince1970) - category.minimumAgeDays * 86_400
            for root in category.roots {
                if cancellation.isCancelled { break }
                let fd = Self.openDirectory(root.path)
                guard fd >= 0 else {
                    if errno != ENOENT { issues.append(ScanIssue(root)) }
                    continue
                }
                defer { close(fd) }
                var info = stat()
                guard fstat(fd, &info) == 0 else { issues.append(ScanIssue(root)); continue }
                guard info.st_flags & UInt32(SF_DATALESS) == 0 else { skipped += 1; continue }
                guard info.st_uid == getuid() || category.strategy.includesSystem else {
                    issues.append(ScanIssue(path: root.path, message: "La carpeta no pertenece al usuario actual."))
                    continue
                }
                let chain = [DirectoryStamp(name: "", identity: Self.identity(info))]
                #if RUST_ENGINE
                let plan = RustPlan(category, root: root, cutoff: cutoff, interval: progressInterval,
                                    protected: Self.protectedNames)
                let output = session.walk(fd: fd, root: root, chain: chain, plan: plan, cancellation: cancellation,
                    progress: { _, visited, bytes in
                        progress(WorkProgress(label: "\(category.title): \(visited) entradas revisadas, \(DisplaySize.bytes(bytes)) observados",
                                              completed: index, total: categories.count))
                    }, visit: { files.append($0); return true })
                issues += output.issues
                skipped += Int(output.totals.skipped)
                counters.observedBytes += output.totals.bytes
                counters.observedFileCount += Int(output.totals.observed)
                counters.folderBytes.merge(output.folders, uniquingKeysWith: +)
                #else
                walk(fd: fd, root: root, current: root, relative: [], directories: chain, category: category,
                     cutoff: cutoff, cancellation: cancellation, seen: &seen,
                     observed: &observed, files: &files, issues: &issues, skipped: &skipped,
                     counters: &counters, categoryIndex: index, categoryCount: categories.count, progress: progress)
                #endif
            }
            results.append(CategoryScan(category: category, files: files.sorted { $0.allocatedBytes > $1.allocatedBytes },
                                        issues: issues, skipped: skipped, observedBytes: counters.observedBytes,
                                        observedFileCount: counters.observedFileCount,
                                        observedFolders: counters.folderBytes.map { ObservedFolder(url: $0.key, bytes: $0.value) }
                                            .sorted { $0.bytes > $1.bytes }))
        }
        progress(WorkProgress(label: "Analisis terminado", completed: results.count, total: categories.count))
        return ScanResult(categories: results, date: now, cancelled: cancellation.isCancelled)
    }

    private func walk(fd: Int32, root: URL, current: URL, relative: [String], directories: [DirectoryStamp],
                      category: CleanupCategory, cutoff: Int, cancellation: CancellationFlag,
                      seen: inout Set<NodeIdentity>, observed: inout Set<NodeIdentity>, files: inout [CleanupFile],
                      issues: inout [ScanIssue], skipped: inout Int, counters: inout ScanCounters,
                      categoryIndex: Int, categoryCount: Int, progress: @Sendable (WorkProgress) -> Void) {
        let inventory = category.strategy.isInventory
        guard relative.count < 128 else {
            issues.append(ScanIssue(path: current.path, message: "Limite de profundidad alcanzado.")); return
        }
        let copy = dup(fd)
        guard copy >= 0 else { issues.append(ScanIssue(current)); return }
        guard let stream = fdopendir(copy) else { issues.append(ScanIssue(current)); close(copy); return }
        defer { closedir(stream) }
        let matched = category.cacheDirectories?.first { $0.allowsFiles(in: relative) }
        let insideCache = category.cacheDirectories == nil || matched != nil
        let measuredFolder = category.strategy == .inspection ? matched.map { rule in
            relative.prefix(rule.components.count).reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
        } : nil
        let filters = insideCache ? [] : category.cacheDirectories?.filter { $0.allowsTraversal(relative) } ?? []
        let exclusions = category.excludedDirectories.filter { $0.allowsTraversal(relative) }
        while !cancellation.isCancelled {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { issues.append(ScanIssue(current)) }
                break
            }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
                    String(validatingUTF8: $0)
                }
            }
            guard let name, name != ".", name != ".." else { continue }
            counters.visited += 1
            let tick = ProcessInfo.processInfo.systemUptime
            if tick - counters.lastReport >= progressInterval {
                progress(WorkProgress(label: "\(category.title): \(counters.visited) entradas revisadas, \(DisplaySize.bytes(counters.observedBytes)) observados",
                    completed: categoryIndex, total: categoryCount))
                counters.lastReport = tick
            }
            #if SWIFT_BASELINE
            let childRelative = relative + [name]
            let child = current.appendingPathComponent(name, isDirectory: false)
            #else
            lazy var childRelative = relative + [name]
            lazy var child = current.appendingPathComponent(name, isDirectory: false)
            #endif
            if !insideCache && !filters.contains(where: { $0.allowsTraversal(childRelative) }) { continue }
            if !inventory {
                let folded = name.lowercased()
                if Self.protectedNames.contains(folded) || folded.hasPrefix("nugetscratch")
                    || exclusions.contains(where: { $0.allowsFiles(in: childRelative) })
                    || (!counters.excludedPaths.isEmpty && counters.excludedPaths.contains(child.path.lowercased())) {
                    skipped += 1; continue
                }
            }
            // Keep compatibility with callers that construct the original containers category.
            if category.id == "containers", category.cacheDirectories == nil, relative.count < 4 {
                let required = [1: "Data", 2: "Library", 3: "Caches"]
                if let expected = required[relative.count], name != expected { continue }
            }
            var info = stat()
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                issues.append(ScanIssue(child)); continue
            }
            guard info.st_uid == getuid() || category.strategy.includesSystem,
                  info.st_flags & UInt32(SF_DATALESS) == 0, info.st_dev == directories[0].identity.device else {
                skipped += 1; continue
            }
            let kind = info.st_mode & S_IFMT
            if kind == S_IFDIR {
                let next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                guard next >= 0 else { issues.append(ScanIssue(child)); continue }
                defer { close(next) }
                var opened = stat()
                guard fstat(next, &opened) == 0 else { issues.append(ScanIssue(child)); continue }
                guard Self.identity(opened) == Self.identity(info) else {
                    issues.append(ScanIssue(path: child.path, message: "La carpeta cambio durante el analisis.")); continue
                }
                walk(fd: next, root: root, current: current.appendingPathComponent(name, isDirectory: true),
                     relative: childRelative,
                     directories: directories + [DirectoryStamp(name: name, identity: Self.identity(info))],
                     category: category, cutoff: cutoff, cancellation: cancellation,
                     seen: &seen, observed: &observed, files: &files, issues: &issues, skipped: &skipped,
                     counters: &counters, categoryIndex: categoryIndex, categoryCount: categoryCount, progress: progress)
            } else if kind == S_IFREG && (category.id != "containers" || relative.count >= 4) {
                guard insideCache else { continue }
                if inventory {
                    counters.observedFileCount += 1
                    counters.observedBytes += max(0, Int64(info.st_blocks) * 512)
                    continue
                }
                if let extensions = category.allowedExtensions,
                   !extensions.contains(child.pathExtension.lowercased()) { skipped += 1; continue }
                if info.st_flags == 0, observed.insert(Self.identity(info)).inserted {
                    counters.observedFileCount += 1
                    let bytes = max(0, Int64(info.st_blocks) * 512)
                    counters.observedBytes += bytes
                    if let measuredFolder, bytes > 0 { counters.folderBytes[measuredFolder, default: 0] += bytes }
                }
                // Inspection and native maintenance never produce an unlink manifest.
                guard category.supportsCleanup else { continue }
                let eligible = info.st_nlink == 1 && info.st_flags == 0 && info.st_size > 0 && info.st_blocks > 0
                    && info.st_mtimespec.tv_sec < cutoff && info.st_atimespec.tv_sec < cutoff
                guard eligible, seen.insert(Self.identity(info)).inserted else { skipped += 1; continue }
                files.append(CleanupFile(url: child, allocatedBytes: max(0, Int64(info.st_blocks) * 512),
                                         root: root, directories: directories, stamp: Self.stamp(info)))
            } else { skipped += 1 }
        }
    }

    public func clean(_ scan: ScanResult, selected: Set<String>, cancellation: CancellationFlag,
                      progress: @Sendable (WorkProgress) -> Void = { _ in }) -> CleanupResult {
        // A cancelled scan never authorizes a partial, misleading cleanup.
        guard !scan.cancelled else {
            return CleanupResult(removedCount: 0, removedBytes: 0, skippedCount: 0,
                issues: [ScanIssue(path: "", message: "Repite el analisis cancelado antes de limpiar.")], cancelled: true,
                diskBefore: nil, diskAfter: nil)
        }
        let categories = scan.categories.filter { selected.contains($0.id) }
        let total = categories.filter { $0.category.supportsCleanup }.reduce(0) { $0 + $1.files.count }
        var removed = 0, skipped = 0
        var bytes: Int64 = 0
        var issues: [ScanIssue] = []
        let before = try? DiskService.snapshot()
        for item in categories {
            guard item.category.supportsCleanup else {
                issues.append(ScanIssue(path: item.category.title, message: "Solo consulta. Se conservan estos archivos."))
                continue
            }
            if cancellation.isCancelled { break }
            var lastCheck = -Double.infinity
            var blocker: String?
            let needsCheck = !item.category.applicationBundleIdentifiers.isEmpty || !item.category.processNames.isEmpty
            for (index, file) in item.files.enumerated() {
                if cancellation.isCancelled { break }
                let tick = ProcessInfo.processInfo.systemUptime
                if needsCheck && tick - lastCheck >= activityRefreshInterval {
                    blocker = activity().blocker(for: item.category)
                    lastCheck = tick
                }
                if let blocker {
                    skipped += item.files.count - index
                    issues.append(ScanIssue(path: item.category.title, message: blocker + " Se conservan los archivos pendientes."))
                    break
                }
                if (removed + skipped) % 100 == 0 {
                    progress(WorkProgress(label: file.url.lastPathComponent, completed: removed + skipped, total: total))
                }
                do {
                    try removeUnchanged(file, cutoff: Int(scan.date.timeIntervalSince1970) - item.category.minimumAgeDays * 86_400)
                    removed += 1; bytes += file.allocatedBytes
                } catch {
                    skipped += 1
                    issues.append(ScanIssue(path: file.url.path, message: error.localizedDescription))
                }
            }
        }
        progress(WorkProgress(label: "Limpieza terminada", completed: removed + skipped, total: total))
        return CleanupResult(removedCount: removed, removedBytes: bytes, skippedCount: skipped,
                             issues: issues, cancelled: cancellation.isCancelled,
                             diskBefore: before, diskAfter: try? DiskService.snapshot())
    }

    private func removeUnchanged(_ file: CleanupFile, cutoff: Int) throws {
        #if RUST_ENGINE
        try RustSession.remove(file, cutoff: cutoff)
        #else
        var fd = Self.openDirectory(file.root.path)
        guard fd >= 0 else { throw FileOperationError(message: "La carpeta ya no esta disponible: " + Self.errorText()) }
        defer { close(fd) }
        var info = stat()
        guard let root = file.directories.first, fstat(fd, &info) == 0,
              Self.identity(info) == root.identity, info.st_uid == getuid() else {
            throw FileOperationError(message: "La carpeta cambio desde el analisis.")
        }
        // Walk pinned directory descriptors; a symlink or substituted directory is rejected.
        for component in file.directories.dropFirst() {
            guard component.name != ".", component.name != "..", !component.name.contains("/") else {
                throw FileOperationError(message: "Ruta no valida.")
            }
            let next = openat(fd, component.name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard next >= 0 else { throw FileOperationError(message: "La ruta cambio o no hay permiso.") }
            close(fd); fd = next
            guard fstat(fd, &info) == 0, Self.identity(info) == component.identity, info.st_uid == getuid() else {
                throw FileOperationError(message: "La carpeta cambio desde el analisis.")
            }
        }
        let name = file.url.lastPathComponent
        guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw FileOperationError(message: Self.errorText())
        }
        guard info.st_mode & S_IFMT == S_IFREG, info.st_nlink == 1, info.st_flags == 0,
              info.st_uid == getuid(), Self.stamp(info) == file.stamp,
              info.st_atimespec.tv_sec < cutoff, info.st_mtimespec.tv_sec < cutoff,
              Int64(info.st_blocks) * 512 == file.allocatedBytes else {
            throw FileOperationError(message: "Archivo modificado, usado o reemplazado; se conserva.")
        }
        guard unlinkat(fd, name, 0) == 0 else { throw FileOperationError(message: Self.errorText()) }
        #endif
    }

    static func openDirectory(_ path: String) -> Int32 {
        guard path.hasPrefix("/"), path != "/" else { errno = EINVAL; return -1 }
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { return -1 }
        for part in path.split(separator: "/") {
            guard part != ".", part != ".." else { close(fd); errno = EINVAL; return -1 }
            let next = openat(fd, String(part), O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let failure = errno
            close(fd)
            guard next >= 0 else { errno = failure; return -1 }
            fd = next
        }
        return fd
    }
    static func identity(_ s: stat) -> NodeIdentity { NodeIdentity(device: s.st_dev, inode: s.st_ino) }
    static func stamp(_ s: stat) -> FileStamp {
        FileStamp(identity: identity(s), size: s.st_size, modifiedSeconds: s.st_mtimespec.tv_sec,
                  modifiedNanos: s.st_mtimespec.tv_nsec, changedSeconds: s.st_ctimespec.tv_sec,
                  changedNanos: s.st_ctimespec.tv_nsec)
    }
    private static func errorText() -> String { String(cString: strerror(errno)) }
}

private struct FileOperationError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}
