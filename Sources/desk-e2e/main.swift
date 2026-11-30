import Darwin
import DeskCore
import Foundation

private enum StepAction {
    case wake
    case preset(slot: Int, target: Int)
    case hold(direction: MoveDirection, seconds: TimeInterval)
    case presetThenStop(slot: Int, target: Int, stopAfter: TimeInterval)
}

private struct Step {
    let name: String
    let target: String
    let action: StepAction
}

private struct StepResult {
    let name: String
    let start: Int?
    let target: String
    let final: Int?
    let note: String
}

@MainActor
private final class E2ERunner {
    private let link: BluetoothDeskLink
    private let guarded: GuardedLink
    private let controller: DeskController
    private let presets: PresetStore
    private let defaults: UserDefaults
    private let suiteName: String
    private let started = MonotonicClock.now()

    private var signalSources: [DispatchSourceSignal] = []
    private var tickTask: Task<Void, Never>?
    private var results: [StepResult] = []
    private var finished = false
    private var firstMoveAt: TimeInterval?
    private var stepStopHeight: Int?

    init() {
        suiteName = "local.deskcontrol.e2e.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        presets = PresetStore(defaults: defaults)
        presets.save(heightCM: 87, slot: 1)
        presets.save(heightCM: 91, slot: 2)
        presets.save(heightCM: 85, slot: 3)
        presets.save(heightCM: 90, slot: 4)

        link = BluetoothDeskLink()
        guarded = GuardedLink(
            upstream: link,
            now: { MonotonicClock.now() }
        )
        controller = DeskController(
            link: guarded,
            presets: presets,
            config: MotionConfig(),
            now: { MonotonicClock.now() }
        )
        wire()
    }

    func run() async {
        installSignalHandlers()

        log("Guarded real-desk run: readings 82 to 94 cm, targets 83 to 93 cm, limit 150 s.")
        link.start()

        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                guard let self, !self.finished else { return }
                self.controller.tick()
                self.guarded.checkTimeLimit()
            }
        }

        guard await waitUntil(30, { self.controller.snapshot.link == .ready }) else {
            if !finished {
                guarded.abort("desk not ready")
            }
            return
        }
        log("Link ready.")

        let steps: [Step] = [
            Step(name: "wake", target: "-", action: .wake),
            Step(name: "preset 87", target: "87", action: .preset(slot: 1, target: 87)),
            Step(name: "preset 91", target: "91", action: .preset(slot: 2, target: 91)),
            Step(name: "hold down 1.0 s", target: "down", action: .hold(direction: .down, seconds: 1.0)),
            Step(name: "hold up 0.8 s", target: "up", action: .hold(direction: .up, seconds: 0.8)),
            Step(
                name: "preset 85 then stop",
                target: "85",
                action: .presetThenStop(slot: 3, target: 85, stopAfter: 1.2)
            ),
            Step(name: "preset 90", target: "90", action: .preset(slot: 4, target: 90)),
        ]

        for step in steps {
            if finished || guarded.isAborted { return }
            await run(step)
        }

        guard !finished, !guarded.isAborted else { return }

        printTable()
        await sleep(0.3)
        defaults.removePersistentDomain(forName: suiteName)
        tickTask?.cancel()
        finished = true
        log("E2E COMPLETE")
        exit(0)
    }

    // MARK: - Wiring

    private func wire() {
        guarded.onCommand = { [weak self] command in
            guard let self else { return }
            if command != .stop {
                if self.firstMoveAt == nil {
                    self.firstMoveAt = MonotonicClock.now()
                }
            }
            self.log("sent \(self.name(of: command))")
        }
        guarded.onReadingObserved = { [weak self] reading in
            self?.log(
                String(
                    format: "read status=%02x height=%d cm",
                    reading.status.rawValue,
                    reading.heightCM
                )
            )
        }
        guarded.onAbort = { [weak self] reason in
            self?.handleAbort(reason)
        }
        guarded.onRefused = { [weak self] reason in
            guard let self else { return }
            self.log("REFUSED: \(reason)")
            self.guarded.abort("command refused: \(reason)")
        }
        controller.onChange = { [weak self] snapshot in
            self?.guarded.controllerDidReport(snapshot.message)
        }
    }

    private func installSignalHandlers() {
        let signals: [(Int32, String)] = [
            (SIGINT, "SIGINT"),
            (SIGTERM, "SIGTERM"),
            (SIGHUP, "SIGHUP"),
        ]
        for (signalNumber, name) in signals {
            signal(signalNumber, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .main)
            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { exit(1) }
                    if self.guarded.isAborted {
                        exit(1)
                    }
                    self.guarded.abort(name)
                }
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: - Steps

    private func run(_ step: Step) async {
        if finished || guarded.isAborted { return }

        if !isWake(step.action) {
            guard await ensureLiveStopped() else {
                if !finished {
                    guarded.abort("no live stopped reading in range")
                }
                return
            }
        }

        let start = controller.snapshot.heightCM
        guarded.beginStep(step.name)
        if finished || guarded.isAborted { return }
        firstMoveAt = nil
        stepStopHeight = nil
        var note = ""

        switch step.action {
        case .wake:
            controller.wake()
            let ok = await waitUntil(6) { self.liveStoppedInTargetRange() }
            guard ok else {
                if !finished { guarded.abort("wake did not produce a stopped reading") }
                return
            }
            note = "woke"

        case .preset(let slot, let target):
            if let height = controller.snapshot.heightCM, abs(height - target) <= 1 {
                note = "skipped, already within 1 cm"
            } else {
                controller.goToPreset(slot)
                let ok = await waitUntil(60) { self.controller.snapshot.activity == .idle }
                guard ok else {
                    if !finished { guarded.abort("preset \(target) cm did not finish") }
                    return
                }
                note = "preset moved"
            }

        case .hold(let direction, let seconds):
            controller.holdBegan(direction)
            await sleep(seconds)
            controller.holdEnded()
            _ = await waitUntil(2) { self.controller.snapshot.activity == .idle }
            note = String(format: "held %@ %.1f s", direction == .up ? "up" : "down", seconds)

        case .presetThenStop(let slot, let target, let stopAfter):
            if let height = controller.snapshot.heightCM, abs(height - target) <= 1 {
                note = "skipped, already within 1 cm"
            } else {
                controller.goToPreset(slot)
                let moving = await waitUntil(6) {
                    if case .preset = self.controller.snapshot.activity { return true }
                    return false
                }
                if moving {
                    let observed = firstMoveAt ?? MonotonicClock.now()
                    let elapsed = MonotonicClock.now() - observed
                    if elapsed < stopAfter {
                        await sleep(stopAfter - elapsed)
                    }
                    stepStopHeight = controller.snapshot.heightCM
                    log("calling stop at \(stepStopHeight.map { "\($0) cm" } ?? "unknown height")")
                    controller.stop()
                }
                let ok = await waitUntil(6) { self.controller.snapshot.activity == .idle }
                guard ok else {
                    if !finished { guarded.abort("stop did not end the preset") }
                    return
                }
                note = String(format: "stop %.1f s after the first move", stopAfter)
            }
        }

        if finished || guarded.isAborted { return }
        log("settling \(Int(GuardedLink.settleTime)) s")
        await sleep(GuardedLink.settleTime)
        if finished || guarded.isAborted { return }

        let final = controller.snapshot.heightCM
        if case .presetThenStop = step.action,
           let before = stepStopHeight, let final {
            note += ", travel after stop \(final - before) cm"
        }
        results.append(
            StepResult(name: step.name, start: start, target: step.target, final: final, note: note)
        )
        guarded.endStep()
        log(
            "step \(step.name): start \(start.map { "\($0) cm" } ?? "unknown"), "
                + "target \(step.target), final \(final.map { "\($0) cm" } ?? "unknown")"
        )
    }

    private func isWake(_ action: StepAction) -> Bool {
        if case .wake = action { return true }
        return false
    }

    private func ensureLiveStopped() async -> Bool {
        if liveStoppedInTargetRange() {
            return true
        }
        controller.wake()
        return await waitUntil(5) { self.liveStoppedInTargetRange() }
    }

    private func liveStoppedInTargetRange() -> Bool {
        let snapshot = controller.snapshot
        guard snapshot.isLive,
              snapshot.movement == nil,
              snapshot.activity == .idle,
              let height = snapshot.heightCM else { return false }
        return (GuardedLink.minTargetCM...GuardedLink.maxTargetCM).contains(height)
    }

    private func waitUntil(_ timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
        let deadline = MonotonicClock.now() + timeout
        while MonotonicClock.now() < deadline {
            if finished || guarded.isAborted { return false }
            if condition() { return true }
            await sleep(0.02)
        }
        return condition()
    }

    private func sleep(_ seconds: TimeInterval) async {
        let nanoseconds = UInt64(max(0, seconds) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanoseconds)
    }

    // MARK: - Logging and exit

    private func name(of command: DeskCommand) -> String {
        switch command {
        case .up: return "up"
        case .down: return "down"
        case .stop: return "stop"
        }
    }

    private func log(_ message: String) {
        let milliseconds = Int((MonotonicClock.now() - started) * 1000)
        print("+\(milliseconds) ms  \(message)")
        fflush(stdout)
    }

    private func handleAbort(_ reason: String) {
        guard !finished else { return }
        finished = true
        tickTask?.cancel()
        print("ABORT: \(reason)")
        printTable()
        fflush(stdout)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            exit(1)
        }
    }

    private func printTable() {
        print("")
        print("Step results:")
        let header = [
            column("step", 22),
            column("start", 7, right: true),
            column("target", 8, right: true),
            column("final", 7, right: true),
            column("note", 42),
        ].joined(separator: "  ")
        print(header)
        if results.isEmpty {
            print("  (no completed steps)")
            fflush(stdout)
            return
        }
        for result in results {
            let row = [
                column(result.name, 22),
                column(result.start.map { "\($0) cm" } ?? "-", 7, right: true),
                column(result.target, 8, right: true),
                column(result.final.map { "\($0) cm" } ?? "-", 7, right: true),
                column(result.note, 42),
            ].joined(separator: "  ")
            print(row)
        }
        fflush(stdout)
    }

    private func column(_ text: String, _ width: Int, right: Bool = false) -> String {
        guard text.count < width else { return text }
        let fill = String(repeating: " ", count: width - text.count)
        return right ? fill + text : text + fill
    }
}

Task { @MainActor in
    let runner = E2ERunner()
    await runner.run()
}

dispatchMain()
