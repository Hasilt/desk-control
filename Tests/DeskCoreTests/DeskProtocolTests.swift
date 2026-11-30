import XCTest
@testable import DeskCore

final class DeskProtocolTests: XCTestCase {
    func testStoppedFrame() {
        let reading = DeskProtocol.decode(Data([0x99, 0x40, 0x01, 0x4C, 0x26]))
        XCTAssertEqual(reading, DeskReading(status: .stopped, heightCM: 76))
    }

    func testMovingUpFrame() {
        let reading = DeskProtocol.decode(Data([0x99, 0x42, 0x01, 0x4C, 0x28]))
        XCTAssertEqual(reading, DeskReading(status: .movingUp, heightCM: 76))
    }

    func testMovingDownFrame() {
        let reading = DeskProtocol.decode(Data([0x99, 0x41, 0x01, 0x4F, 0x2A]))
        XCTAssertEqual(reading, DeskReading(status: .movingDown, heightCM: 79))
    }

    func testBadChecksumIsNil() {
        XCTAssertNil(DeskProtocol.decode(Data([0x99, 0x40, 0x01, 0x4C, 0x27])))
    }

    func testWrongLengthIsNil() {
        XCTAssertNil(DeskProtocol.decode(Data([0x99, 0x40, 0x01, 0x4C])))
        XCTAssertNil(DeskProtocol.decode(Data([0x99, 0x40, 0x01, 0x4C, 0x26, 0x00])))
    }

    func testWrongHeaderIsNil() {
        XCTAssertNil(DeskProtocol.decode(Data([0x98, 0x40, 0x01, 0x4C, 0x25])))
    }

    func testTrustedHeightRange() {
        XCTAssertEqual(DeskProtocol.trustedHeightRange, 30...200)
        XCTAssertFalse(DeskProtocol.trustedHeightRange.contains(0))
        XCTAssertFalse(DeskProtocol.trustedHeightRange.contains(29))
        XCTAssertTrue(DeskProtocol.trustedHeightRange.contains(30))
        XCTAssertTrue(DeskProtocol.trustedHeightRange.contains(200))
        XCTAssertFalse(DeskProtocol.trustedHeightRange.contains(201))
        XCTAssertFalse(DeskProtocol.trustedHeightRange.contains(255))
    }

    func testCommandFrames() {
        XCTAssertEqual([UInt8](DeskCommand.up.data), [0xD9, 0xFF, 0x01, 0x00, 0x59])
        XCTAssertEqual([UInt8](DeskCommand.down.data), [0xD9, 0xFF, 0x02, 0x00, 0x5A])
        XCTAssertEqual([UInt8](DeskCommand.stop.data), [0xD9, 0xFF, 0x00, 0x00, 0x58])
    }
}
