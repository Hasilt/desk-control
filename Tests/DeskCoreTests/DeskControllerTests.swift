import XCTest
@testable import DeskCore

@MainActor
private final class FakeLink: DeskLink {
    var state: LinkState = .ready
    var onState: ((LinkState) -> Void)?
    var onReading: ((DeskReading) -> Void)?
    var sent: [DeskCommand] = []
    var starts = 0

    func start() {
        starts += 1
    }

    func send(_ command: DeskCommand) {
        sent.append(command)
    }

    func become(_ newState: LinkState) {
        state = newState
        onState?(newState)
    }

    func read(_ status: DeskStatus, _ height: Int) {
        onReading?(DeskReading(status: status, heightCM: height))
    }
}

private final class FakeClock {
    var now: TimeInterval = 1_000
}

@MainActor
private final class Harness {
    let suite: String
    let defaults: UserDefaults
    let presets: PresetStore
    let clock = FakeClock()
    let link = FakeLink()
    private(set) var controller: DeskController

    init(config: MotionConfig = .init()) {
        suite = "DeskCoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        presets = PresetStore(defaults: defaults)
        controller = DeskController(
            link: link,
            presets: presets,
            config: config,
            now: { [clock] in clock.now }
        )
    }

    func remakeController(config: MotionConfig = .init()) {
        controller = DeskController(
            link: link,
            presets: presets,
            config: config,
            now: { [clock] in clock.now }
        )
    }

    func tick(_ seconds: Double = 0.05) {
        clock.now += seconds
        controller.tick()
    }

    func advance(_ seconds: Double, step: Double = 0.05) {
        var remaining = seconds
        while remaining > 0.000_001 {
            let amount = min(step, remaining)
            clock.now += amount
            controller.tick()
            remaining -= amount
        }
    }

    func read(_ status: DeskStatus, _ height: Int) {
        link.read(status, height)
    }

    func read(after seconds: Double, _ status: DeskStatus, _ height: Int) {
        clock.now += seconds
        link.read(status, height)
    }

    var stops: Int {
        link.sent.filter { $0 == .stop }.count
    }

    var moves: [DeskCommand] {
        link.sent.filter { $0 != .stop }
    }

    var activity: Activity {
        controller.snapshot.activity
    }

    var message: String? {
        controller.snapshot.message
    }
}

final class DeskControllerTests: XCTestCase {
    @MainActor
    func testMovementOnlyWhenReady() {
        let h = Harness()
        h.link.become(.searching)
        h.controller.holdBegan(.up)
        XCTAssertTrue(h.link.sent.isEmpty)

        h.link.become(.ready)
        h.controller.holdBegan(.up)
        XCTAssertEqual(h.link.sent, [.up])
    }

    @MainActor
    func testHoldRepeatsEveryHundredMilliseconds() {
        let h = Harness()
        h.controller.holdBegan(.up)
        XCTAssertEqual(h.moves, [.up])

        h.tick(0.05)
        XCTAssertEqual(h.moves, [.up])
        h.tick(0.05)
        XCTAssertEqual(h.moves, [.up, .up])
        h.tick(0.1)
        XCTAssertEqual(h.moves, [.up, .up, .up])
    }

    @MainActor
    func testHoldEndSendsStopBurst() {
        let h = Harness()
        h.controller.holdBegan(.down)
        h.link.sent.removeAll()

        h.controller.holdEnded()
        XCTAssertEqual(h.stops, 1)
        h.tick(0.1)
        XCTAssertEqual(h.stops, 2)
        h.tick(0.1)
        XCTAssertEqual(h.stops, 3)
        h.tick(0.2)
        XCTAssertEqual(h.stops, 3)
    }

    @MainActor
    func testHoldEndedWithoutHoldSendsNothing() {
        let h = Harness()
        h.controller.holdEnded()
        XCTAssertTrue(h.link.sent.isEmpty)
    }

    @MainActor
    func testNoMoveAfterMoveEnds() {
        let h = Harness()
        h.controller.holdBegan(.up)
        h.controller.holdEnded()
        h.advance(0.3)
        h.link.sent.removeAll()

        h.advance(1.0)
        XCTAssertTrue(h.link.sent.isEmpty)
    }

    @MainActor
    func testNewMoveCancelsPendingStops() {
        let h = Harness()
        h.controller.holdBegan(.up)
        h.controller.holdEnded()
        XCTAssertEqual(h.stops, 1)
        h.link.sent.removeAll()

        h.controller.holdBegan(.down)
        XCTAssertEqual(h.link.sent, [.down])
        h.advance(0.25)
        XCTAssertFalse(h.link.sent.contains(.stop))
        XCTAssertTrue(h.link.sent.allSatisfy { $0 == .down })
    }

    @MainActor
    func testEmptyPresetDoesNothing() {
        let h = Harness()
        h.controller.goToPreset(2)
        XCTAssertTrue(h.link.sent.isEmpty)
        XCTAssertEqual(h.activity, .idle)
    }

    @MainActor
    func testPresetWithoutLiveReadingWakesThenMoves() {
        let h = Harness()
        h.presets.save(heightCM: 90, slot: 1)

        h.controller.goToPreset(1)
        XCTAssertEqual(h.link.sent, [.stop])
        XCTAssertEqual(h.activity, .waking)

        h.read(after: 0.5, .stopped, 84)
        XCTAssertEqual(h.activity, .preset(slot: 1, targetCM: 90))
        XCTAssertEqual(h.link.sent, [.stop, .up])
    }

    @MainActor
    func testPresetWakeRequiresLiveStoppedReadingWithinThreeSeconds() {
        let h = Harness()
        h.presets.save(heightCM: 90, slot: 1)
        h.controller.goToPreset(1)

        h.read(after: 1.0, .movingUp, 84)
        XCTAssertEqual(h.activity, .waking)

        h.read(after: 1.9, .stopped, 84)
        XCTAssertEqual(h.activity, .preset(slot: 1, targetCM: 90))
        XCTAssertEqual(h.moves, [.up])
    }

    @MainActor
    func testPresetWakeTimeoutShowsMessageAndDoesNotMove() {
        let h = Harness()
        h.presets.save(heightCM: 90, slot: 1)
        h.controller.goToPreset(1)

        h.advance(3.05)
        XCTAssertEqual(h.message, "Desk not responding")
        XCTAssertEqual(h.activity, .idle)
        XCTAssertTrue(h.moves.isEmpty)
        XCTAssertEqual(h.stops, 1)
    }

    @MainActor
    func testPresetNoMoveWithinOneCentimetre() {
        let h = Harness()
        h.presets.save(heightCM: 91, slot: 1)
        h.read(.stopped, 90)

        h.controller.goToPreset(1)
        XCTAssertTrue(h.link.sent.isEmpty)
        XCTAssertEqual(h.activity, .idle)
    }

    @MainActor
    func testPresetNoMoveWithinDirectionLead() {
        let h = Harness()
        var config = MotionConfig()
        config.leadUpCM = 2
        h.remakeController(config: config)
        h.presets.save(heightCM: 92, slot: 1)
        h.read(.stopped, 90)

        h.controller.goToPreset(1)
        XCTAssertTrue(h.link.sent.isEmpty)
        XCTAssertEqual(h.activity, .idle)
    }

    @MainActor
    func testPresetUpEndsAtLeadAndStopsThreeTimes() {
        let h = Harness()
        h.presets.save(heightCM: 92, slot: 1)
        h.read(.stopped, 89)
        h.controller.goToPreset(1)
        XCTAssertEqual(h.link.sent, [.up])

        h.read(after: 0.1, .movingUp, 90)
        XCTAssertEqual(h.activity, .preset(slot: 1, targetCM: 92))

        h.read(after: 0.1, .movingUp, 91)
        XCTAssertEqual(h.activity, .idle)
        XCTAssertEqual(h.stops, 1)

        h.advance(0.2)
        XCTAssertEqual(h.stops, 3)
        XCTAssertEqual(h.moves, [.up])
    }

    @MainActor
    func testPresetDownEndsAtLeadAndStopsThreeTimes() {
        let h = Harness()
        h.presets.save(heightCM: 87, slot: 1)
        h.read(.stopped, 90)
        h.controller.goToPreset(1)
        XCTAssertEqual(h.link.sent, [.down])

        h.read(after: 0.1, .movingDown, 89)
        XCTAssertEqual(h.activity, .preset(slot: 1, targetCM: 87))

        h.read(after: 0.1, .movingDown, 88)
        XCTAssertEqual(h.activity, .idle)
        h.advance(0.2)
        XCTAssertEqual(h.stops, 3)
        XCTAssertEqual(h.moves, [.down])
    }

    @MainActor
    func testEmptyPresetStopsActivePreset() {
        let h = Harness()
        h.presets.save(heightCM: 92, slot: 1)
        h.read(.stopped, 89)
        h.controller.goToPreset(1)
        XCTAssertEqual(h.activity, .preset(slot: 1, targetCM: 92))
        h.link.sent.removeAll()

        h.controller.goToPreset(2)
        XCTAssertEqual(h.activity, .idle)
        XCTAssertEqual(h.stops, 1)
        h.advance(0.2)
        XCTAssertEqual(h.stops, 3)
        XCTAssertTrue(h.moves.isEmpty)
    }

    @MainActor
    func testEmptyPresetStopsWaking() {
        let h = Harness()
        h.presets.save(heightCM: 90, slot: 1)
        h.controller.goToPreset(1)
        XCTAssertEqual(h.activity, .waking)
        h.link.sent.removeAll()

        h.controller.goToPreset(2)
        XCTAssertEqual(h.activity, .idle)
        XCTAssertEqual(h.stops, 1)
        h.advance(0.2)
        XCTAssertEqual(h.stops, 3)
        XCTAssertTrue(h.moves.isEmpty)
    }

    @MainActor
    func testGoToPresetDuringPresetOnlyStopsIt() {
        let h = Harness()
        h.presets.save(heightCM: 92, slot: 1)
        h.presets.save(heightCM: 85, slot: 2)
        h.read(.stopped, 89)
        h.controller.goToPreset(1)
        h.link.sent.removeAll()

        h.controller.goToPreset(2)
        XCTAssertEqual(h.activity, .idle)
        XCTAssertEqual(h.stops, 1)
        h.advance(0.2)
        XCTAssertEqual(h.stops, 3)
        XCTAssertFalse(h.link.sent.contains(.down))
    }

    @MainActor
    func testHoldBeganDuringPresetOnlyStopsIt() {
        let h = Harness()
        h.presets.save(heightCM: 92, slot: 1)
        h.read(.stopped, 89)
        h.controller.goToPreset(1)
        h.link.sent.removeAll()

        h.controller.holdBegan(.up)
        XCTAssertEqual(h.activity, .idle)
        h.advance(0.2)
        XCTAssertEqual(h.stops, 3)
        XCTAssertFalse(h.link.sent.contains(.up))

        h.link.sent.removeAll()
        h.controller.holdEnded()
        XCTAssertTrue(h.link.sent.isEmpty)
    }

    @MainActor
    func testStopDuringPresetStopsThreeTimes() {
        let h = Harness()
        h.presets.save(heightCM: 92, slot: 1)
        h.read(.stopped, 89)
        h.controller.goToPreset(1)
        h.link.sent.removeAll()

        h.controller.stop()
        XCTAssertEqual(h.activity, .idle)
        h.advance(0.2)
        XCTAssertEqual(h.stops, 3)
        XCTAssertFalse(h.link.sent.contains(where: { $0 == .up || $0 == .down }))
    }

    @MainActor
    func testAbortWhenMovementDoesNotStartWithinThreeSeconds() {
        let h = Harness()
        h.controller.holdBegan(.up)

        h.advance(3.05)
        XCTAssertEqual(h.message, "Desk did not start moving")
        XCTAssertEqual(h.activity, .idle)
        let sentAtAbort = h.link.sent.count
        h.advance(0.25)
        XCTAssertEqual(h.stops, 3)
        XCTAssertFalse(h.link.sent.dropFirst(sentAtAbort).contains(where: { $0 == .up || $0 == .down }))
    }

    @MainActor
    func testAbortWhenHeightDoesNotChangeAfterMovementSeen() {
        let h = Harness()
        h.controller.holdBegan(.up)
        h.read(after: 0.1, .movingUp, 85)

        for _ in 0..<16 {
            h.read(after: 0.1, .movingUp, 85)
            h.controller.tick()
        }
        XCTAssertEqual(h.message, "Desk stopped moving")
        XCTAssertEqual(h.activity, .idle)
    }

    @MainActor
    func testAbortWhenNoReadingAfterMovementSeen() {
        let h = Harness()
        h.controller.holdBegan(.up)
        h.read(after: 0.1, .movingUp, 85)

        h.advance(0.55)
        XCTAssertEqual(h.message, "No reading from desk")
        XCTAssertEqual(h.activity, .idle)
    }

    @MainActor
    func testStatusOtherAbortsAndHeightIsNotTrusted() {
        let h = Harness()
        h.read(.stopped, 80)
        XCTAssertEqual(h.controller.snapshot.heightCM, 80)

        h.controller.holdBegan(.up)
        h.read(after: 0.1, .other(0x64), 0)

        XCTAssertEqual(h.message, "Desk reported status 64")
        XCTAssertEqual(h.activity, .idle)
        XCTAssertEqual(h.controller.snapshot.heightCM, 80)
        XCTAssertEqual(h.presets.lastKnownHeightCM, 80)

        h.advance(0.25)
        XCTAssertGreaterThanOrEqual(h.stops, 3)

        h.controller.wake()
        XCTAssertEqual(h.message, "Desk reported status 64")
    }

    @MainActor
    func testOppositeStatusAllowedWhileCoastingThenAborts() {
        let h = Harness()
        h.controller.holdBegan(.up)
        h.read(after: 0.1, .movingDown, 85)
        XCTAssertEqual(h.activity, .holding(.up))
        XCTAssertNil(h.message)

        h.clock.now += 1.0
        h.read(.movingDown, 85)
        XCTAssertEqual(h.message, "Desk moved the wrong way")
        XCTAssertEqual(h.activity, .idle)
    }

    @MainActor
    func testReversalAfterUpCoastDoesNotAbort() {
        let h = Harness()
        h.read(.stopped, 90)
        h.controller.holdBegan(.down)

        h.read(after: 0.3, .movingUp, 90)
        XCTAssertNil(h.message)
        h.read(after: 0.3, .movingUp, 91)
        XCTAssertNil(h.message)

        h.clock.now += 0.6
        h.read(.movingDown, 91)
        XCTAssertNil(h.message)
        h.read(after: 0.1, .movingDown, 90)
        XCTAssertNil(h.message)
        XCTAssertEqual(h.activity, .holding(.down))
    }

    @MainActor
    func testWrongWayDownAfterGraceAborts() {
        let h = Harness()
        h.read(.stopped, 90)
        h.controller.holdBegan(.down)

        h.clock.now += 1.1
        h.read(.movingDown, 91)
        XCTAssertEqual(h.message, "Desk moved the wrong way")
        XCTAssertEqual(h.activity, .idle)
    }

    @MainActor
    func testWrongWayHeightAfterGraceAborts() {
        let h = Harness()
        h.read(.stopped, 80)
        h.controller.holdBegan(.up)

        h.clock.now += 1.1
        h.read(.movingUp, 79)
        XCTAssertEqual(h.message, "Desk moved the wrong way")
        XCTAssertEqual(h.activity, .idle)
    }

    @MainActor
    func testMoveLongerThanThirtySecondsAborts() {
        let h = Harness()
        h.controller.holdBegan(.up)
        h.read(after: 0.1, .movingUp, 80)
        var height = 80

        for index in 1...310 {
            h.clock.now = 1_000 + Double(index) * 0.1
            if index % 10 == 0 { height += 1 }
            h.read(.movingUp, height)
            h.controller.tick()
            if h.activity == .idle { break }
        }

        XCTAssertEqual(h.message, "Move took longer than 30 seconds")
        XCTAssertEqual(h.activity, .idle)
    }

    @MainActor
    func testContinuousStoppedAfterMovementEndsMove() {
        let h = Harness()
        h.controller.holdBegan(.up)
        h.read(after: 0.1, .movingUp, 85)

        for index in 2...7 {
            h.clock.now = 1_000 + Double(index) * 0.1
            h.read(.stopped, 85)
            h.controller.tick()
        }

        XCTAssertNil(h.message)
        XCTAssertEqual(h.activity, .idle)
        XCTAssertGreaterThanOrEqual(h.stops, 1)
        h.advance(0.2)
        XCTAssertEqual(h.stops, 3)
    }

    @MainActor
    func testLinkLossEndsMoveWithoutSendingAndNeverResumes() {
        let h = Harness()
        h.controller.holdBegan(.up)
        h.link.sent.removeAll()

        h.link.become(.searching)
        XCTAssertTrue(h.link.sent.isEmpty)
        XCTAssertEqual(h.activity, .idle)
        XCTAssertEqual(h.controller.snapshot.link, .searching)
        XCTAssertNil(h.controller.snapshot.movement)

        h.link.become(.ready)
        h.advance(1.0)
        XCTAssertTrue(h.link.sent.isEmpty)
    }

    @MainActor
    func testTickGapDuringMoveAbortsBeforeSendingAnythingElse() {
        let h = Harness()
        h.controller.holdBegan(.up)
        h.tick(0.05)
        let before = h.link.sent.count

        h.clock.now += 0.6
        h.controller.tick()
        XCTAssertEqual(h.activity, .idle)
        XCTAssertNotNil(h.message)

        let afterGap = Array(h.link.sent.dropFirst(before))
        XCTAssertFalse(afterGap.contains(where: { $0 == .up || $0 == .down }))
    }

    @MainActor
    func testLiveTurnsFalseOneSecondAfterLastReading() {
        let h = Harness()
        h.read(.stopped, 84)
        XCTAssertTrue(h.controller.snapshot.isLive)

        h.advance(0.9)
        XCTAssertTrue(h.controller.snapshot.isLive)

        h.advance(0.2)
        XCTAssertFalse(h.controller.snapshot.isLive)
    }

    @MainActor
    func testLastKnownHeightIsPersisted() {
        let h = Harness()
        h.read(.movingUp, 85)
        XCTAssertEqual(h.controller.snapshot.heightCM, 85)
        XCTAssertEqual(h.presets.lastKnownHeightCM, 85)

        let next = DeskController(
            link: FakeLink(),
            presets: h.presets,
            now: { 2_000 }
        )
        XCTAssertEqual(next.snapshot.heightCM, 85)
    }

    @MainActor
    func testSavePresetNeedsLiveStoppedReadingAndIdle() {
        let h = Harness()
        h.read(.stopped, 86)
        XCTAssertTrue(h.controller.savePreset(1))
        XCTAssertEqual(h.presets.height(slot: 1), 86)

        h.read(after: 0.1, .movingUp, 87)
        XCTAssertFalse(h.controller.savePreset(2))

        h.clock.now += 1.1
        XCTAssertFalse(h.controller.savePreset(3))

        h.read(.stopped, 88)
        h.controller.holdBegan(.up)
        XCTAssertFalse(h.controller.savePreset(4))
    }

    @MainActor
    func testSavePresetOutsideSlotsIsIgnored() {
        let h = Harness()
        h.read(.stopped, 86)
        XCTAssertFalse(h.controller.savePreset(0))
        XCTAssertFalse(h.controller.savePreset(5))
    }

    @MainActor
    func testSnapshotMovementIncludesKeypadMoves() {
        let h = Harness()
        h.read(.movingDown, 79)
        XCTAssertEqual(h.controller.snapshot.movement, .down)
        h.read(.movingUp, 80)
        XCTAssertEqual(h.controller.snapshot.movement, .up)
        h.read(.stopped, 80)
        XCTAssertNil(h.controller.snapshot.movement)
    }

    @MainActor
    func testPresetWithLiveReadingDoesNotWakeFirst() {
        let h = Harness()
        h.presets.save(heightCM: 92, slot: 1)
        h.read(.stopped, 89)
        h.link.sent.removeAll()

        h.controller.goToPreset(1)
        XCTAssertEqual(h.link.sent, [.up])
    }

    @MainActor
    func testGoToPresetDuringWakingOnlyStopsIt() {
        let h = Harness()
        h.presets.save(heightCM: 90, slot: 1)
        h.presets.save(heightCM: 85, slot: 2)
        h.controller.goToPreset(1)
        h.link.sent.removeAll()

        h.controller.goToPreset(2)
        XCTAssertEqual(h.activity, .idle)
        XCTAssertEqual(h.stops, 1)
        h.advance(0.2)
        XCTAssertEqual(h.stops, 3)
        XCTAssertTrue(h.moves.isEmpty)
    }

    @MainActor
    func testIdleStatusOtherShowsMessageWithoutChangingHeight() {
        let h = Harness()
        h.read(.stopped, 84)
        h.read(after: 0.1, .other(0x64), 0)
        XCTAssertEqual(h.message, "Desk reported status 64")
        XCTAssertEqual(h.controller.snapshot.heightCM, 84)
        XCTAssertEqual(h.presets.lastKnownHeightCM, 84)
    }

    @MainActor
    func testPresetAfterErrorStatusWaitsForAValidReading() {
        let h = Harness()
        h.presets.save(heightCM: 90, slot: 1)
        h.read(.stopped, 84)
        h.read(after: 0.1, .other(0x64), 84)
        h.link.sent.removeAll()

        h.controller.goToPreset(1)
        XCTAssertEqual(h.activity, .waking)
        XCTAssertEqual(h.link.sent, [.stop])
        XCTAssertTrue(h.moves.isEmpty)

        h.read(after: 0.4, .stopped, 84)
        XCTAssertEqual(h.activity, .preset(slot: 1, targetCM: 90))
        XCTAssertEqual(h.moves, [.up])
    }

    @MainActor
    func testLinkLossWhileMovingForgetsLiveReadingAndMovement() {
        let h = Harness()
        h.read(.stopped, 84)
        h.controller.holdBegan(.up)
        h.read(after: 0.1, .movingUp, 85)
        XCTAssertEqual(h.controller.snapshot.movement, .up)
        XCTAssertTrue(h.controller.snapshot.isLive)

        h.link.become(.searching)
        XCTAssertNil(h.controller.snapshot.movement)
        XCTAssertFalse(h.controller.snapshot.isLive)
        XCTAssertEqual(h.controller.snapshot.heightCM, 85)

        h.link.become(.ready)
        h.advance(0.1)
        XCTAssertNil(h.controller.snapshot.movement)
        XCTAssertFalse(h.controller.snapshot.isLive)
        XCTAssertEqual(h.controller.snapshot.heightCM, 85)
    }

    @MainActor
    func testMovementArrowClearsAfterOneSecondWithoutReadings() {
        let h = Harness()
        h.read(.movingUp, 85)
        XCTAssertEqual(h.controller.snapshot.movement, .up)
        XCTAssertTrue(h.controller.snapshot.isLive)

        h.advance(1.05)
        XCTAssertNil(h.controller.snapshot.movement)
        XCTAssertFalse(h.controller.snapshot.isLive)
        XCTAssertEqual(h.controller.snapshot.heightCM, 85)
    }

    @MainActor
    func testInvalidHeightsAreNeverLiveOrPersisted() {
        for height in [0, 255, 29, 201] {
            let h = Harness()
            h.read(.stopped, 84)
            h.read(after: 0.1, .stopped, height)

            XCTAssertFalse(h.controller.snapshot.isLive, "\(height) cm was live")
            XCTAssertNil(h.controller.snapshot.movement)
            XCTAssertEqual(h.controller.snapshot.heightCM, 84)
            XCTAssertEqual(h.presets.lastKnownHeightCM, 84)
            XCTAssertFalse(h.controller.savePreset(1))
        }
    }

    @MainActor
    func testInvalidHeightAbortsHold() {
        for height in [0, 255, 29, 201] {
            let h = Harness()
            h.read(.stopped, 84)
            h.controller.holdBegan(.up)
            h.read(after: 0.1, .movingUp, height)

            XCTAssertEqual(h.message, "Desk reported an invalid height")
            XCTAssertEqual(h.activity, .idle)
            h.advance(0.25)
            XCTAssertEqual(h.stops, 3)
        }
    }

    @MainActor
    func testInvalidHeightAbortsPreset() {
        for height in [0, 255, 29, 201] {
            let h = Harness()
            h.presets.save(heightCM: 92, slot: 1)
            h.read(.stopped, 89)
            h.controller.goToPreset(1)
            h.read(after: 0.1, .movingUp, height)

            XCTAssertEqual(h.message, "Desk reported an invalid height")
            XCTAssertEqual(h.activity, .idle)
            h.advance(0.25)
            XCTAssertEqual(h.stops, 3)
        }
    }

    @MainActor
    func testInvalidHeightWhileWakingIsIgnored() {
        let h = Harness()
        h.presets.save(heightCM: 90, slot: 1)
        h.controller.goToPreset(1)
        XCTAssertEqual(h.activity, .waking)

        h.read(after: 0.5, .stopped, 29)
        XCTAssertEqual(h.activity, .waking)
        XCTAssertTrue(h.moves.isEmpty)
        XCTAssertEqual(h.stops, 1)

        h.read(after: 1.0, .stopped, 84)
        XCTAssertEqual(h.activity, .preset(slot: 1, targetCM: 90))
        XCTAssertEqual(h.moves, [.up])
    }

    @MainActor
    func testActionsStillClearTheMessage() {
        let h = Harness()
        h.read(.stopped, 84)
        h.read(after: 0.1, .other(0x64), 84)
        XCTAssertEqual(h.message, "Desk reported status 64")

        h.controller.stop()
        XCTAssertNil(h.message)

        h.read(.stopped, 84)
        h.read(after: 0.1, .other(0x64), 84)
        h.controller.holdBegan(.up)
        XCTAssertNil(h.message)

        h.controller.stop()
        h.read(.stopped, 84)
        h.read(after: 0.1, .other(0x64), 84)
        h.controller.goToPreset(1)
        XCTAssertNil(h.message)

        h.read(.stopped, 84)
        h.read(after: 0.1, .other(0x64), 84)
        XCTAssertFalse(h.controller.savePreset(1))
        XCTAssertNil(h.message)
    }

    @MainActor
    func testStopBurstCompletesUnderRepeatedManualTicks() {
        let h = Harness()
        h.controller.holdBegan(.up)
        h.controller.stop()
        XCTAssertEqual(h.stops, 1)

        for _ in 0..<30 {
            h.clock.now += 0.01
            h.controller.tick()
        }
        XCTAssertEqual(h.stops, 3)

        h.advance(1.0)
        XCTAssertEqual(h.stops, 3)
    }

    @MainActor
    func testBoundaryHeightsAreTrusted() {
        for height in [30, 200] {
            let h = Harness()
            h.read(.stopped, height)

            XCTAssertTrue(h.controller.snapshot.isLive)
            XCTAssertEqual(h.controller.snapshot.heightCM, height)
            XCTAssertTrue(h.controller.savePreset(1))
            XCTAssertEqual(h.presets.height(slot: 1), height)
        }
    }
}
