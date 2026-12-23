// NearbyStops.swift — fuel, repair, food and other services while riding: near me, along the route or near
// the destination. Same data as Discover › Nearby Essentials (NearbyServicesRepository → Supabase); only
// viewpoints come from Apple Maps, because the services table doesn't hold them. Nothing is made up: a
// missing address, phone or opening time is simply not shown.
import Foundation
import CoreLocation
import Observation

nonisolated enum NearbyCategory: String, CaseIterable, Identifiable, Sendable {
    case fuel, charging, repair, tyres, food, cafe, restStop, hospital, pharmacy, stay, atm, parking, police, viewpoint
    var id: String { rawValue }

    var title: String {
        switch self {
        case .fuel: "Fuel"; case .charging: "EV charging"; case .repair: "Repair"; case .tyres: "Tyres & puncture"
        case .food: "Food"; case .cafe: "Cafés"; case .restStop: "Toilets & rest"; case .hospital: "Hospital"
        case .pharmacy: "Pharmacy"; case .stay: "Stay"; case .atm: "ATM"; case .parking: "Parking"
        case .police: "Police"; case .viewpoint: "Viewpoints"
        }
    }
    var symbol: String {
        switch self {
        case .fuel: "fuelpump.fill"; case .charging: "bolt.car.fill"; case .repair: "wrench.adjustable.fill"
        case .tyres: "circle.circle.fill"; case .food: "fork.knife"; case .cafe: "cup.and.saucer.fill"; case .restStop: "toilet.fill"
        case .hospital: "cross.case.fill"; case .pharmacy: "pills.fill"; case .stay: "bed.double.fill"
        case .atm: "banknote.fill"; case .parking: "parkingsign"; case .police: "shield.fill"; case .viewpoint: "mountain.2.fill"
        }
    }
    /// Categories of the shared services data. Empty = Apple Maps.
    var places: [PlaceCategory] {
        switch self {
        case .fuel: [.fuel]; case .charging: [.charging]; case .repair, .tyres: [.motoShop, .service]
        case .food: [.restaurant, .dhaba]; case .cafe: [.cafe]; case .restStop: [.toilet]; case .hospital: [.hospital]
        case .pharmacy: [.pharmacy]; case .stay: [.hotel]; case .atm: [.atm]; case .parking: [.parking]; case .police: [.police]
        case .viewpoint: []
        }
    }
    /// Tyre shops are listed among the motorcycle shops; the name or type says which.
    func accepts(_ p: DiscoverPlace) -> Bool {
        guard self == .tyres else { return true }
        let text = ([p.name] + p.facts.map(\.value)).joined(separator: " ").lowercased()
        return ["tyre", "tire", "puncture", "tubeless", "vulcan"].contains { text.contains($0) }
    }
    @MainActor var stopKind: StopKind {
        switch self {
        case .fuel, .charging: .fuel; case .repair, .tyres: .mechanic; case .food: .food; case .viewpoint: .viewpoint
        default: .rest
        }
    }
}

nonisolated struct NearbyStop: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var category: NearbyCategory
    var coord: Coord
    /// Straight line from the rider (or the destination in that mode), metres.
    var meters: Double
    /// Along the route: how far ahead on the road, and how far off it.
    var aheadMeters: Double? = nil
    var offRouteMeters: Double? = nil
    var address: String? = nil
    var hours: String? = nil
    var phone: String? = nil
    var detail: String? = nil

    /// Rough extra riding: there and back on roads that aren't straight.
    var roughDetour: Double? { offRouteMeters.map { $0 * 2 * 1.3 } }

    func matches(_ q: String) -> Bool {
        let words = q.lowercased().split(separator: " ")
        let text = [name, address, detail, category.title].compactMap { $0 }.joined(separator: " ").lowercased()
        return words.allSatisfy { text.contains($0) }
    }

    init(id: String, name: String, category: NearbyCategory, coord: Coord, meters: Double, address: String? = nil) {
        self.id = id; self.name = name; self.category = category; self.coord = coord; self.meters = meters; self.address = address
    }
    init(_ p: DiscoverPlace, category: NearbyCategory, meters: Double) {
        func fact(_ l: String) -> String? { p.facts.first { $0.label == l }?.value }
        self.init(id: p.id, name: p.name, category: category, coord: p.coord, meters: meters, address: fact("Address"))
        hours = fact("Hours"); phone = fact("Phone"); detail = fact("Brand") ?? fact("Cuisine") ?? fact("Type")
    }
}

nonisolated enum NearbyRoute {
    /// Points to search around on the road ahead: at most `limit`, so one search is never a flood of requests.
    static func samples(_ route: [Coord], cumulative: [Double], progress: Int, reach: Double = 60_000, limit: Int = 6) -> (points: [Coord], radiusKm: Double) {
        guard route.count > 1, cumulative.count == route.count, progress < route.count else { return ([], 0) }
        let start = cumulative[progress], length = min(reach, cumulative[route.count - 1] - start)
        let n = max(1, min(limit, Int((length / 10_000).rounded(.up))))
        let step = length / Double(n)
        let points = (0..<n).compactMap { k in
            (progress..<route.count).first { cumulative[$0] >= start + (Double(k) + 0.5) * step }.map { route[$0] }
        }
        return (points, min(25, step / 2_000 + 4))
    }

    /// Keeps places close enough to the road ahead, once each, in the order the rider reaches them.
    static func filter(_ found: [NearbyStop], route: [Coord], cumulative: [Double], progress: Int, maxDetour: Double, reach: Double = 60_000) -> [NearbyStop] {
        guard progress < route.count, cumulative.count == route.count else { return [] }
        let ahead = Array(route[progress...]), cum = Array(cumulative[progress...]), base = cumulative[progress]
        var seen = Set<String>()
        return found.compactMap { place in
            guard seen.insert(place.id).inserted, let at = PackGeometry.project(place.coord, onto: ahead, cumulative: cum) else { return nil }
            var s = place
            s.aheadMeters = max(0, at.s - base); s.offRouteMeters = at.off
            guard s.roughDetour! <= maxDetour, s.aheadMeters! <= reach + 5_000 else { return nil }
            return s
        }
        .sorted { $0.aheadMeters! < $1.aheadMeters! }
    }
}

@MainActor @Observable
final class NearbyStopsModel {
    enum Scope: String, CaseIterable, Identifiable {
        case nearMe = "Near me", alongRoute = "On the way", destination = "At destination"
        var id: String { rawValue }
    }
    enum State: Equatable { case loading, loaded, offline, noLocation, noRoute }

    var category: NearbyCategory = .fuel
    var scope: Scope = .alongRoute
    /// Longest detour for "On the way", km there and back.
    var maxDetourKm: Double = 3
    var query = ""
    private(set) var state: State = .loading
    private(set) var all: [NearbyStop] = []

    @ObservationIgnored private var cache: [String: (at: Date, stops: [NearbyStop])] = [:]
    @ObservationIgnored private var run = 0

    var results: [NearbyStop] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? all : all.filter { $0.matches(q) }
    }
    /// Everything that starts a new search.
    var searchKey: String { "\(category.rawValue)|\(scope.rawValue)|\(maxDetourKm)" }

    func load(destination: Coord?) async {
        run += 1
        let mine = run, category = category, scope = scope
        let location = LocationService.shared
        let here = location.currentLocation.map { Coord($0.coordinate) }
        let route = location.routePolyline.map(Coord.init), progress = location.routeProgressIndex
        let cum = PackGeometry.cumulativeLengths(route)

        let centers: [Coord], radius: Double?
        switch scope {
        case .nearMe:
            guard let here else { all = []; state = .noLocation; return }
            centers = [here]; radius = nil
        case .destination:
            guard let destination else { all = []; state = .noRoute; return }
            centers = [destination]; radius = nil
        case .alongRoute:
            let s = NearbyRoute.samples(route, cumulative: cum, progress: progress)
            guard !s.points.isEmpty else { all = []; state = .noRoute; return }
            centers = s.points; radius = s.radiusKm
        }
        // About 1 km of movement counts as the same place for two minutes.
        let key = "\(searchKey)|" + String(format: "%.2f,%.2f", centers[0].lat, centers[0].lon)
        if let c = cache[key], Date().timeIntervalSince(c.at) < 120 { all = c.stops; state = .loaded; return }

        all = []; state = .loading
        var found: [NearbyStop] = [], answered = false
        if category.places.isEmpty {
            for c in centers {
                let places = await POIFinder.shared.findPlaces(kind: category.stopKind, near: c.cl)
                answered = answered || !places.isEmpty || ActiveRideSession.shared.networkAvailable
                found += places.map { p in
                    let at = Coord(p.coordinate)
                    return NearbyStop(id: String(format: "%@-%.5f-%.5f", p.name, at.lat, at.lon), name: p.name, category: category,
                                      coord: at, meters: PackGeometry.distance(at, here ?? c), address: p.address.isEmpty ? nil : p.address)
                }
                guard mine == run, !Task.isCancelled else { return }
            }
        } else if let radius {
            let names = category.places.map(\.rawValue)
            await NearbyServicesRepository.waitForRiderSession()
            for c in centers {
                let r = await NearbyServicesRepository.shared.fetch(center: c, radiusKm: radius, categories: names, perCategory: 25)
                guard mine == run, !Task.isCancelled else { return }
                if let r { answered = true; found += r.filter { category.accepts($0.place) }
                    .map { NearbyStop($0.place, category: category, meters: PackGeometry.distance($0.place.coord, here ?? c)) } }
            }
        } else {
            switch await NearbyServicesRepository.shared.lookup(center: centers[0], categories: category.places, minimum: category == .tyres ? 25 : 8) {
            case .cancelled: return
            case .unavailable: break
            case .found(let r, _):
                answered = true
                found = r.filter { category.accepts($0.place) }.map { NearbyStop($0.place, category: category, meters: $0.distanceKm * 1_000) }
            }
            guard mine == run, !Task.isCancelled else { return }
        }
        guard answered else { state = .offline; return }
        if scope == .alongRoute {
            found = NearbyRoute.filter(found, route: route, cumulative: cum, progress: progress, maxDetour: maxDetourKm * 1_000)
        } else {
            found.sort { $0.meters < $1.meters }
        }
        all = Array(found.prefix(60)); state = .loaded
        if cache.count > 20 { cache = [:] }
        cache[key] = (Date(), all)
    }
}
