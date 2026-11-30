import Foundation

/// A protocol 1 status byte, from the desk's 5-byte height frame.
public enum DeskStatus: Equatable, Sendable {
    case stopped
    case movingDown
    case movingUp
    case other(UInt8)

    public init(rawValue: UInt8) {
        switch rawValue {
        case 0x40: self = .stopped
        case 0x41: self = .movingDown
        case 0x42: self = .movingUp
        default: self = .other(rawValue)
        }
    }

    public var rawValue: UInt8 {
        switch self {
        case .stopped: return 0x40
        case .movingDown: return 0x41
        case .movingUp: return 0x42
        case .other(let value): return value
        }
    }
}

public struct DeskReading: Equatable, Sendable {
    public let status: DeskStatus
    public let heightCM: Int

    public init(status: DeskStatus, heightCM: Int) {
        self.status = status
        self.heightCM = heightCM
    }
}

public enum MoveDirection: Equatable, Sendable {
    case up
    case down
}

public enum DeskCommand: Equatable, Sendable {
    case up
    case down
    case stop

    public var data: Data {
        switch self {
        case .up: return Data([0xD9, 0xFF, 0x01, 0x00, 0x59])
        case .down: return Data([0xD9, 0xFF, 0x02, 0x00, 0x5A])
        case .stop: return Data([0xD9, 0xFF, 0x00, 0x00, 0x58])
        }
    }
}

public enum DeskProtocol {
    public static let namePrefix = "stand UP-"
    /// Whole-centimetre heights outside this range are never trusted.
    public static let trustedHeightRange = 30...200
    public static let serviceUUID = "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"
    public static let writeUUID = "6E400002-B5A3-F393-E0A9-E50E24DCCA9E"
    public static let notifyUUID = "6E400003-B5A3-F393-E0A9-E50E24DCCA9E"

    /// Decode one protocol 1 height frame. Invalid frames return nil.
    public static func decode(_ data: Data) -> DeskReading? {
        let bytes = [UInt8](data)
        guard bytes.count == 5, bytes[0] == 0x99 else { return nil }
        let checksum = (Int(bytes[0]) + Int(bytes[1]) + Int(bytes[2]) + Int(bytes[3])) & 0x7F
        guard checksum == Int(bytes[4]) else { return nil }
        return DeskReading(status: DeskStatus(rawValue: bytes[1]), heightCM: Int(bytes[3]))
    }
}
