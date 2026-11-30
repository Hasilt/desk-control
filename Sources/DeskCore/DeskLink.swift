import Foundation

public enum LinkState: Equatable, Sendable {
    case bluetoothOff
    case unauthorized
    case searching
    case connecting
    case ready
}

@MainActor
public protocol DeskLink: AnyObject {
    var state: LinkState { get }
    var onState: ((LinkState) -> Void)? { get set }
    var onReading: ((DeskReading) -> Void)? { get set }
    func start()
    func send(_ command: DeskCommand)
}

public struct MotionConfig: Sendable {
    public var leadUpCM = 1
    public var leadDownCM = 1

    public init() {}
}

public enum Activity: Equatable, Sendable {
    case idle
    case waking
    case holding(MoveDirection)
    case preset(slot: Int, targetCM: Int)
}

public struct DeskSnapshot: Equatable, Sendable {
    public var link: LinkState
    public var heightCM: Int?
    public var isLive: Bool
    public var movement: MoveDirection?
    public var activity: Activity
    public var message: String?
    public var presets: [Int: Int]

    public init(
        link: LinkState,
        heightCM: Int? = nil,
        isLive: Bool = false,
        movement: MoveDirection? = nil,
        activity: Activity = .idle,
        message: String? = nil,
        presets: [Int: Int] = [:]
    ) {
        self.link = link
        self.heightCM = heightCM
        self.isLive = isLive
        self.movement = movement
        self.activity = activity
        self.message = message
        self.presets = presets
    }
}
