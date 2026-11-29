import CoreBluetooth
import Darwin
import Foundation

// The only bytes this tool may ever write: one protocol 1 "up" frame, and the
// protocol 1 "stop" frame. Defined once; no other frame may ever be sent.
private let upFrame = Data([0xD9, 0xFF, 0x01, 0x00, 0x59])
private let stopFrame = Data([0xD9, 0xFF, 0x00, 0x00, 0x58])

private let nudgeService = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
private let nudgeWrite = CBUUID(string: "6E400002-B5A3-F393-E0A9-E50E24DCCA9E")
private let nudgeNotify = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")

/// Time between the single "up" frame and the first "stop" frame.
private let stopDelay: TimeInterval = 2.5

/// Wake test: leave the desk idle, then repeat "up" as the phone app does.
private let wakeIdle: TimeInterval = 30
private let wakeRepeatInterval: TimeInterval = 0.1
private let wakeMaxDuration: TimeInterval = 2.0
private let wakeMaxSends = 20

/// Movement tests. `.single` sends one "up" frame; `.wake` repeats it for a bounded time.
final class Nudge: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Mode { case single, wake }

    static func run(filter: String, mode: Mode = .single) -> Never {
        // Step 1: refuse non-interactive input before any Bluetooth object exists.
        guard isatty(STDIN_FILENO) != 0 else {
            log("deskprobe movement tests must be run in an interactive terminal.")
            exit(2)
        }
        let nudge = Nudge(filter: filter, mode: mode)
        withExtendedLifetime(nudge) { RunLoop.main.run() }
        exit(1)
    }

    private let filter: String
    private let mode: Mode
    private var upStarted: Date?
    private var upSends = 0
    private let start = Date()
    private var central: CBCentralManager!

    private var target: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var signalSources: [DispatchSourceSignal] = []

    private var didBecomeReady = false
    private var promptResolved = false
    private var upSent = false
    private var concluding = false
    private var finished = false

    private var firstFrameTime: Date?
    private var lastFrameTime: Date?
    private var frameCount = 0
    private var previousStatus: UInt8?
    private var previousHeight: UInt8?
    private var latestStatus: UInt8?
    private var latestHeight: UInt8?
    private var latestFrameTime: Date?

    private var startingHeight: UInt8?
    private var statusesAfterUp: [UInt8] = []
    private var firstUpMovingTime: Date?
    private var stoppedAfterUpTime: Date?

    private init(filter: String, mode: Mode) {
        self.mode = mode
        self.filter = filter.lowercased()
        super.init()
        installSignalHandlers()
        central = CBCentralManager(delegate: self, queue: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, !self.didBecomeReady, !self.finished else { return }
            log("Not ready within 30 seconds. Nothing sent.")
            log("  connected: \(self.target?.state == .connected)")
            log("  write characteristic found: \(self.writeCharacteristic != nil)")
            log("  subscribed: \(self.notifyCharacteristic?.isNotifying == true)")
            log("  valid frames: \(self.frameCount)")
            self.finish(1)
        }
    }

    // MARK: - Signal safety

    private func installSignalHandlers() {
        for sig in [SIGINT, SIGTERM, SIGHUP] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler { [weak self] in
                if let self, self.upSent, !self.finished {
                    self.sendStopBurst()
                }
                exit(130)
            }
            source.resume()
            signalSources.append(source)
        }
    }

    // MARK: - Central

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if upSent, central.state != .poweredOn {
            log("LINK LOST. If the desk is moving, stop it at the keypad.")
            exit(1)
        }
        switch central.state {
        case .poweredOn:
            log("Scanning...")
            central.scanForPeripherals(withServices: nil)
        case .unauthorized:
            log("Bluetooth permission denied. Allow your terminal app in System Settings > Privacy & Security > Bluetooth.")
            exit(1)
        case .poweredOff:
            log("Bluetooth is off.")
            exit(1)
        case .unsupported:
            log("Bluetooth LE is not supported.")
            exit(1)
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name ?? ""
        guard target == nil, name.lowercased().contains(filter) else { return }
        target = peripheral
        central.stopScan()
        log("Connecting to \(name)...")
        central.connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        log("Connected.")
        peripheral.delegate = self
        peripheral.discoverServices([nudgeService])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        log("Connection failed: \(error?.localizedDescription ?? "unknown error")")
        finish(1)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard !concluding, !finished else { return }
        if upSent {
            // The link is gone, so no stop frame can reach the desk.
            log("LINK LOST. If the desk is moving, stop it at the keypad.")
            exit(1)
        }
        log("Disconnected: \(error?.localizedDescription ?? "no error")")
        exit(1)
    }

    // MARK: - Peripheral

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            log("Service discovery failed: \(error.localizedDescription)")
            finish(1)
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == nudgeService }) else {
            log("Service \(nudgeService.uuidString) not found.")
            finish(1)
            return
        }
        peripheral.discoverCharacteristics([nudgeWrite, nudgeNotify], for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error {
            log("Characteristic discovery failed: \(error.localizedDescription)")
            finish(1)
            return
        }
        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == nudgeWrite {
                writeCharacteristic = characteristic
            } else if characteristic.uuid == nudgeNotify {
                notifyCharacteristic = characteristic
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
        guard writeCharacteristic != nil, notifyCharacteristic != nil else {
            log("Write or notify characteristic not found.")
            finish(1)
            return
        }
        checkReady()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        if let error {
            log("Subscribe failed: \(error.localizedDescription)")
            finish(1)
            return
        }
        switch mode {
        case .single:
            log("Subscribed. If no reading appears, tap down once on the keypad to wake the desk.")
        case .wake:
            log("Subscribed. Do NOT touch the keypad. Waiting \(Int(wakeIdle)) s for the desk to go idle...")
            checkReady()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, characteristic.uuid == nudgeNotify, let value = characteristic.value else { return }
        handleFrame([UInt8](value))
    }

    // MARK: - Frames

    private func handleFrame(_ bytes: [UInt8]) {
        guard bytes.count == 5, bytes[0] == 0x99 else { return }
        let sum = bytes[0] &+ bytes[1] &+ bytes[2] &+ bytes[3]
        guard (sum & 0x7F) == bytes[4] else { return }

        let now = Date()
        let status = bytes[1]
        let height = bytes[3]

        frameCount += 1
        if firstFrameTime == nil { firstFrameTime = now }
        lastFrameTime = now
        latestStatus = status
        latestHeight = height
        latestFrameTime = now

        if upSent {
            if startingHeight == nil { startingHeight = height }
            if !statusesAfterUp.contains(status) { statusesAfterUp.append(status) }
            if status == 0x42, firstUpMovingTime == nil { firstUpMovingTime = now }
            if status == 0x40, firstUpMovingTime != nil, stoppedAfterUpTime == nil { stoppedAfterUpTime = now }
        }

        let changed = status != previousStatus || height != previousHeight
        previousStatus = status
        previousHeight = height

        if upSent || changed {
            logFrame(status: status, height: height, at: now)
        }

        // While repeating, anything other than stopped or moving up ends the test.
        if mode == .wake, upSent, status != 0x40, status != 0x42 {
            log("Unexpected status \(statusText(status)). Stopping.")
            finish(1)
            return
        }

        checkReady()
    }

    private func logFrame(status: UInt8, height: UInt8, at date: Date) {
        log("+\(elapsedMilliseconds(date)) ms  status=\(statusText(status)) height=\(height) cm")
    }

    private func statusText(_ status: UInt8) -> String {
        String(format: "%02x", status)
    }

    private func elapsedMilliseconds(_ date: Date) -> Int {
        Int(date.timeIntervalSince(start) * 1000)
    }

    // MARK: - Prompt

    private func checkReady() {
        guard !didBecomeReady, !finished, writeCharacteristic != nil else { return }
        if mode == .wake {
            // An idle desk may send nothing, so readiness does not need a reading.
            guard notifyCharacteristic?.isNotifying == true else { return }
            didBecomeReady = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wakeIdle) { [weak self] in
                guard let self, !self.finished else { return }
                let age = self.latestFrameTime.map { String(format: "%.1f s ago", Date().timeIntervalSince($0)) }
                log("Idle wait over. Last reading: \(age ?? "none received").")
                self.beginPrompt()
            }
            return
        }
        guard latestFrameTime != nil else { return }
        // Wait for the desk to be stopped; the 30 s timeout covers a desk that never is.
        guard latestStatus == 0x40 else { return }
        didBecomeReady = true
        beginPrompt()
    }

    private func beginPrompt() {
        // Discard anything typed before the prompt, so only a new Enter counts.
        tcflush(STDIN_FILENO, TCIFLUSH)
        switch mode {
        case .single:
            log("Clear the area and stand at the keypad. Press Enter to send ONE up command (stop follows after \(stopDelay) s), Ctrl-C to abort.")
        case .wake:
            log("Clear 20 cm above the desk and stand at the keypad without touching it. Press Enter to send REPEATED up commands for \(wakeMaxDuration) s, Ctrl-C to abort.")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self, !self.promptResolved, !self.finished else { return }
            self.promptResolved = true
            log("No Enter within 60 seconds. Nothing sent.")
            self.finish(1)
        }
        Thread.detachNewThread { [weak self] in
            let line = readLine()
            DispatchQueue.main.async {
                guard let self, !self.promptResolved, !self.finished else { return }
                self.promptResolved = true
                self.handleEnter(line)
            }
        }
    }

    private func handleEnter(_ line: String?) {
        guard line != nil else {
            log("End of input. Nothing sent.")
            finish(1)
            return
        }
        let fresh = latestFrameTime.map { Date().timeIntervalSince($0) < 1.0 } ?? false
        switch mode {
        case .single:
            guard fresh, latestStatus == 0x40 else {
                log("No fresh stopped frame. Nothing sent.")
                finish(1)
                return
            }
            sendUp()
        case .wake:
            guard !fresh || latestStatus == 0x40 else {
                log("Desk is not stopped. Nothing sent.")
                finish(1)
                return
            }
            startRepeatingUp()
        }
    }

    private func startRepeatingUp() {
        guard !upSent else { return }
        upSent = true
        // Only a current reading counts as the starting height.
        if let time = latestFrameTime, Date().timeIntervalSince(time) < 1.0 {
            startingHeight = latestHeight
        }
        upStarted = Date()
        repeatUp()
    }

    /// Bounded by both time and count, so a stalled or resumed process cannot keep sending.
    private func repeatUp() {
        guard !finished, let upStarted else { return }
        guard upSends < wakeMaxSends, Date().timeIntervalSince(upStarted) < wakeMaxDuration else {
            sendStops(count: 3) { [weak self] in
                self?.scheduleReport()
            }
            return
        }
        upSends += 1
        write(upFrame)
        DispatchQueue.main.asyncAfter(deadline: .now() + wakeRepeatInterval) { [weak self] in
            self?.repeatUp()
        }
    }

    // MARK: - Movement

    private func sendUp() {
        guard !upSent, let height = latestHeight else { return }
        upSent = true
        startingHeight = height
        write(upFrame)
        DispatchQueue.main.asyncAfter(deadline: .now() + stopDelay) { [weak self] in
            self?.sendStops(count: 3) { [weak self] in
                self?.scheduleReport()
            }
        }
    }

    private func sendStops(count: Int, completion: @escaping () -> Void) {
        guard count > 0 else {
            completion()
            return
        }
        write(stopFrame)
        guard count > 1 else {
            completion()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.sendStops(count: count - 1, completion: completion)
        }
    }

    private func scheduleReport() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.printSummaryAndExit()
        }
    }

    private func printSummaryAndExit() {
        guard !finished else { return }

        let meanInterval: String
        if let first = firstFrameTime, let last = lastFrameTime, frameCount > 1 {
            meanInterval = "\(Int(last.timeIntervalSince(first) * 1000) / (frameCount - 1)) ms"
        } else {
            meanInterval = "n/a"
        }
        let statuses = statusesAfterUp.isEmpty
            ? "none"
            : statusesAfterUp.map { statusText($0) }.joined(separator: ", ")

        log("")
        log("Summary:")
        log("  starting height: \(startingHeight.map { "\($0) cm" } ?? "unknown")")
        log("  final height: \(latestHeight.map { "\($0) cm" } ?? "unknown")")
        log("  statuses after up: \(statuses)")
        log("  frames: \(frameCount), mean interval: \(meanInterval)")
        log("  up (42) first seen: \(firstUpMovingTime.map { "+\(elapsedMilliseconds($0)) ms" } ?? "not seen")")
        log("  stopped (40) again: \(stoppedAfterUpTime.map { "+\(elapsedMilliseconds($0)) ms" } ?? "not seen")")

        concluding = true
        finish(0)
    }

    private func write(_ frame: Data) {
        guard let peripheral = target, let characteristic = writeCharacteristic else {
            log("No writable characteristic; nothing sent.")
            return
        }
        peripheral.writeValue(frame, for: characteristic, type: .withoutResponse)
        log("+\(elapsedMilliseconds(Date())) ms  sent \(frame == upFrame ? "up" : "stop")")
    }

    /// Three stop frames 100 ms apart, then at least 200 ms for the last one to leave.
    private func sendStopBurst() {
        for index in 0..<3 {
            if index > 0 { pump(for: 0.1) }
            write(stopFrame)
        }
        pump(for: 0.25)
    }

    /// Keep the run loop alive for a fixed interval so queued writes can flush.
    private func pump(for interval: TimeInterval) {
        let deadline = Date().addingTimeInterval(interval)
        while Date() < deadline {
            RunLoop.main.run(until: min(deadline, Date().addingTimeInterval(0.01)))
        }
    }

    // MARK: - Exit

    private func finish(_ code: Int32) {
        guard !finished else { return }
        finished = true
        if upSent {
            sendStopBurst()
        }
        if concluding, let peripheral = target {
            central.cancelPeripheralConnection(peripheral)
        }
        exit(code)
    }
}
