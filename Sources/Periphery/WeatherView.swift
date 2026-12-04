import PeripheryCore
import SwiftUI

/// Current conditions, an hourly strip for the rest of the day, and a few days at a glance.
struct WeatherSection: View {
    let weather: WeatherStore
    let now: Date
    var days = 4

    var body: some View {
        if let forecast = weather.forecast {
            VStack(alignment: .leading, spacing: 18) {
                CurrentConditions(forecast: forecast, now: now, place: weather.placeName, sun: weather.sunEvents(around: now))
                HourlyStrip(hours: hoursStartingNow(forecast), timeZone: forecast.timeZone)
                DailyForecast(days: forecast.upcomingDays(from: now, count: days), timeZone: forecast.timeZone)
            }
        } else {
            statusText
        }
    }

    /// Upcoming hours with the first entry pinned to current conditions, so "Now" matches the
    /// big temperature.
    private func hoursStartingNow(_ f: WeatherForecast) -> [WeatherForecast.Hour] {
        var hours = f.upcomingHours(from: now)
        if let first = hours.first {
            hours[0] = WeatherForecast.Hour(
                time: first.time, temperature: f.current.temperature,
                precipitationChance: first.precipitationChance, precipitationAmount: first.precipitationAmount,
                code: f.current.code, isDay: f.current.isDay
            )
        }
        return hours
    }

    @ViewBuilder
    private var statusText: some View {
        let text: String? = switch weather.status {
        case .locating: "Finding your location…"
        case .locationDenied: "Weather needs Location Services. Allow Periphery in System Settings → Privacy & Security → Location Services, or set weather.latitude / longitude in the config."
        case .failed(let message): "Weather unavailable: \(message)"
        case .idle: "Loading weather…"
        }
        if let text {
            Text(text)
                .font(.system(size: 14))
                .foregroundStyle(Theme.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Now

struct CurrentConditions: View {
    let forecast: WeatherForecast
    let now: Date
    let place: String?
    var sun: [SunEvent] = []

    var body: some View {
        let c = forecast.current
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 16) {
                Image(systemName: WeatherCondition.symbol(c.code, isDay: c.isDay))
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .frame(width: 48)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(Self.degrees(c.temperature))
                        .font(.system(size: 46, weight: .thin))
                        .monospacedDigit()
                        .foregroundStyle(Theme.primary)
                    Text(WeatherCondition.describe(c.code))
                        .font(.system(size: 19))
                        .foregroundStyle(Theme.secondary)
                }
            }
            // Feels / high–low / place on the left; sunrise and sunset right-aligned.
            HStack(alignment: .firstTextBaseline) {
                Text(detailLine)
                    .lineLimit(1)
                Spacer(minLength: 12)
                HStack(spacing: 14) {
                    ForEach(todaySun, id: \.self) { e in
                        HStack(spacing: 5) {
                            Image(systemName: e.isSunrise ? "sunrise" : "sunset")
                                .symbolRenderingMode(.hierarchical)
                            Text(e.time.formatted(date: .omitted, time: .shortened)).monospacedDigit()
                        }
                        // The next one to happen is slightly brighter.
                        .foregroundStyle(e == nextSun ? Theme.secondary : Theme.tertiary)
                    }
                }
            }
            .font(.system(size: 15))
            .foregroundStyle(Theme.tertiary)

            if let rain = forecast.precipitationSoon(from: now) {
                let isSnow = [71, 73, 75, 77, 85, 86].contains(rain.code)
                let kind = isSnow ? "Snow" : "Rain"
                let chance = rain.precipitationChance.map { " · \($0)%" } ?? ""
                Text(rain.time <= now
                    ? "\(kind) likely this hour\(chance)"
                    : "\(kind) likely around \(rain.time.formatted(.dateTime.hour()))\(chance)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
    }

    private var detailLine: String {
        var parts: [String] = []
        if Self.degrees(forecast.current.apparentTemperature) != Self.degrees(forecast.current.temperature) {
            parts.append("Feels \(Self.degrees(forecast.current.apparentTemperature))")
        }
        if let today = forecast.today(at: now) {
            parts.append("H \(Self.degrees(today.high))  L \(Self.degrees(today.low))")
        }
        if let place { parts.append(place) }
        return parts.joined(separator: "  ·  ")
    }

    private var todaySun: [SunEvent] {
        let cal = Calendar.current
        let today = sun.filter { cal.isDate($0.time, inSameDayAs: now) }
        // After sunset, show tomorrow's times instead.
        if let last = today.last, last.time < now {
            return sun.filter { cal.isDateInTomorrow($0.time) }
        }
        return today
    }

    private var nextSun: SunEvent? { sun.first { $0.time > now } }

    static func degrees(_ t: Double) -> String { "\(Int(t.rounded()))°" }
}

// MARK: - Hourly

/// Hour · icon · temperature columns for the rest of the day.
struct HourlyStrip: View {
    let hours: [WeatherForecast.Hour]
    let timeZone: TimeZone

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(hours.prefix(9).enumerated()), id: \.element.id) { i, hour in
                VStack(spacing: 6) {
                    Text(i == 0 ? "Now" : hourLabel(hour.time))
                        .font(.system(size: 13, weight: i == 0 ? .semibold : .regular))
                        .foregroundStyle(i == 0 ? Theme.secondary : Theme.tertiary)
                    Image(systemName: WeatherCondition.symbol(hour.code, isDay: hour.isDay))
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 16))
                        .foregroundStyle(Color.white.opacity(0.65))
                        .frame(height: 20)
                    Text(CurrentConditions.degrees(hour.temperature))
                        .font(.system(size: 15, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(i == 0 ? Theme.primary : Theme.secondary)
                    if let p = hour.precipitationChance, p >= 30 {
                        Text("\(p)%")
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(hour.precipitationLikely ? Theme.secondary : Theme.tertiary)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func hourLabel(_ d: Date) -> String {
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = timeZone
        return d.formatted(style)
    }
}

// MARK: - Daily

struct DailyForecast: View {
    let days: [WeatherForecast.Day]
    let timeZone: TimeZone

    var body: some View {
        let lo = days.map(\.low).min() ?? 0
        let hi = days.map(\.high).max() ?? 1
        VStack(alignment: .leading, spacing: 9) {
            ForEach(days) { day in
                HStack(spacing: 14) {
                    Text(weekday(day.date))
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 46, alignment: .leading)
                    Image(systemName: WeatherCondition.symbol(day.code))
                        .symbolRenderingMode(.hierarchical)
                        .font(.system(size: 16))
                        .foregroundStyle(Color.white.opacity(0.7))
                        .frame(width: 26)
                    Text((day.precipitationChance ?? 0) >= 30 ? "\(day.precipitationChance!)%" : "")
                        .font(.system(size: 13))
                        .monospacedDigit()
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: 38, alignment: .leading)
                    Text(CurrentConditions.degrees(day.low))
                        .font(.system(size: 16))
                        .monospacedDigit()
                        .foregroundStyle(Theme.tertiary)
                        .frame(width: 42, alignment: .trailing)
                    RangeBar(low: day.low, high: day.high, min: lo, max: hi)
                        .frame(height: 4)
                    Text(CurrentConditions.degrees(day.high))
                        .font(.system(size: 16, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Theme.primary)
                        .frame(width: 42, alignment: .leading)
                }
            }
        }
    }

    private func weekday(_ d: Date) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated)
        style.timeZone = timeZone
        return d.formatted(style)
    }
}

/// Where a day's low–high sits within the span of the whole forecast.
struct RangeBar: View {
    let low: Double, high: Double, min: Double, max: Double

    var body: some View {
        GeometryReader { geo in
            let span = Swift.max(max - min, 0.1)
            let x0 = CGFloat((low - min) / span) * geo.size.width
            let x1 = CGFloat((high - min) / span) * geo.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08))
                Capsule()
                    .fill(LinearGradient(colors: [.white.opacity(0.35), .white.opacity(0.85)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: Swift.max(x1 - x0, 4))
                    .offset(x: x0)
            }
        }
    }
}
