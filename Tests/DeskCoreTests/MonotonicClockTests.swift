import XCTest
@testable import DeskCore

final class MonotonicClockTests: XCTestCase {
    func testClockNeverDecreasesAndAdvances() {
        let first = MonotonicClock.now()
        var previous = first

        for _ in 0..<100 {
            let next = MonotonicClock.now()
            XCTAssertGreaterThanOrEqual(next, previous)
            previous = next
        }

        Thread.sleep(forTimeInterval: 0.02)
        XCTAssertGreaterThan(MonotonicClock.now(), first)
    }
}
