import CoreBluetooth
import Foundation

/// CoreBluetooth link for the desk's Nordic UART service. Everything runs on
/// the main queue. Writes are never queued: if the link is not ready, a command
/// is dropped.
@MainActor
public final class BluetoothDeskLink: NSObject, DeskLink {
    public private(set) var state: LinkState = .searching
    public var onState: ((LinkState) -> Void)?
    public var onReading: ((DeskReading) -> Void)?

    private let serviceUUID = CBUUID(string: DeskProtocol.serviceUUID)
    private let writeUUID = CBUUID(string: DeskProtocol.writeUUID)
    private let notifyUUID = CBUUID(string: DeskProtocol.notifyUUID)

    private var central: CBCentralManager!
    private var started = false
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var notifyCharacteristic: CBCharacteristic?
    private var scanning = false

    public override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    public func start() {
        started = true
        beginScanIfPossible()
    }

    public func send(_ command: DeskCommand) {
        guard state == .ready,
              let peripheral,
              let writeCharacteristic else { return }
        peripheral.writeValue(command.data, for: writeCharacteristic, type: .withoutResponse)
    }

    // MARK: - Scanning and state

    private func beginScanIfPossible() {
        guard started else { return }
        switch central.state {
        case .poweredOn:
            startScan()
        case .unauthorized:
            setState(.unauthorized)
        case .poweredOff, .unsupported:
            setState(.bluetoothOff)
        default:
            setState(.searching)
        }
    }

    private func startScan() {
        guard started, central.state == .poweredOn, !scanning else { return }
        scanning = true
        setState(.searching)
        central.scanForPeripherals(withServices: nil)
    }

    private func stopScan() {
        guard scanning else { return }
        scanning = false
        central.stopScan()
    }

    private func setState(_ newState: LinkState) {
        guard state != newState else { return }
        state = newState
        onState?(newState)
    }

    private func clearConnection() {
        peripheral = nil
        writeCharacteristic = nil
        notifyCharacteristic = nil
    }

    private func recover() {
        stopScan()
        if let peripheral {
            clearConnection()
            central.cancelPeripheralConnection(peripheral)
        } else {
            clearConnection()
        }
        setState(.searching)
        startScan()
    }

    private func failure(_ error: Error?, _ context: String) {
        _ = context
        _ = error
        recover()
    }

    private func handleConnectionFailure(_ peripheral: CBPeripheral) {
        let action = BluetoothLinkPolicy.connectionFailureAction(
            isCurrentPeripheral: peripheral === self.peripheral,
            peripheralState: BluetoothLinkPolicy.PeripheralState(peripheral.state),
            centralState: BluetoothLinkPolicy.CentralState(central.state),
            linkState: state
        )
        guard action == .recover else { return }
        clearConnection()
        recover()
    }
}

// MARK: - CBCentralManagerDelegate

extension BluetoothDeskLink: @preconcurrency CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let centralState = BluetoothLinkPolicy.CentralState(central.state)
        if BluetoothLinkPolicy.shouldForgetConnection(for: centralState) {
            stopScan()
            clearConnection()
        }

        switch centralState {
        case .poweredOn:
            if started {
                startScan()
            }
        case .unauthorized:
            setState(.unauthorized)
        case .poweredOff, .unsupported:
            setState(.bluetoothOff)
        case .resetting, .unknown:
            setState(.searching)
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        guard self.peripheral == nil else { return }
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
            ?? peripheral.name
            ?? ""
        guard name.hasPrefix(DeskProtocol.namePrefix) else { return }

        stopScan()
        self.peripheral = peripheral
        setState(.connecting)
        central.connect(peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral === self.peripheral else { return }
        setState(.connecting)
        peripheral.delegate = self
        peripheral.discoverServices([serviceUUID])
    }

    public func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        handleConnectionFailure(peripheral)
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        handleConnectionFailure(peripheral)
    }
}

private extension BluetoothLinkPolicy.PeripheralState {
    init(_ state: CBPeripheralState) {
        switch state {
        case .disconnected: self = .disconnected
        case .connecting: self = .connecting
        case .connected: self = .connected
        case .disconnecting: self = .disconnecting
        @unknown default: self = .disconnected
        }
    }
}

private extension BluetoothLinkPolicy.CentralState {
    init(_ state: CBManagerState) {
        switch state {
        case .poweredOn: self = .poweredOn
        case .unauthorized: self = .unauthorized
        case .poweredOff: self = .poweredOff
        case .unsupported: self = .unsupported
        case .resetting: self = .resetting
        case .unknown: self = .unknown
        @unknown default: self = .unknown
        }
    }
}

// MARK: - CBPeripheralDelegate

extension BluetoothDeskLink: @preconcurrency CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral === self.peripheral else { return }
        guard error == nil,
              let service = peripheral.services?.first(where: { $0.uuid == serviceUUID }) else {
            failure(error, "service discovery")
            return
        }
        peripheral.discoverCharacteristics([writeUUID, notifyUUID], for: service)
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard peripheral === self.peripheral else { return }
        guard error == nil else {
            failure(error, "characteristic discovery")
            return
        }

        for characteristic in service.characteristics ?? [] {
            if characteristic.uuid == writeUUID {
                writeCharacteristic = characteristic
            } else if characteristic.uuid == notifyUUID {
                notifyCharacteristic = characteristic
            }
        }

        guard writeCharacteristic != nil, let notifyCharacteristic else {
            failure(nil, "missing characteristic")
            return
        }
        peripheral.setNotifyValue(true, for: notifyCharacteristic)
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateNotificationStateFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral === self.peripheral else { return }
        guard error == nil else {
            failure(error, "subscribe")
            return
        }
        guard characteristic.uuid == notifyUUID, characteristic.isNotifying else {
            failure(nil, "not subscribed")
            return
        }
        // Ready only once notifications are actually on.
        setState(.ready)
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard peripheral === self.peripheral,
              error == nil,
              characteristic.uuid == notifyUUID,
              let value = characteristic.value,
              let reading = DeskProtocol.decode(value) else { return }
        onReading?(reading)
    }
}
