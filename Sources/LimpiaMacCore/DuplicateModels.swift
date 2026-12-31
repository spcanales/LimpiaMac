import Foundation

public enum DuplicateKind: String, CaseIterable, Identifiable, Sendable {
    case archives = "Comprimidos", disks = "ISO / IMG / DMG", installers = "Instaladores"
    case images = "Imagenes", videos = "Videos", audio = "Audio"
    public var id: String { rawValue }
    public var extensions: Set<String> {
        switch self {
        case .archives: return ["zip", "7z", "rar", "tar", "gz", "bz2", "xz", "tgz", "tbz", "tbz2", "txz", "zst", "lz4"]
        case .disks: return ["iso", "img", "dmg"]
        case .installers: return ["pkg", "mpkg", "exe", "msi", "msp", "deb", "rpm", "apk", "aab", "appx", "msix"]
        case .images: return ["jpg", "jpeg", "png", "gif", "heic", "heif", "tif", "tiff", "webp", "bmp", "avif", "svg", "ico", "dng", "cr2", "cr3", "nef", "arw", "raf", "orf"]
        case .videos: return ["mp4", "mov", "m4v", "mkv", "avi", "webm", "mpg", "mpeg", "m2ts", "mts", "3gp", "wmv"]
        case .audio: return ["mp3", "m4a", "flac", "wav", "aiff", "aif", "ogg", "aac", "opus"]
        }
    }
}

public struct DuplicateFile: Identifiable, Sendable {
    public var id: String { url.path }
    public var url: URL { snapshot.url }
    public var size: Int64 { snapshot.stamp.size }
    public var allocatedBytes: Int64 { snapshot.allocatedBytes }
    public var modified: Date { Date(timeIntervalSince1970: Double(snapshot.stamp.modifiedSeconds)) }
    public let kind: DuplicateKind
    public var supportsPreview: Bool { kind == .images || kind == .videos }
    let snapshot: CleanupFile
}

public struct DuplicateGroup: Identifiable, Sendable {
    public var id: String { hash }
    public let hash: String
    public let files: [DuplicateFile]
    public var size: Int64 { files.first?.size ?? 0 }
    public var recoverableBytes: Int64 {
        max(0, files.reduce(0) { $0 + $1.allocatedBytes } - (files.map(\.allocatedBytes).min() ?? 0))
    }
    public func previewFile(preferredID: String?) -> DuplicateFile? {
        if let selected = files.first(where: { $0.id == preferredID }) {
            return selected.supportsPreview ? selected : nil
        }
        return files.first(where: \.supportsPreview)
    }
}

public struct DuplicateScan: Sendable {
    public let groups: [DuplicateGroup]
    public let scannedFiles: Int
    public let hashedFiles: Int
    public let skippedFiles: Int
    public let issues: [ScanIssue]
    public let cancelled: Bool
    public var recoverableBytes: Int64 { groups.reduce(0) { $0 + $1.recoverableBytes } }
}

public typealias DuplicateTrashResult = TrashResult

public struct TrashResult: Sendable {
    public let movedCount: Int
    public let movedBytes: Int64
    public let issues: [ScanIssue]
    public let cancelled: Bool
}
