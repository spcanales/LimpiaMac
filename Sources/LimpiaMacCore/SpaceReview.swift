import Foundation
import Darwin

public enum ReviewKind: String, CaseIterable, Sendable {
    case installers = "Instaladores e imágenes de disco"
    case archives = "Comprimidos antiguos"
    case partial = "Descargas incompletas"
    case downloads = "Descargas antiguas"
    case media = "Multimedia grande"
    case large = "Otros archivos grandes"

    public var symbol: String {
        switch self {
        case .installers: return "opticaldisc"
        case .archives: return "archivebox"
        case .partial: return "arrow.down.circle.dotted"
        case .downloads: return "arrow.down.to.line"
        case .media: return "photo.on.rectangle"
        case .large: return "doc"
        }
    }
}

public struct ReviewFile: Identifiable, Sendable {
    public let kind: ReviewKind
    let snapshot: CleanupFile
    public var id: String { snapshot.id }
    public var url: URL { snapshot.url }
    public var bytes: Int64 { snapshot.allocatedBytes }
    public var modified: Date { Date(timeIntervalSince1970: Double(snapshot.stamp.modifiedSeconds)) }
}

public struct SpaceReview: Sendable {
    public let files: [ReviewFile]
    public let reviewed: Int
    public let issues: [ScanIssue]
    public let cancelled: Bool
    public var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }
}

public struct ReviewOptions: Sendable {
    public var additionalRoots: [URL] = []
    public var largeFileMB: Int = 100
    public init() {}
}

public struct ReviewEngine: Sendable {
    private let home: URL
    private let downloads: URL
    private let shared: URL
    private let startupRoot: URL?
    private let minimumLargeBytes: Int64
    private let minimumOldBytes: Int64
    private static let installers = DuplicateKind.installers.extensions.union(DuplicateKind.disks.extensions)
    private static let archives = DuplicateKind.archives.extensions
    private static let media = DuplicateKind.images.extensions.union(DuplicateKind.videos.extensions)
        .union(DuplicateKind.audio.extensions)
    private static let partial: Set<String> = ["crdownload", "part", "partial", "download"]

    public init(options: ReviewOptions) {
        let manager = FileManager.default
        let home = FileSystemPath.physical(manager.homeDirectoryForCurrentUser)
        self.init(home: home, downloads: manager.urls(for: .downloadsDirectory, in: .userDomainMask).first
                    ?? home.appendingPathComponent("Downloads"),
                  shared: URL(fileURLWithPath: "/Users/Shared", isDirectory: true),
                  minimumLargeBytes: Int64(max(1, min(100_000, options.largeFileMB))) * 1_048_576,
                  minimumOldBytes: 1_048_576, startupRoot: URL(fileURLWithPath: "/", isDirectory: true))
    }

    init(home: URL, downloads: URL, shared: URL, minimumLargeBytes: Int64, minimumOldBytes: Int64,
         startupRoot: URL? = nil) {
        self.home = home
        self.downloads = downloads
        self.shared = shared
        self.startupRoot = startupRoot
        self.minimumLargeBytes = minimumLargeBytes
        self.minimumOldBytes = minimumOldBytes
    }

    private func localDataFolders(issues: inout [ScanIssue]) -> [URL] {
        guard let startupRoot, getuid() != 0 else { return [] }
        let reserved: Set<String> = ["applications", "bin", "cores", "dev", "etc", "home", "library", "network",
                                     "opt", "private", "sbin", "system", "tmp", "users", "usr", "var", "volumes"]
        do {
            let children = try FileManager.default.contentsOfDirectory(at: startupRoot, includingPropertiesForKeys: [],
                                                                       options: [.skipsHiddenFiles])
            return children.filter { url in
                guard !reserved.contains(url.lastPathComponent.lowercased()), PersonalFiles.allowedDirectory(url) else { return false }
                var info = stat()
                return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
                    && info.st_uid == getuid() && info.st_flags & UInt32(SF_DATALESS | UF_HIDDEN) == 0
            }
        } catch {
            issues.append(ScanIssue(startupRoot, error: error))
            return []
        }
    }

    private func allowedRoot(_ root: URL, localRoots: [URL]) throws -> Bool {
        let path = root.path
        let withinAccount = localRoots.contains { path == $0.path || path.hasPrefix($0.path + "/") }
        guard PersonalFiles.allowedDirectory(root),
              withinAccount || path.hasPrefix("/Volumes/"),
              try root.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true else { return false }
        if !withinAccount {
            guard let volume = try root.resourceValues(forKeys: [.volumeURLKey]).volume,
                  volume.path.hasPrefix("/Volumes/") else { return false }
        }
        return true
    }

    public func scan(additionalRoots: [URL], cancellation: CancellationFlag, now: Date = Date(),
                     progress: @Sendable (WorkProgress) -> Void = { _ in }) -> SpaceReview {
        if cancellation.isCancelled { return SpaceReview(files: [], reviewed: 0, issues: [], cancelled: true) }
        let cutoff = Int(now.timeIntervalSince1970) - 30 * 86_400
        var files: [ReviewFile] = [], issues: [ScanIssue] = []
        var walker = PersonalFiles()
        let localRoots = [home, shared] + localDataFolders(issues: &issues)
        let roots = (localRoots + additionalRoots).filter { root in
            do {
                if try allowedRoot(root, localRoots: localRoots) { return true }
                issues.append(ScanIssue(path: root.path, message: "Ubicación no disponible, protegida o fuera de los discos locales."))
            } catch {
                issues.append(ScanIssue(root, error: error))
            }
            return false
        }
        let downloadPrefix = downloads.path + "/"
        walker.scan(roots: roots, cancellation: cancellation, minimumBytes: min(minimumOldBytes, minimumLargeBytes),
                    progress: progress) { file in
            let bytes = file.allocatedBytes
            guard bytes > 0, bytes >= min(minimumOldBytes, minimumLargeBytes) else { return false }
            let ext = file.url.pathExtension.lowercased()
            let old = file.stamp.modifiedSeconds < cutoff && bytes >= minimumOldBytes
            let kind: ReviewKind
            if Self.partial.contains(ext) {
                guard old else { return false }
                kind = .partial
            } else if old && Self.installers.contains(ext) {
                kind = .installers
            } else if old && Self.archives.contains(ext) {
                kind = .archives
            } else if old && file.url.path.hasPrefix(downloadPrefix) {
                kind = .downloads
            } else if bytes >= minimumLargeBytes {
                kind = Self.media.contains(ext) ? .media : .large
            } else { return false }
            files.append(ReviewFile(kind: kind, snapshot: file))
            return true
        }
        files.sort { $0.bytes == $1.bytes ? $0.id < $1.id : $0.bytes > $1.bytes }
        return SpaceReview(files: files, reviewed: walker.reviewed, issues: issues + walker.issues,
                           cancelled: cancellation.isCancelled)
    }

    public static func moveToTrash(_ scan: SpaceReview, selected: Set<String>, cancellation: CancellationFlag,
                                   progress: @Sendable (WorkProgress) -> Void = { _ in }) -> TrashResult {
        moveToTrash(scan, selected: selected, cancellation: cancellation, progress: progress) {
            try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
        }
    }

    static func moveToTrash(_ scan: SpaceReview, selected: Set<String>, cancellation: CancellationFlag,
                            progress: @Sendable (WorkProgress) -> Void = { _ in },
                            trashItem: (URL) throws -> Void) -> TrashResult {
        guard !scan.cancelled else {
            return TrashResult(movedCount: 0, movedBytes: 0,
                issues: [ScanIssue(path: "", message: "Repite el análisis antes de mover archivos.")], cancelled: true)
        }
        var issues: [ScanIssue] = []
        var moved = 0
        var bytes: Int64 = 0
        let targets = scan.files.filter { selected.contains($0.id) }
        for (index, file) in targets.enumerated() {
            if cancellation.isCancelled { break }
            progress(WorkProgress(label: "Verificando " + file.url.lastPathComponent, completed: index, total: targets.count))
            do {
                let fd = try PersonalFiles.openVerified(file.snapshot)
                defer { close(fd) }
                if cancellation.isCancelled { break }
                try trashItem(file.url)
                moved += 1
                bytes += file.bytes
            } catch {
                issues.append(ScanIssue(path: file.url.path, message: error.localizedDescription))
            }
        }
        return TrashResult(movedCount: moved, movedBytes: bytes, issues: issues, cancelled: cancellation.isCancelled)
    }
}
