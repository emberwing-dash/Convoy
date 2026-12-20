// DiscoverExploreTests.swift — curated routes file, region grouping, rider reviews and photo filtering.
import Testing
import Foundation
@testable import Convoy

@Suite("Discover · explore, routes, reviews")
@MainActor
struct DiscoverExploreTests {

    private func place(_ region: String, photos: [PhotoRef] = []) -> DiscoverPlace {
        DiscoverPlace(id: "t-\(region)", name: "Test", region: region, category: .viewpoint,
                      coord: Coord(lat: 30, lon: 78), summary: "", photos: photos, facts: [], tags: [],
                      fame: 0.5, popularity: 0.5, source: "test")
    }

    @Test func curatedRoutesDecodeWithRoadNumbersAndRegion() {
        let json = """
        {"routes":[
          {"id":"rt-x","title":"A to B","summary":"s","source":"convoy-curated","region":"Ladakh","season":"June–September",
           "tags":["Mountain"],"start":{"name":"A","coord":{"lat":34.1,"lon":77.5}},"end":{"name":"B","coord":{"lat":34.2,"lon":77.6},"km":20},
           "stops":[],"geometry":[{"lat":34.1,"lon":77.5},{"lat":34.2,"lon":77.6}],"road_km":21.5,"drive_minutes":40},
          {"id":"rt-broken","title":"no geometry"},
          {"id":"rt-line","title":"one point","summary":"","source":"x","tags":[],"start":{"name":"A","coord":{"lat":1,"lon":1}},
           "end":{"name":"B","coord":{"lat":1,"lon":1}},"stops":[],"geometry":[{"lat":1,"lon":1}],"road_km":1,"drive_minutes":1}
        ]}
        """
        let r = DiscoverSeed.decodeRoutes(Data(json.utf8))
        #expect(r.count == 1)                      // broken and single-point records are skipped, not fatal
        #expect(r.first?.estimate?.distanceM == 21_500)
        #expect(r.first?.estimate?.durationS == 2_400)
        #expect(r.first?.season == "June–September")
        #expect(r.first.flatMap(ExploreRegion.of) == .ladakh)
    }

    @Test func bundledRoutesAllHaveALineAndKnownRegion() {
        for r in DiscoverSeed.bundledRoutes {
            #expect(r.geometry.count > 1, "\(r.id) has no line")
            #expect(ExploreRegion.of(r) != nil, "\(r.id) has unknown region \(r.region ?? "nil")")
            #expect(r.source.contains("Apple Maps"))
        }
    }

    @Test func placesGroupIntoRiderRegions() {
        #expect(ExploreRegion.of(place("Leh, Ladakh")) == .ladakh)
        #expect(ExploreRegion.of(place("Lahaul and Spiti, Himachal Pradesh")) == .spiti)
        #expect(ExploreRegion.of(place("Kinnaur, Himachal Pradesh")) == .spiti)
        #expect(ExploreRegion.of(place("Kullu, Himachal Pradesh")) == .himachal)
        #expect(ExploreRegion.of(place("Darjeeling, West Bengal")) == .northeast)
        #expect(ExploreRegion.of(place("Kolkata, West Bengal")) == nil)
        #expect(ExploreRegion.of(place("East Khasi Hills, Meghalaya")) == .northeast)
    }

    @Test func reviewsPersistAndSummariseWithoutPlaceholders() {
        let suite = "reviews-test-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        defer { d.removePersistentDomain(forName: suite) }
        let s = DiscoverReviewStore(defaults: d)
        #expect(s.summary(for: "p1") == nil)      // no reviews → no rating shown
        s.add(DiscoverReview(targetId: "p1", rating: 9, text: "  great  ", author: "A"))
        s.add(DiscoverReview(targetId: "p1", rating: 3, text: "", author: "B"))
        s.add(DiscoverReview(targetId: "p2", rating: 1, text: "", author: "C"))
        #expect(s.summary(for: "p1")?.count == 2)
        #expect(s.summary(for: "p1")?.average == 4) // 9 is clamped to 5
        #expect(s.reviews(for: "p1").contains { $0.text == "great" })
        // Survives a restart.
        let again = DiscoverReviewStore(defaults: d)
        #expect(again.reviews(for: "p1").count == 2)
        again.delete(again.reviews(for: "p2")[0].id)
        #expect(DiscoverReviewStore(defaults: d).summary(for: "p2") == nil)
    }

    @Test func mapsAndDiagramsAreNotUsedAsPlacePhotos() {
        let map = PhotoRef(source: .remote(URL(string: "https://upload.wikimedia.org/x/Kashmir_map.jpg")!), credit: "x",
                           descriptionUrl: URL(string: "https://commons.wikimedia.org/wiki/File:Kashmir_map.jpg"))
        let real = PhotoRef(source: .remote(URL(string: "https://upload.wikimedia.org/x/Pangong_Tso_2.jpg")!), credit: "x",
                            descriptionUrl: URL(string: "https://commons.wikimedia.org/wiki/File:Pangong_Tso_2.jpg"))
        let p = DiscoverSeed.withoutNonPhotos(place("Leh, Ladakh", photos: [map, real]))
        #expect(p.photos.count == 1)
        #expect(p.photos.first?.descriptionUrl?.lastPathComponent == "File:Pangong_Tso_2.jpg")
        // Nothing shipped still carries a map as its photo.
        #expect(!DiscoverSeed.places.contains { $0.photos.contains { $0.descriptionUrl?.lastPathComponent.lowercased().hasSuffix("_map.jpg") == true } })
    }
}
