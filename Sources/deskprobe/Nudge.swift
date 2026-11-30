import CoreBluetooth
import Darwin
import Foundation

// The only bytes this tool may ever write: one protocol 1 "up" frame, the
// protocol 1 "stop" frame, and (go-to mode only) move-to-height built below.
// Defined once; no other frame may ever be sent.
private let upFrame = Data([0xD9, 0xFF, 0x01, 0x00, 0x59])
private let stopFrame = Data([0xD9, 0xFF, 0x00, 0x00, 0x58])

/// The one move-to-height frame builder: `D9 FF 04 <cm> <7-bit checksum>`.
private func moveToHeightFrame(_ height: UInt8) -> Data {
    let sum = 0xD9 + 0xFF + 0x04 + Int(height)
    return Data([0xD9, 0xFF, 0x04, height, UInt8(sum & 0x7F)])
}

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

/// Go-to test: bounded downward move-to-height.
private let gotoPostStopWait: TimeInterval = 2.0
private let gotoMoveInterval: TimeInterval = 0.1
private let gotoMaxSends = 80
private let gotoMaxDuration: TimeInterval = 8.0
private let gotoDownTimeout: TimeInterval = 3.0
private let gotoReadingGap: TimeInterval = 0.5
private let gotoSuccessStopped = 10
private let gotoMinHeight: UInt8 = 65
private let gotoMaxHeight: UInt8 = 120
private let gotoDrop: UInt8 = 5

/// Interrupt test: wake with stops, then a bounded move-to-height cut off by
/// either silence or stop frames.
private let interruptPostStopWait: TimeInterval = 2.0
private let interruptMoveInterval: TimeInterval = 0.1
private let interruptMoveDuration: TimeInterval = 1.5
private let interruptMaxSends = 15
private let interruptObservation: TimeInterval = 8.0
private let interruptReadingGap: TimeInterval = 0.5
private let interruptConfirmWait: TimeInterval = 0.5
private let interruptMinHeight: UInt8 = 70
private let interruptMaxHeight: UInt8 = 110
private let interruptPivotHeight: UInt8 = 90
private let interruptTravel: UInt8 = 10

/// Movement tests. `.single` sends one "up" frame; `.wake` repeats it for a
/// bounded time; `.goTo` sends stop, then a bounded downward move-to-height;
/// `.interrupt` cuts a bounded move-to-height off with silence or stops.
final class Nudge: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    enum Mode { case single, wake, goTo, interrupt }
    enum InterruptStyle { case silent, stop }

    static func run(filter: String, mode: Mode = .single,
                    interruptStyle: InterruptStyle = .silent) -> Never {
        // Step 1: refuse non-interactive input before any Bluetooth object exists.
        guard isatty(STDIN_FILENO) != 0 else {
            log("deskprobe movement tests must be run in an interactive terminal.")
            exit(2)
        }
        let nudge = Nudge(filter: filter, mode: mode, interruptStyle: interruptStyle)
        withExtendedLifetime(nudge) { RunLoop.main.run() }
        exit(1)
    }

    private let filter: String
    private let mode: Mode
    private let interruptStyle: InterruptStyle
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
    private var moveSent = false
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

    // Go-to mode state.
    private var gotoLogging = false
    private var gotoFirstStopTime: Date?
    private var gotoFirstReadingAfterStop: Date?
    private var gotoStartHeight: UInt8?
    private var gotoTarget: UInt8?
    private var gotoMoveStart: Date?
    private var gotoMoveSends = 0
    private var gotoSawDown = false
    private var gotoDownTime: Date?
    private var gotoLastStoppedTime: Date?
    private var gotoStoppedRun = 0
    private var gotoEnding = false
    private var gotoEndReason: String?

    // Interrupt mode state.
    private var interruptLogging = false
    private var interruptStartHeight: UInt8?
    private var interruptTarget: UInt8?
    private var interruptDirectionUp = false
    private var interruptMoveStart: Date?
    private var interruptMoveSends = 0
    private var interruptMoving = false
    private var interruptWatching = false
    private var interruptObserving = false
    private var interruptObservationScheduled = false
    private var interruptSawMoving = false
    private var interruptLastMoveFrameTime: Date?
    private var interruptHeightAtLastMoveFrame: UInt8?
    private var interruptFirstStoppedAfterLastMove: Date?
    private var interruptAbortReason: String?
    private var interruptMovePromptResolved = false
    private var interruptSawMovingByInterrupt = false

    private init(filter: String, mode: Mode, interruptStyle: InterruptStyle) {
        self.mode = mode
        self.interruptStyle = interruptStyle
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
                if let self, self.moveSent, !self.finished {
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
        if moveSent, central.state != .poweredOn {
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
        if moveSent {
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
        case .goTo:
            log("Subscribed. Do NOT touch the keypad. Waiting \(Int(wakeIdle)) s for the desk to go idle...")
            checkReady()
        case .interrupt:
            log("Subscribed.")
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

        if moveSent {
            if startingHeight == nil { startingHeight = height }
            if !statusesAfterUp.contains(status) { statusesAfterUp.append(status) }
            if status == 0x42, firstUpMovingTime == nil { firstUpMovingTime = now }
            if status == 0x40, firstUpMovingTime != nil, stoppedAfterUpTime == nil { stoppedAfterUpTime = now }
        }

        let changed = status != previousStatus || height != previousHeight
        previousStatus = status
        previousHeight = height

        if moveSent || gotoLogging || interruptLogging || changed {
            logFrame(status: status, height: height, at: now)
        }

        if mode == .goTo {
            handleGoToFrame(status: status, height: height, at: now)
        }
        if mode == .interrupt {
            handleInterruptFrame(status: status, height: height, at: now)
        }

        // While repeating, anything other than stopped or moving up ends the test.
        if mode == .wake, moveSent, status != 0x40, status != 0x42 {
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
        if mode == .wake || mode == .goTo {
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
        if mode == .interrupt {
            // No idle wait: the first stop burst wakes the desk.
            guard notifyCharacteristic?.isNotifying == true else { return }
            didBecomeReady = true
            beginInterruptWakePrompt()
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
        case .goTo:
            log("Check UNDER the desk and stand at the keypad. Press Enter to send stop, then move 5 cm DOWN, Ctrl-C to abort.")
        case .interrupt:
            return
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
        case .goTo:
            startGoToStops()
        case .interrupt:
            break
        }
    }

    private func startRepeatingUp() {
        guard !moveSent else { return }
        moveSent = true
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

    // MARK: - Go-to test

    /// Step 2: three stops 100 ms apart, then wait 2 s before checking for a reading.
    private func startGoToStops() {
        gotoLogging = true
        gotoFirstStopTime = Date()
        sendStops(count: 3) { [weak self] in
            guard let self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + gotoPostStopWait) { [weak self] in
                self?.beginGoToMove()
            }
        }
    }

    private func beginGoToMove() {
        guard !finished else { return }

        if let firstStop = gotoFirstStopTime, let reading = gotoFirstReadingAfterStop {
            log(String(format: "Reading after the first stop: yes, %.2f s.",
                       reading.timeIntervalSince(firstStop)))
        } else {
            log("Reading after the first stop: no.")
        }

        // Step 3: only move from a current, stopped reading in the safe range.
        guard let frameTime = latestFrameTime, Date().timeIntervalSince(frameTime) < 1.0,
              latestStatus == 0x40, let height = latestHeight,
              height >= gotoMinHeight, height <= gotoMaxHeight else {
            log("No fresh stopped reading between \(gotoMinHeight) and \(gotoMaxHeight) cm. No move sent.")
            finish(1)
            return
        }

        gotoStartHeight = height
        gotoTarget = height - gotoDrop
        log("Starting height \(height) cm; target \(height - gotoDrop) cm.")
        moveSent = true
        gotoMoveStart = Date()
        sendGoToFrame()
    }

    /// Step 4: one move frame per tick, bounded by count and time.
    private func sendGoToFrame() {
        guard !finished, !gotoEnding, let moveStart = gotoMoveStart, let target = gotoTarget else { return }
        let now = Date()
        guard gotoMoveSends < gotoMaxSends, now.timeIntervalSince(moveStart) < gotoMaxDuration else {
            endGoToMove(reason: "limit")
            return
        }
        if gotoSawDown, let last = latestFrameTime, now.timeIntervalSince(last) >= gotoReadingGap {
            endGoToMove(reason: "no reading for 0.5 s after down (41) was seen")
            return
        }
        if !gotoSawDown, now.timeIntervalSince(moveStart) >= gotoDownTimeout {
            endGoToMove(reason: "down (41) not seen within 3 s")
            return
        }
        gotoMoveSends += 1
        write(moveToHeightFrame(target))
        DispatchQueue.main.asyncAfter(deadline: .now() + gotoMoveInterval) { [weak self] in
            self?.sendGoToFrame()
        }
    }

    /// Step 5 and step 6: every abort and the self-stop success path.
    private func handleGoToFrame(status: UInt8, height: UInt8, at now: Date) {
        if gotoFirstStopTime != nil, gotoFirstReadingAfterStop == nil {
            gotoFirstReadingAfterStop = now
        }
        guard moveSent, gotoMoveStart != nil,
              let start = gotoStartHeight, let target = gotoTarget else { return }

        if status == 0x41, !gotoSawDown {
            gotoSawDown = true
            gotoDownTime = now
        }
        if status == 0x40, gotoSawDown {
            gotoLastStoppedTime = now
        }
        guard !gotoEnding else { return }

        if status != 0x40, status != 0x41 {
            endGoToMove(reason: "status \(statusText(status))")
            return
        }
        if Int(height) > Int(start) + 1 {
            endGoToMove(reason: "height \(height) cm is above start + 1")
            return
        }
        if Int(height) < Int(target) - 2 {
            endGoToMove(reason: "height \(height) cm is below target - 2")
            return
        }

        guard gotoSawDown, status == 0x40 else {
            gotoStoppedRun = 0
            return
        }
        gotoStoppedRun += 1
        if gotoStoppedRun >= gotoSuccessStopped {
            endGoToMove(reason: "reached")
        }
    }

    private func endGoToMove(reason: String) {
        guard moveSent, !gotoEnding, !finished else { return }
        gotoEnding = true
        gotoEndReason = reason
        log("Ending move: \(reason).")
        sendStops(count: 3) { [weak self] in
            self?.scheduleGoToReport()
        }
    }

    private func scheduleGoToReport() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            self?.printGoToSummaryAndExit()
        }
    }

    private func millisecondsSinceMoveStart(_ date: Date?) -> String {
        guard let date, let moveStart = gotoMoveStart else { return "not seen" }
        return "+\(Int(date.timeIntervalSince(moveStart) * 1000)) ms"
    }

    private func printGoToSummaryAndExit() {
        guard !finished else { return }

        let woke: String
        if let firstStop = gotoFirstStopTime, let reading = gotoFirstReadingAfterStop {
            woke = "yes (\(Int(reading.timeIntervalSince(firstStop) * 1000)) ms after the first stop)"
        } else {
            woke = "no"
        }
        let error: String
        if let finalHeight = latestHeight, let target = gotoTarget {
            error = "\(Int(finalHeight) - Int(target)) cm"
        } else {
            error = "unknown"
        }

        log("")
        log("Summary:")
        log("  stop alone woke the desk: \(woke)")
        log("  start: \(gotoStartHeight.map { "\($0) cm" } ?? "unknown")")
        log("  target: \(gotoTarget.map { "\($0) cm" } ?? "unknown")")
        log("  final height: \(latestHeight.map { "\($0) cm" } ?? "unknown")")
        log("  error (final - target): \(error)")
        log("  move ended: \(gotoEndReason ?? "not started")")
        log("  down (41) first seen: \(millisecondsSinceMoveStart(gotoDownTime))")
        log("  final stopped (40): \(millisecondsSinceMoveStart(gotoLastStoppedTime))")

        concluding = true
        finish(0)
    }

    // MARK: - Interrupt test

    private var interruptStyleName: String {
        interruptStyle == .silent ? "silent" : "stop"
    }

    private var interruptMovingStatus: UInt8 {
        interruptDirectionUp ? 0x42 : 0x41
    }

    /// Step 2: one prompt. The stop burst only wakes the desk.
    private func beginInterruptWakePrompt() {
        tcflush(STDIN_FILENO, TCIFLUSH)
        log("Stand at the keypad. Press Enter to wake the desk (no movement).")
        Thread.detachNewThread { [weak self] in
            let line = readLine()
            DispatchQueue.main.async {
                guard let self, !self.finished else { return }
                self.handleInterruptWakeEnter(line)
            }
        }
    }

    private func handleInterruptWakeEnter(_ line: String?) {
        guard line != nil else {
            log("End of input. Nothing sent.")
            finish(1)
            return
        }
        interruptLogging = true
        log("Sending stop to wake the desk (no movement).")
        sendStops(count: 3) { [weak self] in
            guard let self else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + interruptPostStopWait) { [weak self] in
                self?.beginInterruptMovePrompt()
            }
        }
    }

    /// Step 3 and step 4: check the reading, then prompt for the move.
    private func beginInterruptMovePrompt() {
        guard !finished else { return }
        guard let frameTime = latestFrameTime, Date().timeIntervalSince(frameTime) < 1.0,
              latestStatus == 0x40, let height = latestHeight,
              height >= interruptMinHeight, height <= interruptMaxHeight else {
            log("No fresh stopped reading between \(interruptMinHeight) and \(interruptMaxHeight) cm. No move sent.")
            finish(1)
            return
        }

        interruptStartHeight = height
        interruptDirectionUp = height < interruptPivotHeight
        let target = interruptDirectionUp ? height + interruptTravel : height - interruptTravel
        interruptTarget = target

        // Discard anything typed during the wake wait.
        tcflush(STDIN_FILENO, TCIFLUSH)
        let direction = interruptDirectionUp ? "UP" : "DOWN"
        let check = interruptDirectionUp ? "ABOVE" : "UNDERNEATH"
        log("Mode: \(interruptStyleName). Direction: \(direction). Check \(check) the desk: start \(height) cm, target \(target) cm.")
        log("Press Enter to move, Ctrl-C to abort.")

        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            guard let self, !self.interruptMovePromptResolved, !self.finished else { return }
            self.interruptMovePromptResolved = true
            log("No Enter within 60 seconds. No move sent.")
            self.finish(1)
        }
        Thread.detachNewThread { [weak self] in
            let line = readLine()
            DispatchQueue.main.async {
                guard let self, !self.interruptMovePromptResolved, !self.finished else { return }
                self.interruptMovePromptResolved = true
                self.handleInterruptMoveEnter(line)
            }
        }
    }

    private func handleInterruptMoveEnter(_ line: String?) {
        guard line != nil else {
            log("End of input. No move sent.")
            finish(1)
            return
        }
        // Step 4: one stop, then re-check the same height is current before moving.
        write(stopFrame)
        DispatchQueue.main.asyncAfter(deadline: .now() + interruptConfirmWait) { [weak self] in
            guard let self, !self.finished else { return }
            guard let frameTime = self.latestFrameTime, Date().timeIntervalSince(frameTime) < 1.0,
                  self.latestStatus == 0x40, self.latestHeight == self.interruptStartHeight else {
                log("No fresh stopped reading at the same height. No move sent.")
                self.finish(1)
                return
            }
            self.startInterruptMove()
        }
    }

    /// Step 5: bounded move frames from the first one.
    private func startInterruptMove() {
        guard !finished, !moveSent, let target = interruptTarget else { return }
        moveSent = true
        interruptWatching = true
        interruptMoving = true
        interruptMoveStart = Date()
        interruptMoveSends = 0
        log("Sending move-to-height \(target) cm every \(Int(interruptMoveInterval * 1000)) ms for \(interruptMoveDuration) s.")
        sendInterruptMoveFrame()
    }

    private func sendInterruptMoveFrame() {
        guard !finished, interruptMoving,
              let moveStart = interruptMoveStart, let target = interruptTarget else { return }
        let now = Date()
        if interruptMoveSends >= interruptMaxSends || now.timeIntervalSince(moveStart) >= interruptMoveDuration {
            endInterruptMovePhase()
            return
        }
        if interruptSawMoving, let last = latestFrameTime, now.timeIntervalSince(last) >= interruptReadingGap {
            abortInterrupt(reason: "no reading for \(interruptReadingGap) s after movement was seen")
            return
        }
        interruptMoveSends += 1
        interruptHeightAtLastMoveFrame = latestHeight
        interruptLastMoveFrameTime = now
        write(moveToHeightFrame(target))
        DispatchQueue.main.asyncAfter(deadline: .now() + interruptMoveInterval) { [weak self] in
            self?.sendInterruptMoveFrame()
        }
    }

    /// Step 5 interruption and step 6 observation.
    private func endInterruptMovePhase() {
        guard !finished, interruptMoving else { return }
        interruptMoving = false
        interruptSawMovingByInterrupt = interruptSawMoving

        if !interruptSawMovingByInterrupt {
            log("Moving status \(statusText(interruptMovingStatus)) was never seen before the interrupt. Sending stop in \(interruptStyleName) mode.")
            sendStops(count: 3) {}
        } else if interruptStyle == .stop {
            log("Interrupt: sending stop.")
            sendStops(count: 3) {}
        } else {
            log("Interrupt: silent (no write).")
        }
        beginInterruptObservation()
    }

    private func beginInterruptObservation() {
        guard !interruptObservationScheduled, !finished else { return }
        interruptObservationScheduled = true
        interruptObserving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + interruptObservation) { [weak self] in
            self?.printInterruptSummaryAndExit()
        }
    }

    /// Step 7: abort rules while watching a move.
    private func handleInterruptFrame(status: UInt8, height: UInt8, at now: Date) {
        guard moveSent, let start = interruptStartHeight, let target = interruptTarget else { return }

        if status == interruptMovingStatus { interruptSawMoving = true }
        if status == 0x40, let last = interruptLastMoveFrameTime, now > last,
           interruptFirstStoppedAfterLastMove == nil {
            interruptFirstStoppedAfterLastMove = now
        }

        guard interruptWatching, interruptAbortReason == nil else { return }

        if status != 0x40, status != interruptMovingStatus {
            abortInterrupt(reason: "status \(statusText(status))")
        } else if interruptDirectionUp, Int(height) < Int(start) - 1 {
            abortInterrupt(reason: "height \(height) cm is more than 1 cm below start \(start) cm")
        } else if !interruptDirectionUp, Int(height) > Int(start) + 1 {
            abortInterrupt(reason: "height \(height) cm is more than 1 cm above start \(start) cm")
        } else if interruptDirectionUp, Int(height) > Int(target) + 2 {
            abortInterrupt(reason: "height \(height) cm is more than 2 cm past target \(target) cm")
        } else if !interruptDirectionUp, Int(height) < Int(target) - 2 {
            abortInterrupt(reason: "height \(height) cm is more than 2 cm past target \(target) cm")
        }
    }

    private func abortInterrupt(reason: String) {
        guard !finished, interruptAbortReason == nil else { return }
        interruptAbortReason = reason
        interruptMoving = false
        log("ABORT: \(reason). Sending stop.")
        sendStops(count: 3) {}
        if !interruptObserving {
            beginInterruptObservation()
        }
    }

    private func printInterruptSummaryAndExit() {
        guard !finished else { return }
        interruptObserving = false
        interruptWatching = false

        let finalHeight = latestHeight
        let travel: String
        if let finalHeight, let lastHeight = interruptHeightAtLastMoveFrame {
            travel = "\(Int(finalHeight) - Int(lastHeight)) cm"
        } else {
            travel = "unknown"
        }
        let stoppedAfterLastMove: String
        if let last = interruptLastMoveFrameTime, let stopped = interruptFirstStoppedAfterLastMove {
            stoppedAfterLastMove = "+\(Int(stopped.timeIntervalSince(last) * 1000)) ms"
        } else {
            stoppedAfterLastMove = "not seen"
        }

        let result: String
        if let finalHeight, let target = interruptTarget, abs(Int(finalHeight) - Int(target)) <= 1 {
            result = "Result: reached the target"
        } else if let finalHeight, let target = interruptTarget,
                  latestStatus == 0x40, interruptSawMoving, interruptAbortReason == nil {
            let remaining = interruptDirectionUp ? Int(target) - Int(finalHeight) : Int(finalHeight) - Int(target)
            result = remaining >= 3 ? "Result: stopped short of target" : "Result: inconclusive"
        } else {
            result = "Result: inconclusive"
        }

        log("")
        log("Summary:")
        log("  mode: \(interruptStyleName)")
        log("  direction: \(interruptDirectionUp ? "UP" : "DOWN")")
        log("  start: \(interruptStartHeight.map { "\($0) cm" } ?? "unknown")")
        log("  target: \(interruptTarget.map { "\($0) cm" } ?? "unknown")")
        log("  height at last move frame: \(interruptHeightAtLastMoveFrame.map { "\($0) cm" } ?? "unknown")")
        log("  final height: \(finalHeight.map { "\($0) cm" } ?? "unknown")")
        log("  travel after last move frame: \(travel)")
        log("  stopped (40) after last move frame: \(stoppedAfterLastMove)")
        log("  abort reason: \(interruptAbortReason ?? "none")")
        log("  \(result)")

        concluding = true
        finish(0)
    }

    // MARK: - Movement

    private func sendUp() {
        guard !moveSent, let height = latestHeight else { return }
        moveSent = true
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
        let name: String
        if frame == upFrame {
            name = "up"
        } else if frame == stopFrame {
            name = "stop"
        } else {
            name = "move-to-height \(frame[3]) cm"
        }
        log("+\(elapsedMilliseconds(Date())) ms  sent \(name)")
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
        if moveSent {
            sendStopBurst()
        }
        if concluding, let peripheral = target {
            central.cancelPeripheralConnection(peripheral)
        }
        exit(code)
    }
}
