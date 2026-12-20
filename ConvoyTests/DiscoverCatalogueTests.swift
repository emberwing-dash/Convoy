// DiscoverCatalogueTests.swift — the nationwide Discover data foundation:
// catalogue loading, the nearby-services response format, and ranker performance at catalogue scale.
import Testing
import Foundation
@testable import Convoy

@Suite("Discover · catalogue data")
struct DiscoverCatalogueTests {

    @Test func embeddedCuratedPlacesAreAllStillLoaded() {
        #expect(DiscoverSeed.embedded.count == 490)
        let ids = Set(DiscoverSeed.places.map(\.id))
        #expect(DiscoverSeed.embedded.allSatisfy { ids.contains($0.id) })
        // Merged catalogue never holds the same id twice.
        #expect(ids.count == DiscoverSeed.places.count)
    }

    @Test func bundledCatalogueDecodesWhenShipped() {
        // When discover_places.json ships, it adds places on top of the embedded 490.
        guard DiscoverSeed.catalogueURL != nil else { return }
        #expect(DiscoverSeed.bundled.count > 0)
        #expect(DiscoverSeed.places.count == 490 + DiscoverSeed.bundled.filter { b in
            !DiscoverSeed.embedded.contains { $0.id == b.id } }.count)
        #expect(DiscoverSeed.bundled.allSatisfy { $0.coord.isValid })
    }

    @Test func oneBadRecordDoesNotDropTheCatalogue() throws {
        let json = """
        {"schema":"convoy.discoverPlaces/2","places":[
          {"id":"osm-n1","name":"Jog Falls","region":"Shivamogga, Karnataka","category":"waterfall",
           "coord":{"lat":14.2294,"lon":74.8125},"summary":"Waterfall","photos":[],"facts":[],"tags":[],
           "fame":0.7,"popularity":null,"isClosed":false,"source":"osm","source_url":"https://www.openstreetmap.org/node/1"},
          {"id":"osm-n2","name":"Future thing","region":"Goa","category":"someNewCategory",
           "coord":{"lat":15.5,"lon":73.8},"summary":"","photos":[],"facts":[],"tags":[],"isClosed":false,"source":"osm"},
          {"id":"osm-r3","name":"Kaziranga","region":"Golaghat, Assam","category":"nationalPark",
           "coord":{"lat":26.6,"lon":93.4},"summary":"National park","photos":[],"facts":[],"tags":[],"isClosed":false,"source":"osm"}
        ]}
        """
        let places = DiscoverSeed.decodeCatalogue(Data(json.utf8))
        #expect(places.map(\.id) == ["osm-n1", "osm-r3"])
        #expect(places.last?.category == .nationalPark)
        // A bare array works too.
        let bare = DiscoverSeed.decodeCatalogue(Data("[]".utf8))
        #expect(bare.isEmpty)
    }

    @Test func nearbyServicesResponseDecodes() throws {
        // A real response from public.discover_nearby_services (local test database).
        let json = """
        [{"id": "osm-n4370810245", "fame": null, "name": "IMTART Hospital", "tags": [], "coord": {"lat": 27.469418, "lon": 89.638521},
          "facts": [], "photos": [], "region": "Nearby", "source": "osm", "summary": "", "category": "hospital", "isClosed": false,
          "popularity": null, "source_url": "https://www.openstreetmap.org/node/4370810245",
          "attribution": "© OpenStreetMap contributors (ODbL)", "distance_km": 0.38, "source_license": "ODbL-1.0"},
         {"id": "osm-w437550224", "fame": null, "name": "BOD", "tags": [], "coord": {"lat": 27.478331, "lon": 89.639391},
          "facts": [{"label": "Hours", "value": "24/7"}, {"label": "Diesel", "value": "yes"}], "photos": [], "region": "Nearby",
          "source": "osm", "summary": "", "category": "fuel", "isClosed": false, "popularity": null,
          "source_url": "https://www.openstreetmap.org/way/437550224", "attribution": "© OpenStreetMap contributors (ODbL)",
          "distance_km": 0.62, "source_license": "ODbL-1.0"}]
        """
        let center = Coord(lat: 27.4728, lon: 89.6390)
        let results = NearbyServicesRepository.decode(Data(json.utf8), center: center)
        #expect(results.count == 2)
        #expect(results.map(\.place.category) == [.hospital, .fuel])
        #expect(results.first?.distanceKm == 0.38)
        #expect(results.last?.place.facts.contains { $0.label == "Diesel" } == true)
        #expect(NearbyServicesRepository.decode(Data("not json".utf8), center: center).isEmpty)
    }
}

/// Resident memory of this process (the test host = the app), in MB.
func residentMB() -> Double {
    var info = mach_task_basic_info()
    var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size) / 4
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) }
    }
    return kr == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : -1
}

@MainActor
@Suite("Discover · catalogue load cost", .serialized)
struct DiscoverCatalogueLoadTests {

    @Test func bundledCatalogueDecodeTimeAndMemory() throws {
        guard let url = DiscoverSeed.catalogueURL else { return }
        let data = try Data(contentsOf: url)
        let before = residentMB()
        let start = Date()
        let places = DiscoverSeed.decodeCatalogue(data)
        let seconds = Date().timeIntervalSince(start)
        let grew = residentMB() - before
        print("[Discover load] file \(String(format: "%.1f", Double(data.count) / 1_048_576)) MB · \(places.count) places · "
              + "decode \(String(format: "%.2f", seconds)) s · memory +\(String(format: "%.0f", grew)) MB")
        #expect(places.count > 1_000)
        #expect(seconds < 5, "decoding took \(seconds)s")
        #expect(grew < 400, "memory grew by \(grew) MB")
    }

    @Test func offlineFirstLaunchShowsBundledCatalogue() async {
        let cache = FileManager.default.temporaryDirectory.appending(path: "discover-offline-\(UUID().uuidString).json")
        let store = DiscoverStore(cacheFile: cache)            // no cache file exists yet
        store.setOnlineForTesting(false)
        await store.load()
        #expect(store.phase == .loaded)
        #expect(store.places.count >= DiscoverSeed.places.count, "offline must still show the on-device catalogue")
        #expect(store.offlineNote?.contains("Ride times") == true)
        #expect(!FileManager.default.fileExists(atPath: cache.path), "an offline load must not overwrite the cache")
    }

    @Test func bundledCatalogueDoesNotRepeatCuratedPlaces() {
        func norm(_ s: String) -> String { s.lowercased().filter(\.isLetter) }
        let curated = DiscoverSeed.embedded
        let bundledOnly = DiscoverSeed.places.dropFirst(curated.count)
        let repeats = bundledOnly.filter { b in
            curated.contains { norm($0.name) == norm(b.name) && $0.coord.distanceKm(to: b.coord) < 2 }
        }
        #expect(repeats.isEmpty, "bundled copies of curated places: \(repeats.prefix(5).map(\.name))")
        #expect(DiscoverSeed.places.allSatisfy { $0.name.contains(where: \.isLetter) }, "every place name has letters")
    }

    @Test func discoverStoreLoadsAndRanksNationwideCatalogue() async {
        let cache = FileManager.default.temporaryDirectory.appending(path: "discover-test-\(UUID().uuidString).json")
        let store = DiscoverStore(cacheFile: cache)
        let start = Date()
        await store.load()
        let loaded = Date().timeIntervalSince(start)
        await store.setOrigin(DiscoveryOrigin(name: "Chennai, Tamil Nadu", coord: Coord(lat: 13.0827, lon: 80.2707), isCurrentLocation: false))
        let t2 = Date()
        let near = store.placesNear()
        let ranked = Date().timeIntervalSince(t2)
        print("[Discover load] store places \(store.places.count) · load \(String(format: "%.2f", loaded)) s · "
              + "near-you ranking \(String(format: "%.2f", ranked)) s (\(near.items.count) shown, radius \(near.radiusKm ?? 0) km) · "
              + "resident \(String(format: "%.0f", residentMB())) MB")
        #expect(store.places.count >= DiscoverSeed.places.count)
        #expect(!near.items.isEmpty)
        #expect(ranked < 2)
        try? FileManager.default.removeItem(at: cache)
    }
}

@Suite("Discover · ranker at catalogue scale")
struct DiscoverRankerScaleTests {

    /// Deterministic pseudo-random candidates across India, with clusters to create near-duplicates.
    static func candidates(_ n: Int, seed: UInt64 = 7) -> [RankCandidate] {
        var rng = SeededRandom(seed: seed)
        let cats = PlaceCategory.scenicTypes
        return (0..<n).map { i in
            let clustered = i % 5 == 0 && i > 0
            let lat = clustered ? 12.97 + Double(i % 50) * 0.0011 : Double.random(in: 8...35, using: &rng)
            let lon = clustered ? 77.59 + Double(i % 7) * 0.0009 : Double.random(in: 69...96, using: &rng)
            return RankCandidate(id: "c\(i)", category: cats[i % cats.count], coord: Coord(lat: lat, lon: lon),
                                 popularity: nil, fame: Double(i % 100) / 100, scenic: 0.8, rideKm: nil)
        }
    }

    /// The pre-grid implementation, kept here as the reference behaviour.
    static func bruteForce(_ items: [RankCandidate], config: RankingConfig) -> [String] {
        var kept: [RankCandidate] = []
        for c in items.sorted(by: { ($0.popularity ?? $0.fame ?? 0) > ($1.popularity ?? $1.fame ?? 0) }) {
            guard c.isValid, c.coord.isValid, !c.isClosed, !kept.contains(where: { $0.id == c.id }) else { continue }
            if kept.contains(where: { $0.coord.distanceKm(to: c.coord) * 1000 < config.dedupeMeters }) { continue }
            kept.append(c)
        }
        return kept.map(\.id)
    }

    @Test func gridDedupeMatchesTheOriginalCheck() {
        let items = Self.candidates(3_000)
        let config = RankingConfig.standard
        let grid = DiscoveryRanker.filter(items, history: HistorySnapshot(), now: .now, config: config).map(\.id)
        #expect(grid == Self.bruteForce(items, config: config))
        #expect(grid.count < items.count)   // the clusters really produced near-duplicates
    }

    @Test func nationwideCatalogueRanksQuickly() {
        let items = Self.candidates(40_000)
        let start = Date()
        let kept = DiscoveryRanker.filter(items, history: HistorySnapshot(), now: .now, config: .standard)
        var rng = SeededRandom(seed: 1)
        let ranked = DiscoveryRanker.rank(items, origin: Coord(lat: 13.08, lon: 80.27), mode: .anywhere,
                                          history: HistorySnapshot(), rng: &rng)
        let seconds = Date().timeIntervalSince(start)
        #expect(!kept.isEmpty)
        #expect(ranked.ids.count == RankingConfig.standard.maxRanked)
        #expect(seconds < 3, "filter + rank of 40k places took \(seconds)s")
    }
}
