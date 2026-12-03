import Foundation

public struct ICSDateValue: Sendable, Equatable {
    public var date: Date
    public var isDateOnly: Bool
    /// The zone the value's wall-clock time is expressed in. Recurrences expand in this zone
    /// so a weekly 9:00 meeting stays at 9:00 across DST changes.
    public var timeZone: TimeZone
}

public enum ICSDates {
    private static let utc = TimeZone(identifier: "UTC")!

    /// Parses `20261203`, `20261203T143000`, or `20261203T143000Z`.
    /// Date-only and floating values are interpreted in `localTimeZone`.
    public static func parse(
        _ raw: String,
        tzid: String?,
        valueType: String?,
        localTimeZone: TimeZone
    ) -> ICSDateValue? {
        let bytes = Array(raw.trimmingCharacters(in: .whitespaces).utf8)
        func num(_ r: Range<Int>) -> Int? {
            guard r.upperBound <= bytes.count else { return nil }
            var v = 0
            for i in r {
                let d = Int(bytes[i]) - 48
                guard (0...9).contains(d) else { return nil }
                v = v * 10 + d
            }
            return v
        }
        guard let year = num(0..<4), let month = num(4..<6), let day = num(6..<8) else { return nil }

        let isDateOnly = valueType?.uppercased() == "DATE" || bytes.count == 8
        var tz = localTimeZone
        var comps = DateComponents(year: year, month: month, day: day)
        if !isDateOnly {
            guard bytes.count >= 15, bytes[8] == UInt8(ascii: "T"),
                  let h = num(9..<11), let mi = num(11..<13), let s = num(13..<15)
            else { return nil }
            comps.hour = h
            comps.minute = mi
            comps.second = s
            if bytes.count >= 16, bytes[15] == UInt8(ascii: "Z") {
                tz = utc
            } else if let tzid, let resolved = resolveTimeZone(tzid) {
                tz = resolved
            }
        }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        guard let date = cal.date(from: comps) else { return nil }
        return ICSDateValue(date: date, isDateOnly: isDateOnly, timeZone: tz)
    }

    /// Parses a comma-separated date list (EXDATE / RDATE).
    public static func parseList(_ prop: ICSProperty, localTimeZone: TimeZone) -> [ICSDateValue] {
        prop.value.split(separator: ",").compactMap {
            parse(String($0), tzid: prop.params["TZID"], valueType: prop.params["VALUE"], localTimeZone: localTimeZone)
        }
    }

    public static func parse(_ prop: ICSProperty, localTimeZone: TimeZone) -> ICSDateValue? {
        parse(prop.value, tzid: prop.params["TZID"], valueType: prop.params["VALUE"], localTimeZone: localTimeZone)
    }

    /// Parses RFC 5545 durations like `PT1H30M`, `P1D`, `P2W`, `-PT15M`.
    public static func parseDuration(_ s: String) -> TimeInterval? {
        var str = Substring(s.trimmingCharacters(in: .whitespaces))
        var sign = 1.0
        if str.hasPrefix("-") { sign = -1; str = str.dropFirst() } else if str.hasPrefix("+") { str = str.dropFirst() }
        guard str.hasPrefix("P") else { return nil }
        str = str.dropFirst()
        var total = 0.0
        var digits = ""
        var inTime = false
        for c in str {
            if c == "T" { inTime = true; continue }
            if c.isNumber { digits.append(c); continue }
            guard let n = Double(digits) else { return nil }
            digits = ""
            switch c {
            case "W": total += n * 604_800
            case "D": total += n * 86_400
            case "H": total += n * 3_600
            case "M": total += inTime ? n * 60 : n * 2_592_000
            case "S": total += n
            default: return nil
            }
        }
        return sign * total
    }

    /// Resolves IANA ids, path-prefixed ids (`/mozilla.org/.../America/New_York`),
    /// and the common Windows zone names Outlook puts in invites.
    public static func resolveTimeZone(_ raw: String) -> TimeZone? {
        let id = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        if let tz = TimeZone(identifier: id) { return tz }
        if let mapped = windowsZones[id], let tz = TimeZone(identifier: mapped) { return tz }
        let pieces = id.split(separator: "/")
        if pieces.count > 2 {
            for start in 1..<(pieces.count - 1) {
                if let tz = TimeZone(identifier: pieces[start...].joined(separator: "/")) { return tz }
            }
        }
        return nil
    }

    private static let windowsZones: [String: String] = [
        "Pacific Standard Time": "America/Los_Angeles",
        "Mountain Standard Time": "America/Denver",
        "US Mountain Standard Time": "America/Phoenix",
        "Central Standard Time": "America/Chicago",
        "Eastern Standard Time": "America/New_York",
        "Alaskan Standard Time": "America/Anchorage",
        "Hawaiian Standard Time": "Pacific/Honolulu",
        "Atlantic Standard Time": "America/Halifax",
        "GMT Standard Time": "Europe/London",
        "Greenwich Standard Time": "Atlantic/Reykjavik",
        "W. Europe Standard Time": "Europe/Berlin",
        "Romance Standard Time": "Europe/Paris",
        "Central Europe Standard Time": "Europe/Budapest",
        "Central European Standard Time": "Europe/Warsaw",
        "E. Europe Standard Time": "Europe/Chisinau",
        "FLE Standard Time": "Europe/Kiev",
        "Israel Standard Time": "Asia/Jerusalem",
        "India Standard Time": "Asia/Kolkata",
        "China Standard Time": "Asia/Shanghai",
        "Singapore Standard Time": "Asia/Singapore",
        "Tokyo Standard Time": "Asia/Tokyo",
        "Korea Standard Time": "Asia/Seoul",
        "AUS Eastern Standard Time": "Australia/Sydney",
        "New Zealand Standard Time": "Pacific/Auckland",
        "UTC": "UTC",
        "Coordinated Universal Time": "UTC",
    ]
}
