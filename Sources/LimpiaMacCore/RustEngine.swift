#if RUST_ENGINE
import Foundation
import Darwin
import LimpiaMacRust

// Catalog remains a single source of truth. Only rules cross as JSON, never file results.
struct RustPlan: Encodable {
    let files, system, measure, containers, inventory: Bool
    let cutoff: Int
    let interval: TimeInterval
    let rules: [[String]]?
    let excluded: [[String]]
    let paths: [String]
    let protected: Set<String>
    let extensions: Set<String>?

    init(_ category: CleanupCategory, root: URL, cutoff: Int, interval: TimeInterval, protected: Set<String>) {
        files = category.supportsCleanup
        system = category.strategy.includesSystem
        inventory = category.strategy.isInventory
        measure = category.strategy == .inspection
        containers = category.id == "containers"
        self.cutoff = cutoff
        self.interval = interval
        rules = category.cacheDirectories?.map(\.components)
        excluded = category.excludedDirectories.map(\.components)
        let prefix = root.path.lowercased() + "/"
        paths = category.exclusions.compactMap { url in
            let path = url.path.lowercased()
            return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : nil
        }
        self.protected = protected
        extensions = category.allowedExtensions
    }
}

private typealias RustCallback = (LMEvent, UnsafePointer<CChar>?, UnsafePointer<stat>?, Int64, Int64) -> Int32
private final class Visitor {
    let call: RustCallback
    init(_ call: @escaping RustCallback) { self.call = call }
}

final class RustSession {
    private let handle = lm_session()
    deinit { lm_free(handle) }

    struct Output {
        var totals = LMTotals()
        var issues: [ScanIssue] = []
        var folders: [URL: Int64] = [:]
    }

    func walk(fd: Int32, root: URL, chain: [DirectoryStamp], plan: RustPlan? = nil, minimum: Int64 = 0,
              cancellation: CancellationFlag, accept: (String, URL) -> Bool = { _, _ in true },
              progress: (URL, Int, Int64) -> Void, visit: (CleanupFile) -> Bool) -> Output {
        var paths = [root], directories = chain
        var issues: [ScanIssue] = []
        var folders: [URL: Int64] = [:]
        var totals = LMTotals()
        let data: Data
        do {
            data = try plan.map { try JSONEncoder().encode($0) } ?? Data()
        } catch {
            cancellation.cancel()
            return Output(issues: [ScanIssue(root, error: error)])
        }
        let code = invoke(fd: fd, plan: data, minimum: minimum, totals: &totals) { event, raw, info, a, b in
            let current = paths[paths.count - 1]
            switch event {
            case LMCheck:
                if a >= 0 { progress(current, Int(a), b) }
                return cancellation.isCancelled ? 1 : 0
            case LMAcceptDirectory:
                let name = String(cString: raw!)
                return accept(name, current.appendingPathComponent(name, isDirectory: false)) ? 1 : 0
            case LMEnter:
                let name = String(cString: raw!)
                paths.append(current.appendingPathComponent(name, isDirectory: plan != nil))
                directories.append(DirectoryStamp(name: name, identity: CleanupEngine.identity(info!.pointee)))
            case LMLeave:
                paths.removeLast()
                directories.removeLast()
            case LMFile:
                let url = current.appendingPathComponent(String(cString: raw!), isDirectory: false)
                return visit(CleanupFile(url: url, allocatedBytes: a, root: root, directories: directories,
                                         stamp: CleanupEngine.stamp(info!.pointee))) ? 1 : 0
            case LMFolder:
                folders[paths[Int(a)], default: 0] += b
            case LMDepth:
                issues.append(ScanIssue(path: current.path, message: "Limite de profundidad alcanzado."))
            case LMError, LMReplaced:
                let url = raw.map { current.appendingPathComponent(String(cString: $0), isDirectory: false) } ?? current
                issues.append(event == LMError ? ScanIssue(url, code: Int32(a))
                              : ScanIssue(path: url.path, message: "La carpeta cambio durante el analisis."))
            default:
                cancellation.cancel()
            }
            return 0
        }
        if code != 0 {
            issues.append(ScanIssue(root, code: code))
            cancellation.cancel()
        }
        return Output(totals: totals, issues: issues, folders: folders)
    }

    // Rust runs synchronously. No pointer or Swift closure is retained after lm_walk.
    private func invoke(fd: Int32, plan: Data, minimum: Int64, totals: inout LMTotals,
                        callback: RustCallback) -> Int32 {
        withoutActuallyEscaping(callback) { body in
            let visitor = Visitor(body)
            return withExtendedLifetime(visitor) {
                plan.withUnsafeBytes { bytes in
                    lm_walk(handle, fd, bytes.isEmpty ? nil : bytes.bindMemory(to: UInt8.self).baseAddress,
                            bytes.count, minimum, &totals, { context, event, name, info, a, b in
                        Unmanaged<Visitor>.fromOpaque(context!).takeUnretainedValue().call(event, name, info, a, b)
                    }, Unmanaged.passUnretained(visitor).toOpaque())
                }
            }
        }
    }

    static func remove(_ file: CleanupFile, cutoff: Int) throws {
        let snapshot = file.stamp
        let parts = file.directories.dropFirst().map(\.name) + [file.url.lastPathComponent]
        guard !file.root.path.utf8.contains(0),
              parts.allSatisfy({ !$0.isEmpty && !$0.contains("/") && !$0.utf8.contains(0) }),
              file.directories.allSatisfy({ $0.identity.device == snapshot.identity.device }) else {
            throw POSIXError(.EINVAL)
        }
        let inodes = file.directories.map(\.identity.inode)
        var stamp = LMStamp(device: snapshot.identity.device, inode: snapshot.identity.inode, size: snapshot.size,
                            mtime: Int64(snapshot.modifiedSeconds), mnsec: Int64(snapshot.modifiedNanos),
                            ctime: Int64(snapshot.changedSeconds), cnsec: Int64(snapshot.changedNanos),
                            allocated: file.allocatedBytes, cutoff: Int64(cutoff))
        let code = lm_remove(file.root.path, parts.joined(separator: "/"), inodes, inodes.count, &stamp)
        if code != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
    }

    static func hash(fd: Int32, size: Int64, cancellation: CancellationFlag) throws -> [UInt8] {
        var digest = [UInt8](repeating: 0, count: 32)
        let code = withExtendedLifetime(cancellation) {
            lm_sha256(fd, size, &digest, { context in
                Unmanaged<CancellationFlag>.fromOpaque(context!).takeUnretainedValue().isCancelled ? 1 : 0
            }, Unmanaged.passUnretained(cancellation).toOpaque())
        }
        if code != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }
        return digest
    }
}
#endif
