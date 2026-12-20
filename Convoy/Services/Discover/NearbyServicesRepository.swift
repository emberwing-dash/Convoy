// NearbyServicesRepository.swift
// Tier A of Convoy Discover: everyday rider SERVICES (fuel, EV, food, dhabas, repair, puncture, spare
// parts, hospitals/clinics, pharmacies, police, ATMs, parking, toilets, stays) found AROUND a location.
//
// Data path: the app asks Convoy's backend (`discover_nearby_services`, a read-only database function)
// for one point. The backend holds an India-wide services table imported from the Geofabrik
// OpenStreetMap extract (see supabase/migrations/20261215000000_discover_services.sql and
// scripts/discover/load_services.sh). Nothing nationwide is downloaded or bundled into the app, and the
// phone never calls public Overpass.
//
// Works for the rider's GPS position or any manually chosen point (e.g. a planned destination).
// Fallback-safe: on any error it returns [] and Discover keeps showing the curated catalogue.
// Used by Discover › Nearby Essentials and the place detail screen (EssentialsModel).
import Foundation
import Supabase

final class NearbyServicesRepository {
    static let shared = NearbyServicesRepository()
    private init() {}

    /// Radii tried in order until enough results come back (rural and hill areas need wider circles).
    static let radiiKm: [Double] = [5, 15, 30, 50]

    private struct Params: Encodable, Sendable {
        let p_lat: Double, p_lon: Double, p_radius_km: Double
        let p_categories: [String]?, p_per_category: Int
    }

    /// One nearby service with its road-independent straight-line distance from the search point.
    struct Result: Sendable { let place: DiscoverPlace; let distanceKm: Double }

    /// Services around `center`, nearest first. Widens the circle (5 → 15 → 30 → 50 km) until at least
    /// `minimum` results are found. Empty `categories` = every service type.
    func nearby(center: Coord, categories: [PlaceCategory] = [], minimum: Int = 8,
                perCategory: Int = 25) async -> (results: [Result], radiusKm: Double) {
        guard center.isValid else { return ([], 0) }
        let cats = (categories.isEmpty ? PlaceCategory.serviceTypes : categories).map(\.rawValue)
        var last: [Result] = []
        for r in Self.radiiKm {
            guard let found = await fetch(center: center, radiusKm: r, categories: cats, perCategory: perCategory) else {
                return (last, r)                    // network/back-end error: keep what we have
            }
            last = found
            if found.count >= minimum { return (found, r) }
        }
        return (last, Self.radiiKm.last ?? 50)
    }

    /// `cancelled`: the screen went away or restarted the lookup. Not a failure, so nothing should be shown for it.
    enum Outcome: Sendable { case found([Result], radiusKm: Double), unavailable, cancelled }

    /// Like `nearby`, but says when the services backend could not be reached at all, so the screen can say so
    /// instead of pretending there is nothing around.
    func lookup(center: Coord, categories: [PlaceCategory], minimum: Int = 8, perCategory: Int = 25) async -> Outcome {
        guard center.isValid else { return .found([], radiusKm: 0) }
        let cats = (categories.isEmpty ? PlaceCategory.serviceTypes : categories).map(\.rawValue)
        await Self.waitForRiderSession()
        var last: [Result] = []
        for r in Self.radiiKm {
            var found = await fetch(center: center, radiusKm: r, categories: cats, perCategory: perCategory)
            if found == nil, !Task.isCancelled {
                // One retry for a transient failure (session refresh, network blip) before saying "unavailable".
                try? await Task.sleep(for: .milliseconds(1200))
                found = await fetch(center: center, radiusKm: r, categories: cats, perCategory: perCategory)
            }
            if Task.isCancelled { return .cancelled }
            guard let found else {
                return last.isEmpty ? .unavailable : .found(last, radiusKm: r)
            }
            last = found
            if found.count >= minimum { return .found(found, radiusKm: r) }
        }
        return .found(last, radiusKm: Self.radiiKm.last ?? 50)
    }

    /// The services function is for signed-in riders only. Right after launch the app may still be creating or
    /// restoring the rider's session, so wait (up to ~6 s) for that existing sign-in flow rather than starting one here.
    static func waitForRiderSession() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-ServicesCSV") { return }
        #endif
        for _ in 0..<30 {
            if await SupabaseManager.shared.getOrRestoreUserId() != nil || Task.isCancelled { return }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// One request at a fixed radius. nil = the request failed (distinct from "nothing here").
    func fetch(center: Coord, radiusKm: Double, categories: [String], perCategory: Int) async -> [Result]? {
        #if DEBUG
        if let local = await LocalServicesFile.shared.query(center: center, radiusKm: radiusKm, categories: categories, perCategory: perCategory) {
            return local
        }
        #endif
        do {
            let data = try await SupabaseManager.shared.client
                .rpc("discover_nearby_services", params: Params(
                    p_lat: center.lat, p_lon: center.lon, p_radius_km: radiusKm,
                    p_categories: categories, p_per_category: perCategory))
                .execute().data
            return Self.decode(data, center: center)
        } catch {
            print("[NearbyServices] fetch failed:", error)
            return nil
        }
    }

    /// Decodes the backend's JSON array one record at a time; unreadable records are skipped.
    static func decode(_ data: Data, center: Coord) -> [Result] {
        struct Row: Decodable {
            let place: DiscoverPlace?; let distance: Double?
            private enum K: String, CodingKey { case distance_km }
            init(from d: Decoder) throws {
                place = try? DiscoverPlace(from: d)
                distance = try? d.container(keyedBy: K.self).decodeIfPresent(Double.self, forKey: .distance_km)
            }
        }
        let rows = (try? JSONDecoder().decode([Row].self, from: data)) ?? []
        return rows.compactMap { r in
            guard let p = r.place, p.coord.isValid else { return nil }
            return Result(place: p, distanceKm: r.distance ?? p.coord.distanceKm(to: center))
        }
        .sorted { $0.distanceKm < $1.distanceKm }
    }
}

#if DEBUG
/// Debug-only stand-in for the services backend while its migration is still review-only: launch with
/// `-ServicesCSV /path/to/services.csv` (the OSM extract on this Mac) and the same queries are answered from
/// that file. Release builds never contain this; nothing is bundled into the app.
actor LocalServicesFile {
    static let shared = LocalServicesFile()
    private var rows: [(id: String, cat: String, name: String, lat: Double, lon: Double, details: [String: String])]?
    private let path: String? = {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-ServicesCSV"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }()

    /// Same labels the backend function exposes as facts.
    private static let factKeys: [(String, String)] = [("opening_hours", "Hours"), ("phone", "Phone"), ("brand", "Brand"),
        ("cuisine", "Cuisine"), ("fuel:diesel", "Diesel"), ("socket:type2", "Type 2 sockets"), ("socket:ccs", "CCS sockets"),
        ("subtype", "Type"), ("local_name", "Local name")]

    func query(center: Coord, radiusKm: Double, categories: [String], perCategory: Int) -> [NearbyServicesRepository.Result]? {
        guard let path else { return nil }
        if rows == nil { rows = Self.load(path) }
        let cats = Set(categories)
        let dLat = radiusKm / 111, dLon = radiusKm / (111 * max(cos(center.lat * .pi / 180), 0.2))
        var byCat: [String: [NearbyServicesRepository.Result]] = [:]
        for r in rows ?? [] where cats.contains(r.cat) && abs(r.lat - center.lat) <= dLat && abs(r.lon - center.lon) <= dLon {
            let c = Coord(lat: r.lat, lon: r.lon), d = c.distanceKm(to: center)
            guard d <= radiusKm, let cat = PlaceCategory(rawValue: r.cat) else { continue }
            let facts = Self.factKeys.compactMap { k, l in r.details[k].map { DiscoverPlace.Fact(label: l, value: $0) } }
            let p = DiscoverPlace(id: r.id, name: r.name, region: "Nearby", category: cat, coord: c, summary: "", facts: facts,
                                  source: "osm")
            byCat[r.cat, default: []].append(.init(place: p, distanceKm: d))
        }
        return byCat.values.flatMap { $0.sorted { $0.distanceKm < $1.distanceKm }.prefix(perCategory) }.sorted { $0.distanceKm < $1.distanceKm }
    }

    private static func load(_ path: String) -> [(id: String, cat: String, name: String, lat: Double, lon: Double, details: [String: String])] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        var out: [(id: String, cat: String, name: String, lat: Double, lon: Double, details: [String: String])] = []
        for line in text.split(whereSeparator: \.isNewline).dropFirst() {
            let f = fields(String(line))
            guard f.count >= 6, let lat = Double(f[3]), let lon = Double(f[4]) else { continue }
            let det = (try? JSONSerialization.jsonObject(with: Data(f[5].utf8))) as? [String: Any] ?? [:]
            out.append((f[0], f[1], f[2], lat, lon, det.compactMapValues { $0 as? String }))
        }
        return out
    }

    /// Minimal CSV split that honours quotes and doubled quotes.
    private static func fields(_ line: String) -> [String] {
        var out: [String] = [], cur = "", quoted = false
        var it = line.makeIterator(), pending: Character? = nil
        while let ch = pending ?? it.next() {
            pending = nil
            if quoted {
                if ch == "\"" { if let n = it.next() { if n == "\"" { cur.append("\"") } else { quoted = false; pending = n } } else { quoted = false } }
                else { cur.append(ch) }
            } else if ch == "\"" { quoted = true }
            else if ch == "," { out.append(cur); cur = "" }
            else { cur.append(ch) }
        }
        out.append(cur)
        return out
    }
}
#endif
