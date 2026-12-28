import Foundation

/// A forecast from Open-Meteo (https://open-meteo.com): free, no API key.
public struct WeatherForecast: Sendable, Equatable {
    public struct Current: Sendable, Equatable {
        public let time: Date
        public let temperature: Double
        public let apparentTemperature: Double
        public let code: Int
        public let isDay: Bool
    }

    public struct Hour: Sendable, Equatable, Identifiable {
        public var id: Date { time }
        public let time: Date
        public let temperature: Double
        public let precipitationChance: Int?
        /// mm in the hour. Only some providers report it (MET Norway reports amount, not chance).
        public var precipitationAmount: Double? = nil
        public let code: Int
        public let isDay: Bool

        public init(time: Date, temperature: Double, precipitationChance: Int?, precipitationAmount: Double? = nil,
                    code: Int, isDay: Bool) {
            self.time = time
            self.temperature = temperature
            self.precipitationChance = precipitationChance
            self.precipitationAmount = precipitationAmount
            self.code = code
            self.isDay = isDay
        }

        /// 0–1 intensity for drawing: chance when known, otherwise amount (≥2 mm/h = full).
        public var precipitationIntensity: Double {
            if let c = precipitationChance { return Double(c) / 100 }
            return min((precipitationAmount ?? 0) / 2, 1)
        }

        public var precipitationLikely: Bool {
            if let c = precipitationChance { return c >= 50 }
            return (precipitationAmount ?? 0) >= 0.3
        }
    }

    public struct Day: Sendable, Equatable, Identifiable {
        public var id: Date { date }
        /// Local midnight at the forecast location.
        public let date: Date
        public let code: Int
        public let high: Double
        public let low: Double
        public let precipitationChance: Int?
        public let sunrise: Date?
        public let sunset: Date?
    }

    public let current: Current
    public let hours: [Hour]
    public let days: [Day]
    public let timeZone: TimeZone

    public static func url(latitude: Double, longitude: Double, fahrenheit: Bool) -> URL {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            .init(name: "latitude", value: String(format: "%.4f", latitude)),
            .init(name: "longitude", value: String(format: "%.4f", longitude)),
            .init(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day"),
            .init(name: "hourly", value: "temperature_2m,precipitation_probability,weather_code,is_day"),
            .init(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,sunrise,sunset"),
            .init(name: "timezone", value: "auto"),
            .init(name: "timeformat", value: "unixtime"),
            .init(name: "forecast_days", value: "7"),
            .init(name: "temperature_unit", value: fahrenheit ? "fahrenheit" : "celsius"),
        ]
        return c.url!
    }

    public static func decode(_ data: Data) throws -> WeatherForecast {
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        let date = { (t: Int) in Date(timeIntervalSince1970: TimeInterval(t)) }

        let h = raw.hourly
        let hourCount = [h.time.count, h.temperature_2m.count, h.weather_code.count].min() ?? 0
        let hours = (0..<hourCount).compactMap { i -> Hour? in
            guard let temp = h.temperature_2m[i], let code = h.weather_code[i] else { return nil }
            return Hour(
                time: date(h.time[i]), temperature: temp,
                precipitationChance: h.precipitation_probability?[safe: i] ?? nil,
                precipitationAmount: nil,
                code: code, isDay: (h.is_day?[safe: i] ?? 1) == 1
            )
        }

        let d = raw.daily
        let dayCount = [d.time.count, d.temperature_2m_max.count, d.temperature_2m_min.count].min() ?? 0
        let days = (0..<dayCount).compactMap { i -> Day? in
            guard let hi = d.temperature_2m_max[i], let lo = d.temperature_2m_min[i] else { return nil }
            return Day(
                date: date(d.time[i]), code: d.weather_code[safe: i].flatMap { $0 } ?? 0, high: hi, low: lo,
                precipitationChance: d.precipitation_probability_max?[safe: i] ?? nil,
                sunrise: (d.sunrise?[safe: i] ?? nil).map(date), sunset: (d.sunset?[safe: i] ?? nil).map(date)
            )
        }

        let c = raw.current
        return WeatherForecast(
            current: Current(
                time: date(c.time), temperature: c.temperature_2m,
                apparentTemperature: c.apparent_temperature ?? c.temperature_2m,
                code: c.weather_code, isDay: (c.is_day ?? 1) == 1
            ),
            hours: hours,
            days: days,
            timeZone: raw.timezone.flatMap(TimeZone.init(identifier:))
                ?? TimeZone(secondsFromGMT: raw.utc_offset_seconds ?? 0) ?? .current
        )
    }

    /// Hours from the current hour to the end of the local day, padded to at least `minimum`
    /// (so late evenings still show a useful curve) and capped at `maximum`.
    public func upcomingHours(from now: Date, minimum: Int = 9, maximum: Int = 24) -> [Hour] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let hourStart = cal.dateInterval(of: .hour, for: now)?.start ?? now
        let endOfDay = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
        let future = hours.filter { $0.time >= hourStart }
        let today = future.filter { $0.time < endOfDay }
        let count = min(max(today.count, minimum), maximum)
        return Array(future.prefix(count))
    }

    /// Days after today.
    public func upcomingDays(from now: Date, count: Int) -> [Day] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let today = cal.startOfDay(for: now)
        return Array(days.filter { $0.date > today }.prefix(count))
    }

    public func today(at now: Date) -> Day? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        return days.first { cal.isDate($0.date, inSameDayAs: now) }
    }

    /// First hour in the next `window` where precipitation is likely.
    public func precipitationSoon(from now: Date, within window: TimeInterval = 3 * 3600) -> Hour? {
        hours.first { hour in
            hour.time.addingTimeInterval(3600) > now && hour.time < now.addingTimeInterval(window) && hour.precipitationLikely
        }
    }

    private struct Raw: Decodable {
        struct CurrentRaw: Decodable {
            let time: Int
            let temperature_2m: Double
            let apparent_temperature: Double?
            let weather_code: Int
            let is_day: Int?
        }
        struct HourlyRaw: Decodable {
            let time: [Int]
            let temperature_2m: [Double?]
            let precipitation_probability: [Int?]?
            let weather_code: [Int?]
            let is_day: [Int?]?
        }
        struct DailyRaw: Decodable {
            let time: [Int]
            let weather_code: [Int?]
            let temperature_2m_max: [Double?]
            let temperature_2m_min: [Double?]
            let precipitation_probability_max: [Int?]?
            let sunrise: [Int?]?
            let sunset: [Int?]?
        }
        let timezone: String?
        let utc_offset_seconds: Int?
        let current: CurrentRaw
        let hourly: HourlyRaw
        let daily: DailyRaw
    }
}

// MARK: - MET Norway (fallback provider)

/// MET Norway's Locationforecast (https://api.met.no): free, keyless, global. Requires an
/// identifying User-Agent. Reports Celsius and precipitation amounts (not probabilities); daily
/// highs/lows are derived from the hourly series.
public enum MetNorway {
    public static let userAgent = "Periphery/0.1 github.com/ProbablyFaiz/periphery"

    public static func url(latitude: Double, longitude: Double) -> URL {
        var c = URLComponents(string: "https://api.met.no/weatherapi/locationforecast/2.0/compact")!
        // MET asks clients to truncate coordinates to 4 decimals (helps their caching).
        c.queryItems = [
            .init(name: "lat", value: String(format: "%.4f", latitude)),
            .init(name: "lon", value: String(format: "%.4f", longitude)),
        ]
        return c.url!
    }

    public static func decode(_ data: Data, fahrenheit: Bool, timeZone: TimeZone = .current) throws -> WeatherForecast {
        let raw = try JSONDecoder().decode(Raw.self, from: data)
        let iso = ISO8601DateFormatter()
        let convert = { (c: Double) in fahrenheit ? c * 9 / 5 + 32 : c }

        let hours: [WeatherForecast.Hour] = raw.properties.timeseries.compactMap { entry in
            guard let time = iso.date(from: entry.time), let temp = entry.data.instant.details.air_temperature else { return nil }
            let next = entry.data.next_1_hours ?? entry.data.next_6_hours
            let (code, isDay) = condition(next?.summary.symbol_code)
            return WeatherForecast.Hour(
                time: time, temperature: convert(temp), precipitationChance: nil,
                precipitationAmount: entry.data.next_1_hours?.details?.precipitation_amount,
                code: code, isDay: isDay
            )
        }
        guard let first = hours.first, let firstEntry = raw.properties.timeseries.first else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Empty timeseries"))
        }

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let byDay = Dictionary(grouping: hours) { cal.startOfDay(for: $0.time) }
        let days = byDay.keys.sorted().compactMap { day -> WeatherForecast.Day? in
            guard let hs = byDay[day], hs.count >= 2 else { return nil }
            // Representative condition: the most common daytime code, preferring the more severe.
            let daytime = hs.filter { (9...18).contains(cal.component(.hour, from: $0.time)) }
            let pool = daytime.isEmpty ? hs : daytime
            let counts = Dictionary(grouping: pool.map(\.code)) { $0 }.mapValues(\.count)
            let code = counts.max { ($0.value, $0.key) < ($1.value, $1.key) }?.key ?? first.code
            let temps = hs.map(\.temperature)
            return WeatherForecast.Day(
                date: day, code: code, high: temps.max()!, low: temps.min()!,
                precipitationChance: nil, sunrise: nil, sunset: nil
            )
        }

        let current = WeatherForecast.Current(
            time: first.time, temperature: first.temperature, apparentTemperature: first.temperature,
            code: condition((firstEntry.data.next_1_hours ?? firstEntry.data.next_6_hours)?.summary.symbol_code).0,
            isDay: first.isDay
        )
        return WeatherForecast(current: current, hours: hours, days: days, timeZone: timeZone)
    }

    /// MET symbol codes (e.g. `lightrainshowers_day`) → WMO code + day/night.
    static func condition(_ symbol: String?) -> (Int, Bool) {
        guard let symbol else { return (3, true) }
        let parts = symbol.split(separator: "_")
        let base = String(parts.first ?? "")
        let isDay = !(parts.count > 1 && parts[1] == "night")
        let code: Int
        if base.contains("thunder") { code = 95 }
        else if base.contains("sleet") { code = 66 }
        else if base.hasSuffix("snowshowers") { code = 85 }
        else if base.contains("snow") { code = base.hasPrefix("light") ? 71 : base.hasPrefix("heavy") ? 75 : 73 }
        else if base.hasSuffix("rainshowers") { code = base.hasPrefix("heavy") ? 82 : 80 }
        else if base.contains("rain") { code = base.hasPrefix("light") ? 61 : base.hasPrefix("heavy") ? 65 : 63 }
        else {
            code = switch base {
            case "clearsky": 0
            case "fair": 1
            case "partlycloudy": 2
            case "fog": 45
            default: 3
            }
        }
        return (code, isDay)
    }

    private struct Raw: Decodable {
        struct Properties: Decodable { let timeseries: [Entry] }
        struct Entry: Decodable {
            let time: String
            let data: EntryData
        }
        struct EntryData: Decodable {
            let instant: Instant
            let next_1_hours: Period?
            let next_6_hours: Period?
        }
        struct Instant: Decodable { let details: InstantDetails }
        struct InstantDetails: Decodable { let air_temperature: Double? }
        struct Period: Decodable {
            let summary: Summary
            let details: PeriodDetails?
        }
        struct Summary: Decodable { let symbol_code: String }
        struct PeriodDetails: Decodable { let precipitation_amount: Double? }
        let properties: Properties
    }
}

/// WMO weather interpretation codes → words and SF Symbols.
public enum WeatherCondition {
    public static func describe(_ code: Int) -> String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 3: "Overcast"
        case 45, 48: "Fog"
        case 51, 53, 55: "Drizzle"
        case 56, 57: "Freezing drizzle"
        case 61: "Light rain"
        case 63: "Rain"
        case 65: "Heavy rain"
        case 66, 67: "Freezing rain"
        case 71: "Light snow"
        case 73: "Snow"
        case 75: "Heavy snow"
        case 77: "Snow grains"
        case 80, 81: "Showers"
        case 82: "Heavy showers"
        case 85, 86: "Snow showers"
        case 95: "Thunderstorms"
        case 96, 99: "Thunderstorms, hail"
        default: "—"
        }
    }

    public static func symbol(_ code: Int, isDay: Bool = true) -> String {
        switch code {
        case 0: isDay ? "sun.max" : "moon.stars"
        case 1: isDay ? "sun.max" : "moon"
        case 2: isDay ? "cloud.sun" : "cloud.moon"
        case 3: "cloud"
        case 45, 48: "cloud.fog"
        case 51, 53, 55: "cloud.drizzle"
        case 56, 57, 66, 67: "cloud.sleet"
        case 61, 63: "cloud.rain"
        case 65, 82: "cloud.heavyrain"
        case 71, 73, 75, 85, 86: "cloud.snow"
        case 77: "snowflake"
        case 80, 81: isDay ? "cloud.sun.rain" : "cloud.moon.rain"
        case 95, 96, 99: "cloud.bolt.rain"
        default: "cloud"
        }
    }

    /// Snow, snow grains and snow showers (for "Snow likely" rather than "Rain likely").
    public static func isSnow(_ code: Int) -> Bool {
        [71, 73, 75, 77, 85, 86].contains(code)
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
