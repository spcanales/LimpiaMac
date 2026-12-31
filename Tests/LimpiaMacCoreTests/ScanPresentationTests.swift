import XCTest
import Darwin
@testable import LimpiaMacCore

final class ScanPresentationTests: XCTestCase {
    private func category(_ id: String, native: Bool = false, measured: Bool = true,
                          allocated: [Int64] = [], observed: Int64 = 0,
                          issues: [ScanIssue] = []) -> CategoryScan {
        let root = URL(fileURLWithPath: "/synthetic/" + id)
        let definition = CleanupCategory(id: id, title: id, subtitle: "", symbol: "folder",
                                         roots: measured ? [root] : [], selectedByDefault: true,
                                         strategy: native ? .nativeMaintenance : .files)
        let files = allocated.enumerated().map { index, size in
            CleanupFile(url: root.appendingPathComponent(String(index)), allocatedBytes: size,
                        root: root, directories: [],
                        stamp: FileStamp(identity: NodeIdentity(device: 1, inode: UInt64(index + 1)),
                                         size: size, modifiedSeconds: 0, modifiedNanos: 0,
                                         changedSeconds: 0, changedNanos: 0))
        }
        return CategoryScan(category: definition, files: files, issues: issues, skipped: 0,
                            observedBytes: observed, observedFileCount: files.count)
    }

    private func result(_ categories: [CategoryScan], cancelled: Bool = false) -> ScanResult {
        ScanResult(categories: categories, date: Date(), cancelled: cancelled)
    }

    func testEmptyAndZeroSizeCategoriesAreHidden() {
        XCTAssertTrue(result([]).visibleCategories.isEmpty)
        let scan = result([category("empty"), category("native-empty", native: true)])
        XCTAssertTrue(scan.visibleCategories.isEmpty)
        XCTAssertTrue(scan.visibleCleanupCategories.isEmpty)
        XCTAssertTrue(scan.visibleMaintenanceCategories.isEmpty)
        XCTAssertEqual(scan.categories.count, 2)
    }

    func testObservedButIneligibleFilesDoNotCreateCleanupRows() {
        let item = category("recent-or-protected", observed: 8192)
        XCTAssertEqual(item.displayBytes, 0)
        XCTAssertTrue(result([item]).visibleCategories.isEmpty)
    }

    func testFilesWithoutAllocatedSpaceCannotCreateSelectableRows() {
        let item = category("sparse", allocated: [0, 0], observed: 8192)
        XCTAssertFalse(item.files.isEmpty)
        XCTAssertTrue(item.category.selectedByDefault)
        XCTAssertTrue(result([item]).visibleCleanupCategories.isEmpty)
    }

    func testCleanupRowUsesEligibleBytesNotObservedBytes() {
        let item = category("cache", allocated: [4096, 8192], observed: 32768)
        XCTAssertEqual(item.displayBytes, 12288)
        XCTAssertEqual(result([item]).visibleCleanupCategories.map(\.id), ["cache"])
    }

    func testNativeRowsRequireMeasuredBytesAndRemainNonSelectable() {
        let scan = result([category("measured", native: true, observed: 16384),
                           category("unknown", native: true, measured: false)])
        XCTAssertEqual(scan.visibleCategories.map(\.id), ["measured"])
        XCTAssertEqual(scan.visibleMaintenanceCategories.first?.displayBytes, 16384)
        XCTAssertTrue(scan.visibleCleanupCategories.isEmpty)
        XCTAssertFalse(scan.visibleCategories[0].category.selectedByDefault)
        XCTAssertEqual(scan.bytes, 0)
    }

    func testVisibleGroupsPreserveOrderAndCleanupTotal() {
        let scan = result([category("empty"), category("first", allocated: [8192]),
                           category("native", native: true, observed: 65536),
                           category("second", allocated: [4096]), category("recent", observed: 16384)])
        XCTAssertEqual(scan.visibleCategories.map(\.id), ["first", "native", "second"])
        XCTAssertEqual(scan.visibleCleanupCategories.map(\.id), ["first", "second"])
        XCTAssertEqual(scan.visibleMaintenanceCategories.map(\.id), ["native"])
        XCTAssertEqual(scan.bytes, 12288)
        XCTAssertEqual(scan.categories.count, 5)
    }

    func testOnlyKnownCodesIdentifyAccessIssues() {
        let path = URL(fileURLWithPath: "/synthetic/denied")
        XCTAssertEqual(ScanIssue(path, code: EPERM).kind, .systemRestriction)
        XCTAssertEqual(ScanIssue(path, code: EACCES).kind, .filePermission)
        XCTAssertEqual(ScanIssue(path, code: ENOENT).kind, .other)
        XCTAssertEqual(ScanIssue(path, code: ELOOP).kind, .other)
        XCTAssertEqual(ScanIssue(path: path.path, message: "Operation not permitted").kind, .other)
    }

    func testFoundationErrorPreservesUnderlyingRestriction() {
        let path = URL(fileURLWithPath: "/synthetic/denied")
        let cause = NSError(domain: NSPOSIXErrorDomain, code: Int(EPERM))
        let wrapped = NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoPermissionError,
                              userInfo: [NSUnderlyingErrorKey: cause])
        XCTAssertEqual(ScanIssue(path, error: wrapped).kind, .systemRestriction)
        XCTAssertEqual(ScanIssue(path, error: CocoaError(.fileReadNoPermission)).kind, .filePermission)
        XCTAssertEqual(ScanIssue(path, error: CocoaError(.fileReadNoSuchFile)).kind, .other)
    }

    func testDistinctIssuesPreserveDifferentReasonsOnOnePath() {
        let path = URL(fileURLWithPath: "/synthetic/file")
        let first = ScanIssue(path, code: EPERM)
        let second = ScanIssue(path, code: EACCES)
        let combined = ScanIssue.distinct([first, ScanIssue(path, code: EPERM), second])
        XCTAssertEqual(combined.map(\.id), [first.id, second.id])
    }

    func testRepeatedAccessFailuresAppearOnceWithoutHidingOtherErrors() {
        let first = ScanIssue(path: "/synthetic/app", message: "Access denied")
        let repeated = ScanIssue(path: first.path, message: first.message)
        let other = ScanIssue(path: first.path, message: "Directory changed")
        let scan = result([category("cache", issues: [first]), category("logs", issues: [repeated, other])])
        XCTAssertEqual(scan.issues.map(\.id), [first.id, other.id])
        XCTAssertEqual(scan.categories.last?.issues.count, 2)
    }

    func testIssuesRemainAvailableWhenEveryRowIsHidden() {
        let issue = ScanIssue(path: "/synthetic/denied", message: "Permission denied")
        let scan = result([category("denied", issues: [issue])])
        XCTAssertTrue(scan.visibleCategories.isEmpty)
        XCTAssertEqual(scan.issues.map(\.id), [issue.id])
        XCTAssertEqual(scan.issues.first?.path, issue.path)
    }

    func testCancelledScanKeepsPartialRowsAndDiagnostics() {
        let issue = ScanIssue(path: "/synthetic/denied", message: "Permission denied")
        let scan = result([category("empty", issues: [issue]), category("partial", allocated: [8192])],
                          cancelled: true)
        XCTAssertTrue(scan.cancelled)
        XCTAssertEqual(scan.visibleCategories.map(\.id), ["partial"])
        XCTAssertEqual(scan.issues.map(\.id), [issue.id])
        XCTAssertEqual(scan.bytes, 8192)
    }

    func testSmallButNonzeroAllocationsAreNotHidden() {
        let scan = result([category("small", allocated: [512])])
        XCTAssertEqual(scan.visibleCleanupCategories.map(\.id), ["small"])
        XCTAssertEqual(scan.visibleCategories[0].displayBytes, 512)
    }
}
