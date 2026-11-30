/// Pure decisions used by `BluetoothDeskLink`. Keeping them here makes the
/// reset and late-callback rules testable without CoreBluetooth.
public enum BluetoothLinkPolicy {
    public enum CentralState: Equatable, Sendable {
        case poweredOn
        case unauthorized
        case poweredOff
        case unsupported
        case resetting
        case unknown
    }

    /// Any state other than powered on invalidates the connection bookkeeping.
    public static func shouldForgetConnection(for state: CentralState) -> Bool {
        state != .poweredOn
    }
}
