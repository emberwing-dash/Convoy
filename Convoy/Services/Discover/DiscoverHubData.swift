// DiscoverHubData.swift — what the Discover hubs (Routes, Scenic Places, Nearby Essentials, Surprise Me) list.
// Every grouping below is a rule over real catalogue fields: curated route distance/tags/region, place category,
// straight-line distance from the rider's start. Nothing is invented to fill a screen.
import SwiftUI

/// Dedicated Discover screens pushed from the landing page.
enum DiscoverHub: Hashable {
    case routes, routeShelf(RouteShelf), routeRegion(ExploreRegion)
    case scenic, scenicKind(ScenicKind), scenicRegion(ExploreRegion)
    case essentials, essentialGroup(EssentialGroup)
    case popular, weekend, adventure
}

// MARK: - Route collections

enum RouteShelf: String, CaseIterable, Identifiable, Hashable {
    case short, weekend, long, highPass, mountains, coastal, forestGhat, heritage
    var id: String { rawValue }

    var title: String {
        switch self {
        case .short: "Short rides"
        case .weekend: "Weekend rides"
        case .long: "Long-distance rides"
        case .highPass: "High passes"
        case .mountains: "Mountain roads"
        case .coastal: "Coast & beaches"
        case .forestGhat: "Forests, ghats & tea"
        case .heritage: "Heritage & desert"
        }
    }
    var subtitle: String {
        switch self {
        case .short: "Under 150 km · an easy day"
        case .weekend: "150–450 km · one or two days"
        case .long: "Over 400 km · plan your stops"
        case .highPass: "Roads over the Himalayan passes"
        case .mountains: "Hills and mountain highways"
        case .coastal: "Sea air and shoreline roads"
        case .forestGhat: "Hairpins, rainforest and plantations"
        case .heritage: "Forts, monasteries and dunes"
        }
    }
    var symbol: String {
        switch self {
        case .short: "timer"
        case .weekend: "calendar"
        case .long: "road.lanes"
        case .highPass: "mountain.2.fill"
        case .mountains: "mountain.2"
        case .coastal: "water.waves"
        case .forestGhat: "tree.fill"
        case .heritage: "building.columns.fill"
        }
    }
    var tint: Color {
        switch self {
        case .short: Hue.sage
        case .weekend: Hue.honey
        case .long: Hue.periwinkle
        case .highPass: Hue.sky
        case .mountains: Hue.teal
        case .coastal: Hue.sky
        case .forestGhat: Hue.sage
        case .heritage: Hue.ember
        }
    }

    /// Rule over the route's own road distance and tags.
    func matches(_ r: DiscoverRoute) -> Bool {
        let km = (r.estimate?.distanceM ?? 0) / 1000
        let tags = Set(r.tags.map { $0.lowercased() })
        switch self {
        case .short: return km > 0 && km <= 150
        case .weekend: return km > 150 && km <= 450
        case .long: return km > 400
        case .highPass: return tags.contains("high pass")
        case .mountains: return !tags.isDisjoint(with: ["mountain", "hills", "high pass"])
        case .coastal: return !tags.isDisjoint(with: ["coastal", "beach"])
        case .forestGhat: return !tags.isDisjoint(with: ["forest", "ghat", "rainforest", "hairpins", "tea garden", "coffee", "waterfalls"])
        case .heritage: return !tags.isDisjoint(with: ["heritage", "desert", "monastery", "pilgrimage"])
        }
    }
}

// MARK: - Scenic categories

enum ScenicKind: String, CaseIterable, Identifiable, Hashable {
    case waterfalls, lakes, viewpoints, beaches, passes, peaks, hillStations, wild, valleys, forts, temples, attractions
    var id: String { rawValue }

    var categories: Set<PlaceCategory> {
        switch self {
        case .waterfalls: [.waterfall]
        case .lakes: [.lake, .waterfront]
        case .viewpoints: [.viewpoint]
        case .beaches: [.beach]
        case .passes: [.mountainPass]
        case .peaks: [.peak]
        case .hillStations: [.hillStation, .hillRoad]
        case .wild: [.forest, .nationalPark]
        case .valleys: [.valley]
        case .forts: [.fort, .historical]
        case .temples: [.temple]
        case .attractions: [.attraction]
        }
    }
    var title: String {
        switch self {
        case .waterfalls: "Waterfalls"
        case .lakes: "Lakes"
        case .viewpoints: "Viewpoints"
        case .beaches: "Beaches"
        case .passes: "Mountain passes"
        case .peaks: "Peaks"
        case .hillStations: "Hill stations"
        case .wild: "Forests & parks"
        case .valleys: "Valleys"
        case .forts: "Forts & heritage"
        case .temples: "Temples & shrines"
        case .attractions: "Tourist spots"
        }
    }
    var symbol: String {
        switch self {
        case .waterfalls: "drop.fill"
        case .lakes: "water.waves"
        case .viewpoints: "binoculars.fill"
        case .beaches: "beach.umbrella.fill"
        case .passes: "mountain.2.fill"
        case .peaks: "triangle.fill"
        case .hillStations: "cloud.sun.fill"
        case .wild: "tree.fill"
        case .valleys: "leaf.fill"
        case .forts: "building.columns.fill"
        case .temples: "sparkles"
        case .attractions: "star.fill"
        }
    }
    var tint: Color {
        switch self {
        case .waterfalls, .lakes, .beaches: Hue.sky
        case .viewpoints, .hillStations: Hue.honey
        case .passes, .peaks: Hue.periwinkle
        case .wild, .valleys: Hue.sage
        case .forts, .temples: Hue.ember
        case .attractions: Hue.rose
        }
    }
    static func of(_ c: PlaceCategory) -> ScenicKind? { allCases.first { $0.categories.contains(c) } }
}

// MARK: - Rider essentials (OSM services)

enum EssentialGroup: String, CaseIterable, Identifiable, Hashable {
    case fuel, ev, food, repair, health, stays, parking, cash, police, toilets
    var id: String { rawValue }

    var categories: [PlaceCategory] {
        switch self {
        case .fuel: [.fuel]
        case .ev: [.charging]
        case .food: [.dhaba, .restaurant, .cafe]
        case .repair: [.service, .motoShop]
        case .health: [.hospital, .pharmacy]
        case .stays: [.hotel]
        case .parking: [.parking]
        case .cash: [.atm]
        case .police: [.police]
        case .toilets: [.toilet]
        }
    }
    var title: String {
        switch self {
        case .fuel: "Petrol & diesel"
        case .ev: "EV charging"
        case .food: "Food & dhabas"
        case .repair: "Bike repair"
        case .health: "Hospitals & pharmacies"
        case .stays: "Hotels & stays"
        case .parking: "Parking"
        case .cash: "ATMs"
        case .police: "Police"
        case .toilets: "Toilets"
        }
    }
    var symbol: String {
        switch self {
        case .fuel: "fuelpump.fill"
        case .ev: "bolt.car.fill"
        case .food: "fork.knife"
        case .repair: "wrench.and.screwdriver.fill"
        case .health: "cross.case.fill"
        case .stays: "bed.double.fill"
        case .parking: "parkingsign"
        case .cash: "indianrupeesign"
        case .police: "shield.lefthalf.filled"
        case .toilets: "toilet.fill"
        }
    }
    var tint: Color {
        switch self {
        case .fuel: Hue.ember
        case .ev: Hue.sage
        case .food: Hue.honey
        case .repair: Hue.periwinkle
        case .health: Hue.rose
        case .stays: Hue.lavender
        case .parking: Hue.sky
        case .cash: Hue.teal
        case .police: Hue.periwinkle
        case .toilets: Hue.sky
        }
    }
    /// The four shown first on the Essentials screen.
    static let primary: [EssentialGroup] = [.fuel, .food, .repair, .health]
}

/// Nearby services for one point, loaded from the OSM services backend (NearbyServicesRepository).
@Observable
final class EssentialsModel {
    enum State: Equatable { case idle, loading, loaded, unavailable, noStart }
    private(set) var state: State = .idle
    private(set) var results: [NearbyServicesRepository.Result] = []
    private(set) var radiusKm: Double = 0
    private var loadedFor: Coord?

    func load(around center: Coord?, groups: [EssentialGroup] = EssentialGroup.allCases, perCategory: Int = 25, minimum: Int = 8) async {
        guard let center else { state = .noStart; return }
        if loadedFor == center, state == .loaded { return }
        state = .loading
        switch await NearbyServicesRepository.shared.lookup(center: center, categories: groups.flatMap(\.categories),
                                                             minimum: minimum, perCategory: perCategory) {
        case .unavailable: results = []; state = .unavailable
        case .cancelled: if state == .loading { state = .idle }   // a newer lookup (or none) takes over
        case .found(let r, let radius): results = r; radiusKm = radius; state = .loaded; loadedFor = center
        }
    }

    func items(_ g: EssentialGroup) -> [NearbyServicesRepository.Result] {
        results.filter { g.categories.contains($0.place.category) }
    }
}

// MARK: - Store helpers used by the hubs

extension DiscoverStore {
    /// Straight-line km from the rider's start.
    func km(to c: Coord) -> Double? { origin.map { c.distanceKm(to: $0.coord) } }

    /// Curated routes with a road line, split by how far their start is from the rider.
    /// near ≤ 150 km · reach ≤ 500 km · elsewhere = everything else (never shown as "near").
    func routeBands() -> (near: [DiscoverRoute], reach: [DiscoverRoute], elsewhere: [DiscoverRoute]) {
        let pool = routes.filter(\.hasGeometry)
        guard let o = origin?.coord else { return ([], [], pool.sorted { $0.title < $1.title }) }
        let sorted = pool.map { ($0, $0.start.coord.distanceKm(to: o)) }.sorted { $0.1 < $1.1 }
        return (sorted.filter { $0.1 <= 150 }.map(\.0),
                sorted.filter { $0.1 > 150 && $0.1 <= 500 }.map(\.0),
                sorted.filter { $0.1 > 500 }.map(\.0))
    }

    /// Routes in a collection: those starting within 500 km first (nearest first), then the rest of India.
    func routes(in shelf: RouteShelf) -> (near: [DiscoverRoute], elsewhere: [DiscoverRoute]) {
        let pool = routes.filter { $0.hasGeometry && shelf.matches($0) }
        guard let o = origin?.coord else { return ([], pool.sorted { ($0.estimate?.distanceM ?? 0) < ($1.estimate?.distanceM ?? 0) }) }
        let sorted = pool.sorted { $0.start.coord.distanceKm(to: o) < $1.start.coord.distanceKm(to: o) }
        return (sorted.filter { $0.start.coord.distanceKm(to: o) <= 500 }, sorted.filter { $0.start.coord.distanceKm(to: o) > 500 })
    }

    /// Scenic (non-service) places of the given categories, nearest first within a widening radius,
    /// photos first inside each 10 km band. Without a start: best known first.
    func scenicPlaces(_ cats: Set<PlaceCategory>, region: ExploreRegion? = nil, minimum: Int = 20) -> (items: [DiscoverPlace], radiusKm: Double?) {
        let pool = Self.withoutNameDuplicates(places.filter { !$0.isClosed && !$0.category.isService && $0.hasRealName && (cats.isEmpty || cats.contains($0.category))
            && (region == nil || ExploreRegion.of($0) == region) })
        guard region == nil, let o = origin?.coord else {
            return (pool.sorted { a, b in
                if a.photos.isEmpty != b.photos.isEmpty { return !a.photos.isEmpty }
                return (a.fame ?? 0) != (b.fame ?? 0) ? (a.fame ?? 0) > (b.fame ?? 0) : a.name < b.name
            }, nil)
        }
        let withKm = pool.map { ($0, $0.coord.distanceKm(to: o)) }
        for r in [50.0, 100, 250, 500, 1000, 4000] {
            let near = withKm.filter { $0.1 <= r }
            if near.count >= minimum || r == 4000 {
                let items = near.sorted { a, b in
                    let (ba, bb) = (Int(a.1 / 10), Int(b.1 / 10))
                    if ba != bb { return ba < bb }
                    if a.0.photos.isEmpty != b.0.photos.isEmpty { return !a.0.photos.isEmpty }
                    return a.1 < b.1
                }.map(\.0)
                return (items, r)
            }
        }
        return ([], nil)
    }

    /// Same name within 5 km = one place on screen; the copy with a photo (then the better known one) is kept.
    static func withoutNameDuplicates(_ ps: [DiscoverPlace]) -> [DiscoverPlace] {
        let ranked = ps.sorted { a, b in
            a.photos.isEmpty != b.photos.isEmpty ? !a.photos.isEmpty : (a.fame ?? 0) > (b.fame ?? 0)
        }
        // Kept places bucketed on a ~5.5 km grid, so each place is only compared with its neighbours
        // (was every kept place, which froze the UI for seconds on the full catalogue).
        struct Cell: Hashable { let x: Int, y: Int }
        func cell(_ c: Coord) -> Cell { Cell(x: Int((c.lon / 0.05).rounded(.down)), y: Int((c.lat / 0.05).rounded(.down))) }
        var grid: [Cell: [(key: String, coord: Coord)]] = [:], out: [DiscoverPlace] = []
        out.reserveCapacity(ranked.count)
        for p in ranked {
            let key = p.name.lowercased().trimmingCharacters(in: .whitespaces)
            let c = cell(p.coord)
            var dup = false
            search: for dx in -1...1 { for dy in -1...1 {
                for k in grid[Cell(x: c.x + dx, y: c.y + dy)] ?? [] {
                    let d = k.coord.distanceKm(to: p.coord)
                    if k.key == key && d < 5 { dup = true; break search }
                    // "Ujjayanta Palace" and "Ujjayanta Palace Museum" 300 m apart are one place on screen.
                    if d < 2, key.count >= 6, k.key.count >= 6, k.key.contains(key) || key.contains(k.key) { dup = true; break search }
                }
            } }
            if dup { continue }
            grid[c, default: []].append((key, p.coord)); out.append(p)
        }
        return out
    }

    /// How many scenic places of a kind lie within `km` of the rider (nil without a start).
    func count(_ kind: ScenicKind, withinKm km: Double = 150) -> Int? {
        guard let o = origin?.coord else { return nil }
        return places.filter { kind.categories.contains($0.category) && !$0.isClosed && $0.coord.distanceKm(to: o) <= km }.count
    }

    /// Highest catalogue elevation among named passes/peaks within 2 km of the route line ("Elevation" fact only).
    func highestPoint(on r: DiscoverRoute) -> (place: DiscoverPlace, metres: Int)? {
        guard r.hasGeometry else { return nil }
        let km = 2.0, pad = km / 100, line = r.geometry
        let lats = line.map(\.lat), lons = line.map(\.lon)
        let (minLat, maxLat, minLon, maxLon) = (lats.min()! - pad, lats.max()! + pad, lons.min()! - pad, lons.max()! + pad)
        var best: (place: DiscoverPlace, metres: Int)?
        for p in places where p.category == .mountainPass || p.category == .peak {
            guard let m = p.elevationMetres, m > (best?.metres ?? .min),
                  (minLat...maxLat).contains(p.coord.lat), (minLon...maxLon).contains(p.coord.lon) else { continue }
            if line.contains(where: { abs($0.lat - p.coord.lat) < pad && abs($0.lon - p.coord.lon) < pad * 1.5 && $0.distanceKm(to: p.coord) <= km }) {
                best = (p, m)
            }
        }
        return best
    }

    /// Other curated routes in the same region, or starting nearest to this one.
    func similarRoutes(to r: DiscoverRoute, limit: Int = 6) -> [DiscoverRoute] {
        routes.filter { $0.id != r.id && $0.hasGeometry }
            .sorted { a, b in
                let (sa, sb) = (a.region == r.region, b.region == r.region)
                return sa != sb ? sa : a.start.coord.distanceKm(to: r.start.coord) < b.start.coord.distanceKm(to: r.start.coord)
            }
            .prefix(limit).map { $0 }
    }

    /// Same kind of place, closest to this one (excluding itself and same-name duplicates).
    func similarPlaces(to p: DiscoverPlace, limit: Int = 8) -> [DiscoverPlace] {
        let kind = ScenicKind.of(p.category)
        return places.filter { abs($0.coord.lat - p.coord.lat) < 2.8 && abs($0.coord.lon - p.coord.lon) < 3.2 && $0.id != p.id && $0.name != p.name && !$0.category.isService && ScenicKind.of($0.category) == kind && !$0.photos.isEmpty }
            .map { ($0, $0.coord.distanceKm(to: p.coord)) }
            .filter { $0.1 > 0.5 && $0.1 <= 300 }
            .sorted { $0.1 < $1.1 }
            .prefix(limit).map(\.0)
    }
}

extension DiscoverPlace {
    /// False for OSM labels that are land-record numbers rather than place names ("Plot 2160", "Survey No 12").
    var hasRealName: Bool {
        let letters = name.filter(\.isLetter).count
        return letters >= 3 && name.range(of: #"^(Plot|Survey|Khasra|Dag|Sy\.?|S\.? ?No)\b"#, options: [.regularExpression, .caseInsensitive]) == nil
    }

    /// "Elevation" fact as metres, when the catalogue has one.
    var elevationMetres: Int? {
        facts.first { $0.label == "Elevation" }.flatMap { Int($0.value.filter(\.isNumber)) }
    }
    var district: String? { let p = region.components(separatedBy: ", "); return p.count > 1 ? p[0] : nil }
    var state: String? { region.components(separatedBy: ", ").last }
}

/// Region-level rules a rider must know, only where they are a fixed state rule.
enum RegionRules {
    /// Inner Line Permit states (Bengal Eastern Frontier Regulation, 1873) for Indian visitors.
    static let ilpStates: Set<String> = ["Arunachal Pradesh", "Nagaland", "Mizoram", "Manipur"]
    static func permit(state: String?) -> String? {
        guard let state, ilpStates.contains(state) else { return nil }
        return "Inner Line Permit"
    }
}

/// Month window parsed from a route's season note ("Usually open Jun–Oct"). nil when the note has no months.
enum SeasonWindow {
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static func open(_ note: String?) -> ClosedRange<Int>? {
        guard let note else { return nil }
        let found = months.enumerated().filter { note.contains($0.element) }.map(\.offset)
        guard found.count == 2 else { return nil }
        return found[0]...found[1]
    }
}
