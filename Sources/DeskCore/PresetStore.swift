import Foundation

/// Four local height presets and the last height seen. Nothing is stored on
/// the desk.
public final class PresetStore {
    private let defaults: UserDefaults
    private let lastKnownKey = "DeskControl.lastKnownHeightCM"

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public func height(slot: Int) -> Int? {
        guard (1...4).contains(slot) else { return nil }
        let key = presetKey(slot)
        guard defaults.object(forKey: key) != nil else { return nil }
        return defaults.integer(forKey: key)
    }

    public func save(heightCM: Int, slot: Int) {
        guard (1...4).contains(slot) else { return }
        defaults.set(heightCM, forKey: presetKey(slot))
    }

    public var lastKnownHeightCM: Int? {
        get {
            guard defaults.object(forKey: lastKnownKey) != nil else { return nil }
            return defaults.integer(forKey: lastKnownKey)
        }
        set {
            if let newValue {
                defaults.set(newValue, forKey: lastKnownKey)
            } else {
                defaults.removeObject(forKey: lastKnownKey)
            }
        }
    }

    private func presetKey(_ slot: Int) -> String {
        "DeskControl.preset.\(slot)"
    }
}
