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

    func testInvalidHeightsAreIgnoredOnSaveAndLoad() {
        for height in [0, 255, 29, 201] {
            store.save(heightCM: height, slot: 1)
            XCTAssertNil(store.height(slot: 1), "slot accepted \(height)")
            store.lastKnownHeightCM = height
            XCTAssertNil(store.lastKnownHeightCM, "last known accepted \(height)")
        }

        for height in [30, 200] {
            store.save(heightCM: height, slot: 1)
            XCTAssertEqual(store.height(slot: 1), height)
            store.lastKnownHeightCM = height
            XCTAssertEqual(store.lastKnownHeightCM, height)
        }
    }

    func testInvalidStoredHeightsLoadAsNil() {
        defaults.set(29, forKey: "DeskControl.preset.1")
        defaults.set(201, forKey: "DeskControl.preset.2")
        defaults.set(0, forKey: "DeskControl.lastKnownHeightCM")

        XCTAssertNil(store.height(slot: 1))
        XCTAssertNil(store.height(slot: 2))
        XCTAssertNil(store.lastKnownHeightCM)
    }
}
