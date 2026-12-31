import XCTest
import Darwin
@testable import LimpiaMacCore

final class BrowserCleanupTests: XCTestCase {
    private var fixture: URL!
    private let engine = CleanupEngine(activity: { ApplicationActivity() })

    override func setUpWithError() throws {
        fixture = FileSystemPath.physical(FileManager.default.temporaryDirectory)
            .appendingPathComponent("LimpiaMacBrowserTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: fixture.appendingPathComponent("Library"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        if let fixture { try FileManager.default.removeItem(at: fixture) }
    }
    private func file(_ path: String, old: Bool = true) throws -> URL {
        let url = fixture.appendingPathComponent("Library/" + path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 65, count: 8192).write(to: url)
        if old {
            let seconds = Int(Date().timeIntervalSince1970) - 45 * 86_400
            var times = [timeval(tv_sec: seconds, tv_usec: 0), timeval(tv_sec: seconds, tv_usec: 0)]
            XCTAssertEqual(utimes(url.path, &times), 0)
        }
        return url
    }
    private func scan(_ id: String) throws -> ScanResult {
        let category = try XCTUnwrap(BrowserCatalog.categories(homeDirectory: fixture).first { $0.id == id })
        return engine.scan([category], cancellation: CancellationFlag())
    }
    private func assertCleanup(_ snapshot: ScanResult, removes: [URL], preserves: [URL],
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(Set(snapshot.categories.flatMap(\.files).map(\.url)), Set(removes), file: file, line: line)
        let result = engine.clean(snapshot, selected: Set(snapshot.categories.filter { $0.category.supportsCleanup }.map(\.id)), cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, removes.count, file: file, line: line)
        XCTAssertTrue(result.issues.isEmpty, "\(result.issues)", file: file, line: line)
        for url in removes { XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.path, file: file, line: line) }
        for url in preserves { XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.path, file: file, line: line) }
    }

    func testChromeDiscoversProfilesAndKeepsPersonalData() throws {
        var caches: [URL] = [], personal: [URL] = []
        for profile in ["Default", "Profile 8", "Work profile"] {
            caches.append(try file("Caches/Google/Chrome/\(profile)/Cache/Cache_Data/entry"))
            caches.append(try file("Caches/Google/Chrome/\(profile)/Code Cache/js/entry"))
            caches.append(try file("Application Support/Google/Chrome/\(profile)/GPUCache/entry"))
            caches.append(try file("Application Support/Google/Chrome/\(profile)/DawnWebGPUCache/entry"))
            for name in ["History", "Bookmarks", "Cookies", "Login Data", "Preferences", "Sessions/session",
                         "Network/Cookies", "Local Storage/leveldb/data", "IndexedDB/data", "Extensions/extension",
                         "Service Worker/CacheStorage/site", "Service Worker/ScriptCache/script", "AutofillAiModelCache/model"] {
                personal.append(try file("Application Support/Google/Chrome/\(profile)/" + name))
            }
        }
        caches.append(try file("Application Support/Google/Chrome/ShaderCache/entry"))
        personal.append(try file("Application Support/Google/Chrome/Local State"))
        personal.append(try file("Application Support/Google/Chrome/Default/GPUCache/recent", old: false))
        assertCleanup(try scan("chrome"), removes: caches, preserves: personal)
    }

    func testFirefoxDiscoversProfilesWithoutReadingPersistentStorage() throws {
        var caches: [URL] = [], personal: [URL] = []
        for profile in ["abc.default-release", "xyz.work"] {
            for cache in ["cache2/entries/network", "startupCache/startup", "shader-cache/shader"] {
                caches.append(try file("Caches/Firefox/Profiles/\(profile)/" + cache))
            }
            caches.append(try file("Application Support/Firefox/Profiles/\(profile)/startupCache/entry"))
            for name in ["places.sqlite", "cookies.sqlite", "logins.json", "key4.db", "prefs.js",
                         "sessionstore.jsonlz4", "sessionstore-backups/session", "bookmarkbackups/bookmarks",
                         "storage/default/site", "OfflineCache/app", "extensions/addon"] {
                personal.append(try file("Application Support/Firefox/Profiles/\(profile)/" + name))
            }
            personal.append(try file("Caches/Firefox/Profiles/\(profile)/OfflineCache/data"))
        }
        personal.append(try file("Application Support/Firefox/profiles.ini"))
        assertCleanup(try scan("firefox"), removes: caches, preserves: personal)
    }

    func testSafariProfilesKeepCookiesSessionsAndOfflineSites() throws {
        let base = "Containers/com.apple.Safari/Data/Library/"
        let caches = try [
            "Caches/com.apple.Safari/WebKitCache/Version 17/entry",
            base + "Caches/com.apple.Safari/fsCachedData/entry",
            base + "Caches/WebKit/NetworkCache/Version 17/entry",
            base + "WebKit/WebsiteDataStore/ABC-123/NetworkCache/entry",
            base + "WebKit/WebsiteDataStore/DEF-456/MediaCache/entry",
            base + "Safari/Profiles/Work/Caches/WebKit/NetworkCache/entry"
        ].map { try file($0) }
        let personal = try [
            "Safari/History.db", "Safari/Bookmarks.plist", "Safari/LastSession.plist",
            base + "Cookies/Cookies.binarycookies", base + "Safari/Profiles/Work/History.db",
            base + "Safari/Profiles/Work/Sessions/session", base + "WebKit/WebsiteData/Default/site/LocalStorage/data",
            base + "Caches/WebKit/CacheStorage/offline", base + "Caches/WebKit/ServiceWorkers/script",
            base + "WebKit/WebsiteDataStore/ABC-123/Origins/site/database",
            base + "WebKit/WebsiteDataStore/ABC-123/CacheStorage/offline",
            base + "WebKit/WebsiteDataStore/ABC-123/Cookies.binarycookies",
            "Caches/com.apple.Safari/RemoteNotifications/subscription"
        ].map { try file($0) }
        assertCleanup(try scan("safari"), removes: caches, preserves: personal)
    }

    func testGeneralCategoriesCannotBypassBrowserRulesOrDoubleCount() throws {
        let chrome = try file("Caches/Google/Chrome/Default/Cache/entry")
        let safari = try file("Containers/com.apple.Safari/Data/Library/Caches/WebKit/NetworkCache/entry")
        let firefox = try file("Caches/Firefox/Profiles/a.default/cache2/entries/entry")
        let generic = try file("Caches/MyApp/cache")
        let unknownBrowserData = try file("Caches/Google/Chrome/Default/UnknownCache/database")
        let offline = try file("Containers/com.apple.Safari/Data/Library/Caches/WebKit/CacheStorage/site")
        let snapshot = engine.scan(CleanupCatalog.categories(homeDirectory: fixture), cancellation: CancellationFlag())
        XCTAssertEqual(snapshot.categories.first { $0.id == "chrome" }?.files.map(\.url), [chrome])
        XCTAssertEqual(snapshot.categories.first { $0.id == "safari" }?.files.map(\.url), [safari])
        XCTAssertEqual(snapshot.categories.first { $0.id == "firefox" }?.files.map(\.url), [firefox])
        XCTAssertEqual(snapshot.categories.first { $0.id == "caches" }?.files.map(\.url), [generic])
        XCTAssertTrue(snapshot.categories.first { $0.id == "containers" }?.files.isEmpty == true)
        assertCleanup(snapshot, removes: [chrome, safari, firefox, generic], preserves: [unknownBrowserData, offline])
    }

    func testBrowserSelectionDoesNotDeleteAnotherBrowser() throws {
        let chrome = try file("Caches/Google/Chrome/Profile 2/Cache/entry")
        let firefox = try file("Caches/Firefox/Profiles/a.default/cache2/entries/entry")
        let snapshot = engine.scan(BrowserCatalog.categories(homeDirectory: fixture), cancellation: CancellationFlag())
        let result = engine.clean(snapshot, selected: ["chrome"], cancellation: CancellationFlag())
        XCTAssertEqual(result.removedCount, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: chrome.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: firefox.path))
    }

    func testCacheNamesMustBeDirectoriesAtTheExpectedDepth() throws {
        let correct = try file("Caches/Google/Chrome/Default/Cache/entry")
        let extraLevel = try file("Application Support/Google/Chrome/Default/Backup/GPUCache/important")
        let fakeCacheFile = try file("Application Support/Google/Chrome/Profile 3/GPUCache")
        let fakeSubstring = try file("Application Support/Google/Chrome/Default/GPUCacheBackup/important")
        assertCleanup(try scan("chrome"), removes: [correct], preserves: [extraLevel, fakeCacheFile, fakeSubstring])
    }

    func testProfileSymlinksAreNotFollowedAndLateProfilesAreNotDeleted() throws {
        let original = try file("Caches/Google/Chrome/Default/Cache/entry")
        let outside = try file("Personal/Cache/important")
        let profileAlias = fixture.appendingPathComponent("Library/Caches/Google/Chrome/Profile 5")
        try FileManager.default.createSymbolicLink(at: profileAlias,
            withDestinationURL: fixture.appendingPathComponent("Library/Personal"))
        let snapshot = try scan("chrome")
        let late = try file("Caches/Google/Chrome/Profile 9/Cache/entry")
        assertCleanup(snapshot, removes: [original], preserves: [outside, late])
        XCTAssertEqual(try scan("chrome").categories[0].files.map(\.url), [late])
    }

    func testBrowserCategoriesStartUnselectedAndMissingBrowsersAreEmpty() {
        let categories = BrowserCatalog.categories(homeDirectory: fixture)
        XCTAssertEqual(categories.map(\.id), ["chrome", "safari", "firefox", "edge", "brave", "vivaldi", "opera", "chromium"])
        XCTAssertTrue(categories.allSatisfy { !$0.selectedByDefault && !$0.browserBundleIdentifiers.isEmpty })
        let result = engine.scan(categories, cancellation: CancellationFlag())
        XCTAssertTrue(result.categories.flatMap(\.files).isEmpty)
        XCTAssertTrue(result.issues.isEmpty)
    }
}
