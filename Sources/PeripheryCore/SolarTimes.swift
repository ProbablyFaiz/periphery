import Foundation

/// Sunrise/sunset from the standard sunrise equation (NOAA-style approximation, ~1 minute
/// accuracy at mid latitudes). Computed locally, so it works with any weather provider.
public enum SolarTimes {
    public struct Day: Sendable, Equatable {
        public let sunrise: Date
        public let sunset: Date
    }

    /// Returns nil during polar day/night.
    public static func day(containing date: Date, latitude: Double, longitude: Double, timeZone: TimeZone) -> Day? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        guard let noon = cal.date(bySettingHour: 12, minute: 0, second: 0, of: date) else { return nil }

        let rad = Double.pi / 180
        let julianNoon = noon.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let n = (julianNoon - 2_451_545.0).rounded()
        let meanSolarNoon = n + 0.0009 - longitude / 360
        let m = (357.5291 + 0.98560028 * meanSolarNoon).truncatingRemainder(dividingBy: 360)
        let c = 1.9148 * sin(m * rad) + 0.0200 * sin(2 * m * rad) + 0.0003 * sin(3 * m * rad)
        let lambda = (m + c + 180 + 102.9372).truncatingRemainder(dividingBy: 360)
        let transit = 2_451_545.0 + meanSolarNoon + 0.0053 * sin(m * rad) - 0.0069 * sin(2 * lambda * rad)
        let sinDecl = sin(lambda * rad) * sin(23.4397 * rad)
        let cosDecl = cos(asin(sinDecl))
        let cosHourAngle = (sin(-0.833 * rad) - sin(latitude * rad) * sinDecl) / (cos(latitude * rad) * cosDecl)
        guard abs(cosHourAngle) <= 1 else { return nil }
        let hourAngle = acos(cosHourAngle) / rad

        let toDate = { (j: Double) in Date(timeIntervalSince1970: (j - 2_440_587.5) * 86_400) }
        return Day(sunrise: toDate(transit - hourAngle / 360), sunset: toDate(transit + hourAngle / 360))
    }
}
