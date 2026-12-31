import Foundation
import Darwin

public enum CleanupStrategy: String, Sendable {
    case files
    case nativeMaintenance
    case inspection
    case systemInspection
    #if DISK_BENCHMARK
    case inventory
    #endif

    var isInventory: Bool {
        #if DISK_BENCHMARK
        return self == .inventory
        #else
        return false
        #endif
    }

    var includesSystem: Bool { self == .systemInspection || isInventory }
}

public struct MaintenanceGuide: Sendable {
    public let instructions: String
    public let inspectionCommand: String?
    public let documentationURL: URL

    public init(_ instructions: String, inspectionCommand: String? = nil, documentationURL: String) {
        self.instructions = instructions
        self.inspectionCommand = inspectionCommand
        self.documentationURL = URL(string: documentationURL)!
        precondition(self.documentationURL.scheme == "https")
    }
}

public struct CleanupCategory: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let symbol: String
    public let roots: [URL]
    public let exclusions: [URL]
    public let minimumAgeDays: Int
    public let selectedByDefault: Bool
    public let cacheDirectories: [CacheDirectoryRule]?
    public let applicationBundleIdentifiers: [String]
    public let processNames: Set<String>
    public let strategy: CleanupStrategy
    public let maintenanceGuide: MaintenanceGuide?
    public let excludedDirectories: [CacheDirectoryRule]
    public let allowedExtensions: Set<String>?
    public let safetyNote: String
    public let ruleVersion: Int
    // Compatibility for consumers of the original browser catalog.
    public var browserBundleIdentifiers: [String] { applicationBundleIdentifiers }
    public var supportsCleanup: Bool { strategy == .files }

    public init(id: String, title: String, subtitle: String, symbol: String,
                roots: [URL], exclusions: [URL] = [], minimumAgeDays: Int = 7,
                selectedByDefault: Bool = false, cacheDirectories: [CacheDirectoryRule]? = nil,
                browserBundleIdentifiers: [String] = [], applicationBundleIdentifiers: [String] = [],
                processNames: Set<String> = [], strategy: CleanupStrategy = .files,
                maintenanceGuide: MaintenanceGuide? = nil,
                excludedDirectories: [CacheDirectoryRule] = [], allowedExtensions: Set<String>? = nil,
                safetyNote: String = "Solo archivos antiguos en rutas conocidas. Puede requerir descargas.",
                ruleVersion: Int = 1) {
        self.id = id; self.title = title; self.subtitle = subtitle; self.symbol = symbol
        self.roots = roots; self.exclusions = exclusions
        self.minimumAgeDays = max(0, minimumAgeDays)
        self.selectedByDefault = selectedByDefault && strategy == .files
        self.cacheDirectories = cacheDirectories
        self.applicationBundleIdentifiers = applicationBundleIdentifiers + browserBundleIdentifiers
        self.processNames = Set(processNames.map { $0.lowercased() })
        self.strategy = strategy; self.maintenanceGuide = maintenanceGuide
        self.excludedDirectories = excludedDirectories
        self.allowedExtensions = allowedExtensions.map { Set($0.map { $0.lowercased() }) }
        self.safetyNote = safetyNote; self.ruleVersion = ruleVersion
    }
}

public struct CacheDirectoryRule: Sendable {
    let components: [String]

    public init(_ relativePath: String) {
        components = relativePath.split(separator: "/").map(String.init)
        precondition(!relativePath.hasPrefix("/") && !components.isEmpty
                     && !components.contains(".") && !components.contains("..")
                     && components.allSatisfy { !$0.contains("*") || ($0.hasSuffix("*") && $0.filter { $0 == "*" }.count == 1) })
    }

    // A trailing wildcard only matches within one component, never across directories.
    func allowsTraversal(_ path: [String]) -> Bool {
        zip(components, path).allSatisfy { pattern, name in
            pattern.hasSuffix("*") ? name.hasPrefix(String(pattern.dropLast())) : pattern == name
        }
    }

    func allowsFiles(in directory: [String]) -> Bool {
        directory.count >= components.count && allowsTraversal(directory)
    }
}

struct NodeIdentity: Equatable, Hashable, Sendable {
    let device: Int32
    let inode: UInt64
}

struct DirectoryStamp: Sendable {
    let name: String
    let identity: NodeIdentity
}

struct FileStamp: Equatable, Sendable {
    let identity: NodeIdentity
    let size: Int64
    let modifiedSeconds: Int
    let modifiedNanos: Int
    let changedSeconds: Int
    let changedNanos: Int
}

public struct CleanupFile: Identifiable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let allocatedBytes: Int64
    let root: URL
    let directories: [DirectoryStamp]
    let stamp: FileStamp
}

public struct ScanIssue: Identifiable, Sendable {
    public enum Kind: CaseIterable, Sendable {
        case systemRestriction, filePermission, other
    }

    public let id = UUID()
    public let path: String
    public let message: String
    public let kind: Kind

    init(path: String, message: String, kind: Kind = .other) {
        self.path = path
        self.message = message
        self.kind = kind
    }

    // Capture errno before converting the URL to a path or closing the descriptor.
    init(_ url: URL, code: Int32 = errno) {
        let kind: Kind
        switch code {
        case EPERM: kind = .systemRestriction
        case EACCES: kind = .filePermission
        default: kind = .other
        }
        self.init(path: url.path, message: String(cString: strerror(code)), kind: kind)
    }

    init(_ url: URL, error: Error) {
        let failure = error as NSError
        let cause = failure.domain == NSPOSIXErrorDomain ? failure : failure.userInfo[NSUnderlyingErrorKey] as? NSError
        if let cause, cause.domain == NSPOSIXErrorDomain, let code = Int32(exactly: cause.code) {
            self.init(url, code: code)
        } else if failure.domain == NSCocoaErrorDomain, failure.code == NSFileReadNoPermissionError {
            self.init(path: url.path, message: failure.localizedDescription, kind: .filePermission)
        } else {
            self.init(path: url.path, message: failure.localizedDescription)
        }
    }

    // Several providers may hit the same inaccessible directory.
    public static func distinct(_ issues: [ScanIssue]) -> [ScanIssue] {
        var messagesByPath = [String: Set<String>]()
        return issues.filter { messagesByPath[$0.path, default: []].insert($0.message).inserted }
    }
}

public struct ObservedFolder: Identifiable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let bytes: Int64
}

public struct CategoryScan: Identifiable, Sendable {
    public var id: String { category.id }
    public let category: CleanupCategory
    public let files: [CleanupFile]
    public let issues: [ScanIssue]
    public let skipped: Int
    public let observedBytes: Int64
    public let observedFileCount: Int
    public let bytes: Int64
    public let observedFolders: [ObservedFolder]
    init(category: CleanupCategory, files: [CleanupFile], issues: [ScanIssue], skipped: Int,
         observedBytes: Int64, observedFileCount: Int, observedFolders: [ObservedFolder] = []) {
        self.category = category
        self.files = files
        self.issues = issues
        self.skipped = skipped
        self.observedBytes = observedBytes
        self.observedFileCount = observedFileCount
        self.observedFolders = observedFolders
        // Compute once per immutable snapshot, not on every UI refresh or selection.
        bytes = category.supportsCleanup ? files.reduce(0) { $0 + $1.allocatedBytes } : 0
    }
    public var displayBytes: Int64 { category.supportsCleanup ? bytes : observedBytes }
}

public struct ScanResult: Sendable {
    public let categories: [CategoryScan]
    public let date: Date
    public let cancelled: Bool
    public let issues: [ScanIssue]
    public var bytes: Int64 { categories.reduce(0) { $0 + $1.bytes } }
    init(categories: [CategoryScan], date: Date, cancelled: Bool) {
        self.categories = categories
        self.date = date
        self.cancelled = cancelled
        issues = ScanIssue.distinct(categories.flatMap(\.issues))
    }

    // Presentation only: retain all scan results and access issues for diagnostics.
    public var visibleCategories: [CategoryScan] { categories.filter { $0.displayBytes > 0 } }
    public var visibleCleanupCategories: [CategoryScan] { visibleCategories.filter { $0.category.supportsCleanup } }
    public var visibleMaintenanceCategories: [CategoryScan] { visibleCategories.filter { !$0.category.supportsCleanup } }

    public func withoutTrashMeasurement() -> ScanResult {
        ScanResult(categories: categories.filter { $0.id != "trash" }, date: date, cancelled: cancelled)
    }

    public func completingReview(_ review: SpaceReview?) -> ScanResult {
        ScanResult(categories: categories, date: date, cancelled: cancelled || review?.cancelled == true)
    }

    public func availableIDs(activity: ApplicationActivity, defaultsOnly: Bool = false) -> Set<String> {
        guard !cancelled else { return [] }
        return Set(visibleCleanupCategories.compactMap {
            guard (!defaultsOnly || $0.category.selectedByDefault),
                  activity.blocker(for: $0.category) == nil else { return nil }
            return $0.id
        })
    }
}

public struct CleanupResult: Sendable {
    public let removedCount: Int
    public let removedBytes: Int64
    public let skippedCount: Int
    public let issues: [ScanIssue]
    public let cancelled: Bool
    public let diskBefore: DiskSnapshot?
    public let diskAfter: DiskSnapshot?
}

public struct WorkProgress: Sendable {
    public let label: String
    public let completed: Int
    public let total: Int
    public var fraction: Double { total == 0 ? 0 : Double(completed) / Double(total) }
}

public final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    public init() {}
    public func cancel() { lock.lock(); value = true; lock.unlock() }
    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }; return value
    }
}

public enum DisplaySize {
    public static func gigabytes(_ bytes: Int64, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 1
        formatter.maximumFractionDigits = 1
        let value = Double(bytes) / 1_000_000_000
        return (formatter.string(from: NSNumber(value: value)) ?? String(value)) + " GB"
    }
    public static func bytes(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowsNonnumericFormatting = false
        formatter.countStyle = .binary
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        return formatter.string(fromByteCount: bytes)
    }
    public static func delta(_ bytes: Int64) -> String {
        (bytes >= 0 ? "+" : "-") + self.bytes(abs(bytes))
    }
}
