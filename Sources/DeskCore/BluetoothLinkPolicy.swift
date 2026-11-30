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

    public enum PeripheralState: Equatable, Sendable {
        case disconnected
        case connecting
        case connected
        case disconnecting
    }

    public enum FailureAction: Equatable, Sendable {
        case ignore
        case recover
    }

    /// Any state other than powered on invalidates the connection bookkeeping.
    public static func shouldForgetConnection(for state: CentralState) -> Bool {
        state != .poweredOn
    }

    /// Decide what a failed-connect or disconnect callback may do.
    public static func connectionFailureAction(
        isCurrentPeripheral: Bool,
        peripheralState: PeripheralState,
        centralState: CentralState,
        linkState: LinkState
    ) -> FailureAction {
        guard isCurrentPeripheral else { return .ignore }
        guard peripheralState != .connecting,
              peripheralState != .connected else { return .ignore }
        guard centralState == .poweredOn else { return .ignore }
        guard linkState != .bluetoothOff,
              linkState != .unauthorized else { return .ignore }
        return .recover
    }
}
