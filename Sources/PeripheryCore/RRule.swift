import Foundation

/// The subset of RFC 5545 RRULE that real-world calendars (Google, Outlook, iCloud) emit:
/// DAILY/WEEKLY/MONTHLY/YEARLY with INTERVAL, COUNT, UNTIL, BYDAY (incl. ordinals like 2TU / -1FR),
/// BYMONTHDAY, BYMONTH, BYSETPOS and WKST.
public struct RRule: Sendable, Equatable {
    public enum Frequency: String, Sendable {
        case daily = "DAILY", weekly = "WEEKLY", monthly = "MONTHLY", yearly = "YEARLY"
    }

    /// `weekday` uses Foundation numbering (1 = Sunday ... 7 = Saturday). `ordinal` 0 means "every".
    public struct WeekdayNum: Sendable, Equatable {
        public var ordinal: Int
        public var weekday: Int
    }

    public var frequency: Frequency
    public var interval = 1
    public var count: Int?
    public var until: Date?
    public var byDay: [WeekdayNum] = []
    public var byMonthDay: [Int] = []
    public var byMonth: [Int] = []
    public var bySetPos: [Int] = []
    public var weekStart = 2

    public init?(_ value: String, timeZone: TimeZone) {
        var freq: Frequency?
        for part in value.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            let key = kv[0].uppercased()
            let val = String(kv[1])
            let ints = { val.split(separator: ",").compactMap { Int($0) } }
            switch key {
            case "FREQ": freq = Frequency(rawValue: val.uppercased())
            case "INTERVAL": interval = max(1, Int(val) ?? 1)
            case "COUNT": count = Int(val)
            case "UNTIL":
                if let v = ICSDates.parse(val, tzid: nil, valueType: nil, localTimeZone: timeZone) {
                    // A date-only UNTIL includes that whole day.
                    until = v.isDateOnly ? v.date.addingTimeInterval(86_399) : v.date
                }
            case "BYDAY": byDay = val.split(separator: ",").compactMap(Self.parseWeekdayNum)
            case "BYMONTHDAY": byMonthDay = ints()
            case "BYMONTH": byMonth = ints()
            case "BYSETPOS": bySetPos = ints()
            case "WKST": weekStart = Self.weekdayIndex(val) ?? 2
            default: break
            }
        }
        guard let freq else { return nil }
        frequency = freq
    }

    static func weekdayIndex<S: StringProtocol>(_ s: S) -> Int? {
        switch s.uppercased() {
        case "SU": 1
        case "MO": 2
        case "TU": 3
        case "WE": 4
        case "TH": 5
        case "FR": 6
        case "SA": 7
        default: nil
        }
    }

    static func parseWeekdayNum(_ s: Substring) -> WeekdayNum? {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, let wd = weekdayIndex(trimmed.suffix(2)) else { return nil }
        let prefix = trimmed.dropLast(2)
        let ordinal = prefix.isEmpty ? 0 : (Int(prefix) ?? 0)
        return WeekdayNum(ordinal: ordinal, weekday: wd)
    }

    /// Occurrence start dates that overlap `window`. Expansion happens in `timeZone` so the
    /// wall-clock time is preserved across DST transitions. COUNT is honoured from `start`.
    public func occurrences(
        from start: Date,
        in timeZone: TimeZone,
        overlapping window: DateInterval,
        duration: TimeInterval
    ) -> [Date] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        cal.firstWeekday = weekStart
        let s = cal.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: start)
        guard let sy = s.year, let sm = s.month, let sd = s.day, let swd = s.weekday else { return [] }

        func make(_ y: Int, _ m: Int, _ d: Int) -> Date? {
            cal.date(from: DateComponents(year: y, month: m, day: d, hour: s.hour, minute: s.minute, second: s.second))
        }
        func firstOfMonth(_ y: Int, _ m: Int) -> Date? { cal.date(from: DateComponents(year: y, month: m, day: 1)) }
        func daysIn(_ y: Int, _ m: Int) -> Int {
            guard let f = firstOfMonth(y, m), let r = cal.range(of: .day, in: .month, for: f) else { return 0 }
            return r.count
        }
        func resolveMonthDays(_ y: Int, _ m: Int) -> Set<Int> {
            let dim = daysIn(y, m)
            return Set(byMonthDay.compactMap { d in
                let v = d > 0 ? d : dim + d + 1
                return (1...dim).contains(v) ? v : nil
            })
        }
        func monthDays(_ y: Int, _ m: Int, defaultDay: Int) -> [Int] {
            let dim = daysIn(y, m)
            guard dim > 0, let first = firstOfMonth(y, m) else { return [] }
            let firstWd = cal.component(.weekday, from: first)
            var days: Set<Int>
            if !byDay.isEmpty {
                days = []
                for wn in byDay {
                    let matching = (1...dim).filter { ((firstWd - 1 + $0 - 1) % 7) + 1 == wn.weekday }
                    if wn.ordinal == 0 {
                        days.formUnion(matching)
                    } else if wn.ordinal > 0, wn.ordinal <= matching.count {
                        days.insert(matching[wn.ordinal - 1])
                    } else if wn.ordinal < 0, -wn.ordinal <= matching.count {
                        days.insert(matching[matching.count + wn.ordinal])
                    }
                }
                if !byMonthDay.isEmpty { days.formIntersection(resolveMonthDays(y, m)) }
            } else if !byMonthDay.isEmpty {
                days = resolveMonthDays(y, m)
            } else {
                days = defaultDay <= dim ? [defaultDay] : []
            }
            var sorted = days.sorted()
            if !bySetPos.isEmpty {
                let n = sorted.count
                sorted = bySetPos.compactMap { p in
                    if p > 0, p <= n { return sorted[p - 1] }
                    if p < 0, -p <= n { return sorted[n + p] }
                    return nil
                }.sorted()
            }
            return sorted
        }
        func passesFilters(_ date: Date) -> Bool {
            let c = cal.dateComponents([.month, .day, .weekday, .year], from: date)
            if !byMonth.isEmpty, let m = c.month, !byMonth.contains(m) { return false }
            if !byMonthDay.isEmpty, let y = c.year, let m = c.month, let d = c.day,
               !resolveMonthDays(y, m).contains(d) { return false }
            if !byDay.isEmpty, let wd = c.weekday, !byDay.contains(where: { $0.weekday == wd }) { return false }
            return true
        }

        let startOfFirstDay = cal.startOfDay(for: start)
        let firstWeek = cal.dateInterval(of: .weekOfYear, for: start)?.start ?? startOfFirstDay

        /// Returns the period's first instant (for early termination) and its candidate dates.
        func period(_ k: Int) -> (begin: Date?, dates: [Date]) {
            switch frequency {
            case .daily:
                guard let day = cal.date(byAdding: .day, value: k * interval, to: startOfFirstDay) else { return (nil, []) }
                let c = cal.dateComponents([.year, .month, .day], from: day)
                guard let d = make(c.year!, c.month!, c.day!), passesFilters(d) else { return (day, []) }
                return (day, [d])
            case .weekly:
                guard let week = cal.date(byAdding: .day, value: 7 * k * interval, to: firstWeek) else { return (nil, []) }
                let weekdays = byDay.isEmpty ? [swd] : Array(Set(byDay.map(\.weekday)))
                let dates: [Date] = weekdays
                    .map { ($0 - weekStart + 7) % 7 }
                    .sorted()
                    .compactMap { offset in
                        guard let day = cal.date(byAdding: .day, value: offset, to: week) else { return nil }
                        let c = cal.dateComponents([.year, .month, .day], from: day)
                        guard let d = make(c.year!, c.month!, c.day!) else { return nil }
                        if !byMonth.isEmpty, let m = c.month, !byMonth.contains(m) { return nil }
                        return d
                    }
                return (week, dates)
            case .monthly:
                let total = (sm - 1) + k * interval
                let y = sy + total / 12
                let m = total % 12 + 1
                let begin = firstOfMonth(y, m)
                if !byMonth.isEmpty, !byMonth.contains(m) { return (begin, []) }
                return (begin, monthDays(y, m, defaultDay: sd).compactMap { make(y, m, $0) })
            case .yearly:
                let y = sy + k * interval
                let begin = firstOfMonth(y, 1)
                let months = byMonth.isEmpty ? [sm] : byMonth.sorted()
                var dates: [Date] = []
                for m in months {
                    let days = (byDay.isEmpty && byMonthDay.isEmpty)
                        ? (sd <= daysIn(y, m) ? [sd] : [])
                        : monthDays(y, m, defaultDay: sd)
                    dates += days.compactMap { make(y, m, $0) }
                }
                return (begin, dates)
            }
        }

        var results: [Date] = []
        var emitted = 0
        let minDuration = max(duration, 1)
        outer: for k in 0..<50_000 {
            let (begin, dates) = period(k)
            guard let begin, begin < window.end else { break }
            if let until, begin > until { break }
            for d in dates {
                if d < start { continue }
                if let until, d > until { break outer }
                if d >= window.end { break outer }
                emitted += 1
                if let count, emitted > count { break outer }
                if d.addingTimeInterval(minDuration) > window.start { results.append(d) }
            }
        }
        return results
    }
}
