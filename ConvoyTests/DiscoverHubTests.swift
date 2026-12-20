// DiscoverHubTests.swift — location-aware routes, collections, scenic lists, Surprise variety, detail-page rules.
import Testing
import Foundation
@testable import Convoy

@Suite("Discover · hubs and location")
@MainActor
struct DiscoverHubTests {
    private let agartala = Coord(lat: 23.8315, lon: 91.2868)

    private func p(_ id: String, _ name: String, _ cat: PlaceCategory, _ c: Coord, photo: Bool = false, summary: String = "") -> DiscoverPlace {
        DiscoverPlace(id: id, name: name, region: "West Tripura, Tripura", category: cat, coord: c, summary: summary,
                      photos: photo ? [PhotoRef(source: .remote(URL(string: "https://upload.wikimedia.org/x/\(id).jpg")!), credit: "c")] : [],
                      source: "test")
    }

    @Test func appCatalogueHasNoSampleData() async {
        let repo = SupabaseDiscoverRepository()
        let routes = try? await repo.routes(RouteQuery(limit: 500)).items
        let places = try? await repo.places(PlaceQuery(limit: 200_000)).items
        #expect(routes?.contains { $0.id == "delhi-meerut-nh34" } == false)
        #expect(routes?.allSatisfy { $0.source.hasPrefix("convoy-curated") } == true)
        #expect(places?.contains { $0.source == "mock" } == false)
    }

    @Test func routesFromAgartalaNeverShowFarCitiesAsNear() async {
        let store = DiscoverStore(repo: SupabaseDiscoverRepository(), cacheFile: URL.temporaryDirectory.appending(path: "hub-\(UUID()).json"))
        await store.load()
        await store.setOrigin(DiscoveryOrigin(name: "Agartala, Tripura", coord: agartala))
        let b = store.routeBands()
        #expect(b.near.first?.title.contains("Agartala") == true)
        #expect((b.near + b.reach).allSatisfy { $0.start.coord.distanceKm(to: agartala) <= 500 })
        #expect(!(b.near + b.reach).contains { $0.title.contains("Delhi") || $0.title.contains("Chandigarh") })
        let weekend = store.routes(in: RouteShelf.weekend)
        #expect(weekend.near.allSatisfy { $0.start.coord.distanceKm(to: agartala) <= 500 })
    }

    @Test func shelvesFollowRoadDistanceAndTags() {
        func route(_ km: Double, _ tags: [String]) -> DiscoverRoute {
            var r = DiscoverSeed.decodeRoutes(Data("""
            {"routes":[{"id":"r","title":"t","summary":"","source":"convoy-curated","tags":\(tags.map { "\"\($0)\"" }),
             "start":{"name":"A","coord":{"lat":1,"lon":1}},"end":{"name":"B","coord":{"lat":1.5,"lon":1.5}},"stops":[],
             "geometry":[{"lat":1,"lon":1},{"lat":1.5,"lon":1.5}],"road_km":\(km),"drive_minutes":60}]}
            """.utf8))[0]
            r.tags = tags
            return r
        }
        #expect(RouteShelf.short.matches(route(90, [])))
        #expect(!RouteShelf.short.matches(route(200, [])))
        #expect(RouteShelf.weekend.matches(route(300, [])))
        #expect(RouteShelf.long.matches(route(600, [])))
        #expect(RouteShelf.highPass.matches(route(400, ["high pass"])))
        #expect(RouteShelf.coastal.matches(route(100, ["coastal"])))
        #expect(!RouteShelf.coastal.matches(route(100, ["mountain"])))
    }

    @Test func duplicatesByNameKeepThePhotoCopy() {
        let a = p("a", "Ujjayanta Palace", .fort, agartala), b = p("b", "Ujjayanta Palace", .historical, Coord(lat: 23.832, lon: 91.287), photo: true)
        let far = p("c", "Ujjayanta Palace", .fort, Coord(lat: 26, lon: 91))
        let out = DiscoverStore.withoutNameDuplicates([a, b, far])
        #expect(out.map(\.id).sorted() == ["b", "c"])
    }

    @Test func surpriseNeverRepeatsAKindBackToBack() {
        let c = agartala
        let ps = (0..<6).map { p("w\($0)", "W\($0)", .waterfall, c) } + (0..<3).map { p("l\($0)", "L\($0)", .lake, c) } + [p("v", "V", .viewpoint, c)]
        let out = DiscoverStore.diversified(ps)
        #expect(out.count == ps.count)
        let kinds = out.prefix(6).map { ScenicKind.of($0.category) }
        #expect(zip(kinds, kinds.dropFirst()).allSatisfy { $0 != $1 })
    }

    @Test func sharedCommonsPhotoKeptOnlyOnce() {
        let ph = PhotoRef(source: .remote(URL(string: "https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/Same.jpg/1280px-Same.jpg")!), credit: "c")
        let ph2 = PhotoRef(source: .remote(URL(string: "https://upload.wikimedia.org/wikipedia/commons/a/ab/Same.jpg")!), credit: "c")
        var a = p("a", "A", .lake, agartala), b = p("b", "B", .lake, agartala)
        a.photos = [ph]; b.photos = [ph2]
        let out = DiscoverSeed.withoutSharedPhotos([a, b])
        #expect(out[0].photos.count == 1 && out[1].photos.isEmpty)
    }

    @Test func detailRulesUseOnlyRealData() {
        #expect(SeasonWindow.open("Usually open Jun–Oct") == 5...9)
        #expect(SeasonWindow.open("Open most of the year; snow can close it in winter") == nil)
        #expect(RegionRules.permit(state: "Arunachal Pradesh") != nil)
        #expect(RegionRules.permit(state: "Tripura") == nil)
        var e = p("e", "E", .mountainPass, agartala); e.facts = [.init(label: "Elevation", value: "5359 m")]
        #expect(e.elevationMetres == 5359)
        #expect(p("g", "G", .lake, agartala, summary: "Lake in West Tripura, Tripura.").cardDescription == nil)
        #expect(p("h", "H", .lake, agartala, summary: "A palace on the lake built in 1930 by the Maharaja, reached by boat.").cardDescription != nil)
    }
}
