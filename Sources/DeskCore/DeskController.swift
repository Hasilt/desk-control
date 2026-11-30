import Foundation

/// Tick-driven movement controller. Every timing rule is expressed against the
/// injected `now` clock so it can be tested against a fake desk.
@MainActor
public final class DeskController {
    private struct ActiveMove {
        var direction: MoveDirection
        var firstCommandAt: TimeInterval
        var nextCommandAt: TimeInterval
        var startHeight: Int?
        var sawMoving = false
        var firstMovingAt: TimeInterval?
        var lastHeight: Int?
        var lastHeightChangeAt: TimeInterval?
        var lastReadingAt: TimeInterval
        var stoppedSince: TimeInterval?
    }

    private let link: DeskLink
    private let presets: PresetStore
    private let config: MotionConfig
    private let now: () -> TimeInterval

    private var linkState: LinkState
    private var lastTrustedReading: DeskReading?
    private var lastReadingAt: TimeInterval?
    private var move: ActiveMove?
    private var activity: Activity = .idle
    private var message: String?
    private var lastTickAt: TimeInterval?

    private var wakeDeadline: TimeInterval?
    private var wakeSlot: Int?
    private var wakeTarget: Int?

    /// Stop frames still due after an immediate one, in time order.
    private var stopRepeats: [TimeInterval] = []

    public private(set) var snapshot: DeskSnapshot
    public var onChange: ((DeskSnapshot) -> Void)?

    public init(
        link: DeskLink,
        presets: PresetStore,
        config: MotionConfig = .init(),
        now: @escaping () -> TimeInterval
    ) {
        self.link = link
        self.presets = presets
        self.config = config
        self.now = now
        self.linkState = link.state
        self.snapshot = DeskSnapshot(
            link: link.state,
            heightCM: presets.lastKnownHeightCM,
            presets: Self.presetMap(presets)
        )
        link.onState = { [weak self] state in
            self?.handleLinkState(state)
        }
        link.onReading = { [weak self] reading in
            self?.handleReading(reading)
        }
    }

    // MARK: - User actions

    public func wake() {
        clearMessage()
        guard linkState == .ready else {
            publish()
            return
        }
        guard activity == .idle, move == nil else {
            publish()
            return
        }
        send(.stop)
        publish()
    }

    public func holdBegan(_ direction: MoveDirection) {
        clearMessage()
        guard linkState == .ready else {
            publish()
            return
        }

        switch activity {
        case .preset, .waking:
            // A new key only stops a preset (including its wake phase).
            endMove(sendStops: true, at: now())
            publish()
            return
        case .holding:
            // Replace the held direction without leaving a stale stop behind.
            cancelStopRepeats()
        case .idle:
            cancelStopRepeats()
        }

        let time = now()
        var newMove = ActiveMove(
            direction: direction,
            firstCommandAt: time,
            nextCommandAt: time + 0.1,
            startHeight: liveTrustedHeight(at: time),
            lastReadingAt: lastReadingAt ?? time
        )
        newMove.lastHeight = newMove.startHeight
        move = newMove
        activity = .holding(direction)
        send(direction == .up ? .up : .down)
        publish()
    }

    public func holdEnded() {
        guard case .holding = activity, move != nil else {
            publish()
            return
        }
        endMove(sendStops: linkState == .ready, at: now())
        publish()
    }

    public func goToPreset(_ slot: Int) {
        clearMessage()

        // Any preset key, including an empty one, first stops an active preset
        // or its wake phase.
        switch activity {
        case .preset, .waking:
            endMove(sendStops: linkState == .ready, at: now())
            publish()
            return
        case .holding, .idle:
            break
        }

        guard let target = presets.height(slot: slot) else {
            publish()
            return
        }

        switch activity {
        case .holding:
            endMove(sendStops: linkState == .ready, at: now())
        case .idle:
            break
        case .preset, .waking:
            break
        }

        guard linkState == .ready else {
            publish()
            return
        }

        let time = now()
        if let height = liveStoppedHeight(at: time) {
            startPreset(slot: slot, target: target, height: height, at: time)
        } else {
            cancelStopRepeats()
            send(.stop)
            move = nil
            activity = .waking
            wakeSlot = slot
            wakeTarget = target
            wakeDeadline = time + 3
        }
        publish()
    }

    public func stop() {
        clearMessage()
        if activity != .idle || move != nil {
            endMove(sendStops: linkState == .ready, at: now())
        } else if linkState == .ready {
            // Also stops a move started at the desk's own keypad.
            send(.stop)
        }
        publish()
    }

    @discardableResult
    public func savePreset(_ slot: Int) -> Bool {
        guard (1...4).contains(slot) else { return false }
        clearMessage()
        let time = now()
        guard activity == .idle,
              move == nil,
              linkState == .ready,
              let reading = lastTrustedReading,
              let readingAt = lastReadingAt,
              time - readingAt < 1,
              reading.status == .stopped,
              DeskProtocol.trustedHeightRange.contains(reading.heightCM) else {
            publish()
            return false
        }
        presets.save(heightCM: reading.heightCM, slot: slot)
        publish()
        return true
    }

    // MARK: - Ticks

    public func tick() {
        let time = now()

        if let previous = lastTickAt, move != nil, time - previous > 0.5 {
            lastTickAt = time
            abortMove("Controller paused", at: time)
            return
        }
        lastTickAt = time

        processStopRepeats(at: time)

        if activity == .waking {
            handleWakingTick(at: time)
        }
        if move != nil {
            handleMoveTick(at: time)
        }

        publish()
    }

    private func processStopRepeats(at time: TimeInterval) {
        while let due = stopRepeats.first, due <= time + 0.000_001 {
            stopRepeats.removeFirst()
            send(.stop)
        }
    }

    private func handleWakingTick(at time: TimeInterval) {
        if let deadline = wakeDeadline, time >= deadline {
            failureWaking()
            return
        }
        guard let slot = wakeSlot, let target = wakeTarget,
              let height = liveStoppedHeight(at: time) else { return }
        startPreset(slot: slot, target: target, height: height, at: time)
    }

    private func handleMoveTick(at time: TimeInterval) {
        guard let current = move else { return }

        if case .preset = activity, let height = current.lastHeight,
           reachedTarget(height, direction: current.direction) {
            endMove(sendStops: true, at: time)
            return
        }

        if time - current.firstCommandAt > 30 {
            abortMove("Move took longer than 30 seconds", at: time)
            return
        }

        if current.sawMoving {
            if time - current.lastReadingAt >= 0.5 {
                abortMove("No reading from desk", at: time)
                return
            }
            if let changed = current.lastHeightChangeAt, time - changed >= 1.5 {
                abortMove("Desk stopped moving", at: time)
                return
            }
            if let stopped = current.stoppedSince, time - stopped >= 0.5 {
                endMove(sendStops: true, at: time)
                return
            }
        } else if time - current.firstCommandAt >= 3 {
            abortMove("Desk did not start moving", at: time)
            return
        }

        guard time + 0.000_001 >= current.nextCommandAt else { return }
        guard linkState == .ready else {
            endMove(sendStops: false, at: time)
            return
        }
        send(current.direction == .up ? .up : .down)
        move?.nextCommandAt = time + 0.1
    }

    // MARK: - Link callbacks

    private func handleLinkState(_ state: LinkState) {
        linkState = state
        if state != .ready {
            // A lost link can send nothing. It must never resume a move, and
            // no reading from the old connection may stay live.
            move = nil
            activity = .idle
            wakeDeadline = nil
            wakeSlot = nil
            wakeTarget = nil
            stopRepeats.removeAll()
            lastTrustedReading = nil
            lastReadingAt = nil
            message = nil
        }
        publish()
    }

    private func handleReading(_ reading: DeskReading) {
        let time = now()

        switch reading.status {
        case .other(let rawValue):
            // An error status never leaves an earlier reading live.
            lastTrustedReading = nil
            lastReadingAt = nil
            let text = String(format: "Desk reported status %02x", rawValue)
            if move != nil || activity != .idle {
                abortMove(text, at: time, message: text)
            } else {
                // Never display, save or persist an untrusted height.
                message = text
                publish()
            }
            return
        case .stopped, .movingUp, .movingDown:
            break
        }

        guard DeskProtocol.trustedHeightRange.contains(reading.heightCM) else {
            // An implausible height is never live, persisted or used to steer.
            lastTrustedReading = nil
            lastReadingAt = nil

            if activity == .waking {
                // The desk may still answer with a good height before the
                // wake deadline; this frame changes nothing.
                publish()
                return
            }
            if activity != .idle || move != nil {
                abortMove("Desk reported an invalid height", at: time)
                return
            }
            publish()
            return
        }

        lastTrustedReading = reading
        lastReadingAt = time
        presets.lastKnownHeightCM = reading.heightCM

        if activity == .waking {
            if reading.status == .stopped,
               let slot = wakeSlot, let target = wakeTarget {
                startPreset(slot: slot, target: target, height: reading.heightCM, at: time)
            }
            publish()
            return
        }

        if move != nil {
            handleReadingForMove(reading, at: time)
        }
        publish()
    }

    private func handleReadingForMove(_ reading: DeskReading, at time: TimeInterval) {
        guard var current = move else { return }
        current.lastReadingAt = time

        let grace = !current.sawMoving && (time - current.firstCommandAt < 1.0)
        if grace || current.startHeight == nil {
            // While coasting is tolerated, the wrong-way baseline follows the
            // latest reading so a reversal does not compare with stale height.
            current.startHeight = reading.heightCM
        }
        let direction: MoveDirection

        switch reading.status {
        case .stopped:
            direction = current.direction
            if current.sawMoving, current.stoppedSince == nil {
                current.stoppedSince = time
            }
        case .movingUp:
            direction = .up
            if current.sawMoving {
                current.stoppedSince = nil
            }
        case .movingDown:
            direction = .down
            if current.sawMoving {
                current.stoppedSince = nil
            }
        case .other:
            return
        }

        if reading.status != .stopped {
            if direction == current.direction {
                if !current.sawMoving {
                    current.sawMoving = true
                    current.firstMovingAt = time
                    current.lastHeightChangeAt = time
                    current.lastHeight = reading.heightCM
                } else if current.lastHeight != reading.heightCM {
                    current.lastHeight = reading.heightCM
                    current.lastHeightChangeAt = time
                } else {
                    current.lastHeight = reading.heightCM
                }
            } else {
                // Opposite movement is tolerated only while coasting from an
                // earlier move in the first second.
                if !grace {
                    move = current
                    abortMove("Desk moved the wrong way", at: time)
                    return
                }
                current.lastHeight = reading.heightCM
            }
        }

        if let start = current.startHeight {
            let wrongWay = current.direction == .up
                ? reading.heightCM <= start - 1
                : reading.heightCM >= start + 1
            if wrongWay && !grace {
                move = current
                abortMove("Desk moved the wrong way", at: time)
                return
            }
        }

        if case .preset = activity, reachedTarget(reading.heightCM, direction: current.direction) {
            move = current
            endMove(sendStops: true, at: time)
            return
        }

        if current.sawMoving {
            if let changed = current.lastHeightChangeAt, time - changed >= 1.5 {
                move = current
                abortMove("Desk stopped moving", at: time)
                return
            }
            if let stopped = current.stoppedSince, time - stopped >= 0.5 {
                move = current
                endMove(sendStops: true, at: time)
                return
            }
        }

        move = current
    }

    // MARK: - Starting and ending moves

    private func startPreset(slot: Int, target: Int, height: Int, at time: TimeInterval) {
        wakeDeadline = nil
        wakeSlot = nil
        wakeTarget = nil
        activity = .idle
        move = nil

        let direction: MoveDirection = target > height ? .up : .down
        if abs(target - height) <= 1 { return }
        if direction == .up, height >= target - config.leadUpCM { return }
        if direction == .down, height <= target + config.leadDownCM { return }

        guard linkState == .ready else { return }

        cancelStopRepeats()
        var newMove = ActiveMove(
            direction: direction,
            firstCommandAt: time,
            nextCommandAt: time + 0.1,
            startHeight: height,
            lastReadingAt: lastReadingAt ?? time
        )
        newMove.lastHeight = height
        move = newMove
        activity = .preset(slot: slot, targetCM: target)
        send(direction == .up ? .up : .down)
    }

    private func endMove(sendStops shouldStop: Bool, at time: TimeInterval) {
        move = nil
        activity = .idle
        wakeDeadline = nil
        wakeSlot = nil
        wakeTarget = nil
        cancelStopRepeats()
        if shouldStop, linkState == .ready {
            sendStopBurst(at: time)
        }
    }

    private func abortMove(_ reason: String, at time: TimeInterval, message: String? = nil) {
        let shouldStop = (move != nil || activity != .idle) && linkState == .ready
        move = nil
        activity = .idle
        wakeDeadline = nil
        wakeSlot = nil
        wakeTarget = nil
        cancelStopRepeats()
        if shouldStop {
            sendStopBurst(at: time)
        }
        self.message = message ?? reason
        publish()
    }

    private func failureWaking() {
        move = nil
        activity = .idle
        wakeDeadline = nil
        wakeSlot = nil
        wakeTarget = nil
        message = "Desk not responding"
        publish()
    }

    private func sendStopBurst(at time: TimeInterval) {
        cancelStopRepeats()
        send(.stop)
        stopRepeats = [time + 0.1, time + 0.2]
    }

    private func cancelStopRepeats() {
        stopRepeats.removeAll()
    }

    private func send(_ command: DeskCommand) {
        guard linkState == .ready else { return }
        link.send(command)
    }

    // MARK: - Snapshot helpers

    private func liveTrustedHeight(at time: TimeInterval) -> Int? {
        guard let reading = lastTrustedReading, let readingAt = lastReadingAt,
              time - readingAt < 1 else { return nil }
        return reading.heightCM
    }

    private func liveStoppedHeight(at time: TimeInterval) -> Int? {
        guard let reading = lastTrustedReading, let readingAt = lastReadingAt,
              time - readingAt < 1, reading.status == .stopped,
              reading.heightCM > 0 else { return nil }
        return reading.heightCM
    }

    private func reachedTarget(_ height: Int, direction: MoveDirection) -> Bool {
        guard case .preset(_, let target) = activity else { return false }
        switch direction {
        case .up: return height >= target - config.leadUpCM
        case .down: return height <= target + config.leadDownCM
        }
    }

    private func clearMessage() {
        message = nil
    }

    private func publish() {
        let time = now()
        let isLive = lastTrustedReading != nil
            && (lastReadingAt.map { time - $0 < 1 } ?? false)
        let movement: MoveDirection?
        if linkState == .ready,
           isLive,
           let status = lastTrustedReading?.status {
            switch status {
            case .movingUp: movement = .up
            case .movingDown: movement = .down
            case .stopped, .other: movement = nil
            }
        } else {
            movement = nil
        }

        let next = DeskSnapshot(
            link: linkState,
            heightCM: presets.lastKnownHeightCM,
            isLive: isLive,
            movement: movement,
            activity: activity,
            message: message,
            presets: Self.presetMap(presets)
        )
        guard next != snapshot else { return }
        snapshot = next
        onChange?(next)
    }

    private static func presetMap(_ presets: PresetStore) -> [Int: Int] {
        var result: [Int: Int] = [:]
        for slot in 1...4 {
            if let height = presets.height(slot: slot) {
                result[slot] = height
            }
        }
        return result
    }
}
