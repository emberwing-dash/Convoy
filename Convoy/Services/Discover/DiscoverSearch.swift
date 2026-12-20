import Foundation

/// Ranked search over Convoy's own routes and places: every typed word must match, and a name that starts with
/// the query beats a word inside it, which beats a match only in the region or category. Fame and nearness break ties.
extension DiscoverStore {
    struct SearchHits {
        var routes: [DiscoverRoute] = []
        var places: [DiscoverPlace] = []
        var isEmpty: Bool { routes.isEmpty && places.isEmpty }
    }

    func rankedSearch(_ text: String, routeLimit: Int = 8, placeLimit: Int = 40) -> SearchHits {
        let q = Self.fold(text)
        let words = q.split(separator: " ").map(String.init)
        guard !words.isEmpty else { return SearchHits() }

        func score(name: String, extra: String) -> Double? {
            let n = Self.fold(name), all = n + " " + Self.fold(extra)
            guard words.allSatisfy({ all.contains($0) }) else { return nil }
            if n == q { return 100 }
            if n.hasPrefix(q) { return 80 }
            let nameWords = n.split(separator: " ")
            if words.allSatisfy({ w in nameWords.contains { $0.hasPrefix(w) } }) { return 60 }
            if words.allSatisfy({ n.contains($0) }) { return 40 }
            return 15   // matched via region / category / tags only
        }

        let here = origin?.coord
        func near(_ c: Coord) -> Double {
            guard let here else { return 0 }
            return max(0, 10 - c.distanceKm(to: here) / 100)   // up to +10 within ~1,000 km
        }

        let rs = routes.compactMap { r -> (DiscoverRoute, Double)? in
            guard let s = score(name: r.title, extra: ([r.fromTo, r.region ?? ""] + r.tags + r.stops.map(\.name)).joined(separator: " ")) else { return nil }
            return (r, s + near(r.start.coord) + (r.popularity ?? 0) * 5)
        }
        .sorted { $0.1 > $1.1 }.prefix(routeLimit).map(\.0)

        let ps = places.compactMap { p -> (DiscoverPlace, Double)? in
            guard !p.category.isService, let s = score(name: p.name, extra: "\(p.region) \(p.category.label)") else { return nil }
            return (p, s + near(p.coord) + min(p.fame ?? 0, 1) * 12 + (p.photos.isEmpty ? 0 : 3))
        }
        .sorted { $0.1 > $1.1 }.prefix(placeLimit).map(\.0)

        return SearchHits(routes: Array(rs), places: Array(ps))
    }

    /// Catalogue places nearest a point (for a place picked from map suggestions).
    func placesNear(_ c: Coord, limit: Int = 10, withinKm: Double = 60) -> [(place: DiscoverPlace, km: Double)] {
        let pad = withinKm / 100
        var out: [(place: DiscoverPlace, km: Double, rank: Double)] = []
        for p in places where !p.category.isService && abs(p.coord.lat - c.lat) < pad && abs(p.coord.lon - c.lon) < pad * 1.2 {
            let km = p.coord.distanceKm(to: c)
            guard km <= withinKm else { continue }
            let fame: Double = min(p.fame ?? 0, 1)
            out.append((place: p, km: km, rank: km - fame * 8))
        }
        out.sort { $0.rank < $1.rank }
        return out.prefix(limit).map { (place: $0.place, km: $0.km) }
    }

    /// Lowercased, accents and punctuation folded, so "Neer-Mahal" finds "neer mahal".
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .map { $0.isLetter || $0.isNumber ? $0 : " " }
            .reduce(into: "") { $0.append($1) }
            .split(separator: " ").joined(separator: " ")
    }
}

/// Recent Discover searches, newest first (on device only).
enum RecentSearches {
    private static let key = "discover.recentSearches"
    static var all: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }
    static func add(_ q: String) {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return }
        var list = all.filter { $0.caseInsensitiveCompare(t) != .orderedSame }
        list.insert(t, at: 0)
        UserDefaults.standard.set(Array(list.prefix(8)), forKey: key)
    }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}
