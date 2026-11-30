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
}
