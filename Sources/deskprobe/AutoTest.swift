import CoreBluetooth
import Darwin
import Foundation

// The only frames this test may ever write.
private let autoUpFrame = Data([0xD9, 0xFF, 0x01, 0x00, 0x59])
private let autoDownFrame = Data([0xD9, 0xFF, 0x02, 0x00, 0x5A])
private let autoStopFrame = Data([0xD9, 0xFF, 0x00, 0x00, 0x58])

private let autoService = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
private let autoWrite = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
private let autoNotify = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")

private let autoSendInterval: TimeInterval = 0.1
private let autoMaxMoveDuration: TimeInterval = 6.0
private let autoMaxMoveFrames = 60
private let autoStartLimit: TimeInterval = 3.0
private let autoStallLimit: TimeInterval = 1.5
private let autoReadingGap: TimeInterval = 0.5
private let autoSessionLimit: TimeInterval = 120.0

private let autoMinTargetHeight = 83
private let autoMaxTargetHeight = 93
private let autoAbortMinHeight = 82
private let autoAbortMaxHeight = 94

private let autoWakeWait: TimeInterval = 2.0
private let autoPretrialWait: TimeInterval = 3.0
private let autoPretrialStopWait: TimeInterval = 0.5
private let autoStoppedContinuous: TimeInterval = 1.5
private let autoObservationLimit: TimeInterval = 5.0
private let autoWriteMargin: TimeInterval = 0.25

private enum AutoDirection: String {
    case down
    case up

    var movingStatus: UInt8 {
        self == .down ? 0x41 : 0x42
    }

    var frame: Data {
        self == .down ? autoDownFrame : autoUpFrame
    }
}

private enum AutoMode: String {
    case stop
    case silent
}

private struct AutoTrialSpec {
    let direction: AutoDirection
    let target: Int
    let lead: Int
    let mode: AutoMode

    var threshold: Int {
        direction == .down ? target + lead : target - lead
    }

    func reached(_ height: Int) -> Bool {
        direction == .down ? height <= threshold : height >= threshold
    }
}

private struct AutoTrialResult {
    let index: Int
    let spec: AutoTrialSpec
    let startHeight: Int
    let sendEndHeight: Int?
    let finalHeight: Int
    let first40Ms: Int?
    let skipped: Bool
}

private let autoTrials: [AutoTrialSpec] = [
    AutoTrialSpec(direction: .down, target: 87, lead: 2, mode: .stop),
    AutoTrialSpec(direction: .up, target: 91, lead: 2, mode: .stop),
    AutoTrialSpec(direction: .down, target: 86, lead: 1, mode: .stop),
    AutoTrialSpec(direction: .up, target: 90, lead: 1, mode: .stop),
    AutoTrialSpec(direction: .down, target: 87, lead: 1, mode: .silent),
    AutoTrialSpec(direction: .up, target: 89, lead: 1, mode: .silent),
]

/// Unattended coast test. It never prompts and never needs a terminal.
final class AutoTest: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static func run(filter: String) -> Never {
        let test = AutoTest(filter: filter)
        withExtendedLifetime(test) { RunLoop.main.run() }
        exit(1)
    }

    private let filter: String
    private let start = Date()
    private var central: CBCentralManager!
    private var target: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var signalSources: [DispatchSourceSignal] = []

    private var subscribed = false
    private var started = false
    private var finished = false
    private var trialIndex = 0
    private var results: [AutoTrialResult] = []
    private var lastFinalHeight: Int?

    private var latestStatus: UInt8?
    private var latestHeight: Int?
    private var latestFrameTime: Date?
    private var lastReadingTime: Date?
    private var lastWriteTime: Date?

    private var trial: AutoTrialSpec?
    private var sending = false
    private var observing = false
    private var startHeight = 0
    private var lastDirectionHeight = 0
    private var firstMoveFrameTime: Date?
    private var lastMoveFrameTime: Date?
    private var moveFramesSent = 0
    private var sawMoving = false
    private var lastHeightChangeTime: Date?
    private var sendingEndedTime: Date?
    private var sendEndHeight: Int?
    private var first40AfterEnd: Date?
    private var stoppedSince: Date?

    private init(filter: String) {
        self.filter = filter.lowercased()
        super.init()
        installSignalHandlers()
        central = CBCentralManager(delegate: self, queue: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + autoSessionLimit) { [weak self] in
            guard let self, !self.finished else { return }
            self.abort("session limit \(Int(autoSessionLimit)) s exceeded")
        }
    }

    // MARK: - Signals

    private func installSignalHandlers() {
        let signals: [(Int32, String)] = [
            (SIGINT, "SIGINT"),
            (SIGTERM, "SIGTERM"),
            (SIGHUP, "SIGHUP"),
        ]
        for (sig, name) in signals {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                guard let self else { exit(1) }
                self.abort(name)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: - Central

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard !finished else { return }
        switch central.state {
        case .poweredOn:
            log("Scanning...")
            central.scanForPeripherals(withServices: nil)
        case .unauthorized:
            abort("Bluetooth permission denied")
        case .poweredOff:
            abort("Bluetooth is off")
        case .unsupported:
            abort("Bluetooth LE is not supported")
        default:
            if target != nil {
                abort("Bluetooth became unavailable")
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard !finished, target == nil else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        guard name.lowercased().contains(filter) else { return }
        target = peripheral
        central.stopScan()
        log("Connecting to \(name)...")
        central.connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard !finished else { return }
        log("Connected.")
        peripheral.delegate = self
        peripheral.discoverServices([autoService])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral,
                        error: Error?) {
        guard !finished else { return }
        abort("connection failed: \(error?.localizedDescription ?? "unknown error")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral,
                        error: Error?) {
        guard !finished else { return }
        finished = true
        log("LINK LOST")
        pump(for: autoWriteMargin)
        exit(1)
    }

    // MARK: - Peripheral

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard !finished else { return }
        if let error {
            abort("service discovery failed: \(error.localizedDescription)")
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == autoService }) else {
            abort("service \(autoService.uuidString) not found")
        }
        peripheral.discoverCharacteristics([autoWrite, autoNotify], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                    error: Error?) {
        guard !finished else { return }
        if let error {
            abort("characteristic discovery failed: \(error.localizedDescription)")
        }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == autoWrite {
                writeCharacteristic = characteristic
            } else if characteristic.uuid == autoNotify {
                notifyCharacteristic = characteristic
            }
        }
        guard writeCharacteristic != nil, let notify = notifyCharacteristic else {
            abort("write or notify characteristic not found")
        }
        peripheral.setNotifyValue(true, for: notify)
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard !finished else { return }
        if let error {
            abort("subscribe failed: \(error.localizedDescription)")
        }
        guard characteristic.uuid == autoNotify else { return }
        guard characteristic.isNotifying else {
            abort("subscribe failed: notifications not enabled")
        }
        guard !subscribed else { return }
        subscribed = true
        log("Subscribed.")
        beginWake()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard !finished, error == nil, characteristic.uuid == autoNotify,
              let value = characteristic.value else { return }
        handleFrame([UInt8](value))
    }

    // MARK: - Frames

    private func handleFrame(_ bytes: [UInt8]) {
        guard bytes.count == 5, bytes[0] == 0x99 else { return }
        let sum = bytes[0] &+ bytes[1] &+ bytes[2] &+ bytes[3]
        guard (sum & 0x7F) == bytes[4] else { return }
        guard checkSession() else { return }

        let now = Date()
        let status = bytes[1]
        let height = Int(bytes[3])

        latestStatus = status
        latestHeight = height
        latestFrameTime = now
        lastReadingTime = now
        log("+\(elapsedMilliseconds(now)) ms  status=\(statusText(status)) height=\(height) cm")

        // This limit applies to every reading, at any time.
        if height < autoAbortMinHeight || height > autoAbortMaxHeight {
            abort("height \(height) cm outside \(autoAbortMinHeight) to \(autoAbortMaxHeight) cm")
        }

        if sending, let spec = trial {
            if status != 0x40, status != spec.direction.movingStatus {
                abort("status \(statusText(status)) while sending \(spec.direction.rawValue)")
            }
            if spec.direction == .down, height > lastDirectionHeight {
                abort("height \(height) cm moved up while sending down")
            }
            if spec.direction == .up, height < lastDirectionHeight {
                abort("height \(height) cm moved down while sending up")
            }
            if height != lastDirectionHeight {
                lastDirectionHeight = height
                if sawMoving {
                    lastHeightChangeTime = now
                }
            }
            if status == spec.direction.movingStatus, !sawMoving {
                sawMoving = true
                lastHeightChangeTime = now
            }
            if spec.reached(height) {
                endSending()
                return
            }
            return
        }

        if observing, let spec = trial {
            if status != 0x40, status != spec.direction.movingStatus {
                abort("status \(statusText(status)) while coasting after \(spec.direction.rawValue)")
            }
            if spec.direction == .down, height > lastDirectionHeight {
                abort("height \(height) cm moved up while coasting after down")
            }
            if spec.direction == .up, height < lastDirectionHeight {
                abort("height \(height) cm moved down while coasting after up")
            }
            lastDirectionHeight = height

            if status == 0x40 {
                if first40AfterEnd == nil {
                    first40AfterEnd = now
                }
                if stoppedSince == nil {
                    stoppedSince = now
                }
                if let stopped = stoppedSince,
                   now.timeIntervalSince(stopped) >= autoStoppedContinuous {
                    completeTrial()
                }
            } else {
                stoppedSince = nil
            }
            return
        }

        // No trial is active: the desk must stay stopped.
        if status != 0x40 {
            if status == 0x41 {
                abort("status 41 (down) while no trial is active")
            } else if status == 0x42 {
                abort("status 42 (up) while no trial is active")
            } else {
                abort("status \(statusText(status)) while no trial is active")
            }
        }
    }

    private func statusText(_ status: UInt8) -> String {
        String(format: "%02x", status)
    }

    // MARK: - Wake and trial setup

    private func beginWake() {
        guard checkSession() else { return }
        log("Sending stop x3 to wake the desk; no movement.")
        sendStops(count: 3) { [weak self] in
            guard let self, self.checkSession() else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + autoWakeWait) { [weak self] in
                self?.checkWake()
            }
        }
    }

    private func checkWake() {
        guard checkSession() else { return }
        guard let frameTime = latestFrameTime, Date().timeIntervalSince(frameTime) < 1.0,
              latestStatus == 0x40, let height = latestHeight else {
            abort("no fresh stopped reading after the wake stops")
        }
        guard height >= autoMinTargetHeight, height <= autoMaxTargetHeight else {
            abort("height \(height) cm outside \(autoMinTargetHeight) to \(autoMaxTargetHeight) cm after wake")
        }
        log("Wake reading: stopped, \(height) cm.")
        lastFinalHeight = height
        startTrial(0)
    }

    private func startTrial(_ index: Int) {
        guard checkSession() else { return }
        guard index < autoTrials.count else {
            succeed()
        }
        trialIndex = index
        trial = nil
        sending = false
        observing = false
        let spec = autoTrials[index]
        log("")
        log("=== Trial \(index + 1)/\(autoTrials.count): \(spec.direction.rawValue) target \(spec.target) lead \(spec.lead) \(spec.mode.rawValue) ===")

        // Wait 3 s, send one stop, then wait 0.5 s before checking the reading.
        DispatchQueue.main.asyncAfter(deadline: .now() + autoPretrialWait) { [weak self] in
            guard let self, self.checkSession() else { return }
            self.write(autoStopFrame)
            DispatchQueue.main.asyncAfter(deadline: .now() + autoPretrialStopWait) { [weak self] in
                self?.beginTrial(index)
            }
        }
    }

    private func beginTrial(_ index: Int) {
        guard checkSession() else { return }
        guard index == trialIndex, index < autoTrials.count else { return }
        let spec = autoTrials[index]

        guard let frameTime = latestFrameTime, Date().timeIntervalSince(frameTime) < 1.0,
              latestStatus == 0x40, let height = latestHeight else {
            abort("no fresh stopped reading before trial \(index + 1)")
        }
        guard height >= autoMinTargetHeight, height <= autoMaxTargetHeight else {
            abort("height \(height) cm outside \(autoMinTargetHeight) to \(autoMaxTargetHeight) cm before trial \(index + 1)")
        }
        if let previous = lastFinalHeight, height != previous {
            abort("height \(height) cm differs from previous final \(previous) cm before trial \(index + 1)")
        }

        if spec.reached(height) {
            log("SKIPPED trial \(index + 1): height \(height) cm is already at or past \(spec.threshold) cm.")
            results.append(AutoTrialResult(index: index + 1, spec: spec, startHeight: height,
                                           sendEndHeight: nil, finalHeight: height,
                                           first40Ms: nil, skipped: true))
            startTrial(index + 1)
            return
        }

        trial = spec
        startHeight = height
        lastDirectionHeight = height
        firstMoveFrameTime = nil
        lastMoveFrameTime = nil
        moveFramesSent = 0
        sawMoving = false
        lastHeightChangeTime = nil
        sendingEndedTime = nil
        sendEndHeight = nil
        first40AfterEnd = nil
        stoppedSince = nil
        sending = true
        observing = false
        log("Start height \(height) cm; send \(spec.direction.rawValue) until \(spec.threshold) cm.")
        sendMoveTick()
    }

    // MARK: - Sending

    private func sendMoveTick() {
        guard checkSession(), sending, let spec = trial else { return }
        let now = Date()
        if firstMoveFrameTime == nil {
            firstMoveFrameTime = now
        }
        guard let first = firstMoveFrameTime else { return }

        // Reaching the threshold on a tick is a normal end, checked before the
        // hard limits so no frame is sent past them.
        if let height = latestHeight, spec.reached(height) {
            endSending()
            return
        }

        let elapsed = now.timeIntervalSince(first)
        if elapsed >= autoMaxMoveDuration {
            abort("max move duration \(Int(autoMaxMoveDuration)) s exceeded in trial \(trialIndex + 1)")
        }
        if moveFramesSent >= autoMaxMoveFrames {
            abort("max up/down frames \(autoMaxMoveFrames) exceeded in trial \(trialIndex + 1)")
        }
        if !sawMoving, elapsed >= autoStartLimit {
            abort("movement not seen within \(autoStartLimit) s in trial \(trialIndex + 1)")
        }
        if sawMoving, let changed = lastHeightChangeTime,
           now.timeIntervalSince(changed) >= autoStallLimit {
            abort("height stalled for \(autoStallLimit) s in trial \(trialIndex + 1)")
        }
        // The gap applies while sending, so it starts at the first move frame.
        let readingReference = max(lastReadingTime ?? first, first)
        if now.timeIntervalSince(readingReference) >= autoReadingGap {
            abort("no reading for \(autoReadingGap) s while sending in trial \(trialIndex + 1)")
        }

        moveFramesSent += 1
        lastMoveFrameTime = now
        write(spec.direction.frame)

        DispatchQueue.main.asyncAfter(deadline: .now() + autoSendInterval) { [weak self] in
            self?.sendMoveTick()
        }
    }

    private func endSending() {
        guard sending, let spec = trial else { return }
        sending = false
        observing = true
        let now = Date()
        sendingEndedTime = now
        sendEndHeight = latestHeight ?? startHeight
        stoppedSince = nil
        log("Sending ended at \(sendEndHeight ?? startHeight) cm; \(spec.mode == .stop ? "sending stop x3" : "silent").")
        if spec.mode == .stop {
            sendStops(count: 3) {}
        }
        scheduleObservationTick()
    }

    private func scheduleObservationTick() {
        DispatchQueue.main.asyncAfter(deadline: .now() + autoSendInterval) { [weak self] in
            self?.observationTick()
        }
    }

    private func observationTick() {
        guard checkSession(), observing else { return }
        let now = Date()
        // A silent link is not evidence of a continuous stop. Require a fresh
        // reading as well as the continuity timer.
        if let stopped = stoppedSince,
           now.timeIntervalSince(stopped) >= autoStoppedContinuous,
           let reading = lastReadingTime,
           now.timeIntervalSince(reading) < autoReadingGap {
            completeTrial()
            return
        }
        if let last = lastMoveFrameTime, now.timeIntervalSince(last) >= autoObservationLimit {
            abort("stopped (40) not continuous for \(autoStoppedContinuous) s within \(autoObservationLimit) s after the last move frame")
        }
        scheduleObservationTick()
    }

    private func completeTrial() {
        guard observing, let spec = trial else { return }
        observing = false
        let final = latestHeight ?? startHeight
        let first40Ms: Int?
        if let first40 = first40AfterEnd, let lastMove = lastMoveFrameTime {
            first40Ms = Int(first40.timeIntervalSince(lastMove) * 1000)
        } else {
            first40Ms = nil
        }
        let result = AutoTrialResult(index: trialIndex + 1, spec: spec, startHeight: startHeight,
                                     sendEndHeight: sendEndHeight, finalHeight: final,
                                     first40Ms: first40Ms, skipped: false)
        results.append(result)
        lastFinalHeight = final
        trial = nil
        log("Trial \(trialIndex + 1) done: final \(final) cm, final-target \(final - spec.target) cm, travel after send \(final - (sendEndHeight ?? startHeight)) cm, first 40 after last move \(first40Ms.map { "\($0) ms" } ?? "not seen").")
        startTrial(trialIndex + 1)
    }

    // MARK: - Writing

    private func write(_ frame: Data) {
        guard let peripheral = target, let characteristic = writeCharacteristic else {
            log("No writable characteristic; nothing sent.")
            return
        }
        peripheral.writeValue(frame, for: characteristic, type: .withoutResponse)
        lastWriteTime = Date()
        let name: String
        if frame == autoUpFrame {
            name = "up"
        } else if frame == autoDownFrame {
            name = "down"
        } else {
            name = "stop"
        }
        log("+\(elapsedMilliseconds(lastWriteTime!)) ms  sent \(name)")
    }

    /// Three stop frames 100 ms apart, then at least 250 ms for the last to leave.
    private func sendStopBurst() {
        guard target != nil, writeCharacteristic != nil else { return }
        for index in 0..<3 {
            if index > 0 {
                pump(for: autoSendInterval)
            }
            write(autoStopFrame)
        }
        pump(for: autoWriteMargin)
    }

    private func sendStops(count: Int, completion: @escaping () -> Void) {
        guard count > 0 else {
            completion()
            return
        }
        write(autoStopFrame)
        guard count > 1 else {
            completion()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + autoSendInterval) { [weak self] in
            guard let self, !self.finished else { return }
            self.sendStops(count: count - 1, completion: completion)
        }
    }

    /// Keep the run loop alive so queued writes can leave the machine.
    private func pump(for interval: TimeInterval) {
        let deadline = Date().addingTimeInterval(interval)
        while Date() < deadline {
            RunLoop.main.run(until: min(deadline, Date().addingTimeInterval(0.01)))
        }
    }

    private func waitForWriteMargin() {
        guard let last = lastWriteTime else { return }
        let remaining = autoWriteMargin - Date().timeIntervalSince(last)
        if remaining > 0 {
            pump(for: remaining)
        }
    }

    // MARK: - Session checks and exit

    private func checkSession() -> Bool {
        if finished { return false }
        if Date().timeIntervalSince(start) >= autoSessionLimit {
            abort("session limit \(Int(autoSessionLimit)) s exceeded")
        }
        return true
    }

    private func elapsedMilliseconds(_ date: Date) -> Int {
        Int(date.timeIntervalSince(start) * 1000)
    }

    private func succeed() -> Never {
        if finished { exit(0) }
        finished = true
        log("")
        printTable()
        waitForWriteMargin()
        log("AUTO-TEST COMPLETE")
        exit(0)
    }

    private func abort(_ reason: String) -> Never {
        if finished {
            waitForWriteMargin()
            exit(1)
        }
        finished = true
        sendStopBurst()
        log("ABORT: \(reason)")
        printTable()
        waitForWriteMargin()
        exit(1)
    }

    private func printTable() {
        log("")
        log("Trial results:")
        let header = [
            column("#", 3, right: true),
            column("direction", 9),
            column("target", 6, right: true),
            column("lead", 4, right: true),
            column("mode", 6),
            column("start", 5, right: true),
            column("send-end", 8, right: true),
            column("final", 5, right: true),
            column("final-target", 12, right: true),
            column("travel-after", 12, right: true),
            column("last-move-to-40", 15, right: true),
        ].joined(separator: "  ")
        log(header)

        if results.isEmpty {
            log("  (no completed trials)")
            return
        }
        for result in results {
            let first40 = result.skipped ? "-" : (result.first40Ms.map { "\($0) ms" } ?? "n/a")
            let row = [
                column("\(result.index)", 3, right: true),
                column(result.spec.direction.rawValue, 9),
                column("\(result.spec.target)", 6, right: true),
                column("\(result.spec.lead)", 4, right: true),
                column(result.spec.mode.rawValue, 6),
                column(result.skipped ? "-" : "\(result.startHeight)", 5, right: true),
                column(result.skipped ? "-" : "\(result.sendEndHeight ?? result.startHeight)", 8, right: true),
                column("\(result.finalHeight)", 5, right: true),
                column(result.skipped ? "-" : "\(result.finalHeight - result.spec.target)", 12, right: true),
                column(result.skipped ? "-" : "\(result.finalHeight - (result.sendEndHeight ?? result.startHeight))", 12, right: true),
                column(first40, 15, right: true),
            ].joined(separator: "  ")
            log(row)
        }
    }

    private func column(_ text: String, _ width: Int, right: Bool = false) -> String {
        guard text.count < width else { return text }
        let fill = String(repeating: " ", count: width - text.count)
        return right ? fill + text : text + fill
    }
}
