import XCTest
@testable import DeskCore

final class BluetoothLinkPolicyTests: XCTestCase {
    func testEveryNonPoweredOnCentralStateForgetsConnection() {
        let forgetting: [BluetoothLinkPolicy.CentralState] = [
            .unauthorized,
            .poweredOff,
            .unsupported,
            .resetting,
            .unknown,
        ]

        for state in forgetting {
            XCTAssertTrue(
                BluetoothLinkPolicy.shouldForgetConnection(for: state),
                "\(state) kept the old peripheral"
            )
        }
        XCTAssertFalse(BluetoothLinkPolicy.shouldForgetConnection(for: .poweredOn))
    }

    func testFailureForAnotherPeripheralIsIgnored() {
        XCTAssertEqual(
            action(isCurrentPeripheral: false, peripheralState: .disconnected),
            .ignore
        )
    }

    func testFailureWhileReconnectingOrConnectedIsIgnored() {
        XCTAssertEqual(
            action(peripheralState: .connecting),
            .ignore
        )
        XCTAssertEqual(
            action(peripheralState: .connected),
            .ignore
        )
    }

    func testFailureWhileBluetoothIsNotPoweredOnIsIgnored() {
        for centralState in [
            BluetoothLinkPolicy.CentralState.unauthorized,
            .poweredOff,
            .unsupported,
            .resetting,
            .unknown,
        ] {
            XCTAssertEqual(
                action(centralState: centralState),
                .ignore,
                "\(centralState) was recovered from a failure callback"
            )
        }
    }

    func testFailureNeverOverwritesBluetoothOffOrUnauthorized() {
        for linkState in [LinkState.bluetoothOff, .unauthorized] {
            XCTAssertEqual(
                action(linkState: linkState),
                .ignore,
                "\(linkState) was overwritten by a failure callback"
            )
        }
    }

    func testCurrentDisconnectedPeripheralRecoversWhenPoweredOn() {
        XCTAssertEqual(
            action(peripheralState: .disconnected, linkState: .ready),
            .recover
        )
        XCTAssertEqual(
            action(peripheralState: .disconnecting, linkState: .searching),
            .recover
        )
    }

    private func action(
        isCurrentPeripheral: Bool = true,
        peripheralState: BluetoothLinkPolicy.PeripheralState = .disconnected,
        centralState: BluetoothLinkPolicy.CentralState = .poweredOn,
        linkState: LinkState = .searching
    ) -> BluetoothLinkPolicy.FailureAction {
        BluetoothLinkPolicy.connectionFailureAction(
            isCurrentPeripheral: isCurrentPeripheral,
            peripheralState: peripheralState,
            centralState: centralState,
            linkState: linkState
        )
    }
}
