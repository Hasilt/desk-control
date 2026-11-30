import Foundation

/// Wraps a real desk link for an unattended run. It allows only the safe
/// height band, refuses moves at the edges, and aborts the whole run on the
/// first unexpected reading, movement or controller message.
@MainActor
public final class GuardedLink: DeskLink {
    public static let minReadingCM = 82
    public static let maxReadingCM = 94
    public static let minTargetCM = 83
    public static let maxTargetCM = 93
    public static let settleTime: TimeInterval = 2
    public static let sessionLimit: TimeInterval = 150

    public private(set) var state: LinkState
    public var onState: ((LinkState) -> Void)?
    public var onReading: ((DeskReading) -> Void)?

    /// Called for every command actually forwarded to the desk.
    public var onCommand: ((DeskCommand) -> Void)?
    /// Called before a reading is forwarded, for logging.
    public var onReadingObserved: ((DeskReading) -> Void)?
    /// Called once when the guard aborts. The owner prints and exits.
    public var onAbort: ((String) -> Void)?
    /// Called when an up or down command is refused.
    public var onRefused: ((String) -> Void)?

    public private(set) var latestReading: DeskReading?
    public private(set) var abortReason: String?
    public var isAborted: Bool { abortReason != nil }

    private let upstream: DeskLink
    private let now: () -> TimeInterval
    private let startTime: TimeInterval

    private var hasBeenReady: Bool
    private var inStep = false
    private var expectedHeight: Int?
    private var commanding = false
    private var lastCommandActivityAt: TimeInterval?

    public init(
        upstream: DeskLink,
        now: @escaping () -> TimeInterval
    ) {
        self.upstream = upstream
        self.now = now
        self.startTime = now()
        self.state = upstream.state
        self.hasBeenReady = upstream.state == .ready

        upstream.onState = { [weak self] newState in
            self?.handleState(newState)
        }
        upstream.onReading = { [weak self] reading in
            self?.handleReading(reading)
        }
    }

    public func start() {
        upstream.start()
    }

    public func send(_ command: DeskCommand) {
        checkTimeLimit()

        switch command {
        case .up, .down:
            guard !isAborted else { return }
            if let refusal = refusalReason(for: command) {
                onRefused?(refusal)
                return
            }
            commanding = true
            lastCommandActivityAt = now()
            upstream.send(command)
            onCommand?(command)
        case .stop:
            // Stop stays available even after an abort; only movement is blocked.
            commanding = false
            lastCommandActivityAt = now()
            upstream.send(command)
            onCommand?(command)
        }
    }

    // MARK: - Script steps

    public func beginStep(_ name: String) {
        _ = name
        guard !isAborted else { return }
        checkTimeLimit()
        guard !isAborted else { return }

        if !inStep, let expected = expectedHeight, let reading = latestReading,
           reading.heightCM != expected {
            abort("height changed between steps from \(expected) to \(reading.heightCM) cm")
            return
        }
        inStep = true
        expectedHeight = nil
        commanding = false
    }

    public func endStep() {
        guard !isAborted else { return }
        inStep = false
        expectedHeight = latestReading?.heightCM
        commanding = false
    }

    public func controllerDidReport(_ message: String?) {
        guard let message, !message.isEmpty else { return }
        abort("controller message: \(message)")
    }

    public func checkTimeLimit() {
        guard !isAborted else { return }
        if now() - startTime >= Self.sessionLimit {
            abort("session limit \(Int(Self.sessionLimit)) s exceeded")
        }
    }

    // MARK: - Abort path

    public func abort(_ reason: String) {
        guard abortReason == nil else { return }
        abortReason = reason
        inStep = false
        commanding = false

        // These are sent directly so the abort path cannot be blocked by the
        // up/down refusal rules.
        for _ in 0..<3 {
            upstream.send(.stop)
            onCommand?(.stop)
        }
        onAbort?(reason)
    }

    // MARK: - Upstream callbacks

    private func handleState(_ newState: LinkState) {
        state = newState
        if newState == .ready {
            hasBeenReady = true
        } else if newState == .bluetoothOff || newState == .unauthorized
                    || hasBeenReady {
            abort("link lost")
        }
        onState?(newState)
    }

    private func handleReading(_ reading: DeskReading) {
        checkTimeLimit()
        guard !isAborted else { return }

        // Log every reading that arrives, including one that will abort the run.
        onReadingObserved?(reading)

        let height = reading.heightCM
        guard (Self.minReadingCM...Self.maxReadingCM).contains(height) else {
            abort("height \(height) cm outside \(Self.minReadingCM) to \(Self.maxReadingCM) cm")
            return
        }

        if !inStep, let expected = expectedHeight, height != expected {
            abort("height changed between steps from \(expected) to \(height) cm")
            return
        }

        if reading.status == .movingUp || reading.status == .movingDown {
            if !commanding {
                let reference = lastCommandActivityAt ?? startTime
                if now() - reference > Self.settleTime {
                    abort("movement when not commanded")
                    return
                }
            }
        }

        latestReading = reading
        onReading?(reading)
    }

    private func refusalReason(for command: DeskCommand) -> String? {
        guard let reading = latestReading else {
            return "no reading in \(Self.minTargetCM) to \(Self.maxTargetCM) cm yet"
        }
        guard (Self.minTargetCM...Self.maxTargetCM).contains(reading.heightCM) else {
            return "height \(reading.heightCM) cm is outside \(Self.minTargetCM) to \(Self.maxTargetCM) cm"
        }

        switch command {
        case .up:
            if reading.heightCM >= 92 {
                let reason = "upward command refused at \(reading.heightCM) cm"
                endStep()
                return reason
            }
        case .down:
            if reading.heightCM <= 84 {
                let reason = "downward command refused at \(reading.heightCM) cm"
                endStep()
                return reason
            }
        case .stop:
            break
        }
        return nil
    }
}
