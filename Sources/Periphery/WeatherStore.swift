import CoreLocation
import Foundation
import MapKit
import Observation
import PeripheryCore
import os

private let log = Logger.periphery("weather")

struct WeatherConfig: Codable, Sendable {
    var enabled: Bool?
    /// "fahrenheit" or "celsius". Defaults to the system's measurement system.
    var units: String?
    /// Fixed location, bypassing Location Services.
    var latitude: Double?
    var longitude: Double?
    var name: String?
}

struct SunEvent: Hashable {
    let time: Date
    let isSunrise: Bool
}

struct Coordinates: Codable, Sendable, Equatable {
    var latitude: Double
    var longitude: Double

    func distance(to other: Coordinates) -> CLLocationDistance {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}

@MainActor
@Observable
final class WeatherStore {
    enum Status: Equatable {
        case idle, locating, locationDenied, failed(String)
    }

    private(set) var forecast: WeatherForecast?
    private(set) var placeName: String?
    private(set) var status: Status = .idle
    private(set) var lastUpdated: Date?
    /// Where the current forecast is for (used for sunrise/sunset).
    private(set) var coordinates: Coordinates?

    @ObservationIgnored private let config: () -> WeatherConfig?
    @ObservationIgnored private let location = LocationProvider()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var isRefreshing = false
    @ObservationIgnored private let defaults = UserDefaults.standard

    private enum Keys {
        static let placeName = "weather.placeName"
        static let coordinates = "weather.coordinates"
    }

    var isEnabled: Bool { config()?.enabled ?? true }

    init(config: @escaping () -> WeatherConfig?) {
        self.config = config
        // Show the last forecast immediately on launch.
        if let data = try? Data(contentsOf: Self.cacheURL), let cached = try? WeatherForecast.decode(data) {
            forecast = cached
        } else if let data = try? Data(contentsOf: Self.metCacheURL),
                  let cached = try? MetNorway.decode(data, fahrenheit: usesFahrenheit) {
            forecast = cached
        }
        placeName = defaults.string(forKey: Keys.placeName)
        coordinates = cachedCoordinates
    }

    /// Today's sunrise/sunset at the forecast location, plus tomorrow's (for evening charts).
    func sunEvents(around now: Date) -> [SunEvent] {
        guard let c = coordinates, let tz = forecast?.timeZone else { return [] }
        return [now, now.addingTimeInterval(86_400)].flatMap { d -> [SunEvent] in
            guard let sun = SolarTimes.day(containing: d, latitude: c.latitude, longitude: c.longitude, timeZone: tz) else { return [] }
            return [SunEvent(time: sun.sunrise, isSunrise: true), SunEvent(time: sun.sunset, isSunrise: false)]
        }
    }

    func start() {
        loop = poll(every: .seconds(20 * 60)) { [weak self] in await self?.refresh() }
    }

    func refresh() async {
        guard isEnabled, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let cfg = config()
        var coords: Coordinates?
        let previous = cachedCoordinates
        let fixed = cfg?.latitude.flatMap { lat in cfg?.longitude.map { Coordinates(latitude: lat, longitude: $0) } }
        if let fixed {
            coords = fixed
        } else {
            if forecast == nil { status = .locating }
            let result = await location.currentLocation()
            log.info("location result: \(String(describing: result), privacy: .public)")
            switch result {
            case .located(let c):
                coords = c
                // Only real fixes go in the cache (never config/demo coordinates).
                cachedCoordinates = c
            case .denied:
                status = .locationDenied
            case .unavailable:
                coords = previous
            }
        }
        guard let coords else {
            if status != .locationDenied { status = .failed("Location unavailable") }
            return
        }

        coordinates = coords
        if let fresh = await Self.fetchForecast(coords, fahrenheit: usesFahrenheit) {
            forecast = fresh
            lastUpdated = Date()
            if status != .locationDenied { status = .idle }
        } else if forecast == nil {
            status = .failed("Couldn’t reach a weather service")
        }

        if let name = cfg?.name, fixed != nil {
            placeName = name
        } else if fixed == nil {
            // Look the name up again only after moving more than a few km.
            let moved = previous.map { $0.distance(to: coords) > 5_000 } ?? true
            if placeName == nil || moved { await lookUpPlaceName(coords) }
        }
    }

    /// Open-Meteo first (richer data: precipitation probabilities, sunrise/sunset); MET Norway as
    /// a fallback. Open-Meteo's IPv4 endpoint is unreachable from some networks, so keep its
    /// timeout short.
    private static func fetchForecast(_ c: Coordinates, fahrenheit: Bool) async -> WeatherForecast? {
        var openMeteo = URLRequest(url: WeatherForecast.url(latitude: c.latitude, longitude: c.longitude, fahrenheit: fahrenheit))
        openMeteo.timeoutInterval = 8
        if let forecast = await fetch(openMeteo, cacheAs: cacheURL, replacing: metCacheURL, decode: WeatherForecast.decode) {
            return forecast
        }
        var metNorway = URLRequest(url: MetNorway.url(latitude: c.latitude, longitude: c.longitude))
        metNorway.timeoutInterval = 15
        metNorway.setValue(MetNorway.userAgent, forHTTPHeaderField: "User-Agent")
        return await fetch(metNorway, cacheAs: metCacheURL, replacing: cacheURL) {
            try MetNorway.decode($0, fahrenheit: fahrenheit)
        }
    }

    /// Fetches and decodes one provider's forecast. On success the raw response becomes the
    /// launch cache, and the other provider's cache is dropped so a stale one never wins.
    private static func fetch(_ request: URLRequest, cacheAs cache: URL, replacing other: URL,
                              decode: (Data) throws -> WeatherForecast) async -> WeatherForecast? {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let forecast = try decode(data)
            try? data.write(to: cache, options: .atomic)
            try? FileManager.default.removeItem(at: other)
            return forecast
        } catch {
            log.info("\(request.url?.host() ?? "forecast", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private var usesFahrenheit: Bool {
        switch config()?.units?.lowercased() {
        case "fahrenheit", "f": true
        case "celsius", "c": false
        default: Locale.current.measurementSystem == .us
        }
    }

    private func lookUpPlaceName(_ c: Coordinates) async {
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: c.latitude, longitude: c.longitude)) else { return }
        let name: String?
        do {
            name = try await request.mapItems.first?.addressRepresentations?.cityName
        } catch {
            log.error("reverse geocode failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        guard let name else { return }
        placeName = name
        defaults.set(name, forKey: Keys.placeName)
    }

    private var cachedCoordinates: Coordinates? {
        get { defaults.data(forKey: Keys.coordinates).flatMap { try? JSONDecoder().decode(Coordinates.self, from: $0) } }
        set { defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Keys.coordinates) }
    }

    private static var cacheURL: URL { AppPaths.caches.appending(path: "weather-openmeteo.json") }
    private static var metCacheURL: URL { AppPaths.caches.appending(path: "weather-metno.json") }
}

/// One-shot, async wrapper around CLLocationManager.
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    enum Result { case located(Coordinates), denied, unavailable }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<Result, Never>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func currentLocation() async -> Result {
        guard continuation == nil else { return .unavailable }
        log.info("location auth status: \(self.manager.authorizationStatus.rawValue, privacy: .public)")
        return await withCheckedContinuation { c in
            continuation = c
            switch manager.authorizationStatus {
            case .notDetermined:
                manager.requestWhenInUseAuthorization()
            case .denied, .restricted:
                finish(.denied)
            default:
                manager.requestLocation()
            }
            // Don't hang forever if Core Location never answers.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                self?.finish(.unavailable)
            }
        }
    }

    private func finish(_ result: Result) {
        continuation?.resume(returning: result)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard continuation != nil else { return }
            switch self.manager.authorizationStatus {
            case .notDetermined: break
            case .denied, .restricted: finish(.denied)
            default: self.manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let c = locations.last?.coordinate else { return }
        let coords = Coordinates(latitude: c.latitude, longitude: c.longitude)
        MainActor.assumeIsolated { finish(.located(coords)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(.unavailable) }
    }
}
