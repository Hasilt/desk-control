import XCTest
@testable import DeskCore

@MainActor
private final class GuardFakeLink: DeskLink {
    var state: LinkState = .searching
    var onState: ((LinkState) -> Void)?
    var onReading: ((DeskReading) -> Void)?
    var sent: [DeskCommand] = []

    func start() {}
    func send(_ command: DeskCommand) { sent.append(command) }

    func become(_ newState: LinkState) {
        state = newState
        onState?(newState)
    }

    func read(_ status: DeskStatus, _ height: Int) {
        onReading?(DeskReading(status: status, heightCM: height))
    }
}

private final class GuardClock {
    var now: TimeInterval = 1_000
}

@MainActor
private final class GuardHarness {
    let clock = GuardClock()
    let upstream = GuardFakeLink()
    let guarded: GuardedLink
    let onAbort = AbortRecorder()
    let onRefused = RefusalRecorder()

    init() {
        guarded = GuardedLink(upstream: upstream, now: { [clock] in clock.now })
        guarded.onAbort = { [onAbort] reason in onAbort.reasons.append(reason) }
        guarded.onRefused = { [onRefused] reason in onRefused.reasons.append(reason) }
    }

    var stops: Int { upstream.sent.filter { $0 == .stop }.count }
    var moves: [DeskCommand] { upstream.sent.filter { $0 != .stop } }
}

private final class AbortRecorder {
    var reasons: [String] = []
}

private final class RefusalRecorder {
    var reasons: [String] = []
}

final class GuardedLinkTests: XCTestCase {
    @MainActor
    func testReadingBelowRangeAbortsAndSendsThreeStops() {
        let h = GuardHarness()
        h.upstream.become(.ready)
        h.upstream.read(.stopped, 81)

        XCTAssertEqual(h.guarded.abortReason, "height 81 cm outside 82 to 94 cm")
        XCTAssertEqual(h.stops, 3)
        XCTAssertEqual(h.onAbort.reasons.count, 1)
        XCTAssertNil(h.guarded.latestReading)
    }

    @MainActor
    func testReadingAboveRangeAborts() {
        let h = GuardHarness()
        h.upstream.become(.ready)
        h.upstream.read(.movingUp, 95)
        XCTAssertNotNil(h.guarded.abortReason)
        XCTAssertEqual(h.stops, 3)
    }

    @MainActor
    func testValidReadingIsForwarded() {
        let h = GuardHarness()
        var forwarded: [DeskReading] = []
        h.guarded.onReading = { forwarded.append($0) }

        h.upstream.read(.stopped, 85)
        XCTAssertEqual(forwarded, [DeskReading(status: .stopped, heightCM: 85)])
        XCTAssertEqual(h.guarded.latestReading, DeskReading(status: .stopped, heightCM: 85))
        XCTAssertNil(h.guarded.abortReason)
    }

    @MainActor
    func testUpAndDownRefusedBeforeStartingReading() {
        let h = GuardHarness()
        h.guarded.send(.up)
        h.guarded.send(.down)
        XCTAssertTrue(h.upstream.sent.isEmpty)
        XCTAssertEqual(h.onRefused.reasons.count, 2)

        h.upstream.read(.stopped, 85)
        h.guarded.send(.up)
        XCTAssertEqual(h.upstream.sent, [.up])
    }

    @MainActor
    func testUpwardRefusedAtNinetyTwo() {
        let h = GuardHarness()
        h.upstream.read(.stopped, 92)
        h.guarded.send(.up)

        XCTAssertTrue(h.upstream.sent.isEmpty)
        XCTAssertEqual(h.onRefused.reasons.first, "upward command refused at 92 cm")
    }

    @MainActor
    func testDownwardRefusedAtEightyFour() {
        let h = GuardHarness()
        h.upstream.read(.stopped, 84)
        h.guarded.send(.down)

        XCTAssertTrue(h.upstream.sent.isEmpty)
        XCTAssertEqual(h.onRefused.reasons.first, "downward command refused at 84 cm")
    }

    @MainActor
    func testMovesInsideTheEdgesAreForwarded() {
        let h = GuardHarness()
        h.upstream.read(.stopped, 91)
        h.guarded.send(.up)
        h.upstream.read(.stopped, 85)
        h.guarded.send(.down)

        XCTAssertEqual(h.upstream.sent, [.up, .down])
        XCTAssertNil(h.guarded.abortReason)
    }

    @MainActor
    func testMovementIsAllowedDuringSettleThenAborts() {
        let h = GuardHarness()
        h.upstream.read(.stopped, 85)
        h.guarded.send(.stop)

        h.clock.now += 1.0
        h.upstream.read(.movingDown, 85)
        XCTAssertNil(h.guarded.abortReason)

        h.clock.now += 1.5
        h.upstream.read(.movingDown, 85)
        XCTAssertEqual(h.guarded.abortReason, "movement when not commanded")
        XCTAssertEqual(h.stops, 4)
    }

    @MainActor
    func testMovementWhileCommandingIsAllowed() {
        let h = GuardHarness()
        h.upstream.read(.stopped, 85)
        h.guarded.send(.up)

        h.clock.now += 3
        h.upstream.read(.movingUp, 86)
        XCTAssertNil(h.guarded.abortReason)
    }

    @MainActor
    func testHeightChangeBetweenStepsAborts() {
        let h = GuardHarness()
        h.guarded.beginStep("one")
        h.upstream.read(.stopped, 85)
        h.guarded.endStep()

        h.upstream.read(.stopped, 85)
        XCTAssertNil(h.guarded.abortReason)

        h.upstream.read(.stopped, 86)
        XCTAssertEqual(h.guarded.abortReason, "height changed between steps from 85 to 86 cm")
    }

    @MainActor
    func testHeightChangeBeforeBeginStepAborts() {
        let h = GuardHarness()
        h.guarded.beginStep("one")
        h.upstream.read(.stopped, 85)
        h.guarded.endStep()

        h.upstream.read(.stopped, 84)
        XCTAssertEqual(h.guarded.abortReason, "height changed between steps from 85 to 84 cm")
    }

    @MainActor
    func testControllerMessageAborts() {
        let h = GuardHarness()
        h.guarded.controllerDidReport("Desk not responding")
        XCTAssertEqual(h.guarded.abortReason, "controller message: Desk not responding")
        XCTAssertEqual(h.stops, 3)
    }

    @MainActor
    func testLinkLossAfterReadyAborts() {
        let h = GuardHarness()
        h.upstream.become(.ready)
        h.upstream.become(.searching)

        XCTAssertEqual(h.guarded.abortReason, "link lost")
        XCTAssertEqual(h.stops, 3)
    }

    @MainActor
    func testLinkLossBeforeReadyDoesNotAbort() {
        let h = GuardHarness()
        h.upstream.become(.searching)
        h.upstream.become(.connecting)
        XCTAssertNil(h.guarded.abortReason)
    }

    @MainActor
    func testAbortBlocksFurtherMovementButNotStop() {
        let h = GuardHarness()
        h.guarded.abort("test")
        XCTAssertEqual(h.stops, 3)
        h.upstream.sent.removeAll()

        h.guarded.send(.up)
        h.guarded.send(.down)
        XCTAssertTrue(h.upstream.sent.isEmpty)

        h.guarded.send(.stop)
        XCTAssertEqual(h.upstream.sent, [.stop])
    }

    @MainActor
    func testAbortOnlyHappensOnce() {
        let h = GuardHarness()
        h.guarded.abort("first")
        h.guarded.abort("second")

        XCTAssertEqual(h.guarded.abortReason, "first")
        XCTAssertEqual(h.stops, 3)
        XCTAssertEqual(h.onAbort.reasons, ["first"])
    }

    @MainActor
    func testSessionLimitAborts() {
        let h = GuardHarness()
        h.clock.now += 151
        h.guarded.checkTimeLimit()

        XCTAssertEqual(h.guarded.abortReason, "session limit 150 s exceeded")
        XCTAssertEqual(h.stops, 3)
    }

    @MainActor
    func testRefusedMoveIsNotForwarded() {
        let h = GuardHarness()
        h.upstream.read(.stopped, 92)
        h.guarded.send(.up)
        XCTAssertTrue(h.moves.isEmpty)
        XCTAssertEqual(h.onRefused.reasons.count, 1)
        XCTAssertNil(h.guarded.abortReason)
    }
}
