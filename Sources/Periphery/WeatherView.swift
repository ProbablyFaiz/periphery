import PeripheryCore
import SwiftUI

/// Current conditions, an hourly curve for the rest of the day, and a few days at a glance.
/// Degrades to fewer days, then no daily rows, when vertical space is tight.
struct WeatherSection: View {
    let weather: WeatherStore
    let now: Date

    var body: some View {
        if let forecast = weather.forecast {
            ViewThatFits(in: .vertical) {
                layout(forecast, days: 5)
                layout(forecast, days: 3)
                layout(forecast, days: 0)
                CurrentConditions(forecast: forecast, now: now, place: weather.placeName, sun: sun)
            }
        } else {
            statusText
        }
    }

    private var sun: [SunEvent] { weather.sunEvents(around: now) }

    private func layout(_ f: WeatherForecast, days: Int) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            CurrentConditions(forecast: f, now: now, place: weather.placeName, sun: sun)
            HourlyChart(hours: hoursStartingNow(f), timeZone: f.timeZone, sunEvents: sun)
                .frame(height: 150)
            if days > 0 {
                DailyForecast(days: f.upcomingDays(from: now, count: days), timeZone: f.timeZone)
            }
        }
    }

    /// Upcoming hours with the first point pinned to current conditions, so "Now" on the curve
    /// matches the big temperature.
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
        let today = forecast.today(at: now)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 18) {
                Image(systemName: WeatherCondition.symbol(c.code, isDay: c.isDay))
                    .symbolRenderingMode(.hierarchical)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Color.white.opacity(0.85))
                    .frame(width: 54)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(Self.degrees(c.temperature))
                            .font(.system(size: 50, weight: .thin))
                            .monospacedDigit()
                            .foregroundStyle(Theme.primary)
                        Text(WeatherCondition.describe(c.code))
                            .font(.system(size: 19, weight: .regular))
                            .foregroundStyle(Theme.secondary)
                    }
                    Text(detailLine(today: today))
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
                    if !todaySun.isEmpty {
                        HStack(spacing: 16) {
                            ForEach(todaySun, id: \.self) { e in
                                HStack(spacing: 5) {
                                    Image(systemName: e.isSunrise ? "sunrise" : "sunset")
                                        .symbolRenderingMode(.hierarchical)
                                    Text(e.time.formatted(date: .omitted, time: .shortened))
                                        .monospacedDigit()
                                }
                                // The next one to happen is slightly brighter.
                                .foregroundStyle(e == nextSun ? Theme.secondary : Theme.tertiary)
                            }
                        }
                        .font(.system(size: 15))
                        .padding(.top, 3)
                    }
                }
            }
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

    private func detailLine(today: WeatherForecast.Day?) -> String {
        var parts: [String] = []
        if Self.degrees(forecast.current.apparentTemperature) != Self.degrees(forecast.current.temperature) {
            parts.append("Feels \(Self.degrees(forecast.current.apparentTemperature))")
        }
        if let today { parts.append("H \(Self.degrees(today.high))  L \(Self.degrees(today.low))") }
        if let place { parts.append(place) }
        return parts.joined(separator: "  ·  ")
    }

    static func degrees(_ t: Double) -> String { "\(Int(t.rounded()))°" }
}

// MARK: - Hourly

struct HourlyChart: View {
    let hours: [WeatherForecast.Hour]
    let timeZone: TimeZone
    var sunEvents: [SunEvent] = []

    private let labelTop: CGFloat = 22      // space for temperature labels above the curve
    private let bottomBand: CGFloat = 50    // precipitation bars + hour labels + symbols

    var body: some View {
        GeometryReader { geo in
            let n = hours.count
            if n >= 2 {
                let inset: CGFloat = 18
                let width = geo.size.width - inset * 2
                let step = width / CGFloat(n - 1)
                let curveTop = labelTop
                let curveBottom = geo.size.height - bottomBand
                let temps = hours.map(\.temperature)
                let lo = (temps.min() ?? 0) - 1, hi = (temps.max() ?? 1) + 1
                let points: [CGPoint] = hours.indices.map { i in
                    let t = (temps[i] - lo) / max(hi - lo, 0.1)
                    return CGPoint(x: inset + CGFloat(i) * step, y: curveBottom - CGFloat(t) * (curveBottom - curveTop))
                }
                let labelEvery = max(1, Int((58 / step).rounded(.up)))

                ZStack(alignment: .topLeading) {
                    // Area under the curve, fading out.
                    SmoothCurve(points: points, closeTo: curveBottom + 6)
                        .fill(LinearGradient(colors: [.white.opacity(0.13), .white.opacity(0)],
                                             startPoint: .top, endPoint: .bottom))
                    SmoothCurve(points: points)
                        .stroke(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

                    // Sunrise/sunset: a faint dashed line where it falls on the curve.
                    ForEach(sunEvents, id: \.self) { event in
                        if let x = xPosition(for: event.time, points: points) {
                            Path { p in
                                p.move(to: CGPoint(x: x, y: curveTop + 4))
                                p.addLine(to: CGPoint(x: x, y: curveBottom + 2))
                            }
                            .stroke(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1, dash: [2, 3]))
                            Image(systemName: event.isSunrise ? "sunrise.fill" : "sunset.fill")
                                .symbolRenderingMode(.hierarchical)
                                .font(.system(size: 11))
                                .foregroundStyle(Color.white.opacity(0.45))
                                .position(x: x, y: curveTop - 4)
                        }
                    }

                    // "Now" marker.
                    Circle()
                        .fill(Color.white)
                        .frame(width: 7, height: 7)
                        .position(points[0])

                    ForEach(Array(hours.enumerated()), id: \.element.id) { i, hour in
                        // Precipitation chance as faint bars under the curve.
                        if hour.precipitationIntensity >= 0.1 {
                            let barHeight = max(2, CGFloat(hour.precipitationIntensity) * 16)
                            Capsule()
                                .fill(Color.white.opacity(hour.precipitationLikely ? 0.32 : 0.16))
                                .frame(width: 3, height: barHeight)
                                .position(x: points[i].x, y: curveBottom + 14 - barHeight / 2)
                        }
                        if i % labelEvery == 0 {
                            Text(CurrentConditions.degrees(hour.temperature))
                                .font(.system(size: 14, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(i == 0 ? Theme.primary : Theme.secondary)
                                .position(x: points[i].x, y: points[i].y - 13)
                            VStack(spacing: 4) {
                                Image(systemName: WeatherCondition.symbol(hour.code, isDay: hour.isDay))
                                    .symbolRenderingMode(.hierarchical)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Color.white.opacity(0.6))
                                    .frame(height: 16)
                                Text(i == 0 ? "Now" : hourLabel(hour.time))
                                    .font(.system(size: 12.5, weight: i == 0 ? .semibold : .regular))
                                    .foregroundStyle(i == 0 ? Theme.secondary : Theme.tertiary)
                            }
                            .fixedSize()
                            .position(x: points[i].x, y: geo.size.height - 18)
                        }
                    }
                }
            }
        }
    }

    /// Linear position of a time along the hourly x-axis, if it's within the chart.
    private func xPosition(for time: Date, points: [CGPoint]) -> CGFloat? {
        guard let first = hours.first, let last = hours.last, time > first.time, time < last.time else { return nil }
        let fraction = time.timeIntervalSince(first.time) / last.time.timeIntervalSince(first.time)
        return points[0].x + CGFloat(fraction) * (points[points.count - 1].x - points[0].x)
    }

    private func hourLabel(_ d: Date) -> String {
        var style = Date.FormatStyle.dateTime.hour()
        style.timeZone = timeZone
        return d.formatted(style)
    }
}

/// Catmull-Rom spline through the points; optionally closed down to a baseline for filling.
struct SmoothCurve: Shape {
    let points: [CGPoint]
    var closeTo: CGFloat?

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard let first = points.first, let last = points.last else { return path }
        path.move(to: first)
        for i in 0..<(points.count - 1) {
            let p0 = points[max(i - 1, 0)], p1 = points[i], p2 = points[i + 1], p3 = points[min(i + 2, points.count - 1)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
        if let baseline = closeTo {
            path.addLine(to: CGPoint(x: last.x, y: baseline))
            path.addLine(to: CGPoint(x: first.x, y: baseline))
            path.closeSubpath()
        }
        return path
    }
}

// MARK: - Daily

struct DailyForecast: View {
    let days: [WeatherForecast.Day]
    let timeZone: TimeZone

    var body: some View {
        let lo = days.map(\.low).min() ?? 0
        let hi = days.map(\.high).max() ?? 1
        VStack(alignment: .leading, spacing: 10) {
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
