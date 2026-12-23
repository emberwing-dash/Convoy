// RerouteJoin.swift — rerouting back onto the planned route instead of throwing it away.
//
// When a rider leaves the route, a fresh "fastest to the destination" route would drop the style
// they picked (Scenic, Off-route) and every planned stop. Instead, route them to a point on the
// planned route a little ahead of them, and carry on along the plan from there.
import Foundation

enum RerouteJoin {
    /// The route point to rejoin: the closest point at or ahead of the rider's progress, then `lead`
    /// metres further on, so the rider isn't sent back to a point they just passed.
    /// nil when less than `minRemaining` metres of the plan would be left: then just go to the end.
    static func rejoinIndex(route: [Coord], progressIndex: Int, rider: Coord,
                            lead: Double = 500, minRemaining: Double = 1_000) -> Int? {
        guard route.count > 1 else { return nil }
        let cumulative = PackGeometry.cumulativeLengths(route)
        let start = min(max(0, progressIndex), route.count - 1)
        var closest = start, best = Double.infinity
        for i in start..<route.count {
            let d = PackGeometry.distance(rider, route[i])
            if d < best { best = d; closest = i }
        }
        var join = closest
        while join < route.count - 1, cumulative[join] - cumulative[closest] < lead { join += 1 }
        guard cumulative[route.count - 1] - cumulative[join] >= minRemaining else { return nil }
        return join
    }

    /// The planned turns still ahead of the rejoin point, in order.
    static func stepsAfter(_ steps: [NavStep], route: [Coord], rejoinIndex: Int) -> [NavStep] {
        let progress = NavProgress(route: route, steps: steps)
        guard progress.isUsable, rejoinIndex < progress.cumulative.count else { return steps }
        let joinS = progress.cumulative[rejoinIndex]
        return zip(steps, progress.maneuverS).filter { $0.1 > joinS }.map(\.0)
    }

    /// The detour to the rejoin point followed by the rest of the plan. The detour's last step is
    /// Apple's "arrive" at the rejoin point, which isn't a real arrival, so it is dropped.
    static func merge(detour: [Coord], detourSteps: [NavStep], route: [Coord], steps: [NavStep],
                      rejoinIndex: Int) -> (route: [Coord], steps: [NavStep]) {
        let rest = Array(route[(rejoinIndex + 1)...])
        let turns = detourSteps.count > 1 ? Array(detourSteps.dropLast()) : []
        return (detour + rest, turns + stepsAfter(steps, route: route, rejoinIndex: rejoinIndex))
    }
}
