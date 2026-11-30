import XCTest
@testable import DeskCore

final class PresetStoreTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!
    private var store: PresetStore!

    override func setUp() {
        super.setUp()
        suiteName = "DeskCoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        store = PresetStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testPresetRoundTrip() {
        store.save(heightCM: 97, slot: 2)
        XCTAssertEqual(store.height(slot: 2), 97)
        store.save(heightCM: 84, slot: 2)
        XCTAssertEqual(store.height(slot: 2), 84)
    }

    func testEmptySlot() {
        XCTAssertNil(store.height(slot: 1))
        XCTAssertNil(store.height(slot: 4))
    }

    func testSlotOutsideRangeIsIgnored() {
        store.save(heightCM: 90, slot: 0)
        store.save(heightCM: 91, slot: 5)
        XCTAssertNil(store.height(slot: 0))
        XCTAssertNil(store.height(slot: 5))
    }

    func testLastKnownHeightRoundTrip() {
        XCTAssertNil(store.lastKnownHeightCM)
        store.lastKnownHeightCM = 88
        XCTAssertEqual(store.lastKnownHeightCM, 88)
        store.lastKnownHeightCM = nil
        XCTAssertNil(store.lastKnownHeightCM)
    }
}
