import XCTest
import Darwin
@testable import LimpiaMacCore

final class CacheProviderTests: XCTestCase {
    private var home: URL!
    private let engine = CleanupEngine(activity: { ApplicationActivity() })

    override func setUpWithError() throws {
        home = FileSystemPath.physical(FileManager.default.temporaryDirectory)
            .appendingPathComponent("LimpiaMacProviderTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home.appendingPathComponent("Library"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let home { try FileManager.default.removeItem(at: home) }
    }

    private func file(_ relative: String, old: Bool = true) throws -> URL {
        let url = home.appendingPathComponent(relative)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 65, count: 8192).write(to: url)
        if old {
            let seconds = Int(Date().timeIntervalSince1970) - 45 * 86_400
            var times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
            XCTAssertEqual(utimes(url.path, &times), 0)
        }
        return url
    }

    private func category(_ id: String) throws -> CleanupCategory {
        try XCTUnwrap(CleanupCatalog.categories(homeDirectory: home).first { $0.id == id })
    }

    private func scan(_ ids: Set<String>? = nil) -> ScanResult {
        engine.scan(CleanupCatalog.categories(homeDirectory: home).filter { ids?.contains($0.id) ?? true },
                    cancellation: CancellationFlag())
    }

    private func assertPreserved(_ urls: [URL], file: StaticString = #filePath, line: UInt = #line) {
        for url in urls { XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.path, file: file, line: line) }
    }

    func testAdditionalBrowsersDiscoverProfilesAndKeepPersonalData() throws {
        let providers = [("edge", "Microsoft Edge"), ("brave", "BraveSoftware/Brave-Browser"),
                         ("vivaldi", "Vivaldi"), ("opera", "com.operasoftware.Opera"), ("chromium", "Chromium")]
        var caches: [URL] = [], personal: [URL] = []
        for (_, directory) in providers {
            for profile in ["Default", "Profile 9"] {
                caches.append(try file("Library/Application Support/\(directory)/\(profile)/Code Cache/js/entry"))
                caches.append(try file("Library/Caches/\(directory)/\(profile)/Cache/Cache_Data/entry"))
                personal.append(try file("Library/Application Support/\(directory)/\(profile)/History"))
                personal.append(try file("Library/Caches/\(directory)/\(profile)/OfflineCache/data"))
            }
        }
        caches.append(try file("Library/Application Support/com.operasoftware.Opera/Cache/root-profile"))
        let snapshot = scan()
        XCTAssertEqual(Set(snapshot.categories.flatMap(\.files).map(\.url)), Set(caches))
        let result = engine.clean(snapshot, selected: Set(providers.map { $0.0 }), cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, caches.count)
        assertPreserved(personal)
    }

    func testAppsDiscoverOnlyKnownCacheDepthsAndPreserveSessions() throws {
        let apps = [("codex", "Codex"), ("code", "Code"), ("cursor", "Cursor"), ("lmstudio", "LM Studio"), ("etcher", "balenaEtcher")]
        var caches: [URL] = [], personal: [URL] = []
        for (_, app) in apps {
            let base = "Library/Application Support/\(app)/"
            for profile in ["", "Default/", "Profile 2/", "Partitions/browser/", "Partitions/browser/Default/"] {
                caches.append(try file(base + profile + "Code Cache/js/entry"))
            }
            for name in ["Local Storage/leveldb/state", "Session Storage/state", "Cookies", "IndexedDB/data",
                         "Backups/Cache/file", "models/model.gguf", "projects/project", "Preferences",
                         "Default/Service Worker/CacheStorage/data", "GPUCacheBackup/important"] {
                personal.append(try file(base + name))
            }
        }
        personal.append(try file(".codex/sessions/keep.jsonl"))
        personal.append(try file(".cache/codex-runtimes/runtime"))
        personal.append(try file(".cache/opencode/runtime"))
        let snapshot = scan()
        XCTAssertEqual(Set(snapshot.categories.flatMap(\.files).map(\.url)), Set(caches))
        let result = engine.clean(snapshot, selected: Set(apps.map { $0.0 }), cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, caches.count)
        assertPreserved(personal)
    }

    func testAppAreasCannotFallThroughGenericCategories() throws {
        let eligible = try file("Library/Caches/Codex/Default/Cache/entry")
        let unknown = try file("Library/Caches/Codex/Default/UnknownCache/state")
        let network = try file("Library/Caches/com.openai.codex/fsCachedData/entry")
        let database = try file("Library/Caches/com.openai.codex/Cache.db")
        let snapshot = scan()
        XCTAssertEqual(Set(snapshot.categories.first { $0.id == "codex" }!.files.map(\.url)), [eligible, network])
        XCTAssertTrue(snapshot.categories.first { $0.id == "caches" }!.files.isEmpty)
        _ = engine.clean(snapshot, selected: ["caches", "containers"], cancellation: CancellationFlag())
        assertPreserved([eligible, unknown, network, database])
    }

    func testOfficeKeepsDocumentCacheAutorecoveryWEFAndOutlook() throws {
        let base = "Library/Containers/com.microsoft.Excel/Data/Library/"
        let shared = "Library/Group Containers/UBF8T346G9.Office/"
        let caches = try [base + "Caches/HTTP/entry", shared + "Library/Caches/HTTP/entry"].map { try file($0) }
        let personal = try [base + "Caches/OfficeFileCache/document", base + "Caches/AutoRecovery/document",
            base + "Caches/wef/addin.xml", base + "Application Support/Microsoft/Office/16.0/Wef/manifest",
            shared + "Outlook/Outlook 15 Profiles/Main Profile/message", shared + "MicrosoftRegistrationDB.reg"].map { try file($0) }
        let snapshot = scan()
        XCTAssertEqual(Set(snapshot.categories.flatMap(\.files).map(\.url)), Set(caches))
        _ = engine.clean(snapshot, selected: ["caches", "containers"], cancellation: CancellationFlag())
        assertPreserved(caches + personal)
        XCTAssertEqual(engine.clean(snapshot, selected: ["office"], cancellation: CancellationFlag()).removedCount, caches.count)
        assertPreserved(personal)
    }

    func testTeamsWebViewDoesNotResetProfile() throws {
        let base = "Library/Containers/com.microsoft.teams2/Data/Library/"
        let web = base + "Application Support/Microsoft/MSTeams/EBWebView/"
        let cache = try file(web + "WV2Profile_tfw/GPUCache/entry")
        let personal = try [web + "WV2Profile_tfw/Local Storage/db", web + "WV2Profile_tfw/Network/Cookies",
                            base + "Caches/UnknownCache/state",
                            "Library/Group Containers/UBF8T346G9.com.microsoft.teams/account"].map { try file($0) }
        let snapshot = scan()
        XCTAssertEqual(snapshot.categories.flatMap(\.files).map(\.url), [cache])
        XCTAssertEqual(engine.clean(snapshot, selected: ["teams"], cancellation: CancellationFlag()).removedCount, 1)
        assertPreserved(personal)
    }

    func testCargoOnlyIncludesCrateArchivesInRegistryDirectories() throws {
        let crate = try file(".cargo/registry/cache/index-abc/package-1.0.CRATE")
        let personal = try [".cargo/registry/cache/index-abc/important.txt", ".cargo/registry/cache/stray.crate",
                            ".cargo/registry/src/index-abc/source.rs", ".cargo/git/checkouts/local-work",
                            ".cargo/credentials.toml", ".cargo/bin/tool", ".rustup/toolchains/compiler"].map { try file($0) }
        let snapshot = scan(["cargo"])
        XCTAssertEqual(snapshot.categories[0].files.map(\.url), [crate])
        XCTAssertEqual(engine.clean(snapshot, selected: ["cargo"], cancellation: CancellationFlag()).removedCount, 1)
        assertPreserved(personal)
    }

    func testJetBrainsHistoryAndNativeStoresAreNeverGenericCandidates() throws {
        let protected = try ["Library/Caches/JetBrains/IntelliJIdea2026.2/LocalHistory/data",
            "Library/Caches/JetBrains/IntelliJIdea2026.2/index/data", "Library/Caches/Google/AndroidStudio2026.1/LocalHistory/data",
            "Library/Caches/IntelliJIdea2020.1/index/data", "Library/Caches/uv/archive/file",
            "Library/Caches/Yarn/package", "Library/Caches/com.spotify.client/Storage/audio",
            "Library/Containers/com.jetbrains.ide/Data/Library/Caches/index/data",
            "Library/Containers/Example/Data/Library/Caches/uv/archive/file",
            "Library/Caches/ms-playwright/browser", ".m2/repository/private/artifact.jar"].map { try file($0) }
        let snapshot = scan()
        XCTAssertTrue(snapshot.categories.flatMap(\.files).isEmpty)
        XCTAssertGreaterThan(snapshot.categories.first { $0.id == "jetbrains" }!.observedBytes, 0)
        _ = engine.clean(snapshot, selected: Set(snapshot.categories.map(\.id)), cancellation: CancellationFlag())
        assertPreserved(protected)
    }

    func testNativeMaintenanceMeasuresButCannotAuthorizeDeletion() throws {
        let entry = try file(".cache/uv/archive/file")
        let recent = try file(".cache/uv/archive/recent", old: false)
        let snapshot = scan(["uv"])
        let item = try XCTUnwrap(snapshot.categories.first)
        XCTAssertEqual(item.observedFileCount, 2)
        XCTAssertGreaterThan(item.observedBytes, 0)
        XCTAssertEqual(item.bytes, 0)
        XCTAssertTrue(item.files.isEmpty)
        let result = engine.clean(snapshot, selected: ["uv"], cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, 0)
        XCTAssertEqual(result.issues.count, 1)
        assertPreserved([entry, recent])
    }

    func testNativeModeRejectsForgedFileManifest() throws {
        let target = try file("cache/file")
        let normal = CleanupCategory(id: "file", title: "File", subtitle: "", symbol: "folder", roots: [target.deletingLastPathComponent()])
        let manifest = engine.scan([normal], cancellation: CancellationFlag())
        let native = try category("uv")
        let forged = CategoryScan(category: native, files: manifest.categories[0].files, issues: [], skipped: 0,
                                  observedBytes: 8192, observedFileCount: 1)
        let result = engine.clean(ScanResult(categories: [forged], date: manifest.date, cancelled: false),
                                  selected: ["uv"], cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, 0)
        assertPreserved([target])
    }

    func testObservedSizeIsSeparateFromEligibleSize() throws {
        _ = try file("Library/Application Support/Codex/Cache/old")
        _ = try file("Library/Application Support/Codex/Cache/recent", old: false)
        let item = scan(["codex"]).categories[0]
        XCTAssertEqual(item.observedFileCount, 2)
        XCTAssertEqual(item.files.count, 1)
        XCTAssertGreaterThan(item.observedBytes, item.bytes)
    }

    func testNativeLocationsCannotMeasureOutsideThroughSymlinks() throws {
        let target = try file("personal/important")
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".cache"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: home.appendingPathComponent(".cache/uv"), withDestinationURL: target.deletingLastPathComponent())
        XCTAssertEqual(scan(["uv"]).categories[0].observedFileCount, 0)
        assertPreserved([target])
    }

    func testNativeDefaultsAndCatalogIdentifiers() {
        let categories = CleanupCatalog.categories(homeDirectory: home)
        XCTAssertEqual(Set(categories.map(\.id)).count, categories.count)
        XCTAssertTrue(categories.filter { !$0.supportsCleanup }.allSatisfy { !$0.selectedByDefault })
        XCTAssertTrue(categories.filter { $0.strategy == .nativeMaintenance }.allSatisfy { $0.maintenanceGuide != nil })
        XCTAssertTrue(categories.filter { ["codex", "cargo", "office", "teams", "edge"].contains($0.id) }.allSatisfy { !$0.selectedByDefault })
        XCTAssertTrue(categories.allSatisfy { $0.ruleVersion > 0 })
        XCTAssertTrue(categories.filter { ["docker", "quicklook"].contains($0.id) }.allSatisfy { $0.roots.isEmpty })
    }

    func testActiveAppBlocksCoreEvenWithoutUI() throws {
        let target = try file("Library/Application Support/Codex/Cache/old")
        let snapshot = scan(["codex"])
        let blocked = CleanupEngine(activity: { ApplicationActivity(bundleIdentifiers: ["com.openai.codex.helper"]) })
        let result = blocked.clean(snapshot, selected: ["codex"], cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, 0)
        XCTAssertEqual(result.skippedCount, 1)
        assertPreserved([target])
    }

    func testActiveCargoAndUnavailableProcessListBlockCleanup() throws {
        let target = try file(".cargo/registry/cache/index/test.crate")
        let snapshot = scan(["cargo"])
        for state in [ApplicationActivity(processNames: ["rustc"]), ApplicationActivity(processListAvailable: false)] {
            let blocked = CleanupEngine(activity: { state })
            XCTAssertEqual(blocked.clean(snapshot, selected: ["cargo"], cancellation: CancellationFlag()).removedCount, 0)
        }
        assertPreserved([target])
    }

    func testReopenedAppStopsRemainingFiles() throws {
        _ = try file("Library/Application Support/Codex/Cache/a")
        _ = try file("Library/Application Support/Codex/Cache/b")
        let calls = LockedValues<Int>()
        let guarded = CleanupEngine(activity: {
            let count = calls.appendAndCount(1)
            return count == 1 ? ApplicationActivity() : ApplicationActivity(processNames: ["Codex Helper (Renderer)"])
        }, activityRefreshInterval: 0)
        let result = guarded.clean(scan(["codex"]), selected: ["codex"], cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertEqual(result.skippedCount, 1)
        XCTAssertEqual(result.issues.count, 1)
    }

    func testBundleMatchingDoesNotBlockUnrelatedPrefix() throws {
        let codex = try category("codex")
        XCTAssertNil(ApplicationActivity(bundleIdentifiers: ["com.openai.codexOther"]).blocker(for: codex))
        XCTAssertNotNil(ApplicationActivity(bundleIdentifiers: ["COM.OPENAI.CODEX"]).blocker(for: codex))
        XCTAssertNotNil(ApplicationActivity(processNames: ["Codex Helper (GPU)"]).blocker(for: codex))
    }

    func testProgressIncludesInCategoryVisits() throws {
        _ = try file("Library/Application Support/Codex/Cache/entry")
        let updates = LockedValues<WorkProgress>()
        _ = CleanupEngine(activity: { ApplicationActivity() }, progressInterval: 0)
            .scan([try category("codex")], cancellation: CancellationFlag()) { _ = updates.appendAndCount($0) }
        XCTAssertTrue(updates.values.contains { $0.label.contains("entradas revisadas") && $0.completed == 0 })
        XCTAssertEqual(updates.values.last?.fraction, 1)
    }

    func testPrefixWildcardStaysInsideOneComponent() {
        let rule = CacheDirectoryRule("Profiles/Profile */Cache")
        XCTAssertTrue(rule.allowsFiles(in: ["Profiles", "Profile 7", "Cache"]))
        XCTAssertFalse(rule.allowsFiles(in: ["Profiles", "Profile 7", "Backup", "Cache"]))
        XCTAssertFalse(rule.allowsFiles(in: ["Profiles", "Other", "Cache"]))
        XCTAssertFalse(rule.allowsFiles(in: ["Profiles", "Profile 7", "CacheBackup"]))
    }

    func testActivitySnapshotIsReadOnlyAndIncludesProcesses() {
        let snapshot = ApplicationActivity.current()
        XCTAssertFalse(snapshot.processNames.isEmpty)
    }
}

private final class LockedValues<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Value] = []
    var values: [Value] { lock.lock(); defer { lock.unlock() }; return storage }
    func appendAndCount(_ value: Value) -> Int {
        lock.lock(); defer { lock.unlock() }
        storage.append(value)
        return storage.count
    }
}
