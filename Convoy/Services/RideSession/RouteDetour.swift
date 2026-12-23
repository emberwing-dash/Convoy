// RouteDetour.swift — adding a stop to the route being ridden, without losing anything already on it.
//
// Nothing changes until the rider confirms. The stop goes in where it belongs along the road: the plan is
// followed to just before the place, then the detour, then back onto the plan — and never past another stop.
// Works on top of the navigation engine: the result is an ordinary route + steps for `applyRoute`.
import Foundation

struct ViaStop: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name: String
    var coord: Coord
    /// Part of the original plan (false = added on the way).
    var planned = false
    /// Where the detour left and rejoined the earlier route, to take it out again.
    var leave: Coord? = nil
    var join: Coord? = nil
}

/// The route as it is being ridden, after reroutes and confirmed stops. Survives leaving the map and the app.
struct RideRoute: Codable, Sendable {
    var coords: [Coord]
    var steps: [NavStep]
    var stops: [ViaStop]

    private static func url(_ ride: UUID) -> URL {
        URL.applicationSupportDirectory.appending(path: "ride-route-\(ride.uuidString).json")
    }
    static func load(_ ride: UUID) -> RideRoute? {
        (try? Data(contentsOf: url(ride))).flatMap { try? JSONDecoder().decode(RideRoute.self, from: $0) }
    }
    func save(_ ride: UUID) {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: Self.url(ride), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func clear(_ ride: UUID) { try? FileManager.default.removeItem(at: url(ride)) }
}

struct RouteLeg: Sendable {
    var coords: [Coord]
    var steps: [NavStep]
    var meters: Double
    var seconds: Double
}

struct DetourPreview: Sendable {
    var stop: ViaStop
    var route: [Coord]
    var steps: [NavStep]
    /// Only the new part, for the map.
    var changed: [Coord]
    var addedMeters: Double
    /// nil when the time without the stop couldn't be calculated.
    var addedSeconds: Double?
    /// Stops still ahead, all kept.
    var keptStops: Int
    var startsAtRider: Bool
    var riderAt: Coord
}

enum RouteDetour {
    /// Closer than this along the road, the detour starts from where the rider is.
    static let startNow = 2_000.0
    static let lead = 500.0

    static func nearestIndex(_ c: Coord, on route: [Coord], from start: Int) -> Int {
        var best = Double.infinity, index = start
        for i in max(0, start)..<max(route.count, start) where i < route.count {
            let d = PackGeometry.distance(c, route[i])
            if d < best { best = d; index = i }
        }
        return index
    }

    /// Where to leave the route (nil = right here) and where to come back. Never spans another stop.
    static func insertion(route: [Coord], progress: Int, place: Coord, stops: [Coord]) -> (leave: Int?, join: Int)? {
        guard route.count > 1, progress < route.count else { return nil }
        let cum = PackGeometry.cumulativeLengths(route)
        let p = nearestIndex(place, on: route, from: progress)
        var leave: Int? = cum[p] - cum[progress] < startNow ? nil : (progress...p).last { cum[$0] <= cum[p] - lead }
        var join = (p..<route.count).first { cum[$0] >= cum[p] + lead } ?? route.count - 1
        for s in stops.map({ nearestIndex($0, on: route, from: progress) }) {
            if s <= p, s > (leave ?? progress) { leave = s }
            if s > p, s < join { join = s }
        }
        return (leave, join)
    }

    /// Stops not reached yet: those the rider is near or has ridden past are done.
    static func remaining(_ stops: [ViaStop], route: [Coord], progress: Int, rider: Coord) -> [ViaStop] {
        guard route.count > 1, progress < route.count else { return stops }
        let cum = PackGeometry.cumulativeLengths(route)
        return stops.filter { s in
            if PackGeometry.distance(s.coord, rider) < 120 { return false }
            let i = nearestIndex(s.coord, on: route, from: 0)
            return cum[progress] <= cum[i] + 300
        }
    }

    typealias Directions = (Coord, Coord) async -> RouteLeg?

    static func plan(place: ViaStop, route: [Coord], steps: [NavStep], progress: Int, rider: Coord, stops: [ViaStop],
                     directions: Directions) async -> DetourPreview? {
        guard let at = insertion(route: route, progress: progress, place: place.coord, stops: stops.map(\.coord)) else { return nil }
        let from = at.leave.map { route[$0] } ?? rider, back = route[at.join]
        guard let there = await directions(from, place.coord), let onward = await directions(place.coord, back) else { return nil }
        let without = await directions(from, back)
        let cum = PackGeometry.cumulativeLengths(route)
        let arrive = NavStep(instructions: "Stop: \(place.name)", distance: there.steps.last?.distance ?? 0,
                             coordinate: place.coord, symbol: "mappin.circle.fill")
        var before: [Coord] = [], beforeSteps: [NavStep] = []
        if let leave = at.leave {
            before = Array(route[progress...leave])
            let after = Set(RerouteJoin.stepsAfter(steps, route: route, rejoinIndex: leave).map(\.id))
            beforeSteps = RerouteJoin.stepsAfter(steps, route: route, rejoinIndex: progress).filter { !after.contains($0.id) }
        }
        let changed = there.coords + onward.coords
        let tail = at.join + 1 < route.count ? Array(route[(at.join + 1)...]) : []
        let endsHere = at.join == route.count - 1
        var stop = place
        stop.leave = from; stop.join = back
        return DetourPreview(
            stop: stop, route: before + changed + tail,
            // Apple ends every leg with "arrive"; only the real last one is kept.
            steps: beforeSteps + there.steps.dropLast() + [arrive] + (endsHere ? onward.steps : Array(onward.steps.dropLast()))
                + (endsHere ? [] : RerouteJoin.stepsAfter(steps, route: route, rejoinIndex: at.join)),
            changed: changed,
            addedMeters: max(0, there.meters + onward.meters - (cum[at.join] - cum[at.leave ?? progress])),
            addedSeconds: without.map { max(0, there.seconds + onward.seconds - $0.seconds) },
            keptStops: stops.count, startsAtRider: at.leave == nil, riderAt: rider)
    }

    /// Takes a stop out again: the road between the points where its detour left and rejoined.
    static func without(_ stop: ViaStop, route: [Coord], steps: [NavStep], progress: Int, rider: Coord, stops: [ViaStop],
                        directions: Directions) async -> (route: [Coord], steps: [NavStep])? {
        guard route.count > 1, progress < route.count else { return nil }
        let cum = PackGeometry.cumulativeLengths(route)
        let p = nearestIndex(stop.coord, on: route, from: progress)
        var leave = stop.leave.map { nearestIndex($0, on: route, from: progress) } ?? (progress...p).last { cum[$0] <= cum[p] - 1_000 } ?? progress
        leave = min(leave, p)
        var join = stop.join.map { nearestIndex($0, on: route, from: p) } ?? (p..<route.count).first { cum[$0] >= cum[p] + 1_000 } ?? route.count - 1
        for s in stops.filter({ $0.id != stop.id }).map({ nearestIndex($0.coord, on: route, from: progress) }) {
            if s <= p, s > leave { leave = s }
            if s > p, s < join { join = s }
        }
        let here = leave <= progress + 1
        guard let leg = await directions(here ? rider : route[leave], route[join]) else { return nil }
        let after = Set(RerouteJoin.stepsAfter(steps, route: route, rejoinIndex: leave).map(\.id))
        let before = here ? [] : RerouteJoin.stepsAfter(steps, route: route, rejoinIndex: progress).filter { !after.contains($0.id) }
        let endsHere = join == route.count - 1
        return ((here ? [] : Array(route[progress...leave])) + leg.coords + (endsHere ? [] : Array(route[(join + 1)...])),
                before + (endsHere ? leg.steps : Array(leg.steps.dropLast()) + RerouteJoin.stepsAfter(steps, route: route, rejoinIndex: join)))
    }

    /// The rejoin point after leaving the route: as before, but never beyond the next stop.
    static func rejoin(route: [Coord], progress: Int, rider: Coord, stops: [ViaStop]) -> Int? {
        let normal = RerouteJoin.rejoinIndex(route: route, progressIndex: progress, rider: rider)
        guard let next = stops.map({ nearestIndex($0.coord, on: route, from: progress) }).min() else { return normal }
        return min(normal ?? next, next)
    }
}
