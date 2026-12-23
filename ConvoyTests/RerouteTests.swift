// RerouteTests.swift — off-route detection on sparse planned routes, and rerouting back onto the plan.
import Foundation
import CoreLocation
import Testing
@testable import Convoy

@Suite("Rerouting")
struct RerouteTests {
    /// A straight road heading north from Bengaluru, one point every `gap` metres.
    private func straightRoad(km: Double, gap: Double) -> [CLLocationCoordinate2D] {
        let n = Int(km * 1000 / gap)
        return (0...n).map { CLLocationCoordinate2D(latitude: 12.97 + Double($0) * gap / 111_320, longitude: 77.60) }
    }
    private func east(_ c: CLLocationCoordinate2D, metres: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude + metres / (111_320 * cos(c.latitude * .pi / 180)))
    }

    @Test("On the road halfway between far-apart route points is on route")
    func midGapIsOnRoute() {
        // A 65 km plan keeps ~240 points: about 270 m apart. The old check measured 135 m here.
        let road = straightRoad(km: 65, gap: 270)
        let mid = CLLocationCoordinate2D(latitude: (road[10].latitude + road[11].latitude) / 2, longitude: 77.60)
        let (d, _) = LocationService.distanceToRoute(mid, polyline: road, around: 10)
        #expect(d < 1)
        #expect(d <= LocationService.offRouteMetres)
    }

    @Test("Really off the road is measured from the road line")
    func offRoadDistance() {
        let road = straightRoad(km: 65, gap: 270)
        let mid = CLLocationCoordinate2D(latitude: (road[10].latitude + road[11].latitude) / 2, longitude: 77.60)
        let (d, _) = LocationService.distanceToRoute(east(mid, metres: 120), polyline: road, around: 10)
        #expect(abs(d - 120) < 2)
        #expect(d > LocationService.offRouteMetres)
    }

    @Test("Every point along a long straight road is on route")
    func wholeRoadOnRoute() {
        let road = straightRoad(km: 150, gap: 625)
        let dense = straightRoad(km: 150, gap: 25)
        var index = 0
        for p in dense {
            let (d, i) = LocationService.distanceToRoute(p, polyline: road, around: index)
            #expect(d <= LocationService.offRouteMetres)
            index = max(index, i)
        }
    }

    @Test("Rejoin point is ahead of the rider, not behind")
    func rejoinAhead() {
        let road = straightRoad(km: 20, gap: 100).map(Coord.init)
        // Rider 300 m east of point 50, last on route at point 48.
        let rider = Coord(east(road[50].cl, metres: 300))
        let join = RerouteJoin.rejoinIndex(route: road, progressIndex: 48, rider: rider)
        #expect(join != nil)
        #expect((join ?? 0) >= 54)   // closest point 50, then ~500 m further on
        #expect((join ?? 0) <= 56)
    }

    @Test("Near the end of the plan, no rejoin: go straight to the destination")
    func rejoinNearEnd() {
        let road = straightRoad(km: 5, gap: 100).map(Coord.init)
        let rider = Coord(east(road[45].cl, metres: 200))
        #expect(RerouteJoin.rejoinIndex(route: road, progressIndex: 44, rider: rider) == nil)
    }

    @Test("Merged route keeps the planned turns and stops after the rejoin point")
    func mergeKeepsPlan() {
        let road = straightRoad(km: 20, gap: 100).map(Coord.init)
        let steps = [10, 80, 150, 200].map {
            NavStep(instructions: "Turn \($0)", distance: 100, coordinate: road[$0])
        }
        let detour = [Coord(east(road[50].cl, metres: 300)), road[55]]
        let detourSteps = [NavStep(instructions: "Turn left onto MG Road", distance: 300, coordinate: detour[0]),
                           NavStep(instructions: "Arrive at destination", distance: 0, coordinate: road[55])]
        let merged = RerouteJoin.merge(detour: detour, detourSteps: detourSteps, route: road,
                                       steps: steps, rejoinIndex: 55)
        #expect(merged.route.first == detour[0])
        #expect(merged.route.last == road.last)
        #expect(merged.route.count == 2 + road.count - 56)
        // The detour's turn, then the planned turns still ahead (80, 150, 200), no fake "arrive".
        #expect(merged.steps.map(\.instructions) == ["Turn left onto MG Road", "Turn 80", "Turn 150", "Turn 200"])
    }
}
