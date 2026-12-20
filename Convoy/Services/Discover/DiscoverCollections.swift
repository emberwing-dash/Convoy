// DiscoverCollections.swift — the four Discover collections (Popular, Scenic, Weekend, Adventure):
// what each lists for "Near you" or a region, and the route facts their cards and filters use.
// Every value here is derived from the catalogue and the curated road lines; nothing is invented.
// Difficulty is a Convoy estimate from the route's own facts (off-road sections, high passes, highest known point, length).
import SwiftUI

/// "Near you" or one riding region.
enum CollectionScope: Hashable {
    case near, region(ExploreRegion)
    var region: ExploreRegion? { if case .region(let r) = self { return r }; return nil }
    static var all: [CollectionScope] { [.near] + ExploreRegion.allCases.map { .region($0) } }
    var title: String { region?.title ?? "Near you" }
    var symbol: String { region?.symbol ?? "location.fill" }
    var tint: Color { region?.tint ?? Hue.ember }
}

enum RouteDifficulty: Int, CaseIterable, Identifiable, Comparable {
    case easy, medium, hard, expert
    var id: Int { rawValue }
    var title: String { ["Easy", "Medium", "Hard", "Expert"][rawValue] }
    var tint: Color { [Hue.sage, Hue.honey, Hue.ember, Hue.lavender][rawValue] }
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

/// What a route card and the Adventure filters know about one route.
struct RouteFacts {
    var difficulty: RouteDifficulty
    var highestMetres: Int?
    var permit: Bool
    var offRoad: Bool
    var highPass: Bool
    /// Riding days at about six hours in the saddle a day.
    var days: Int
    /// Open this month by its documented season; routes without a season note are open year-round.
    var openNow: Bool
    /// Sum of the best-known catalogue place near each stop: how famous the stops are.
    var fame: Double
}

/// Adventure filters. Only filters backed by data are offered (no fuel-gap or water-crossing data exists).
struct AdventureFilter: Equatable {
    enum Surface: String, CaseIterable { case any = "Any", paved = "Mostly paved", offRoad = "Off-road sections" }
    enum Altitude: String, CaseIterable { case any = "Any", low = "<1000 m", mid = "1000–2000 m", high = "2000–3500 m", extreme = "3500 m+" }
    enum Duration: String, CaseIterable { case any = "Any", h4 = "≤4h", h8 = "≤8h", h24 = "≤24h", multi = "Multi-day" }
    var surface = Surface.any
    var difficulty: RouteDifficulty? = nil
    var altitude = Altitude.any
    var duration = Duration.any
    var permitOnly = false
    var openNow = false
    var region: ExploreRegion? = nil

    var activeCount: Int {
        [surface != .any, difficulty != nil, altitude != .any, duration != .any, permitOnly, openNow, region != nil].filter { $0 }.count
    }

    func matches(_ r: DiscoverRoute, _ f: RouteFacts) -> Bool {
        if surface == .offRoad, !f.offRoad { return false }
        if surface == .paved, f.offRoad { return false }
        if let difficulty, f.difficulty != difficulty { return false }
        if altitude != .any {
            guard let m = f.highestMetres else { return altitude == .low }
            switch altitude {
            case .low: if m >= 1000 { return false }
            case .mid: if !(1000..<2000).contains(m) { return false }
            case .high: if !(2000..<3500).contains(m) { return false }
            case .extreme: if m < 3500 { return false }
            case .any: break
            }
        }
        let h = (r.estimate?.durationS ?? 0) / 3600
        switch duration {
        case .h4: if h > 4 { return false }
        case .h8: if h > 8 { return false }
        case .h24: if h > 24 { return false }
        case .multi: if f.days < 2 { return false }
        case .any: break
        }
        if permitOnly, !f.permit { return false }
        if openNow, !f.openNow { return false }
        if let region, ExploreRegion.of(r) != region { return false }
        return true
    }
}

/// A collection list plus an honest note when coverage near the rider is thin.
struct CollectionList<T> {
    var items: [T]
    var note: String?
}

@MainActor
/// Places bucketed into 0.1° cells, so "what's near this point" checks a few cells instead of
/// scanning all ~13k catalogue places. Rebuilt only when the catalogue changes.
struct PlaceGrid {
    private var cells: [Int: [DiscoverPlace]] = [:]
    private static func key(_ lat: Double, _ lon: Double) -> Int { Int((lat * 10).rounded(.down)) * 10_000 + Int((lon * 10).rounded(.down)) }

    init(_ places: [DiscoverPlace]) {
        for p in places { cells[Self.key(p.coord.lat, p.coord.lon), default: []].append(p) }
    }

    /// Places within `deg` degrees (lat and lon) of `c`.
    func near(_ c: Coord, deg: Double) -> [DiscoverPlace] {
        let r = Int((deg * 10).rounded(.up))
        let la = Int((c.lat * 10).rounded(.down)), lo = Int((c.lon * 10).rounded(.down))
        var out: [DiscoverPlace] = []
        for i in (la - r)...(la + r) { for j in (lo - r)...(lo + r) {
            if let ps = cells[i * 10_000 + j] {
                out += ps.filter { abs($0.coord.lat - c.lat) < deg && abs($0.coord.lon - c.lon) < deg }
            }
        } }
        return out
    }

    private static var cached: (stamp: String, grid: PlaceGrid)?
    static func shared(for places: [DiscoverPlace]) -> PlaceGrid {
        let stamp = "\(places.count)|\(places.first?.id ?? "")|\(places.last?.id ?? "")"
        if let c = cached, c.stamp == stamp { return c.grid }
        let g = PlaceGrid(places); cached = (stamp, g); return g
    }
}

enum RouteFactsCache {
    static var facts: [String: RouteFacts] = [:]
}

extension DiscoverStore {
    // MARK: Route facts

    func facts(_ r: DiscoverRoute) -> RouteFacts {
        if let hit = RouteFactsCache.facts[r.id] { return hit }
        let tags = Set(r.tags.map { $0.lowercased() })
        let highest = highestPoint(on: r)?.metres
        let offRoad = tags.contains("off-road"), highPass = tags.contains("high pass")
        let grid = PlaceGrid.shared(for: places)
        let ilp = ([r.start, r.end] + r.stops).contains { s in
            let near = grid.near(s.coord, deg: 0.15)
            return RegionRules.permit(state: near.min { $0.coord.distanceKm(to: s.coord) < $1.coord.distanceKm(to: s.coord) }?.state) != nil
        }
        let hours = (r.estimate?.durationS ?? 0) / 3600
        var score = 0
        if offRoad { score += 2 }
        if highPass { score += 1 }
        if let h = highest { score += h >= 4500 ? 3 : h >= 3500 ? 2 : h >= 2000 ? 1 : 0 }
        if hours > 8 { score += 1 }
        if (r.estimate?.distanceM ?? 0) > 600_000 { score += 1 }
        let difficulty: RouteDifficulty = score >= 5 ? .expert : score >= 3 ? .hard : score >= 1 ? .medium : .easy
        let month = Calendar.current.component(.month, from: .now) - 1
        let open = SeasonWindow.open(r.season).map { $0.contains(month) } ?? true
        let f = RouteFacts(difficulty: difficulty, highestMetres: highest, permit: tags.contains("permit") || ilp,
                           offRoad: offRoad, highPass: highPass, days: max(1, Int((hours / 6).rounded(.up))),
                           openNow: open, fame: stopFame(r))
        RouteFactsCache.facts[r.id] = f
        return f
    }

    /// Best-known place within 10 km of each stop, summed.
    private func stopFame(_ r: DiscoverRoute) -> Double {
        let grid = PlaceGrid.shared(for: places)
        return ([r.start, r.end] + r.stops).reduce(0) { sum, s in
            let near = grid.near(s.coord, deg: 0.1).lazy.filter { !$0.category.isService }
            return sum + (near.map { $0.fame ?? 0 }.max() ?? 0)
        }
    }

    /// Showcase list is rebuilt only when the catalogue changes, not on every screen redraw.
    @MainActor private enum ShowcaseCache { static var value: (stamp: String, places: [DiscoverPlace])? }

    private var drawnRoutes: [DiscoverRoute] { routes.filter(\.hasGeometry) }

    private func startKm(_ r: DiscoverRoute) -> Double? { origin.map { r.start.coord.distanceKm(to: $0.coord) } }

    /// Interesting, named, non-service places (no duplicates by name).
    private var showcasePlaces: [DiscoverPlace] {
        let stamp = "\(places.count)|\(places.first?.id ?? "")|\(places.last?.id ?? "")"
        if let hit = ShowcaseCache.value, hit.stamp == stamp { return hit.places }
        let out = Self.withoutNameDuplicates(places.filter { !$0.isClosed && !$0.category.isService && $0.hasRealName })
        ShowcaseCache.value = (stamp, out)
        return out
    }

    // MARK: Popular — ranked by how famous the places are

    func popularRoutes(_ scope: CollectionScope) -> CollectionList<DiscoverRoute> {
        let byFame: (DiscoverRoute, DiscoverRoute) -> Bool = { self.facts($0).fame > self.facts($1).fame }
        if let region = scope.region {
            return .init(items: drawnRoutes.filter { ExploreRegion.of($0) == region }.sorted(by: byFame), note: nil)
        }
        guard origin != nil else { return .init(items: drawnRoutes.sorted(by: byFame), note: "Choose a start to see routes near you. Showing all of India.") }
        for km in [500.0, 1000, 1600] {
            let near = drawnRoutes.filter { (startKm($0) ?? .infinity) <= km }
            if near.count >= 6 || km == 1600 {
                return .init(items: near.sorted(by: byFame),
                             note: km > 500 ? "Few curated routes start within 500 km of \(originName) — showing those within \(Int(km)) km." : nil)
            }
        }
        return .init(items: [], note: nil)
    }

    func popularPlaces(_ scope: CollectionScope) -> CollectionList<DiscoverPlace> {
        let rank: (DiscoverPlace, DiscoverPlace) -> Bool = { a, b in
            (a.fame ?? 0) != (b.fame ?? 0) ? (a.fame ?? 0) > (b.fame ?? 0) : (!a.photos.isEmpty && b.photos.isEmpty)
        }
        let pool = showcasePlaces.filter { ($0.fame ?? 0) > 0 }
        if let region = scope.region { return .init(items: pool.filter { ExploreRegion.of($0) == region }.sorted(by: rank), note: nil) }
        guard let o = origin?.coord else { return .init(items: pool.sorted(by: rank), note: nil) }
        return .init(items: pool.filter { $0.coord.distanceKm(to: o) <= 500 }.sorted(by: rank), note: nil)
    }

    // MARK: Weekend — a proper ride away (80–400 km), not the places next door

    func weekendPlaces(_ scope: CollectionScope) -> CollectionList<DiscoverPlace> {
        let scenicCats = Set(ScenicKind.allCases.flatMap(\.categories))
        let pool = showcasePlaces.filter { scenicCats.contains($0.category) || ($0.fame ?? 0) > 0 }
        let photoThenFame: (DiscoverPlace, DiscoverPlace) -> Bool = { a, b in
            a.photos.isEmpty != b.photos.isEmpty ? !a.photos.isEmpty : (a.fame ?? 0) > (b.fame ?? 0)
        }
        if let region = scope.region { return .init(items: pool.filter { ExploreRegion.of($0) == region }.sorted(by: photoThenFame), note: nil) }
        guard let o = origin?.coord else { return .init(items: pool.sorted(by: photoThenFame), note: nil) }
        for (lo, hi) in [(80.0, 400.0), (50, 600)] {
            let band = pool.filter { (lo...hi).contains($0.coord.distanceKm(to: o)) }
            if band.count >= 10 || hi == 600 {
                return .init(items: band.sorted(by: photoThenFame),
                             note: hi > 400 ? "Showing places \(Int(lo))–\(Int(hi)) km from \(originName)." : nil)
            }
        }
        return .init(items: [], note: nil)
    }

    /// Two-day-sized rides: about 2–16 hours in the saddle, starting within reach.
    func weekendRoutes(_ scope: CollectionScope) -> CollectionList<DiscoverRoute> {
        let pool = drawnRoutes.filter { let h = ($0.estimate?.durationS ?? 0) / 3600; return h >= 2 && h <= 16 }
        if let region = scope.region {
            return .init(items: pool.filter { ExploreRegion.of($0) == region }.sorted { facts($0).fame > facts($1).fame }, note: nil)
        }
        guard origin != nil else { return .init(items: pool.sorted { facts($0).fame > facts($1).fame }, note: nil) }
        for km in [300.0, 600, 1200] {
            let near = pool.filter { (startKm($0) ?? .infinity) <= km }
            if near.count >= 5 || km == 1200 {
                return .init(items: near.sorted { (startKm($0) ?? 0) < (startKm($1) ?? 0) },
                             note: km > 300 ? "Few weekend rides start within 300 km — showing those within \(Int(km)) km." : nil)
            }
        }
        return .init(items: [], note: nil)
    }

    // MARK: Adventure — passes, off-road sections, permits, altitude

    func adventureRoutes(_ filter: AdventureFilter) -> [DiscoverRoute] {
        let adventurous: Set<String> = ["high pass", "off-road", "permit", "mountain", "ghat", "desert"]
        let pool = drawnRoutes.filter { r in
            let f = facts(r)
            return !adventurous.isDisjoint(with: r.tags.map { $0.lowercased() }) || (f.highestMetres ?? 0) >= 2000 || f.permit
        }
        let hits = pool.filter { filter.matches($0, facts($0)) }
        guard origin != nil else { return hits.sorted { facts($0).difficulty > facts($1).difficulty } }
        return hits.sorted { (startKm($0) ?? 0) < (startKm($1) ?? 0) }
    }

    var adventurePoolCount: Int { adventureRoutes(AdventureFilter()).count }
}
