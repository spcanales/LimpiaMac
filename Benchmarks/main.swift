import Foundation
import CryptoKit
import Darwin

#if RUST_ENGINE
let variant = "rust"
#elseif SWIFT_BASELINE
let variant = "swift"
#else
let variant = "optimized"
#endif

let fm = FileManager.default
let arguments = CommandLine.arguments
guard arguments.count == 4, let timestamp = Double(arguments[3]) else { exit(2) }
let scenario = arguments[1]
let fixture = URL(fileURLWithPath: arguments[2], isDirectory: true)
let now = Date(timeIntervalSince1970: timestamp)
let engine = CleanupEngine(activity: { ApplicationActivity() })
let flag = CancellationFlag()

// Only the actual engine call is timed, not startup, fixture generation or verification.
func measure<T>(_ block: () -> T) -> (T, Double, Int) {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = block()
    let elapsed = DispatchTime.now().uptimeNanoseconds - start
    var usage = rusage()
    precondition(getrusage(RUSAGE_SELF, &usage) == 0)
    return (result, Double(elapsed) / 1_000_000, usage.ru_maxrss)
}

func signature(_ file: CleanupFile) -> String {
    let s = file.stamp
    let chain = file.directories.map { String($0.identity.inode) }.joined(separator: "/")
    return "\(file.root.path)|\(file.url.path)|\(file.allocatedBytes)|\(chain)|\(s.identity.device):\(s.identity.inode):\(s.size):\(s.modifiedSeconds):\(s.modifiedNanos):\(s.changedSeconds):\(s.changedNanos)"
}

func output(_ ms: Double, _ rss: Int, _ records: [String], count: Int, bytes: Int64, inspected: Int,
            issues: [ScanIssue] = [], groups: Int = 0) throws {
    let rows = records + issues.map { "issue|\($0.kind)|\($0.path)|\($0.message)" }
    let data = try JSONEncoder().encode(rows.sorted())
    let fingerprint = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    let row: [String: Any] = ["scenario": scenario, "engine": variant, "ms": ms, "rss": rss,
        "count": count, "inspected": inspected, "bytes": bytes, "groups": groups,
        "issues": issues.count, "fingerprint": fingerprint]
    print(String(decoding: try JSONSerialization.data(withJSONObject: row), as: UTF8.self))
}

func cache(_ categories: [CleanupCategory]) throws {
    let (scan, ms, rss) = measure { engine.scan(categories, cancellation: flag, now: now) }
    precondition(!scan.cancelled)
    var rows: [String] = []
    for item in scan.categories {
        rows.append("\(item.id)|\(item.observedFileCount)|\(item.observedBytes)|\(item.skipped)|\(item.bytes)")
        rows += item.files.map { "\(item.id)|" + signature($0) }
        rows += item.observedFolders.map { "\(item.id)|\($0.url.path)|\($0.bytes)" }
        rows += item.issues.map { "\(item.id)|\($0.kind)|\($0.path)|\($0.message)" }
    }
    try output(ms, rss, rows, count: scan.categories.reduce(0) { $0 + $1.files.count },
               bytes: scan.bytes, inspected: scan.categories.reduce(0) { $0 + $1.observedFileCount },
               issues: scan.issues)
}

func cleanup() throws {
    // Never accept a deletion path from the command line, even in a benchmark.
    let root = URL(fileURLWithPath: "/private/tmp/LimpiaMacClean-" + UUID().uuidString, isDirectory: true)
    try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? fm.removeItem(at: root) }
    let old = Int(now.timeIntervalSince1970) - 60 * 86400
    let data = Data(repeating: 0x5a, count: 4096)
    let keep = root.appendingPathComponent("recent")
    try data.write(to: keep)
    for folder in 0..<16 {
        let dir = root.appendingPathComponent("cache\(folder)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: false)
        for i in 0..<64 {
            let file = dir.appendingPathComponent("chunk-\(i)", isDirectory: false)
            try data.write(to: file)
            var times = [timeval(tv_sec: old, tv_usec: 0), timeval(tv_sec: old, tv_usec: 0)]
            precondition(utimes(file.path, &times) == 0)
        }
    }
    let category = CleanupCategory(id: "test", title: "test", subtitle: "", symbol: "", roots: [root])
    let scan = engine.scan([category], cancellation: flag, now: now)
    let candidates = scan.categories[0].files
    precondition(!scan.cancelled && candidates.count == 1024 && scan.issues.isEmpty)
    let (result, ms, rss) = measure { engine.clean(scan, selected: ["test"], cancellation: flag) }
    precondition(!result.cancelled && result.removedCount == 1024 && result.issues.isEmpty)
    precondition(fm.fileExists(atPath: keep.path) && candidates.allSatisfy { !fm.fileExists(atPath: $0.url.path) })
    try output(ms, rss, candidates.map { String($0.url.path.dropFirst(root.path.count)) },
               count: result.removedCount, bytes: result.removedBytes, inspected: candidates.count)
}

switch scenario {
#if DISK_BENCHMARK
case "disk", "analysis":
    guard let workers = Int(arguments[2]), (1...4).contains(workers) else { exit(2) }
    try await fullBenchmark(scenario: scenario, workers: workers, now: now, variant: variant)
#endif
case "cache":
    try cache(CleanupCatalog.categories(homeDirectory: fixture.appendingPathComponent("Account")))
case "local":
    let home = FileSystemPath.physical(fm.homeDirectoryForCurrentUser)
    try cache(CleanupCatalog.categories(homeDirectory: home).filter { ["npm", "brew", "gradle", "cargo"].contains($0.id) })
case "review":
    let home = fixture.appendingPathComponent("Account")
    let review = ReviewEngine(home: home, downloads: home.appendingPathComponent("Downloads"),
                              shared: fixture.appendingPathComponent("Shared"),
                              minimumLargeBytes: 100 * 1048576, minimumOldBytes: 1048576)
    let (result, ms, rss) = measure { review.scan(additionalRoots: [], cancellation: flag, now: now) }
    precondition(!result.cancelled && result.reviewed > 0 && !result.files.isEmpty)
    try output(ms, rss, result.files.map { $0.kind.rawValue + "|" + signature($0.snapshot) },
               count: result.files.count, bytes: result.bytes, inspected: result.reviewed, issues: result.issues)
case "duplicates":
    let roots = [fixture.appendingPathComponent("Duplicates")]
    let (result, ms, rss) = measure {
        DuplicateEngine().scan(roots: roots, kinds: Set(DuplicateKind.allCases), cancellation: flag)
    }
    precondition(!result.cancelled && !result.groups.isEmpty)
    let rows = result.groups.flatMap { group in group.files.map { group.hash + "|" + signature($0.snapshot) } }
    try output(ms, rss, rows + ["skipped=\(result.skippedFiles)"], count: result.hashedFiles,
               bytes: result.recoverableBytes, inspected: result.scannedFiles,
               issues: result.issues, groups: result.groups.count)
case "clean":
    try cleanup()
default:
    exit(2)
}
