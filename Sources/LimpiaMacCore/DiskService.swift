import Foundation

public struct DiskSnapshot: Sendable {
    public let total: Int64
    public let free: Int64
    public var used: Int64 { total - free }
    public var usedFraction: Double { Double(used) / Double(total) }
}

public enum DiskService {
    public static func snapshot(at url: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> DiskSnapshot {
        try snapshot(attributes: FileManager.default.attributesOfFileSystem(forPath: url.path))
    }

    static func snapshot(attributes: [FileAttributeKey: Any]) throws -> DiskSnapshot {
        guard let total = (attributes[.systemSize] as? NSNumber)?.int64Value,
              let free = (attributes[.systemFreeSize] as? NSNumber)?.int64Value,
              total > 0, free >= 0, free <= total else { throw DiskError.unavailable }
        // Do not add purgeable space to free space or combine APFS volumes sharing the same container.
        return DiskSnapshot(total: total, free: free)
    }
}

private enum DiskError: LocalizedError {
    case unavailable
    var errorDescription: String? { "No se pudo leer la capacidad del disco." }
}
