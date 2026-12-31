import XCTest
@testable import LimpiaMacCore

final class DiskServiceTests: XCTestCase {
    func testUsedSpaceIsTotalMinusFree() throws {
        let disk = try DiskService.snapshot(attributes: [.systemSize: NSNumber(value: 500_000_000_000),
                                                         .systemFreeSize: NSNumber(value: 125_000_000_000)])
        XCTAssertEqual(disk.used, 375_000_000_000)
        XCTAssertEqual(disk.usedFraction, 0.75)
        XCTAssertEqual(disk.used + disk.free, disk.total)
    }

    func testFullAndEmptyDiskFractions() throws {
        let full = try DiskService.snapshot(attributes: [.systemSize: NSNumber(value: 100), .systemFreeSize: NSNumber(value: 0)])
        let empty = try DiskService.snapshot(attributes: [.systemSize: NSNumber(value: 100), .systemFreeSize: NSNumber(value: 100)])
        XCTAssertEqual(full.usedFraction, 1)
        XCTAssertEqual(empty.usedFraction, 0)
    }

    func testMissingAndInvalidReadingsAreRejected() {
        XCTAssertThrowsError(try DiskService.snapshot(attributes: [:]))
        for (total, free) in [(0, 0), (-1, 0), (100, -1), (100, 101)] {
            XCTAssertThrowsError(try DiskService.snapshot(attributes: [.systemSize: NSNumber(value: total),
                                                                       .systemFreeSize: NSNumber(value: free)]))
        }
    }

    func testGigabytesAlwaysUsesDecimalGBWithOneDecimal() {
        let locale = Locale(identifier: "en_US_POSIX")
        XCTAssertEqual(DisplaySize.gigabytes(0, locale: locale), "0.0 GB")
        XCTAssertEqual(DisplaySize.gigabytes(125_500_000_000, locale: locale), "125.5 GB")
        XCTAssertEqual(DisplaySize.gigabytes(1_000_000_000, locale: locale), "1.0 GB")
        XCTAssertEqual(DisplaySize.gigabytes(1_000_000_000, locale: Locale(identifier: "es_CL")), "1,0 GB")
    }

    func testRealVolumeSnapshotIsConsistent() throws {
        let disk = try DiskService.snapshot()
        XCTAssertGreaterThan(disk.total, 0)
        XCTAssertGreaterThanOrEqual(disk.free, 0)
        XCTAssertLessThanOrEqual(disk.free, disk.total)
        XCTAssertEqual(disk.free + disk.used, disk.total)
    }
}
