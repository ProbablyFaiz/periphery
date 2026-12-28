import Foundation

/// Short time and duration strings used across the widget.
public enum TimeText {
    /// A duration rounded to the minute: "45m", "1h", "1h 30m".
    public static func compactDuration(_ seconds: TimeInterval) -> String {
        let mins = max(0, Int((seconds / 60).rounded()))
        if mins < 60 { return "\(mins)m" }
        let h = mins / 60, m = mins % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// How long ago something happened, in the largest whole unit: "now", "12m", "3h", "2d".
    public static func age(since date: Date, now: Date) -> String {
        let mins = max(0, Int(now.timeIntervalSince(date) / 60))
        if mins < 1 { return "now" }
        if mins < 60 { return "\(mins)m" }
        if mins < 60 * 24 { return "\(mins / 60)h" }
        return "\(mins / 1440)d"
    }

    /// Clock time in the user's locale, e.g. "9:30 AM".
    public static func time(_ date: Date) -> String {
        date.formatted(date: .omitted, time: .shortened)
    }
}
