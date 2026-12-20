// WeatherService.swift
// Live "right now" weather for the Home header, from Apple WeatherKit, falling back to Open-Meteo if WeatherKit fails.
// Needs the WeatherKit capability on the app ID (developer portal) and the com.apple.developer.weatherkit entitlement.
import Foundation
import CoreLocation
import WeatherKit

struct LiveWeather: Equatable, Codable {
    let temperature: Double
    let code: Int
    let isDay: Bool
    // Extra readings for the Home weather card (nil when the service didn't return them).
    var feelsLike: Double? = nil
    var windKmh: Double? = nil
    var rainChance: Int? = nil
    var high: Double? = nil
    var low: Double? = nil

    /// Simple go / careful / wait verdict for riding, from the readings only.
    enum Verdict { case go, care, wait }
    var verdict: Verdict {
        switch kind {
        case .storm, .snow: return .wait
        case .rain, .drizzle, .fog: return .care
        default:
            if (windKmh ?? 0) >= 40 || temperature >= 38 || temperature <= 3 { return .care }
            if (rainChance ?? 0) >= 60 { return .care }
            return .go
        }
    }

    enum Kind { case clear, partly, cloudy, fog, drizzle, rain, snow, storm }

    var kind: Kind {
        switch code {
        case 0: return .clear
        case 1, 2: return .partly
        case 3: return .cloudy
        case 45, 48: return .fog
        case 51...57: return .drizzle
        case 61...67, 80...82: return .rain
        case 71...77, 85, 86: return .snow
        case 95...99: return .storm
        default: return .cloudy
        }
    }

    var symbol: String {
        switch kind {
        case .clear: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case .partly: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .rain: return "cloud.rain.fill"
        case .snow: return "cloud.snow.fill"
        case .storm: return "cloud.bolt.rain.fill"
        }
    }

    var condition: String {
        switch kind {
        case .clear: return isDay ? "Sunny" : "Clear night"
        case .partly: return "Partly cloudy"
        case .cloudy: return "Cloudy"
        case .fog: return "Foggy"
        case .drizzle: return "Drizzle"
        case .rain: return "Rain"
        case .snow: return "Snow"
        case .storm: return "Thunderstorms"
        }
    }

    /// A short, honest riding hint derived only from the reading above.
    var ridingNote: String {
        switch kind {
        case .storm: return "Storms around, maybe wait"
        case .snow: return "Icy roads, take it slow"
        case .rain, .drizzle: return "Pack your rain gear"
        case .fog: return "Low visibility, lights on"
        default:
            if temperature >= 36 { return "Hot out, stay hydrated" }
            if temperature <= 5 { return "Cold out, layer up" }
            return isDay ? "Great riding weather" : "Calm night for a ride"
        }
    }
}

@MainActor @Observable
final class WeatherService {
    static let shared = WeatherService()

    private(set) var current: LiveWeather?
    private(set) var place: String?

    private var lastFetch: Date?
    private var lastCoord: CLLocationCoordinate2D?
    private let manager = CLLocationManager()
    private var inFlight: Task<Void, Never>?

    private static let cacheKey = "weather_cache_v1"
    private struct Cache: Codable { let weather: LiveWeather; let place: String?; let at: Date; let lat: Double; let lon: Double }

    /// The last reading is kept on the phone so Home shows it the instant the app opens;
    /// a fresh one replaces it in the background. Readings older than 12 hours are dropped.
    init() {
        if let data = UserDefaults.standard.data(forKey: Self.cacheKey),
           let c = try? JSONDecoder().decode(Cache.self, from: data),
           Date().timeIntervalSince(c.at) < 12 * 3600 {
            current = c.weather
            place = c.place
            lastFetch = c.at
            lastCoord = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon)
        }
    }

    /// Starts reading the weather as early as possible (app launch, behind the opening animation)
    /// so Home doesn't wait for it. Uses only a position the app is already allowed to read.
    func warmUp() {
        guard inFlight == nil, let c = bestCoordinate(fallback: nil) else { return }
        inFlight = Task { await refresh(near: c); inFlight = nil }
    }

    /// The best place to read the weather for without prompting: the phone's last known
    /// position if location is already allowed, otherwise the given fallback (e.g. a ride's start).
    func bestCoordinate(fallback: CLLocationCoordinate2D?) -> CLLocationCoordinate2D? {
        let status = manager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways,
           let loc = LocationService.shared.currentLocation ?? manager.location {
            return loc.coordinate
        }
        return fallback
    }

    /// Where the phone is right now. When location is allowed but no fix is cached yet (cold launch),
    /// waits up to `timeout` seconds for a fresh one instead of falling back to another place.
    func currentPosition(timeout: Double = 6) async -> CLLocationCoordinate2D? {
        let status = manager.authorizationStatus
        guard status == .authorizedWhenInUse || status == .authorizedAlways else { return nil }
        if let loc = LocationService.shared.currentLocation ?? manager.location,
           Date().timeIntervalSince(loc.timestamp) < 30 * 60 { return loc.coordinate }
        return await withTaskGroup(of: CLLocationCoordinate2D?.self) { group in
            group.addTask {
                do {
                    for try await update in CLLocationUpdate.liveUpdates() {
                        if let loc = update.location { return loc.coordinate }
                    }
                } catch {}
                return nil
            }
            group.addTask { try? await Task.sleep(for: .seconds(timeout)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? self.manager.location?.coordinate
        }
    }

    func refresh(near coord: CLLocationCoordinate2D, force: Bool = false) async {
        if !force, let lastFetch, Date().timeIntervalSince(lastFetch) < 15 * 60,
           let lc = lastCoord, abs(lc.latitude - coord.latitude) < 0.05, abs(lc.longitude - coord.longitude) < 0.05 {
            return
        }
        // Rounded to ~1 km: enough for weather, and doesn't send a precise position.
        let lat = (coord.latitude * 100).rounded() / 100
        let lon = (coord.longitude * 100).rounded() / 100
        if let w = await Self.fetchWeatherKit(lat: lat, lon: lon) {
            current = w
            if attribution == nil, let a = try? await WeatherKit.WeatherService.shared.attribution {
                attribution = (a.combinedMarkDarkURL, a.legalPageURL)
            }
        } else if let w = await Self.fetchOpenMeteo(lat: lat, lon: lon) {
            // Fallback while WeatherKit is unavailable (capability not enabled yet, Apple outage, quota).
            current = w
            attribution = nil
        } else { return }
        lastFetch = .now
        lastCoord = coord

        if let mark = try? await CLGeocoder().reverseGeocodeLocation(
            CLLocation(latitude: coord.latitude, longitude: coord.longitude)).first {
            place = mark.locality ?? mark.subAdministrativeArea ?? mark.administrativeArea
        }
        if let w = current, let data = try? JSONEncoder().encode(
            Cache(weather: w, place: place, at: .now, lat: coord.latitude, lon: coord.longitude)) {
            UserDefaults.standard.set(data, forKey: Self.cacheKey)
        }
    }

    /// Weather right now at any point (place detail screens): WeatherKit, then Open-Meteo.
    static func now(at c: Coord) async -> LiveWeather? {
        if let w = await fetchWeatherKit(lat: c.lat, lon: c.lon) { return w }
        return await fetchOpenMeteo(lat: c.lat, lon: c.lon)
    }

    private static func fetchWeatherKit(lat: Double, lon: Double) async -> LiveWeather? {
        do {
            let (now, today) = try await WeatherKit.WeatherService.shared.weather(
                for: CLLocation(latitude: lat, longitude: lon), including: .current, .daily)
            let day = today.forecast.first
            return LiveWeather(temperature: now.temperature.converted(to: .celsius).value,
                               code: Self.wmoCode(now.condition),
                               isDay: now.isDaylight,
                               feelsLike: now.apparentTemperature.converted(to: .celsius).value,
                               windKmh: now.wind.speed.converted(to: .kilometersPerHour).value,
                               rainChance: day.map { Int(($0.precipitationChance * 100).rounded()) },
                               high: day?.highTemperature.converted(to: .celsius).value,
                               low: day?.lowTemperature.converted(to: .celsius).value)
        } catch {
            #if DEBUG
            print("[weather] WeatherKit failed, using Open-Meteo: \(error)")
            #endif
            return nil
        }
    }

    /// Open-Meteo (free, no key) — used only when WeatherKit fails.
    private static func fetchOpenMeteo(lat: Double, lon: Double) async -> LiveWeather? {
        var comps = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        comps.queryItems = [
            .init(name: "latitude", value: String(lat)),
            .init(name: "longitude", value: String(lon)),
            .init(name: "current", value: "temperature_2m,weather_code,is_day,apparent_temperature,wind_speed_10m"),
            .init(name: "daily", value: "temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            .init(name: "forecast_days", value: "1"),
            .init(name: "timezone", value: "auto"),
        ]
        guard let url = comps.url,
              let (data, resp) = try? await URLSession.shared.data(from: url),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let d = try? JSONDecoder().decode(OpenMeteo.self, from: data) else { return nil }
        return LiveWeather(temperature: d.current.temperature_2m, code: d.current.weather_code,
                           isDay: d.current.is_day == 1, feelsLike: d.current.apparent_temperature,
                           windKmh: d.current.wind_speed_10m,
                           rainChance: d.daily?.precipitation_probability_max?.first.flatMap { $0 },
                           high: d.daily?.temperature_2m_max?.first.flatMap { $0 },
                           low: d.daily?.temperature_2m_min?.first.flatMap { $0 })
    }

    private struct OpenMeteo: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double; let weather_code: Int; let is_day: Int
            let apparent_temperature: Double?; let wind_speed_10m: Double?
        }
        struct Daily: Decodable {
            let temperature_2m_max: [Double?]?; let temperature_2m_min: [Double?]?
            let precipitation_probability_max: [Int?]?
        }
        let current: Current; let daily: Daily?
    }

    /// Apple Weather mark (dark) and the legal/data-sources page, shown under the weather card as Apple requires.
    private(set) var attribution: (mark: URL, legal: URL)?

    /// WeatherKit condition → the WMO-style code LiveWeather already understands (so the card and cache stay the same).
    static func wmoCode(_ c: WeatherCondition) -> Int {
        switch c {
        case .clear, .hot: return 0
        case .mostlyClear, .breezy, .windy: return 1
        case .partlyCloudy: return 2
        case .mostlyCloudy, .cloudy, .blowingDust: return 3
        case .foggy, .haze, .smoky: return 45
        case .drizzle, .freezingDrizzle: return 51
        case .rain, .sunShowers, .freezingRain, .sleet, .wintryMix, .hail: return 61
        case .heavyRain: return 65
        case .snow, .flurries, .sunFlurries, .heavySnow, .blowingSnow, .blizzard, .frigid: return 71
        case .isolatedThunderstorms, .scatteredThunderstorms, .thunderstorms, .strongStorms, .tropicalStorm, .hurricane: return 95
        @unknown default: return 3
        }
    }
}
