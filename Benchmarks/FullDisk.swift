#if DISK_BENCHMARK
import Foundation
import CryptoKit
import Darwin

// Split the logical startup namespace at selected branch points, never the
// backing Data volume. Count directory entries, not unique space or candidates.
private struct Inventory {
    var files = 0
    var bytes: Int64 = 0
    var skipped = 0
    var issues: [ScanIssue] = []
    var jobs: [URL] = []
    var serialRows: [String] = []
    let home = FileSystemPath.physical(FileManager.default.homeDirectoryForCurrentUser).path
    let device: Int32
    let excluded = Set(["/.vol", "/dev", "/Volumes", "/Network", "/net", "/home", "/System/Volumes"])

    mutating func split(_ folder: URL, branches: Set<String>) {
        let fd = folder.path == "/" ? open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC) : CleanupEngine.openDirectory(folder.path)
        guard fd >= 0 else { issues.append(ScanIssue(folder)); return }
        guard let stream = fdopendir(fd) else { issues.append(ScanIssue(folder)); close(fd); return }
        defer { closedir(stream) }
        var direct = 0
        var blocks: Int64 = 0
        var info = stat()
        while true {
            errno = 0
            guard let entry = readdir(stream) else {
                if errno != 0 { issues.append(ScanIssue(folder)) }
                break
            }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(validatingUTF8: $0) }
            }
            guard let name, name != ".", name != ".." else { continue }
            let child = folder.appendingPathComponent(name, isDirectory: false)
            if excluded.contains(child.path) { skipped += 1; continue }
            guard fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
                issues.append(ScanIssue(child)); continue
            }
            guard info.st_dev == device, info.st_flags & UInt32(SF_DATALESS) == 0 else { skipped += 1; continue }
            switch info.st_mode & S_IFMT {
            case S_IFDIR:
                if folder.path == "/Users" && child.path != home && child.path != "/Users/Shared" {
                    skipped += 1; continue
                }
                let dir = folder.appendingPathComponent(name, isDirectory: true)
                if branches.contains(dir.path) { split(dir, branches: branches) }
                else { jobs.append(dir) }
            case S_IFREG:
                direct += 1
                blocks += max(0, Int64(info.st_blocks) * 512)
            default:
                skipped += 1
            }
        }
        files += direct
        bytes += blocks
        serialRows.append("direct|\(folder.path)|\(direct)|\(blocks)")
    }

    mutating func collect(workers: Int, now: Date) async {
        let branches: Set<String> = ["/System", "/System/Library", "/Library", "/Applications", "/Users",
            "/private", "/private/var", "/usr", "/opt", home, home + "/Library", home + "/Documents"]
        split(URL(fileURLWithPath: "/", isDirectory: true), branches: branches)
        let work = jobs.sorted { $0.path < $1.path }
        let flag = CancellationFlag()
        await withTaskGroup(of: CategoryScan.self) { group in
            var next = work.makeIterator()
            func enqueue(_ root: URL) {
                group.addTask {
                    let category = CleanupCategory(id: "inventory", title: "Inventario", subtitle: "", symbol: "",
                                                   roots: [root], strategy: .inventory)
                    return CleanupEngine().scan([category], cancellation: flag, now: now).categories[0]
                }
            }
            for _ in 0..<workers { if let root = next.next() { enqueue(root) } }
            while let item = await group.next() {
                precondition(item.files.isEmpty && item.bytes == 0)
                files += item.observedFileCount
                bytes += item.observedBytes
                skipped += item.skipped
                issues += item.issues
                serialRows.append("tree|\(item.category.roots[0].path)|\(item.observedFileCount)|\(item.observedBytes)")
                if let root = next.next() { enqueue(root) }
            }
        }
    }
}

private func digest(_ rows: [String]) throws -> String {
    let encoded = try JSONEncoder().encode(rows.sorted())
    return SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined()
}

func fullBenchmark(scenario: String, workers: Int, now: Date, variant: String) async throws {
    var report: [String: Any] = ["engine": variant, "scenario": scenario, "workers": workers]
    var usage = rusage()
    func finish(_ start: UInt64) {
        report["ms"] = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
        precondition(getrusage(RUSAGE_SELF, &usage) == 0)
        report["rss"] = usage.ru_maxrss
    }

    let issues: [ScanIssue]
    if scenario == "disk" {
        var info = stat()
        precondition(lstat("/", &info) == 0)
        var inventory = Inventory(device: info.st_dev)
        let start = DispatchTime.now().uptimeNanoseconds
        await inventory.collect(workers: workers, now: now)
        finish(start)
        precondition(inventory.files > 0 && !inventory.jobs.isEmpty)
        report["roots"] = inventory.jobs.count
        report["files"] = inventory.files
        report["bytes"] = inventory.bytes
        report["skipped"] = inventory.skipped
        report["scope"] = try digest(inventory.jobs.map(\.path))
        report["fingerprint"] = try digest(inventory.serialRows)
        issues = inventory.issues
    } else {
        let start = DispatchTime.now().uptimeNanoseconds
        let (scan, personal) = await MacAnalysis.scan(options: ReviewOptions(), cancellation: CancellationFlag(),
                                                       now: now, concurrent: workers > 1)
        finish(start)
        guard let personal, !scan.cancelled, !personal.cancelled else { exit(3) }
        report["files"] = scan.categories.reduce(0) { $0 + $1.observedFileCount }
        report["bytes"] = scan.bytes
        report["candidates"] = scan.categories.reduce(0) { $0 + $1.files.count }
        report["reviewed"] = personal.reviewed
        report["reviewCount"] = personal.files.count
        report["reviewBytes"] = personal.bytes
        report["scope"] = try digest(scan.categories.map { $0.id + "|" + $0.category.roots.map(\.path).joined(separator: "|") })
        report["fingerprint"] = try digest(scan.categories.flatMap { item in
            item.files.map { item.id + "|" + signature($0) }
        })
        report["reviewFingerprint"] = try digest(personal.files.map { $0.kind.rawValue + "|" + signature($0.snapshot) })
        issues = ScanIssue.distinct(scan.issues + personal.issues)
    }
    report["issues"] = issues.count
    report["denied"] = issues.filter { $0.kind != .other }.count
    report["issueFingerprint"] = try digest(issues.map { "\($0.kind)|\($0.path)|\($0.message)" })
    print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: .sortedKeys), as: UTF8.self))
}
#endif
