import XCTest
@testable import PixelDial

final class WhiteBalanceTests: XCTestCase {
    private let calibration = RGBTable(red: [0, 0.51, 1], green: [0, 0.5, 0.96], blue: [0, 0.48, 0.92])
    func testZeroPreservesCalibration() { XCTAssertTrue(calibration.trimmed(0).matches(calibration)) }
    func testCoolAndWarmPreserveEndpointsAndOrdering() {
        let warmer = calibration.trimmed(1)
        XCTAssertEqual(warmer.red, calibration.red)
        XCTAssertLessThan(warmer.blue.last!, calibration.blue.last!)
        let cooler = calibration.trimmed(-1)
        XCTAssertEqual(cooler.blue, calibration.blue)
        XCTAssertLessThan(cooler.red.last!, calibration.red.last!)
        XCTAssertEqual(warmer.blue.first!, 0)
        XCTAssertTrue(zip(warmer.blue, warmer.blue.dropFirst()).allSatisfy { $0 <= $1 })
    }
    func testClampAndTableIdentity() {
        XCTAssertTrue(calibration.trimmed(99).matches(calibration.trimmed(1)))
        XCTAssertFalse(calibration.trimmed(-0.25).matches(calibration))
    }
}

