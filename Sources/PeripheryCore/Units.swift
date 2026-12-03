import Foundation

public enum Units {
    /// Bandwidth in bits per second, e.g. "840 Kb/s", "12.4 Mb/s", "312 Mb/s", "1.24 Gb/s".
    public static func bitRate(bytesPerSecond: Double) -> String {
        let bps = max(0, bytesPerSecond * 8)
        switch bps {
        case ..<1_000: return "0 Kb/s"
        case ..<1_000_000: return "\(Int((bps / 1_000).rounded())) Kb/s"
        case ..<100_000_000: return String(format: "%.1f Mb/s", bps / 1_000_000)
        case ..<1_000_000_000: return "\(Int((bps / 1_000_000).rounded())) Mb/s"
        default: return String(format: "%.2f Gb/s", bps / 1_000_000_000)
        }
    }

    /// Per-second rate between two counter readings, tolerating counter resets.
    public static func rate(previous: UInt64, current: UInt64, seconds: Double) -> Double {
        guard seconds > 0, current >= previous else { return 0 }
        return Double(current - previous) / seconds
    }
}
