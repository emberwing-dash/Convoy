// PlaceInfo.swift — real, sourced detail for a Discover place (bundled discover_place_info.json).
// Built by scripts/discover/enrich_places.py + build_place_info.py. Nothing here is generated text:
//   elevation  terrain models: Copernicus GLO-90 (Open-Meteo) or SRTM 90 m (OpenTopoData)
//   climate    NASA POWER long-term monthly mean temperature and rainfall (~0.5° grid)
//   wiki       English Wikipedia lead / History (CC BY-SA 4.0), with a link back
//   access     nearest airport (OurAirports), railway station and town (OpenStreetMap), straight line
import Foundation

nonisolated struct PlaceInfo: Sendable {
    struct Wiki: Codable, Sendable { var t: String; var u: String?; var l: String; var h: String? }
    struct Spot: Codable, Sendable { var name: String; var km: Double; var iata: String? }
    struct Access: Codable, Sendable { var airport: Spot?; var station: Spot?; var town: Spot? }
    struct Climate: Codable, Sendable { var t: [Double]; var rain: [Double] }   // monthly mean °C, monthly rain mm

    var elevation: Int?
    var wiki: Wiki?
    var access: Access?
    var climate: Climate?
}

/// Loads the bundled file once, off the main thread.
actor PlaceInfoStore {
    static let shared = PlaceInfoStore()

    private struct Entry: Codable { var e: Int?; var w: PlaceInfo.Wiki?; var a: PlaceInfo.Access? }
    private struct File: Codable {
        var climate: [String: PlaceInfo.Climate]
        var places: [String: Entry]
    }
    private var file: File?
    private var loading: Task<File?, Never>?

    func info(for p: DiscoverPlace) async -> PlaceInfo {
        let f = await load()
        let e = f?.places[p.id]
        let key = "\((p.coord.lat * 2).rounded() / 2),\((p.coord.lon * 2).rounded() / 2)"
        return PlaceInfo(elevation: e?.e, wiki: e?.w, access: e?.a, climate: f?.climate[key])
    }

    /// Long-term climate for the 0.5° cell around any point (routes use their midpoint).
    func climate(at c: Coord) async -> PlaceInfo.Climate? {
        let f = await load()
        return f?.climate["\((c.lat * 2).rounded() / 2),\((c.lon * 2).rounded() / 2)"]
    }

    /// Wikipedia lead for each place id that has one.
    func wiki(for ids: [String]) async -> [String: PlaceInfo.Wiki] {
        let f = await load()
        var out: [String: PlaceInfo.Wiki] = [:]
        for id in ids { if let w = f?.places[id]?.w { out[id] = w } }
        return out
    }

    private func load() async -> File? {
        if let file { return file }
        if loading == nil {
            loading = Task.detached(priority: .userInitiated) {
                guard let url = Bundle.main.url(forResource: "discover_place_info", withExtension: "json"),
                      let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode(File.self, from: data)
            }
        }
        file = await loading?.value
        return file
    }
}

// MARK: - When to go, from the climate averages

/// How each month rides, judged only from the long-term averages (rain and mean temperature). The rule is
/// shown to the rider, so it's simple on purpose.
nonisolated enum MonthRating: Sendable { case best, fair, avoid }

nonisolated struct MonthClimate: Sendable, Identifiable {
    let id: Int          // 0 = Jan
    let temp: Double, rainMM: Double
    var rating: MonthRating {
        if rainMM > 250 || temp > 34 || temp < -8 { return .avoid }
        if rainMM <= 90 && (12...27).contains(temp) { return .best }
        if rainMM <= 180 && (0...31).contains(temp) { return .fair }
        return .avoid
    }
    /// Why it isn't a best month, in rider words.
    var reason: String? {
        if rainMM > 180 { return "heavy rain (\(Int(rainMM)) mm)" }
        if temp > 31 { return "very hot (avg \(Int(temp.rounded()))°)" }
        if temp < 0 { return "freezing (avg \(Int(temp.rounded()))°)" }
        if rainMM > 90 { return "rainy (\(Int(rainMM)) mm)" }
        if temp > 27 { return "hot (avg \(Int(temp.rounded()))°)" }
        if temp < 12 { return "cold (avg \(Int(temp.rounded()))°)" }
        return nil
    }
}

extension PlaceInfo.Climate {
    var months: [MonthClimate] {
        (0..<12).map { MonthClimate(id: $0, temp: t[$0], rainMM: rain[$0]) }
    }

    /// "Oct – Mar" style ranges of consecutive months with the given rating (wrapping Dec→Jan).
    func ranges(_ r: MonthRating) -> [String] { runs(r).map(\.label) }

    /// Runs of consecutive months with the rating, each with its label and the months in it.
    func runs(_ r: MonthRating) -> [(label: String, months: [Int])] {
        let on = months.map { $0.rating == r }
        guard on.contains(true) else { return [] }
        if !on.contains(false) { return [("All year", Array(0..<12))] }
        var out: [(String, [Int])] = []
        let start = on.firstIndex(of: false)!     // begin after a gap so a run never splits at Dec/Jan
        var run: [Int] = []
        for i in 0...12 {
            let m = (start + i) % 12
            if i < 12 && on[m] { run.append(m); continue }
            if let a = run.first, let b = run.last {
                out.append((a == b ? SeasonWindow.months[a] : "\(SeasonWindow.months[a]) – \(SeasonWindow.months[b])", run))
            }
            run = []
        }
        return out
    }
}

// MARK: - Sun times (NOAA approximation, local device time zone)

enum SunTimes {
    /// Today's sunrise and sunset at a point. nil during polar day/night (never in India).
    static func today(at c: Coord, date: Date = .now) -> (rise: Date, set: Date)? {
        let cal = Calendar(identifier: .gregorian)
        guard let day = cal.ordinality(of: .day, in: .year, for: date) else { return nil }
        let rad = Double.pi / 180
        let g = 2 * Double.pi / 365 * Double(day - 1)
        let eq = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g) - 0.014615 * cos(2 * g) - 0.040849 * sin(2 * g))
        let decl = 0.006918 - 0.399912 * cos(g) + 0.070257 * sin(g) - 0.006758 * cos(2 * g) + 0.000907 * sin(2 * g)
                   - 0.002697 * cos(3 * g) + 0.00148 * sin(3 * g)
        let lat = c.lat * rad
        let cosH = (cos(90.833 * rad) - sin(lat) * sin(decl)) / (cos(lat) * cos(decl))
        guard (-1...1).contains(cosH) else { return nil }
        let h = acos(cosH) / rad
        let riseUTC = 720 - 4 * (c.lon + h) - eq   // minutes after UTC midnight
        let setUTC = 720 - 4 * (c.lon - h) - eq
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
        let midnight = utc.startOfDay(for: date)
        return (midnight.addingTimeInterval(riseUTC * 60), midnight.addingTimeInterval(setUTC * 60))
    }
}
