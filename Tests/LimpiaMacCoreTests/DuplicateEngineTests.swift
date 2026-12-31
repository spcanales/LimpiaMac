import XCTest
import CryptoKit
import Darwin
@testable import LimpiaMacCore

final class DuplicateEngineTests: XCTestCase {
    private var fixture: URL!
    private var root: URL { fixture.appendingPathComponent("Files") }
    private let engine = DuplicateEngine()
    private let fm = FileManager.default

    override func setUpWithError() throws {
        fixture = URL(fileURLWithPath: "/private/tmp/LimpiaMacDuplicates-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: fixture.appendingPathComponent("Trash"), withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws {
        if let fixture { try fm.removeItem(at: fixture) }
    }
    @discardableResult private func file(_ name: String, byte: UInt8 = 65, count: Int = 8192) throws -> URL {
        let url = root.appendingPathComponent(name)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: byte, count: count).write(to: url)
        return url
    }
    private func scan(roots: [URL]? = nil, kinds: Set<DuplicateKind> = Set(DuplicateKind.allCases)) -> DuplicateScan {
        engine.scan(roots: roots ?? [root], kinds: kinds, cancellation: CancellationFlag())
    }
    private func trash(_ scan: DuplicateScan, _ selection: Set<String>, flag: CancellationFlag = CancellationFlag()) -> DuplicateTrashResult {
        engine.moveToTrash(scan, selected: selection, cancellation: flag) { url in
            try self.fm.moveItem(at: url, to: self.fixture.appendingPathComponent("Trash/" + UUID().uuidString))
        }
    }

    func testRenamedIdenticalFilesAreGroupedByFullSHA256() throws {
        let a = try file("a.zip"), b = try file("Other/renamed.DMG")
        _ = try file("different.zip", byte: 66)
        let result = scan()
        XCTAssertEqual(result.scannedFiles, 3)
        XCTAssertEqual(result.hashedFiles, 3)
        XCTAssertEqual(result.groups.count, 1)
        let group = try XCTUnwrap(result.groups.first)
        XCTAssertEqual(Set(group.files.map(\.url)), Set([a, b]))
        XCTAssertEqual(group.hash, SHA256.hash(data: Data(repeating: 65, count: 8192)).map { String(format: "%02x", $0) }.joined())
        XCTAssertTrue(result.issues.isEmpty, "\(result.issues)")
        XCTAssertEqual(group.recoverableBytes, group.files.map(\.allocatedBytes).max())
    }

    func testHashesIncludeLastPartialChunk() throws {
        let length = 2 * 1024 * 1024 + 7
        try file("large.iso", count: length)
        try file("copy.iso", count: length)
        let other = try file("other.iso", count: length)
        let handle = try FileHandle(forWritingTo: other)
        try handle.seek(toOffset: UInt64(length - 1))
        try handle.write(contentsOf: Data([0]))
        try handle.close()
        let result = scan()
        XCTAssertEqual(result.hashedFiles, 3)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(result.groups.first?.files.count, 2)
        XCTAssertFalse(result.groups.flatMap(\.files).contains { $0.url == other })
    }

    func testUniqueSizesUnsupportedTypesAndEmptyFilesAreNotHashed() throws {
        try file("unique.zip")
        try file("another.dmg", count: 12345)
        try file("document.txt")
        try file("empty.iso", count: 0)
        let result = scan()
        XCTAssertEqual(result.scannedFiles, 2)
        XCTAssertEqual(result.hashedFiles, 0)
        XCTAssertTrue(result.groups.isEmpty)
    }

    func testKindsFilterAndExtensionCaseInsensitivity() throws {
        try file("photo.JPG"); try file("photo2.jpeg")
        try file("installer.pkg"); try file("movie.mov")
        let result = scan(kinds: [.images])
        XCTAssertEqual(result.scannedFiles, 2)
        XCTAssertEqual(result.groups.first?.files.count, 2)
        XCTAssertTrue(scan(kinds: []).groups.isEmpty)
    }

    func testHashReadsBeyondFirstMegabyte() throws {
        try file("first.mp4", count: 2 * 1024 * 1024 + 1)
        let other = try file("second.mp4", count: 2 * 1024 * 1024 + 1)
        let handle = try FileHandle(forWritingTo: other)
        try handle.seekToEnd(); try handle.seek(toOffset: 2 * 1024 * 1024)
        try handle.write(contentsOf: Data([66])); try handle.close()
        let result = scan()
        XCTAssertEqual(result.hashedFiles, 2)
        XCTAssertTrue(result.groups.isEmpty)
    }

    func testPackagesHiddenFoldersAndBuildTreesAreExcluded() throws {
        try file("keep.zip"); try file("copy.zip")
        for folder in ["Photo.photoslibrary", "App.app", "Package.pkg", ".hidden", "node_modules", "build", "vendor"] {
            try file(folder + "/nested.zip")
        }
        try file(".hidden.zip")
        XCTAssertEqual(scan().scannedFiles, 2)
        XCTAssertTrue(scan(roots: [root.appendingPathComponent("Photo.photoslibrary")]).groups.isEmpty)
        XCTAssertTrue(scan(roots: [root.appendingPathComponent("node_modules")]).groups.isEmpty)
        XCTAssertFalse(DuplicateEngine.allowedDirectory(URL(fileURLWithPath: "/System")))
        XCTAssertFalse(DuplicateEngine.allowedDirectory(fm.homeDirectoryForCurrentUser.appendingPathComponent("Library")))
    }

    func testLinksAreSkippedAndOverlappingRootsAreNotCountedTwice() throws {
        let a = try file("a.zip"), b = try file("Nested/b.zip")
        let hard = try file("hard.zip")
        try fm.linkItem(at: hard, to: root.appendingPathComponent("hard2.zip"))
        try fm.createSymbolicLink(at: root.appendingPathComponent("link.zip"), withDestinationURL: a)
        try fm.createSymbolicLink(at: root.appendingPathComponent("linked-folder"), withDestinationURL: b.deletingLastPathComponent())
        let result = scan(roots: [root, root.appendingPathComponent("Nested"), root])
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(Set(result.groups.flatMap(\.files).map(\.url)), Set([a, b]))
        XCTAssertEqual(result.scannedFiles, 2)
    }

    func testResourceForkIsNotIgnored() throws {
        let a = try file("a.jpg")
        try file("b.jpg")
        let bytes: [UInt8] = [1, 2, 3]
        let status = bytes.withUnsafeBytes { setxattr(a.path, "com.apple.ResourceFork", $0.baseAddress, $0.count, 0, 0) }
        XCTAssertEqual(status, 0)
        let result = scan()
        XCTAssertTrue(result.groups.isEmpty)
        XCTAssertFalse(result.issues.isEmpty)
    }

    func testOnlySelectedCopyMovesAndLateFilesRemain() throws {
        let keep = try file("keep.zip"), remove = try file("remove.zip")
        let snapshot = scan()
        let late = try file("late.zip")
        let result = trash(snapshot, [remove.path])
        XCTAssertEqual(result.movedCount, 1)
        XCTAssertTrue(result.issues.isEmpty, "\(result.issues)")
        XCTAssertTrue(fm.fileExists(atPath: keep.path))
        XCTAssertTrue(fm.fileExists(atPath: late.path))
        XCTAssertFalse(fm.fileExists(atPath: remove.path))
    }

    func testSelectingAllCopiesIsRejected() throws {
        let a = try file("a.iso"), b = try file("b.iso")
        let result = trash(scan(), [a.path, b.path])
        XCTAssertEqual(result.movedCount, 0)
        XCTAssertFalse(result.issues.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: a.path)); XCTAssertTrue(fm.fileExists(atPath: b.path))
    }

    func testChangedTargetIsPreserved() throws {
        try file("keep.zip"); let target = try file("target.zip")
        let snapshot = scan()
        try Data(repeating: 66, count: 8192).write(to: target)
        let result = trash(snapshot, [target.path])
        XCTAssertEqual(result.movedCount, 0)
        XCTAssertFalse(result.issues.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: target.path))
    }

    func testMissingKeeperProtectsRemainingCopy() throws {
        let keep = try file("keep.zip"), target = try file("target.zip")
        let snapshot = scan()
        try fm.removeItem(at: keep)
        XCTAssertEqual(trash(snapshot, [target.path]).movedCount, 0)
        XCTAssertTrue(fm.fileExists(atPath: target.path))
    }

    func testChangedKeeperProtectsRemainingCopy() throws {
        let keep = try file("keep.zip"), target = try file("target.zip")
        let snapshot = scan()
        try Data(repeating: 66, count: 8192).write(to: keep)
        XCTAssertEqual(trash(snapshot, [target.path]).movedCount, 0)
        XCTAssertTrue(fm.fileExists(atPath: target.path))
    }

    func testReplacedDirectoryCannotRedirectTrash() throws {
        try file("keep.zip"); let target = try file("Nested/target.zip")
        let snapshot = scan()
        let movedDirectory = fixture.appendingPathComponent("Original")
        try fm.moveItem(at: target.deletingLastPathComponent(), to: movedDirectory)
        try fm.createSymbolicLink(at: target.deletingLastPathComponent(), withDestinationURL: movedDirectory)
        let result = trash(snapshot, [target.path])
        XCTAssertEqual(result.movedCount, 0)
        XCTAssertTrue(fm.fileExists(atPath: movedDirectory.appendingPathComponent("target.zip").path))
    }

    func testKeeperIsRecheckedBetweenMoves() throws {
        let keep = try file("a.zip"), b = try file("b.zip"), c = try file("c.zip")
        let result = engine.moveToTrash(scan(), selected: [b.path, c.path], cancellation: CancellationFlag()) { url in
            try self.fm.moveItem(at: url, to: self.fixture.appendingPathComponent("Trash/first.zip"))
            try self.fm.removeItem(at: keep)
        }
        XCTAssertEqual(result.movedCount, 1)
        XCTAssertTrue(fm.fileExists(atPath: c.path))
    }

    func testTrashFailureNeverFallsBackToDeletion() throws {
        try file("keep.zip"); let target = try file("target.zip")
        let result = engine.moveToTrash(scan(), selected: [target.path], cancellation: CancellationFlag()) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }
        XCTAssertEqual(result.movedCount, 0)
        XCTAssertFalse(result.issues.isEmpty)
        XCTAssertTrue(fm.fileExists(atPath: target.path))
    }

    func testCancellationAndEmptySelectionNeverMove() throws {
        try file("keep.zip"); let target = try file("target.zip")
        let snapshot = scan()
        let flag = CancellationFlag(); flag.cancel()
        XCTAssertEqual(trash(snapshot, [target.path], flag: flag).movedCount, 0)
        XCTAssertEqual(trash(snapshot, []).movedCount, 0)
        let cancelled = engine.scan(roots: [root], kinds: [.archives], cancellation: flag)
        XCTAssertTrue(cancelled.cancelled)
        XCTAssertEqual(trash(cancelled, [target.path]).movedCount, 0)
        XCTAssertTrue(fm.fileExists(atPath: target.path))
    }

    func testPreviewSelectionDefaultsToMediaAndHonorsSelectedCopy() throws {
        try file("a.zip"); let image = try file("b.jpg"), video = try file("c.mp4")
        let group = try XCTUnwrap(scan().groups.first)
        XCTAssertEqual(group.previewFile(preferredID: nil)?.url, image)
        XCTAssertEqual(group.previewFile(preferredID: video.path)?.url, video)
        XCTAssertEqual(group.previewFile(preferredID: "a different group")?.url, image)
        XCTAssertNil(group.previewFile(preferredID: root.appendingPathComponent("a.zip").path))
        XCTAssertEqual(group.files.count, 3)
    }

    func testPreviewDoesNotOpenArchives() throws {
        try file("a.zip"); try file("b.zip")
        let group = try XCTUnwrap(scan().groups.first)
        XCTAssertNil(group.previewFile(preferredID: nil))
        XCTAssertThrowsError(try engine.validatedPreviewURL(for: group.files[0]))
    }

    func testPreviewValidationIsReadOnlyForImagesAndVideos() throws {
        let image = try file("a.jpg"), video = try file("b.mov")
        let group = try XCTUnwrap(scan().groups.first)
        for copy in group.files {
            XCTAssertEqual(try engine.validatedPreviewURL(for: copy), copy.url)
            XCTAssertEqual(try Data(contentsOf: copy.url), Data(repeating: 65, count: 8192))
        }
        XCTAssertTrue(fm.fileExists(atPath: image.path)); XCTAssertTrue(fm.fileExists(atPath: video.path))
    }

    func testPreviewRejectsChangedOrMissingFiles() throws {
        let a = try file("a.jpg"), b = try file("b.jpg")
        let group = try XCTUnwrap(scan().groups.first)
        try Data(repeating: 66, count: 8192).write(to: a)
        try fm.removeItem(at: b)
        for copy in group.files { XCTAssertThrowsError(try engine.validatedPreviewURL(for: copy)) }
    }

    func testPreviewRejectsReplacedFileSymlink() throws {
        let a = try file("a.jpg"), b = try file("b.jpg")
        let snapshot = try XCTUnwrap(scan().groups.first?.files.first { $0.url == a })
        try fm.removeItem(at: a)
        try fm.createSymbolicLink(at: a, withDestinationURL: b)
        XCTAssertThrowsError(try engine.validatedPreviewURL(for: snapshot))
    }

    func testPreviewRejectsReplacedParentDirectory() throws {
        try file("a.jpg"); let b = try file("Nested/b.jpg")
        let snapshot = try XCTUnwrap(scan().groups.first?.files.first { $0.url == b })
        let movedDirectory = fixture.appendingPathComponent("Moved")
        try fm.moveItem(at: b.deletingLastPathComponent(), to: movedDirectory)
        try fm.createSymbolicLink(at: b.deletingLastPathComponent(), withDestinationURL: movedDirectory)
        XCTAssertThrowsError(try engine.validatedPreviewURL(for: snapshot))
    }
}
