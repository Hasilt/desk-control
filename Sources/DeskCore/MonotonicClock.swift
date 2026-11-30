import Darwin
import Foundation

/// A clock that keeps advancing while the Mac sleeps and is unaffected by
/// changes to the wall clock.
public enum MonotonicClock {
    private static let nanosecondsPerTick: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return Double(info.numer) / Double(info.denom)
    }()

    public static func now() -> TimeInterval {
        Double(mach_continuous_time()) * nanosecondsPerTick / 1_000_000_000
    }
}
