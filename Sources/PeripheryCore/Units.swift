import Foundation

public enum Units {
    /// Throughput in bytes per second (decimal units, like Activity Monitor), e.g. "0 KB/s",
    /// "84 KB/s", "1.6 MB/s", "39 MB/s", "1.24 GB/s".
    public static func byteRate(bytesPerSecond: Double) -> String {
        let b = max(0, bytesPerSecond)
        switch b {
        case ..<1_000: return "0 KB/s"
        case ..<1_000_000: return "\(Int((b / 1_000).rounded())) KB/s"
        case ..<10_000_000: return String(format: "%.1f MB/s", b / 1_000_000)
        case ..<1_000_000_000: return "\(Int((b / 1_000_000).rounded())) MB/s"
        default: return String(format: "%.2f GB/s", b / 1_000_000_000)
        }
    }

    /// Whether a bandwidth reading has moved enough to be worth redrawing: at least 30%, and
    /// at least `noiseFloor` bytes/s (default 50 KB/s) in absolute terms, so idle
    /// background chatter never changes the display.
    public static func isMeaningfulChange(from shown: Double, to new: Double, noiseFloor: Double = 50_000) -> Bool {
        let delta = abs(new - shown)
        return delta >= noiseFloor && delta >= 0.3 * max(shown, new)
    }

    /// A temperature rounded to a whole degree, e.g. "72°". The unit comes from the forecast.
    public static func degrees(_ temperature: Double) -> String {
        "\(Int(temperature.rounded()))°"
    }

    /// Per-second rate between two counter readings, tolerating counter resets.
    public static func rate(previous: UInt64, current: UInt64, seconds: Double) -> Double {
        guard seconds > 0, current >= previous else { return 0 }
        return Double(current - previous) / seconds
    }
}
