import XCTest
@testable import BreakReminder

final class WalkingPadTests: XCTestCase {
    /// Packets captured from a Tecofit CP-6380 (module name FS-…) with the belt at 1.0 km/h.
    func testParsesCapturedTreadmillData() throws {
        let walking = Data([0x8c, 0x05, 0x64, 0x00, 0x09, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                            0xff, 0xff, 0xff, 0x00, 0x1f, 0x00])
        let reading = try XCTUnwrap(FTMS.parseTreadmillData(walking))
        XCTAssertEqual(reading.speedKmh, 1.0, accuracy: 0.001)
        XCTAssertEqual(reading.distanceMeters, 9)
        XCTAssertEqual(reading.elapsedSeconds, 31)
        XCTAssertTrue(reading.isWalking)
    }

    func testIdlePadReportsZeroSpeed() throws {
        let idle = Data([0x8c, 0x05, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                         0xff, 0xff, 0xff, 0x00, 0x00, 0x00])
        let reading = try XCTUnwrap(FTMS.parseTreadmillData(idle))
        XCTAssertEqual(reading.speedKmh, 0)
        XCTAssertFalse(reading.isWalking)
    }

    func testContinuationPacketCarriesNoSpeed() {
        // The pad sends a second packet with the "more data" flag set after each reading.
        XCTAssertNil(FTMS.parseTreadmillData(Data([0x01, 0x20, 0x00, 0x00, 0x00])))
    }

    func testSpeedOnlyAndTruncatedPackets() throws {
        let speedOnly = try XCTUnwrap(FTMS.parseTreadmillData(Data([0x00, 0x00, 0xc8, 0x00])))
        XCTAssertEqual(speedOnly.speedKmh, 2.0, accuracy: 0.001)
        XCTAssertNil(speedOnly.distanceMeters)
        XCTAssertNil(FTMS.parseTreadmillData(Data([0x00, 0x00, 0xc8])))
        // Announces distance but is cut short: speed survives, distance does not.
        let cut = try XCTUnwrap(FTMS.parseTreadmillData(Data([0x04, 0x00, 0x64, 0x00, 0x09, 0x00])))
        XCTAssertEqual(cut.speedKmh, 1.0, accuracy: 0.001)
        XCTAssertNil(cut.distanceMeters)
    }

    func testActivityFollowsConnectionAndSpeed() {
        let moving = TreadmillReading(speedKmh: 1.5)
        let stopped = TreadmillReading(speedKmh: 0)
        XCTAssertEqual(WalkingPadMonitor.activity(status: .connected, reading: moving), .walking)
        XCTAssertEqual(WalkingPadMonitor.activity(status: .connected, reading: stopped), .onPad)
        XCTAssertEqual(WalkingPadMonitor.activity(status: .connected, reading: nil), .onPad)
        XCTAssertEqual(WalkingPadMonitor.activity(status: .waiting, reading: moving), .absent)
        XCTAssertEqual(WalkingPadMonitor.activity(status: .off, reading: nil), .absent)
    }
}
