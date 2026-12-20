// DiscoverStore.swift
import Foundation
import CoreLocation
import Network

/// State shared by every Discover screen. Screens never talk to a backend directly —
/// only to this store, which talks to a `DiscoverRepository` and a `RoutingProvider`.
@Observable
final class DiscoverStore {
    static let shared = DiscoverStore()

    enum Phase: Equatable { case idle, loading, loaded, failed, offline }

    private let repo: DiscoverRepository
    private let routing: RoutingProvider
    private let history: DiscoveryHistory
    private let defaults: UserDefaults

    private(set) var phase: Phase = .idle
    private(set) var places: [DiscoverPlace] = []
    private(set) var routes: [DiscoverRoute] = []
    private(set) var collections: [ScenicCollection] = []
    /// Two-wheeler estimates from the current origin, by place id.
    private(set) var estimates: [String: RideEstimate] = [:]
    private(set) var origin: DiscoveryOrigin?
    private(set) var recentOrigins: [DiscoveryOrigin]
    private(set) var locating = false
    /// Network reachability (path monitor). Discover keeps working from its cache when false.
    private(set) var isOnline = true
    /// Set when the catalogue on screen came from the on-phone cache rather than a fresh load.
    private(set) var cachedAt: Date?
    /// Set when places were loaded from the on-device catalogue while offline (no ride times yet).
    private(set) var loadedOffline = false
    private let monitor = NWPathMonitor()
    private let cacheFile: URL
    /// Places collected with "Add to trip", in riding order.
    var trip: [DiscoverPlace] = [] { didSet { persistTrip() } }

    init(repo: DiscoverRepository? = nil, routing: RoutingProvider? = nil,
         history: DiscoveryHistory = .shared, defaults: UserDefaults = .standard,
         cacheFile: URL = URL.cachesDirectory.appending(path: "discover-catalogue.json")) {
        let defaultRepo = SupabaseDiscoverRepository()
        self.repo = repo ?? defaultRepo
        #if DEBUG
        self.routing = routing ?? MockRoutingProvider()
        #else
        let empty = EmptyDiscoverRepository()
        self.routing = routing ?? empty
        #endif
        self.history = history
        self.defaults = defaults
        self.cacheFile = cacheFile
        #if DEBUG
        if Debug.resetOrigin { defaults.removeObject(forKey: Keys.origin) }
        if let originArg = ProcessInfo.processInfo.arguments.firstIndex(of: "-DiscoverOrigin"),
           originArg + 3 < ProcessInfo.processInfo.arguments.count {
            let name = ProcessInfo.processInfo.arguments[originArg + 1]
            let lat = Double(ProcessInfo.processInfo.arguments[originArg + 2]) ?? 0
            let lon = Double(ProcessInfo.processInfo.arguments[originArg + 3]) ?? 0
            origin = DiscoveryOrigin(name: name, coord: .init(lat: lat, lon: lon), isCurrentLocation: false)
        } else {
            origin = DiscoverJSON.decode(DiscoveryOrigin.self, from: defaults.string(forKey: Keys.origin) ?? "")
        }
        #else
        origin = DiscoverJSON.decode(DiscoveryOrigin.self, from: defaults.string(forKey: Keys.origin) ?? "")
        #endif
        recentOrigins = DiscoverJSON.decode([DiscoveryOrigin].self, from: defaults.string(forKey: Keys.recents) ?? "") ?? []
        trip = DiscoverJSON.decode([DiscoverPlace].self, from: defaults.string(forKey: Keys.trip) ?? "") ?? []
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in self?.setOnline(path.status == .satisfied) }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    #if DEBUG
    /// Launch arguments for simulator testing — no system settings are changed.
    enum Debug {
        static let args = ProcessInfo.processInfo.arguments
        static let offline = args.contains("-DiscoverSimulateOffline")
        static let locationDenied = args.contains("-DiscoverSimulateLocationDenied")
        static let resetOrigin = args.contains("-DiscoverResetOrigin")
    }
    #endif

    private func setOnline(_ online: Bool) {
        var online = online
        #if DEBUG
        if Debug.offline { online = false }
        #endif
        guard online != isOnline || phase == .idle else { return }
        isOnline = online
        // Back online while showing cached or no data → refresh.
        if online, cachedAt != nil || loadedOffline || phase == .offline || phase == .failed { Task { await load() } }
    }

    #if DEBUG
    /// Tests only: pretend the network is (un)available without touching the path monitor.
    func setOnlineForTesting(_ online: Bool) { isOnline = online }
    #endif

    private enum Keys { static let origin = "discover.origin", recents = "discover.recentOrigins", trip = "discover.trip" }

    // MARK: Loading

    func loadIfNeeded() async {
        guard phase == .idle || phase == .failed else { return }
        await load()
    }

    func load() async {
        #if DEBUG
        if Debug.offline { isOnline = false }
        #endif
        phase = .loading
        guard isOnline else {
            if restoreCache() { phase = .loaded; return }
            // No cache yet (e.g. first launch offline): the catalogue ships inside the app, so show it without ride times.
            if let p = try? await repo.places(PlaceQuery(limit: 200_000)), !p.items.isEmpty {
                places = p.items
                routes = (try? await repo.routes(RouteQuery(limit: 500)))?.items ?? []
                collections = (try? await repo.collections()) ?? []
                estimates = [:]
                loadedOffline = true
                phase = .loaded
            } else {
                phase = .offline
            }
            return
        }
        do {
            // The whole catalogue (embedded 490 + bundled nationwide places): ranking and radius
            // filters below decide what each screen shows, so nothing is cut off here.
            async let p = repo.places(PlaceQuery(limit: 200_000))
            async let r = repo.routes(RouteQuery(limit: 500))
            async let c = repo.collections()
            (places, routes, collections) = try await (p.items, r.items, c)
            cachedAt = nil
            loadedOffline = false
            phase = .loaded
            await refreshEstimates()
            if origin == nil, LocationService.shared.isAuthorized, !locationDenied { await useCurrentLocation() }
        } catch {
            phase = restoreCache() ? .loaded : .failed
        }
    }

    private func refreshEstimates() async {
        guard isOnline else { return }   // keep cached estimates; the banner says they may be out of date
        guard let origin else { estimates = [:]; saveCache(); return }
        estimates = await routing.estimates(from: origin, to: places)
        saveCache()
    }

    // MARK: Offline cache (on this phone only)

    nonisolated private struct Cache: Codable {
        var savedAt: Date
        var places: [DiscoverPlace], routes: [DiscoverRoute], collections: [ScenicCollection]
        var estimates: [String: RideEstimate]
        var originName: String?
    }

    private func saveCache() {
        guard cachedAt == nil, !loadedOffline, !places.isEmpty || !routes.isEmpty else { return }
        let c = Cache(savedAt: .now, places: places, routes: routes, collections: collections, estimates: estimates, originName: origin?.name)
        let file = cacheFile
        // ~10 MB of JSON: encode and write off the main thread so the screen never stalls.
        Task.detached(priority: .utility) { Self.write(c, to: file) }
    }

    nonisolated private static func write(_ c: Cache, to file: URL) {
        try? JSONEncoder().encode(c).write(to: file, options: .atomic)
    }

    /// Loads the last good catalogue. Estimates are kept only if they were measured from the current origin.
    private func restoreCache() -> Bool {
        guard let data = try? Data(contentsOf: cacheFile), let c = try? JSONDecoder().decode(Cache.self, from: data) else { return false }
        (places, routes, collections) = (c.places, c.routes, c.collections)
        estimates = c.originName == origin?.name ? c.estimates : [:]
        cachedAt = c.savedAt
        return true
    }

    /// "You're offline. Showing places saved 2 hours ago — ride times may be out of date."
    var offlineNote: String? {
        guard let cachedAt else {
            if isOnline { return nil }
            return loadedOffline ? "You're offline. Ride times will appear when you're back online."
                                 : "You're offline. Discover needs a connection to load places."
        }
        let age = RelativeDateTimeFormatter().localizedString(for: cachedAt, relativeTo: .now)
        return (isOnline ? "Couldn't refresh. " : "You're offline. ") + "Showing places saved \(age) — ride times may be out of date."
    }

    /// Planning uses live routing in the existing planner.
    var canPlan: Bool { isOnline }

    // MARK: Origin

    var originName: String { origin?.name.components(separatedBy: ",")[0] ?? "Choose a start" }
    var locationDenied: Bool {
        #if DEBUG
        if Debug.locationDenied { return true }
        #endif
        let s = LocationService.shared.authorizationStatus
        return s == .denied || s == .restricted
    }

    func setOrigin(_ o: DiscoveryOrigin) async {
        origin = o
        defaults.set(DiscoverJSON.encode(o), forKey: Keys.origin)
        // Offline: re-read the cache so only estimates measured from this origin remain.
        if isOnline { estimates = [:] } else if cachedAt != nil { _ = restoreCache() }
        if !o.isCurrentLocation {
            recentOrigins = Array(([o] + recentOrigins.filter { $0.name != o.name }).prefix(3))
            defaults.set(DiscoverJSON.encode(recentOrigins), forKey: Keys.recents)
        }
        await refreshEstimates()
    }

    /// Uses the phone's location once. Only the coordinate is kept, on this phone.
    func useCurrentLocation() async {
        let loc = LocationService.shared
        guard !locationDenied else { return }
        if !loc.isAuthorized { loc.requestPermission() }
        locating = true
        defer { locating = false }
        let startedHere = !loc.isTracking
        if startedHere { loc.startTracking() }
        for _ in 0..<40 where loc.currentLocation == nil { try? await Task.sleep(for: .milliseconds(100)) }
        if startedHere { loc.stopTracking() }
        guard let c = loc.currentLocation?.coordinate else { return }
        let name = await loc.reverseGeocode(coordinate: c)
        await setOrigin(DiscoveryOrigin(name: name, coord: Coord(lat: c.latitude, lon: c.longitude), isCurrentLocation: true))
    }

    // MARK: Lookups

    func place(_ id: String) -> DiscoverPlace? { places.first { $0.id == id } }
    func route(_ id: String) -> DiscoverRoute? { routes.first { $0.id == id } }
    func collection(_ id: String) -> ScenicCollection? { collections.first { $0.id == id } }

    /// Card line: real ride estimate, or an honest reason there isn't one.
    func rideLine(_ p: DiscoverPlace) -> String {
        if let e = estimates[p.id] { return e.cardText }
        return origin == nil ? "Set a start to see ride time" : "Ride time unavailable"
    }

    /// Ride line with "from <origin>" for detail screens.
    func rideDetail(_ p: DiscoverPlace) -> (title: String, subtitle: String)? {
        guard let e = estimates[p.id], let origin else { return nil }
        let from = "By motorcycle from \(origin.name.components(separatedBy: ",")[0])"
        return switch e.tripLength {
        case .day: ("\(e.distanceText) · \(e.durationText)", from)
        case .weekend: ("\(e.distanceText) · 2 days", from + " · about \(e.durationText) riding")
        case .multiDay: ("\(e.distanceText) · multi-day", from + " · plan stops on the way")
        }
    }

    /// Routes that stop at (or end at) this place, with the km at which they pass.
    func routesPassing(_ p: DiscoverPlace) -> [(route: DiscoverRoute, km: Double?)] {
        routes.compactMap { r in
            if let s = r.stops.first(where: { $0.coord.distanceKm(to: p.coord) < 1.5 }) { return (r, s.km) }
            if r.end.coord.distanceKm(to: p.coord) < 1.5 { return (r, r.estimate.map { $0.distanceM / 1000 }) }
            // A route named after this place (e.g. "Leh – Pangong Tso") that ends at its edge.
            if let key = p.name.split(separator: " ").first.map({ String($0).lowercased() }), key.count >= 5,
               r.title.lowercased().contains(key), r.end.coord.distanceKm(to: p.coord) < 50 { return (r, r.estimate.map { $0.distanceM / 1000 }) }
            // Road line passes within 1.5 km: report the road distance to that point, scaled from the line.
            // Cheap planar distance to find the nearest vertex; skip lines that never come within ~0.2° (~20 km).
            let k = cos(p.coord.lat * .pi / 180)
            func d2(_ c: Coord) -> Double { let x = (c.lon - p.coord.lon) * k, y = c.lat - p.coord.lat; return x * x + y * y }
            guard r.hasGeometry, let i = r.geometry.indices.min(by: { d2(r.geometry[$0]) < d2(r.geometry[$1]) }), d2(r.geometry[i]) < 0.04,
                  r.geometry[i].distanceKm(to: p.coord) < ([.lake, .nationalPark, .valley].contains(p.category) ? 15 : 1.5) else { return nil }
            let seg = zip(r.geometry, r.geometry.dropFirst()).map { $0.distanceKm(to: $1) }
            let total = seg.reduce(0, +), upTo = seg.prefix(i).reduce(0, +)
            return (r, r.estimate.map { total > 0 ? $0.distanceM / 1000 * upTo / total : 0 })
        }
    }

    /// Other places within a short walk/ride (straight line is fine here — it's labelled as nearby, not ride distance).
    /// Catalogue places within `km` of a route's road line, in riding order (by nearest line point).
    func placesAlong(_ r: DiscoverRoute, km: Double = 2) -> [DiscoverPlace] {
        guard r.hasGeometry else { return [] }
        let line = r.geometry
        let lats = line.map(\.lat), lons = line.map(\.lon), pad = km / 100
        let (minLat, maxLat, minLon, maxLon) = (lats.min()! - pad, lats.max()! + pad, lons.min()! - pad, lons.max()! + pad)
        var hits: [(DiscoverPlace, Int)] = []
        for p in places where !p.category.isService && (minLat...maxLat).contains(p.coord.lat) && (minLon...maxLon).contains(p.coord.lon) {
            var best = Double.infinity, idx = 0
            for (i, c) in line.enumerated() where abs(c.lat - p.coord.lat) < pad && abs(c.lon - p.coord.lon) < pad * 1.5 {
                let d = c.distanceKm(to: p.coord); if d < best { best = d; idx = i }
            }
            if best <= km { hits.append((p, idx)) }
        }
        return hits.sorted { $0.1 < $1.1 }.map(\.0)
    }

    func nearby(_ p: DiscoverPlace, withinKm: Double = 5) -> [(place: DiscoverPlace, km: Double)] {
        let dLat = withinKm / 110, dLon = withinKm / (110 * max(0.2, cos(p.coord.lat * .pi / 180)))
        let name = p.name.lowercased()
        return places.filter { abs($0.coord.lat - p.coord.lat) <= dLat && abs($0.coord.lon - p.coord.lon) <= dLon && $0.id != p.id && $0.name.lowercased() != name }
            .map { ($0, $0.coord.distanceKm(to: p.coord)) }
            .filter { $0.1 <= withinKm }
            .sorted { $0.1 < $1.1 }
    }

    // MARK: Ranking

    private func candidate(_ p: DiscoverPlace) -> RankCandidate {
        RankCandidate(id: p.id, category: p.category, coord: p.coord, popularity: p.popularity, fame: p.fame,
                      scenic: p.category.scenicWeight, rideKm: estimates[p.id].map { $0.distanceM / 1000 }, isClosed: p.isClosed)
    }

    /// Places around the origin, best first, widening the radius until there are enough.
    func placesNear(_ categories: Set<PlaceCategory> = [], minimum: Int = RankingConfig.standard.minResults,
                    nearestFirst: Bool = false) -> (items: [DiscoverPlace], radiusKm: Double?, widened: Bool) {
        let pool = places.filter { categories.isEmpty || categories.contains($0.category) }
        guard let o = origin?.coord else { return (pool.sorted { ($0.fame ?? 0) > ($1.fame ?? 0) }, nil, false) }
        var config = RankingConfig.standard; config.minResults = minimum
        let filtered = DiscoveryRanker.filter(pool.map(candidate), history: history.snapshot, now: .now, config: config)
        let e = DiscoveryRanker.expand(filtered, from: o, steps: config.radiusStepsKm, minimum: minimum)
        let maxPop = e.items.map { max($0.popularity ?? 0, $0.fame ?? 0) }.max() ?? 0
        let order = (nearestFirst
            ? e.items.sorted { DiscoveryRanker.geographicDistanceKm($0, o) < DiscoveryRanker.geographicDistanceKm($1, o) }
            : e.items.map { ($0, DiscoveryRanker.score($0, origin: o, mode: .nearMe, history: history.snapshot, maxPopularity: maxPop, config: config)) }
                .sorted { $0.1 > $1.1 }.map(\.0)
        ).map(\.id)
        return (order.compactMap(place), e.radiusKm, e.widened)
    }

    /// "Famous across India": real fame signal only, never invented.
    var famous: [DiscoverPlace] { places.filter { ($0.fame ?? 0) >= 0.7 }.sorted { ($0.fame ?? 0) > ($1.fame ?? 0) } }

    /// Popular routes = real Convoy activity. Hidden until there's a signal.
    var popularRoutes: [DiscoverRoute] { routes.filter { $0.popularity != nil }.sorted { ($0.popularity ?? 0) > ($1.popularity ?? 0) } }

    func routes(in collection: RouteCollection) -> [DiscoverRoute] {
        switch collection {
        case .nearMe:
            guard let o = origin?.coord else { return routes }
            return routes.filter { $0.start.coord.distanceKm(to: o) <= 60 }
        case .popular: return popularRoutes
        case .weekend: return routes.filter { $0.estimate?.tripLength == .weekend }
        case .longDistance: return routes.filter { ($0.estimate?.distanceM ?? 0) >= 400_000 }
        case .scenic: return routes.filter { $0.scenery.contains { $0.scenicWeight >= 0.9 } }
        case .coastal: return routes.filter { $0.tags.contains("Coastal") }
        case .mountain: return routes.filter { $0.tags.contains("Mountain") || $0.tags.contains("Hills") }
        }
    }

    /// Surprise me feed. The ranker scores places for the mode (distance, fame, scenery, history), then the feed is
    /// re-woven so it never shows the same kind of place twice in a row, cycles through every kind the catalogue has
    /// around the rider, favours real photos, and drops same-name duplicates. Curated routes are mixed in, filtered by
    /// how far they start from the rider for the mode (never a far-away route under "near me").
    func surpriseFeed(_ mode: SurpriseMode, seed: UInt64) -> [DiscoverItem] {
        var rng = SeededRandom(seed: seed)
        let pool = places.filter { !$0.category.isService && $0.hasRealName }
        let ranked = DiscoveryRanker.rank(pool.map(candidate), origin: mode == .anywhere ? nil : origin?.coord,
                                          mode: mode, history: history.snapshot, rng: &rng)
        // Somewhere you'd ride to, not the street you're on: skip places right next to the start.
        let minKm: Double = mode == .nearMe ? 5 : 20
        let ordered = Self.withoutNameDuplicates(ranked.ids.compactMap(place))
            .filter { p in origin.map { p.coord.distanceKm(to: $0.coord) >= minKm } ?? true }
        var items = Self.diversified(ordered).map(DiscoverItem.place)

        let skipped = history.snapshot.skipped
        let maxStartKm: Double? = switch mode {
        case .nearMe: 200
        case .weekend: 500
        case .mixed, .scenic: origin == nil ? nil : 800
        case .anywhere: nil
        }
        let rs = routes.filter { r in
            guard r.hasGeometry, skipped[r.id] == nil else { return false }
            if mode == .weekend, !(RouteShelf.weekend.matches(r) || RouteShelf.short.matches(r)) { return false }
            if mode == .scenic, r.tags.isEmpty { return false }
            if let maxStartKm, let o = origin?.coord, r.start.coord.distanceKm(to: o) > maxStartKm { return false }
            return true
        }.shuffled(using: &rng)
        for (i, r) in rs.enumerated() { items.insert(.route(r), at: min(items.count, 2 + i * 5)) }
        return items
    }

    /// Round-robin over place kinds in rank order; within a kind, photos first. Keeps the ranker's order otherwise.
    static func diversified(_ ps: [DiscoverPlace]) -> [DiscoverPlace] {
        var buckets: [String: [DiscoverPlace]] = [:], order: [String] = []
        for p in ps {
            let k = ScenicKind.of(p.category)?.rawValue ?? p.category.rawValue
            if buckets[k] == nil { order.append(k) }
            buckets[k, default: []].append(p)
        }
        for k in order { buckets[k] = buckets[k]!.enumerated().sorted { a, b in
            a.element.photos.isEmpty != b.element.photos.isEmpty ? !a.element.photos.isEmpty : a.offset < b.offset
        }.map(\.element) }
        var out: [DiscoverPlace] = [], idx = [String: Int]()
        while out.count < ps.count {
            var added = false
            for k in order where idx[k, default: 0] < buckets[k]!.count {
                out.append(buckets[k]![idx[k, default: 0]]); idx[k, default: 0] += 1; added = true
            }
            if !added { break }
        }
        return out
    }

    /// One factual line on why this showed up.
    func reason(for item: DiscoverItem) -> String? {
        switch item {
        case .place(let p):
            if let saved = history.snapshot.saved.compactMap(place).first(where: { $0.category == p.category && $0.id != p.id }) {
                return "Because you saved \(saved.name)"
            }
            if (p.fame ?? 0) >= 0.85 { return "Famous · " + (p.tags.first ?? p.category.label) }
            return p.tags.first
        case .route(let r): return r.tags.isEmpty ? nil : r.tags.joined(separator: " · ")
        }
    }

    func viewed(_ id: String) { history.viewed(id) }
    func skip(_ id: String) { history.skipped(id) }

    // MARK: Search

    func search(_ text: String) -> (routes: [DiscoverRoute], places: [DiscoverPlace]) {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return ([], []) }
        let rs = routes.filter { ([$0.title, $0.fromTo] + $0.tags + $0.stops.map(\.name)).joined(separator: " ").lowercased().contains(t) }
        let ps = places.filter { "\($0.name) \($0.region) \($0.category.label)".lowercased().contains(t) }
        return (rs, ps)
    }

    /// Closest name when nothing matched ("Did you mean Kolli Hills?").
    func suggestion(for text: String) -> String? {
        let t = text.lowercased().components(separatedBy: " ").first ?? ""
        guard t.count >= 3 else { return nil }
        let names = places.map(\.name) + routes.map(\.title)
        return names.min { Self.distance($0.lowercased().prefix(t.count + 2), t) < Self.distance($1.lowercased().prefix(t.count + 2), t) }
            .flatMap { Self.distance($0.lowercased().prefix(t.count + 2), t) <= 3 ? $0 : nil }
    }

    private static func distance(_ a: Substring, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var prev = row[0]; row[0] = i
            for j in 1...max(b.count, 1) where !b.isEmpty {
                let cur = row[j]
                row[j] = min(row[j] + 1, row[j - 1] + 1, prev + (a[i - 1] == b[j - 1] ? 0 : 1))
                prev = cur
            }
        }
        return row[b.count]
    }

    // MARK: Trip & planner seeds

    func inTrip(_ p: DiscoverPlace) -> Bool { trip.contains { $0.id == p.id } }
    func toggleTrip(_ p: DiscoverPlace) { if inTrip(p) { trip.removeAll { $0.id == p.id } } else { trip.append(p) } }
    private func persistTrip() { defaults.set(DiscoverJSON.encode(trip), forKey: Keys.trip) }

    /// Where the ride starts in the planner: the Discover origin if there is one.
    var startName: String { origin?.name ?? "" }

    func seed(place p: DiscoverPlace) -> PlanSeed {
        PlanSeed(name: "Ride to \(p.name)", start: startName, startCoord: origin?.coord,
                 destination: "\(p.name), \(p.region.components(separatedBy: ",")[0])", destinationCoord: p.coord)
    }

    /// Trip: last place is the destination; the others are stops, in order.
    func tripSeed() -> PlanSeed? {
        guard let last = trip.last else { return nil }
        return PlanSeed(name: trip.count > 1 ? "\(trip[0].name) to \(last.name)" : "Ride to \(last.name)",
                        start: startName, startCoord: origin?.coord,
                        destination: last.name, destinationCoord: last.coord,
                        stops: trip.dropLast().map { .init(name: $0.name, coord: $0.coord) })
    }
}
