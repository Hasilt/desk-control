import CoreBluetooth
import Foundation

func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined(separator: " ") }

func log(_ message: String) {
    print(message)
    fflush(stdout)
}

/// Probe never writes to a characteristic.
final class Probe: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    private var central: CBCentralManager!
    private var target: CBPeripheral?
    private var seen = Set<UUID>()
    private let filter: String?

    init(filter: String?) {
        self.filter = filter?.lowercased()
        super.init()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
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
        if seen.insert(peripheral.identifier).inserted {
            let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
            let maker = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data).map(hex) ?? "-"
            log("\(RSSI) dBm  \(name.isEmpty ? "(no name)" : name)  id=\(peripheral.identifier)  services=\(services)  maker=\(maker)")
        }
        guard let filter, target == nil, name.lowercased().contains(filter) else { return }
        target = peripheral
        central.stopScan()
        log("Connecting to \(name)...")
        central.connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.delegate = self
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        log("Connection failed: \(error?.localizedDescription ?? "unknown error")")
        exit(1)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        log("Disconnected: \(error?.localizedDescription ?? "no error")")
        exit(1)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { log("Service discovery failed: \(error.localizedDescription)"); exit(1) }
        for service in peripheral.services ?? [] {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        log("Service \(service.uuid)")
        for c in service.characteristics ?? [] {
            var props: [String] = []
            if c.properties.contains(.read) { props.append("read") }
            if c.properties.contains(.write) { props.append("write") }
            if c.properties.contains(.writeWithoutResponse) { props.append("writeNoResponse") }
            if c.properties.contains(.notify) { props.append("notify") }
            if c.properties.contains(.indicate) { props.append("indicate") }
            log("  Characteristic \(c.uuid) [\(props.joined(separator: ", "))]")
            if c.properties.contains(.read) { peripheral.readValue(for: c) }
            if c.properties.contains(.notify) || c.properties.contains(.indicate) {
                peripheral.setNotifyValue(true, for: c)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error { log("  \(characteristic.uuid) error: \(error.localizedDescription)"); return }
        if let value = characteristic.value { log("  \(characteristic.uuid) = \(hex(value))") }
    }
}

let args = Array(CommandLine.arguments.dropFirst())
let usage = "Usage: deskprobe scan | deskprobe inspect <name-substring> | deskprobe nudge <name-substring> | deskprobe wake <name-substring> | deskprobe goto <name-substring> | deskprobe interrupt <name-substring> silent|stop | deskprobe auto <name-substring>"
if args.count == 2, args[0] == "nudge", !args[1].isEmpty {
    Nudge.run(filter: args[1])
}
if args.count == 2, args[0] == "wake", !args[1].isEmpty {
    Nudge.run(filter: args[1], mode: .wake)
}
if args.count == 2, args[0] == "goto", !args[1].isEmpty {
    Nudge.run(filter: args[1], mode: .goTo)
}
if args.count == 3, args[0] == "interrupt", !args[1].isEmpty {
    switch args[2] {
    case "silent":
        Nudge.run(filter: args[1], mode: .interrupt, interruptStyle: .silent)
    case "stop":
        Nudge.run(filter: args[1], mode: .interrupt, interruptStyle: .stop)
    default:
        log(usage)
        exit(2)
    }
}
if args.count == 2, args[0] == "auto", !args[1].isEmpty {
    AutoTest.run(filter: args[1])
}
let probe: Probe
let seconds: Double
if args == ["scan"] {
    probe = Probe(filter: nil)
    seconds = 15
} else if args.count == 2, args[0] == "inspect", !args[1].isEmpty {
    probe = Probe(filter: args[1])
    seconds = 60
} else {
    log(usage)
    exit(2)
}
DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exit(0) }
withExtendedLifetime(probe) { RunLoop.main.run() }
