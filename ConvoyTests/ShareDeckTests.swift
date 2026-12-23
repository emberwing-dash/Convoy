// ShareDeckTests.swift — share cards only appear for data the ride actually recorded.
import Testing
import Foundation
import UIKit
@testable import Convoy

@MainActor
struct ShareDeckTests {
    private func data(m: Int, movingS: Int = 1_800, maxKmh: Double = 60, track: Bool = true, riders: Int = 1,
                      start: String = "Hebbal", end: String = "Nandi Hills") -> RideCardData {
        var path: [Coord] = []
        if track { for i in 0...50 { path.append(Coord(lat: 13.0 + Double(i) * 0.001, lon: 77.6)) } }   // ~5.6 km
        let log = RideLog(id: UUID(), rideId: UUID(), title: "Test", startName: start, endName: end,
                          startedAt: .now.addingTimeInterval(-3_600), endedAt: .now, distanceM: m, movingS: movingS,
                          maxSpeedKmh: maxKmh, polyline: RideMath.encode(path), riderCount: riders, isHost: true)
        return RideCardData(log: log, rideNumber: 1, riderName: "R", riderAvatar: nil)
    }

    @Test func noCardsUnder100m() {
        #expect(ShareDeck(data: data(m: 40)).kinds.isEmpty)
        #expect(ShareDeck(data: data(m: 0, movingS: 0, maxKmh: 0, track: false)).kinds.isEmpty)
    }

    @Test func noRouteCardsWithoutATrack() {
        let k = ShareDeck(data: data(m: 5_000, track: false)).kinds
        #expect(!k.contains(.route) && !k.contains(.satellite) && !k.contains(.journeyMap))
        #expect(k.contains(.odometer) && k.contains(.bigNumber))
    }

    @Test func speedCardNeedsARecordedTopSpeed() {
        #expect(!ShareDeck(data: data(m: 5_000, maxKmh: 0)).kinds.contains(.speed))
        #expect(ShareDeck(data: data(m: 5_000, maxKmh: 72)).kinds.contains(.speed))
        #expect(!ShareDeck(data: data(m: 5_000, maxKmh: 0)).stats.contains(.top))
    }

    @Test func crewCardOnlyForGroupRides() {
        #expect(!ShareDeck(data: data(m: 5_000, riders: 1)).kinds.contains(.crew))
        #expect(ShareDeck(data: data(m: 5_000, riders: 4)).kinds.contains(.crew))
    }

    @Test func photoCardsNeedPhotos() {
        let none = ShareDeck(data: data(m: 5_000)).kinds
        #expect(!none.contains(.photos) && !none.contains(.journeyMap))
        let some = ShareDeck(data: data(m: 5_000), photoCount: 3, pinnedPhotoCount: 2).kinds
        #expect(some.contains(.photos) && some.contains(.journeyMap))
    }

    @Test func passNeedsTwoDifferentPlaces() {
        #expect(!ShareDeck(data: data(m: 5_000, end: "")).kinds.contains(.pass))
        #expect(!ShareDeck(data: data(m: 5_000, start: "Hebbal", end: "Hebbal")).kinds.contains(.pass))
        #expect(ShareDeck(data: data(m: 5_000)).kinds.contains(.pass))
    }

    @Test func destinationCardOnlyWithARealPhoto() {
        #expect(!ShareDeck(data: data(m: 5_000)).kinds.contains(.destination))
        #expect(ShareDeck(data: data(m: 5_000), hasDestinationPhoto: true).kinds.contains(.destination))
    }

    @Test func ridePhotosPersistPerRide() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ride-photos-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = RidePhotoStore(directory: dir)
        let ride = UUID()
        let png = try #require(UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { _ in }.pngData())
        store.add(png, rideId: ride, at: Coord(lat: 13, lon: 77))
        store.add(png, rideId: UUID(), at: nil)
        #expect(store.photos(for: ride).count == 1)
        // A fresh store (the app relaunched) still has them.
        let reopened = RidePhotoStore(directory: dir)
        #expect(reopened.photos(for: ride).count == 1)
        #expect(reopened.photos(for: ride).first?.coord?.lat == 13)
    }
}
