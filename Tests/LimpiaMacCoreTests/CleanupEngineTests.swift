import XCTest
import Darwin
@testable import LimpiaMacCore

final class CleanupEngineTests: XCTestCase {
    private var fixture: URL!
    private let engine = CleanupEngine(activity: { ApplicationActivity() })

    override func setUpWithError() throws {
        fixture = FileSystemPath.physical(FileManager.default.temporaryDirectory)
            .appendingPathComponent("LimpiaMacTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: fixture, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let fixture { try FileManager.default.removeItem(at: fixture) }
    }

    private func folder(_ name: String) throws -> URL {
        let url = fixture.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func file(_ path: String, old: Bool = true) throws -> URL {
        let url = fixture.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 65, count: 8192).write(to: url)
        if old {
            let seconds = Int(Date().timeIntervalSince1970) - 45 * 86_400
            var times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
            XCTAssertEqual(utimes(url.path, &times), 0)
        }
        return url
    }

    private func category(_ id: String, _ root: URL, exclusions: [URL] = []) -> CleanupCategory {
        CleanupCategory(id: id, title: id, subtitle: "", symbol: "folder", roots: [root], exclusions: exclusions)
    }
    private func scan(_ categories: [CleanupCategory]) -> ScanResult {
        engine.scan(categories, cancellation: CancellationFlag())
    }

    func testMultilingualPathsRoundTripThroughSnapshotAndCleanup() throws {
        let root = try folder("cachés y datos")
        let old = try file("cachés y datos/夏/100% #1?.bin")
        let keep = try file("cachés y datos/夏/CoOkIeS/keep")
        let snapshot = scan([category("cache", root)])
        XCTAssertEqual(snapshot.categories.first?.files.map(\.url.path), [old.path])
        let result = engine.clean(snapshot, selected: ["cache"], cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
    }

    func testCancellationDuringTraversalNeverAuthorizesCleanup() throws {
        let root = try folder("partial")
        let keep = try file("partial/file")
        let flag = CancellationFlag()
        let result = CleanupEngine(progressInterval: 0).scan([category("partial", root)], cancellation: flag) {
            if $0.label.contains("entradas revisadas") { flag.cancel() }
        }
        XCTAssertTrue(result.cancelled)
        XCTAssertEqual(engine.clean(result, selected: ["partial"], cancellation: CancellationFlag()).removedCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: keep.path))
    }

    func testUnreadableFolderIsReportedOnceAndNeverSelected() throws {
        try XCTSkipIf(getuid() == 0, "El usuario root no está sujeto a esta restricción de lectura.")
        let root = try folder("restricted")
        _ = try file("restricted/untouched")
        XCTAssertEqual(chmod(root.path, 0), 0)
        defer { _ = chmod(root.path, 0o700) }
        let result = scan([category("first", root), category("second", root)])
        XCTAssertEqual(result.issues.map(\.path), [root.path])
        XCTAssertEqual(result.issues.first?.kind, .filePermission)
        XCTAssertTrue(result.visibleCategories.isEmpty)
        XCTAssertEqual(result.bytes, 0)
    }

    func testOnlyOldRegularFilesAreCandidates() throws {
        let root = try folder("cache")
        let old = try file("cache/old.cache")
        let recent = try file("cache/recent.cache", old: false)
        let target = try file("outside/important.txt")
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: target)
        XCTAssertEqual(mkfifo(root.appendingPathComponent("socket-like-fifo").path, 0o600), 0)
        let result = scan([category("cache", root)])
        XCTAssertEqual(result.categories[0].files.map(\.url), [old])
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
    }

    func testConfirmedSelectionDeletesOnlySnapshotFiles() throws {
        let a = try folder("a"), b = try folder("b")
        let selected = try file("a/file with spaces\nand newline.cache")
        let unselected = try file("b/preserve.cache")
        let snapshot = scan([category("a", a), category("b", b)])
        let addedLater = try file("a/new-after-scan.cache")
        let result = engine.clean(snapshot, selected: ["a"], cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.issues.count, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: selected.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unselected.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: addedLater.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
    }

    func testChangedFileIsPreserved() throws {
        let root = try folder("cache")
        let candidate = try file("cache/changing")
        let snapshot = scan([category("cache", root)])
        XCTAssertEqual(snapshot.categories[0].files.count, 1)
        try Data("user changed contents".utf8).write(to: candidate)
        let result = engine.clean(snapshot, selected: ["cache"], cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, 0)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: candidate.path))
    }

    func testDirectorySwappedForSymlinkCannotEscape() throws {
        let root = try folder("cache")
        _ = try file("cache/child/file")
        let target = try file("important/file")
        let snapshot = scan([category("cache", root)])
        XCTAssertEqual(snapshot.categories[0].files.count, 1)
        try FileManager.default.moveItem(at: root.appendingPathComponent("child"), to: root.appendingPathComponent("original"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("child"),
                                                   withDestinationURL: target.deletingLastPathComponent())
        let result = engine.clean(snapshot, selected: ["cache"], cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, 0)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: target.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("original/file").path))
    }

    func testReplacingRootPreservesBothDirectories() throws {
        let root = try folder("cache")
        _ = try file("cache/file")
        let snapshot = scan([category("cache", root)])
        XCTAssertEqual(snapshot.categories[0].files.count, 1)
        try FileManager.default.moveItem(at: root, to: fixture.appendingPathComponent("original"))
        let replacement = try file("cache/file")
        let result = engine.clean(snapshot, selected: ["cache"], cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: replacement.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.appendingPathComponent("original/file").path))
    }

    func testSymlinkInRootAncestorsIsRejected() throws {
        let real = try folder("real/cache")
        _ = try file("real/cache/file")
        try FileManager.default.createSymbolicLink(at: fixture.appendingPathComponent("alias"),
                                                   withDestinationURL: real.deletingLastPathComponent())
        let snapshot = scan([category("cache", fixture.appendingPathComponent("alias/cache"))])
        XCTAssertTrue(snapshot.categories[0].files.isEmpty)
        XCTAssertFalse(snapshot.issues.isEmpty)
    }

    func testOverlappingCategoriesAreNotDoubleCounted() throws {
        let root = try folder("cache")
        _ = try file("cache/dedicated/file")
        let snapshot = scan([category("all", root), category("nested", root.appendingPathComponent("dedicated"))])
        XCTAssertEqual(snapshot.categories.flatMap(\.files).count, 1)
    }

    func testExclusionsGiveDedicatedCategoryOwnership() throws {
        let root = try folder("cache")
        _ = try file("cache/dedicated/file")
        let nested = root.appendingPathComponent("dedicated")
        let snapshot = scan([category("all", root, exclusions: [nested]), category("nested", nested)])
        XCTAssertTrue(snapshot.categories[0].files.isEmpty)
        XCTAssertEqual(snapshot.categories[1].files.count, 1)
    }

    func testHardLinkedFilesArePreserved() throws {
        let root = try folder("cache")
        let target = try file("important/file")
        XCTAssertEqual(link(target.path, root.appendingPathComponent("hardlink").path), 0)
        let snapshot = scan([category("cache", root)])
        XCTAssertTrue(snapshot.categories[0].files.isEmpty)
    }

    func testContainerScanDoesNotIncludeApplicationData() throws {
        let root = try folder("Containers")
        let cache = try file("Containers/app/Data/Library/Caches/cache")
        let document = try file("Containers/app/Data/Documents/important")
        let savedState = try file("Containers/app/Data/Library/Saved Application State/session")
        let snapshot = scan([category("containers", root)])
        XCTAssertEqual(snapshot.categories[0].files.map(\.url), [cache])
        _ = engine.clean(snapshot, selected: ["containers"], cancellation: CancellationFlag())
        XCTAssertTrue(FileManager.default.fileExists(atPath: document.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: savedState.path))
    }

    func testCancellationAndEmptySelectionNeverDelete() throws {
        let root = try folder("cache")
        let candidate = try file("cache/file")
        let flag = CancellationFlag()
        flag.cancel()
        let cancelled = engine.scan([category("cache", root)], cancellation: flag)
        XCTAssertTrue(cancelled.cancelled)
        XCTAssertEqual(engine.clean(cancelled, selected: ["cache"], cancellation: CancellationFlag()).removedCount, 0)
        let snapshot = scan([category("cache", root)])
        XCTAssertEqual(engine.clean(snapshot, selected: [], cancellation: CancellationFlag()).removedCount, 0)
        XCTAssertEqual(engine.clean(snapshot, selected: ["cache"], cancellation: flag).removedCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: candidate.path))
    }

    func testMemorySnapshotReturnsPhysicalMeasurements() throws {
        let snapshot = try MemoryService.snapshot()
        XCTAssertGreaterThan(snapshot.total, 0)
        XCTAssertGreaterThanOrEqual(snapshot.free, 0)
        XCTAssertLessThanOrEqual(snapshot.free, snapshot.total)
        XCTAssertGreaterThanOrEqual(snapshot.purgeable, 0)
    }

    func testCatalogDoesNotSweepUnknownDotCacheInstallations() throws {
        let categories = CleanupCatalog.categories()
        let tools = try XCTUnwrap(categories.first { $0.id == "dotcache" })
        XCTAssertEqual(Set(tools.roots.map(\.lastPathComponent)), ["pip", "go-build", "ruff", "mypy"])
        XCTAssertFalse(categories.flatMap(\.roots).contains { $0.lastPathComponent == ".cache" })
        XCTAssertFalse(tools.selectedByDefault)
    }
}
