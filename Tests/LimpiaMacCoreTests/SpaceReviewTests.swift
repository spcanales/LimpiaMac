import XCTest
import Darwin
@testable import LimpiaMacCore

final class SpaceReviewTests: XCTestCase {
    private let fm = FileManager.default
    private var fixture: URL!
    private var home: URL { fixture.appendingPathComponent("Cuenta con espacios") }
    private var downloads: URL { home.appendingPathComponent("Descargas") }
    private var shared: URL { fixture.appendingPathComponent("Compartido") }
    private var engine: ReviewEngine {
        ReviewEngine(home: home, downloads: downloads, shared: shared,
                     minimumLargeBytes: 48 * 1024, minimumOldBytes: 8 * 1024)
    }
    private let cleanup = CleanupEngine(activity: { ApplicationActivity() })

    override func setUpWithError() throws {
        fixture = URL(fileURLWithPath: "/private/tmp/LimpiaMacReview-" + UUID().uuidString, isDirectory: true)
        for folder in [downloads, shared] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }
    override func tearDownWithError() throws {
        if let fixture { try fm.removeItem(at: fixture) }
    }

    @discardableResult
    private func file(_ name: String, days: Int = 45, kb: Int = 16, in root: URL? = nil) throws -> URL {
        let url = (root ?? home).appendingPathComponent(name)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 51, count: kb * 1024).write(to: url)
        let seconds = Int(Date().timeIntervalSince1970) - days * 86_400
        var times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
        XCTAssertEqual(utimes(url.path, &times), 0)
        return url
    }
    private func scan(_ roots: [URL] = []) -> SpaceReview {
        engine.scan(additionalRoots: roots, cancellation: CancellationFlag())
    }

    private func trash(_ review: SpaceReview, selected: Set<String>, flag: CancellationFlag = CancellationFlag()) -> TrashResult {
        ReviewEngine.moveToTrash(review, selected: selected, cancellation: flag) { file in
            try self.fm.moveItem(at: file, to: self.fixture.appendingPathComponent(UUID().uuidString))
        }
    }

    func testConcurrentAnalysisKeepsSerialOwnershipAndReview() async throws {
        let target = try file("Library/Caches/Example/cache.bin")
        let personal = try file("Descargas/archivo.dmg")
        let root = target.deletingLastPathComponent()
        let categories = ["first", "second"].map {
            CleanupCategory(id: $0, title: $0, subtitle: "", symbol: "", roots: [root])
        }
        let now = Date()
        for concurrent in [false, true] {
            let (result, review) = await MacAnalysis.run(categories: categories, review: engine,
                extra: [downloads, home], cancellation: CancellationFlag(), now: now, concurrent: concurrent) { _ in }
            XCTAssertFalse(result.cancelled)
            XCTAssertEqual(result.categories.map(\.id), ["first", "second"])
            XCTAssertEqual(result.categories.map(\.observedFileCount), [1, 0])
            XCTAssertEqual(result.categories.map { $0.files.map(\.url) }, [[target], []])
            XCTAssertEqual(review?.files.map(\.url), [personal])
            XCTAssertEqual(review?.reviewed, 1)
        }
    }

    func testConcurrentCancellationDiscardsBothManifests() async throws {
        try file("Library/Caches/Example/cache.bin")
        try file("Descargas/archivo.dmg")
        let flag = CancellationFlag()
        let (result, review) = await MacAnalysis.run(categories: CleanupCatalog.categories(homeDirectory: home),
            review: engine, extra: [], cancellation: flag, now: Date(), concurrent: true) { _ in flag.cancel() }
        XCTAssertTrue(result.cancelled)
        XCTAssertTrue(result.categories.isEmpty)
        XCTAssertEqual(review?.cancelled, true)
        XCTAssertEqual(review?.files.count, 0)
        XCTAssertTrue(result.availableIDs(activity: ApplicationActivity()).isEmpty)
    }

    func testCacheOnlyDoesNotStartReview() async throws {
        let target = try file("Library/Caches/Example/cache.bin")
        let (result, review) = await MacAnalysis.run(categories: CleanupCatalog.categories(homeDirectory: home),
            review: nil, extra: [], cancellation: CancellationFlag(), now: Date(), concurrent: true) { _ in }
        XCTAssertNil(review)
        XCTAssertEqual(result.categories.flatMap(\.files).map(\.url), [target])
    }

    func testArbitraryAccountAndNestedFoldersAreClassifiedAndOrderedOnce() throws {
        let files: [URL: ReviewKind] = try [
            file("Descargas/sub/archivo.DMG", kb: 120): .installers,
            file("Descargas/sub/libro.pdf"): .downloads,
            file("Descargas/fichero.crdownload"): .partial,
            file("Mi carpeta/audio/clip.MOV", days: 1, kb: 72): .media,
            file("carpeta/antiguo.ZIP", in: shared): .archives,
            file("Otra ruta/sin extensión", days: 2, kb: 56): .large
        ]
        let result = scan([home, shared, downloads, home.appendingPathComponent("Mi carpeta")])
        XCTAssertTrue(result.issues.isEmpty, "\(result.issues)")
        XCTAssertEqual(result.files.count, files.count)
        XCTAssertEqual(Set(result.files.map(\.url)), Set(files.keys))
        for item in result.files { XCTAssertEqual(item.kind, files[item.url]) }
        XCTAssertEqual(result.files.map(\.bytes), result.files.map(\.bytes).sorted(by: >))
        XCTAssertEqual(result.bytes, result.files.reduce(0) { $0 + $1.bytes })
        XCTAssertEqual(result.reviewed, files.count)
    }

    func testProtectedAndRecentFilesAreNotOffered() throws {
        for folder in ["Library", ".hidden", "Fotos.photoslibrary", "Time.backupbundle", "App.app",
                       "node_modules", "System", "build", "vendor", "instalador.pkg", ".Trash", "Library/CloudStorage"] {
            try file(folder + "/data.dmg", kb: 100)
        }
        try file("Descargas/notas.txt", days: 1)
        try file("Descargas/setup.pkg", days: 28)
        try file("Descargas/incompleto.part", days: 2, kb: 96)
        try file("Descargas/pequeño.zip", kb: 1)
        try file("Descargas/empty.iso", kb: 0)
        try file("Fuera de Descargas/notas.txt")
        let review = scan([home.appendingPathComponent("Fotos.photoslibrary"), home.appendingPathComponent("Library")])
        XCTAssertTrue(review.files.isEmpty)
        XCTAssertEqual(review.issues.count, 2)
    }

    func testTopLevelDataFoldersExcludeSystemVolumesAndOtherAccounts() throws {
        let startup = fixture.appendingPathComponent("Startup")
        let expected = try file("Mis proyectos/Asset.iso", in: startup)
        for name in ["Users/Other", "Library", "System", "private", "Volumes/Drive", "Applications", ".hidden"] {
            try file(name + "/nested.iso", in: startup)
        }
        try fm.createSymbolicLink(at: startup.appendingPathComponent("alias"),
                                  withDestinationURL: startup.appendingPathComponent("Users/Other"))
        let engine = ReviewEngine(home: home, downloads: downloads, shared: shared, minimumLargeBytes: 8_192,
                                  minimumOldBytes: 4_096, startupRoot: startup)
        let result = engine.scan(additionalRoots: [], cancellation: CancellationFlag())
        XCTAssertEqual(result.files.map(\.url), [expected])
    }

    func testUnrelatedAccountAndSymlinksStayOutsideScope() throws {
        let external = try file("OtraCuenta/setup.dmg", in: fixture)
        let link = home.appendingPathComponent("alias")
        try fm.createSymbolicLink(at: link, withDestinationURL: external.deletingLastPathComponent())
        try fm.createSymbolicLink(at: home.appendingPathComponent("file.dmg"), withDestinationURL: external)
        let item = try file("copy.zip")
        try fm.linkItem(at: item, to: shared.appendingPathComponent("hard.zip"))
        let review = scan([external.deletingLastPathComponent(), link, URL(fileURLWithPath: "/")])
        XCTAssertTrue(review.files.isEmpty)
        XCTAssertEqual(review.issues.count, 3)
        XCTAssertFalse(PersonalFiles.allowedDirectory(URL(fileURLWithPath: "/Volumes/Backup/Users/Someone")))
    }

    func testOnlyExplicitUnchangedFilesMoveAndLateFilesAreIgnored() throws {
        let move = try file("move.iso"), keep = try file("keep.iso"), changed = try file("changed.pkg")
        let result = scan()
        let late = try file("late.zip")
        try Data([1, 2, 3]).write(to: changed)
        let moved = trash(result, selected: [move.path, changed.path, late.path])
        XCTAssertEqual(moved.movedCount, 1)
        XCTAssertEqual(moved.issues.count, 1)
        XCTAssertFalse(fm.fileExists(atPath: move.path))
        for url in [keep, changed, late] { XCTAssertTrue(fm.fileExists(atPath: url.path)) }
    }

    func testChangedParentAndNewHardLinkBlockMovement() throws {
        let fileA = try file("Sub/a.iso"), fileB = try file("b.zip")
        let result = scan()
        let original = fixture.appendingPathComponent("original")
        try fm.moveItem(at: fileA.deletingLastPathComponent(), to: original)
        try fm.createSymbolicLink(at: fileA.deletingLastPathComponent(), withDestinationURL: original)
        try fm.linkItem(at: fileB, to: home.appendingPathComponent("second.zip"))
        let moved = trash(result, selected: [fileA.path, fileB.path])
        XCTAssertEqual(moved.movedCount, 0)
        XCTAssertEqual(moved.issues.count, 2)
        XCTAssertTrue(fm.fileExists(atPath: fileA.path))
        XCTAssertTrue(fm.fileExists(atPath: fileB.path))
    }

    func testCancelAndTrashFailureNeverFallBackToUnlink() throws {
        let target = try file("descarga.dmg")
        let result = scan(), flag = CancellationFlag()
        flag.cancel()
        let cancelled = engine.scan(additionalRoots: [], cancellation: flag)
        XCTAssertTrue(cancelled.cancelled)
        let caches = cleanup.scan(CleanupCatalog.categories(homeDirectory: home), cancellation: CancellationFlag())
        XCTAssertTrue(caches.completingReview(cancelled).cancelled)
        XCTAssertFalse(caches.completingReview(nil).cancelled)
        XCTAssertTrue(trash(cancelled, selected: [target.path]).cancelled)
        XCTAssertEqual(trash(result, selected: [target.path], flag: flag).movedCount, 0)
        XCTAssertEqual(trash(result, selected: []).movedCount, 0)
        let failed = ReviewEngine.moveToTrash(result, selected: [target.path], cancellation: CancellationFlag()) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }
        XCTAssertEqual(failed.issues.count, 1)
        XCTAssertTrue(fm.fileExists(atPath: target.path))
    }

    func testSystemBackupAndTrashMeasurementsCannotBeCleaned() throws {
        let system = fixture.appendingPathComponent("SystemLibrary")
        let paths = try [file(".Trash/old.zip"), file("Library/Application Support/MobileSync/Backup/test/data"),
                         file("Caches/old", in: system), file("Logs/old.log", in: system)]
        let result = cleanup.scan(CleanupCatalog.inspections(home: home, systemLibrary: system), cancellation: CancellationFlag())
        XCTAssertEqual(result.visibleMaintenanceCategories.count, 4)
        XCTAssertEqual(result.withoutTrashMeasurement().visibleMaintenanceCategories.count, 3)
        XCTAssertEqual(result.bytes, 0)
        XCTAssertTrue(result.availableIDs(activity: ApplicationActivity()).isEmpty)
        XCTAssertTrue(result.categories.flatMap(\.files).isEmpty)
        let cleaned = cleanup.clean(result, selected: Set(result.categories.map(\.id)), cancellation: CancellationFlag())
        XCTAssertEqual(cleaned.removedCount, 0)
        for path in paths { XCTAssertTrue(fm.fileExists(atPath: path.path)) }
    }

    func testUnlistedAppsShowOnlyMeasuredCacheStructuresWithNoDeletion() throws {
        let base = "Library/Application Support/"
        let a = try file(base + "Unlisted App/Partitions/News/Cache/Cache_Data/entry")
        let b = try file(base + "Another/Profile 6/Code Cache/js/entry")
        for name in ["Personal/Cache/resume.pdf", "Other/Service Worker/CacheStorage/data",
                     "Other/Project/GPUCache/entry", "Other/Code Cache/notes", "Other/GPUCacheBackup/file",
                     "MobileSync/Backup/GPUCache/important", "Other/IndexedDB/blob"] {
            try file(base + name)
        }
        try file(base + "Slack/Code Cache/js/entry")
        let result = cleanup.scan(CleanupCatalog.categories(homeDirectory: home), cancellation: CancellationFlag())
        let item = try XCTUnwrap(result.categories.first { $0.id == "discoveredWeb" })
        let expected = Set([a, b].map { $0.deletingLastPathComponent().path })
        XCTAssertEqual(Set(item.observedFolders.map { $0.url.path }), expected)
        XCTAssertEqual(item.observedFileCount, 2)
        XCTAssertTrue(item.files.isEmpty)
        XCTAssertEqual(item.bytes, 0)
        XCTAssertEqual(result.availableIDs(activity: ApplicationActivity()), ["slack"])
        XCTAssertEqual(cleanup.clean(result, selected: [item.id], cancellation: CancellationFlag()).removedCount, 0)
        XCTAssertTrue(fm.fileExists(atPath: a.path))
    }

    func testMediaLibraryIsNotScannedByGenericProviders() throws {
        for app in ["com.apple.Music", "com.apple.iTunes", "com.apple.AMPLibraryAgent", "com.apple.podcasts"] {
            try file("Library/Caches/\(app)/media")
            try file("Library/Containers/\(app)/Data/Library/Caches/song")
            try file("Library/Containers/\(app)/Data/Library/Logs/archive.log")
            try file("Library/Application Support/\(app)/GPUCache/data")
        }
        let result = cleanup.scan(CleanupCatalog.categories(homeDirectory: home), cancellation: CancellationFlag())
        XCTAssertTrue(result.visibleCategories.isEmpty)
        XCTAssertTrue(result.issues.isEmpty)
    }

    func testGroupCachesAndLogFiltersPreserveNonCacheData() throws {
        let base = "Library/Group Containers/group.test/Library/Caches/"
        let caches = try [file(base + "com.example/fsCachedData/file"), file(base + "WebKit/NetworkCache/file"),
                          file("Library/Logs/app.LOG"), file("Library/Containers/app/Data/Library/Logs/old.ips")]
        let keep = try [file(base + "WebKit/Origins/site"), file(base + "fsCachedData/recent", days: 10),
                        file(base + "random/data"), file("Library/Logs/private.pdf"),
                        file("Library/Containers/app/Data/Library/Logs/user.jpg"),
                        file("Library/Containers/app/Data/Library/Logs/recent.log", days: 20),
                        file("Library/Caches/Custom/CacheStorage/site"), file("Library/Caches/Other/Backups/data")]
        let result = cleanup.scan(CleanupCatalog.categories(homeDirectory: home), cancellation: CancellationFlag())
        XCTAssertEqual(Set(result.categories.flatMap(\.files).map(\.url)), Set(caches))
        let defaults = result.availableIDs(activity: ApplicationActivity(), defaultsOnly: true)
        XCTAssertEqual(defaults, ["logs"])
        let cleaned = cleanup.clean(result, selected: result.availableIDs(activity: ApplicationActivity()), cancellation: CancellationFlag())
        XCTAssertEqual(cleaned.removedCount, caches.count)
        for path in keep { XCTAssertTrue(fm.fileExists(atPath: path.path)) }
    }

    func testAvailableSelectionIncludesOnlyClosedAppsAndPreservesStorage() throws {
        let providers = ["Slack", "discord", "Notion", "Figma", "obsidian"]
        for app in providers {
            try file("Library/Application Support/\(app)/Partitions/Work/Code Cache/js/entry")
            try file("Library/Application Support/\(app)/Local Storage/keep")
            try file("Library/Caches/\(app)/Personal/doc")
        }
        try file("Library/Containers/com.tinyspeck.slackmacgap/Data/Library/Application Support/Slack/GPUCache/file")
        let result = cleanup.scan(CleanupCatalog.categories(homeDirectory: home), cancellation: CancellationFlag())
        XCTAssertEqual(result.categories.flatMap(\.files).count, 6)
        XCTAssertTrue(result.availableIDs(activity: ApplicationActivity(), defaultsOnly: true).isEmpty)
        let active = ApplicationActivity(bundleIdentifiers: ["com.hnc.Discord"], processNames: ["Slack Helper (GPU)"])
        XCTAssertEqual(result.availableIDs(activity: active), ["notion", "figma", "obsidian"])
        let cancelled = ScanResult(categories: result.categories, date: result.date, cancelled: true)
        XCTAssertTrue(cancelled.availableIDs(activity: ApplicationActivity()).isEmpty)
    }
}
