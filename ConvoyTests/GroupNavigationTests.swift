// GroupNavigationTests.swift — signing, honest positions, distances, separation, consent, detours, nearby and SOS.
import Testing
import Foundation
import CoreLocation
@testable import Convoy

private let home = Coord(lat: 13.0, lon: 80.0)
/// `north`/`east` metres from `home`.
private func at(_ north: Double, _ east: Double = 0) -> Coord {
    Coord(lat: 13.0 + north / 111_195, lon: 80.0 + east / (111_195 * cos(13.0 * .pi / 180)))
}
private func fix(_ c: Coord, accuracy: Double = 5, age: TimeInterval = 0, speed: Double = 10, now: Date = .now) -> CLLocation {
    CLLocation(coordinate: c.cl, altitude: 0, horizontalAccuracy: accuracy, verticalAccuracy: 5, course: 0, speed: speed,
               timestamp: now.addingTimeInterval(-age))
}
private func live(_ id: UUID, _ c: Coord, sent: Date = .now, accuracy: Double? = 5, fixAge: Double? = 0) -> RiderLiveLocation {
    RiderLiveLocation(userId: id, name: "Rider", latitude: c.lat, longitude: c.lon, heading: 0, speedKmh: 30,
                      timestamp: sent.timeIntervalSince1970, course: nil, accuracy: accuracy, fixAge: fixAge)
}

@Suite struct LiveSigningTests {
    let ride = UUID(), a = UUID(), b = UUID()
    private func open(_ m: SignedLiveMessage, key: String, ride r: UUID? = nil, epoch: Int = 3, event: String = "location") -> RiderLiveLocation? {
        LiveSigner.open(RiderLiveLocation.self, m, publicKey: key, event: event, rideId: r ?? ride, epoch: epoch)
    }

    @Test func realMessageOpens() throws {
        let s = LiveSigner()
        let m = try #require(s.seal(live(a, home), from: a, event: "location", rideId: ride, epoch: 3))
        #expect(open(m, key: s.publicKey)?.userId == a)
    }
    @Test func anotherMembersKeyCannotSignForMe() throws {
        let alice = LiveSigner(), mallory = LiveSigner()
        let forged = try #require(mallory.seal(live(a, home), from: a, event: "location", rideId: ride, epoch: 3))
        #expect(open(forged, key: alice.publicKey) == nil)
    }
    @Test func messagesDontMoveBetweenRidesSessionsOrEvents() throws {
        let s = LiveSigner()
        let m = try #require(s.seal(live(a, home), from: a, event: "location", rideId: ride, epoch: 3))
        #expect(open(m, key: s.publicKey, ride: UUID()) == nil)
        #expect(open(m, key: s.publicKey, epoch: 4) == nil)
        #expect(open(m, key: s.publicKey, event: "ride_event") == nil)
        #expect(open(m, key: "not a key") == nil)
    }
}

@Suite(.serialized) @MainActor struct LiveReceiveTests {
    let me = UUID(), a = UUID()
    private func manager() -> RideLiveLocationManager {
        let m = RideLiveLocationManager()
        m.allowedSenders = [me, a]
        return m
    }

    @Test func oldFixIsNotShownAsLive() throws {
        let m = manager()
        m.receive(live(a, home, fixAge: 60), me: me)
        #expect(m.freshness(of: a) == .offline)
        #expect(m.visibleRiders.isEmpty)
    }
    @Test func duplicatesAndOutOfOrderChangeNothing() {
        let m = manager(), t = Date()
        m.receive(live(a, at(100), sent: t), me: me)
        m.receive(live(a, at(500), sent: t), me: me)
        m.receive(live(a, at(900), sent: t.addingTimeInterval(-5)), me: me)
        #expect(m.otherRidersLocations[a]?.latitude == at(100).lat)
    }
    @Test func outsidersAndImpossiblePositionsAreIgnored() {
        let m = manager(), stranger = UUID()
        m.receive(live(stranger, home), me: me)
        m.receive(live(a, Coord(lat: 0, lon: 0)), me: me)
        m.receive(live(a, Coord(lat: 95, lon: 80)), me: me)
        #expect(m.otherRidersLocations.isEmpty)
    }
    @Test func aWrongClockOnTheOtherPhoneDoesNotMatter() {
        for skew in [-3_600.0, 100, 7_200] {
            let m = manager()
            m.receive(live(a, home, sent: Date().addingTimeInterval(skew)), me: me)
            #expect(m.freshness(of: a) == .live)
            m.receive(live(a, at(10), sent: Date().addingTimeInterval(skew + 0.5)), me: me)
            #expect((m.secondsSinceHeard(a) ?? 99) < 2)
        }
    }
    @Test func fiveRidersAreAllTracked() {
        let m = RideLiveLocationManager(), ids = (0..<5).map { _ in UUID() }
        m.allowedSenders = Set(ids + [me])
        for (i, id) in ids.enumerated() { m.receive(live(id, at(Double(i) * 100)), me: me) }
        #expect(m.visibleRiders.count == 5)
    }
    @Test func losingAccessForgetsEverybody() async {
        let m = manager()
        m.receive(live(a, home), me: me)
        await m.accessEnded()
        #expect(m.otherRidersLocations.isEmpty && m.allowedSenders.isEmpty && m.connection == .denied)
        m.receive(live(a, at(5), sent: .now.addingTimeInterval(3)), me: me)
        #expect(m.otherRidersLocations.isEmpty)
    }
    @Test func riderWhoStoppedSharingIsRemovedAndStaysAway() {
        let m = RideLiveLocationManager()
        func s(_ sharing: Bool) -> LiveSession {
            LiveSession(membership: "accepted", epoch: 1, topic: "t", open: true, riders: [
                .init(userId: me, name: "Me", status: nil, sharing: true, inNavigation: true, left: false, key: "k"),
                .init(userId: a, name: "A", status: nil, sharing: sharing, inNavigation: true, left: false, key: "k")])
        }
        m.adopt(s(true))
        m.receive(live(a, home), me: me)
        #expect(m.otherRidersLocations[a] != nil)
        m.adopt(s(false))
        #expect(m.otherRidersLocations[a] == nil)
        m.receive(live(a, at(5), sent: .now.addingTimeInterval(5)), me: me)
        #expect(m.otherRidersLocations[a] == nil)
    }
}

@Suite struct LiveLocationRuleTests {
    let now = Date()
    @Test func badFixesAreNeverSent() {
        #expect(LiveLocationRules.rejection(fix(home, now: now), previous: nil, now: now) == nil)
        #expect(LiveLocationRules.rejection(fix(home, accuracy: -1, now: now), previous: nil, now: now) == .invalid)
        #expect(LiveLocationRules.rejection(fix(home, accuracy: 400, now: now), previous: nil, now: now) == .inaccurate)
        #expect(LiveLocationRules.rejection(fix(home, age: 40, now: now), previous: nil, now: now) == .old)
        #expect(LiveLocationRules.rejection(fix(Coord(lat: 0, lon: 0), now: now), previous: nil, now: now) == .invalid)
        #expect(LiveLocationRules.rejection(fix(at(5_000), now: now), previous: fix(home, age: 2, now: now), now: now) == .jump)
    }
    @Test func sendsLessWhenStillAndInBigGroups() {
        let small = LiveLocationRules.interval(moving: true, riders: 3, lowPower: false)
        let big = LiveLocationRules.interval(moving: true, riders: 60, lowPower: false)
        let still = LiveLocationRules.interval(moving: false, riders: 3, lowPower: false)
        #expect(small < big && big < still)
        #expect(LiveLocationRules.interval(moving: true, riders: 3, lowPower: true) > small)
        // Even the slowest rate keeps a rider "live".
        #expect(still < LiveFreshness.liveWindow / 2)
    }
}

@Suite struct RiderDistanceTests {
    private func f(_ c: Coord, _ acc: Double = 5, _ age: Double = 0) -> RiderDistance.Fix { .init(coord: c, accuracy: acc, age: age) }

    @Test func roundsByDistance() {
        #expect(RiderDistance.between(f(home), f(at(63))).text == "60 m")
        #expect(RiderDistance.between(f(home), f(at(372))).text == "350 m")
        #expect(RiderDistance.between(f(home), f(at(2_340))).text == "2.3 km")
        #expect(RiderDistance.between(f(home), f(at(23_400))).text == "23 km")
    }
    @Test func neverMoreExactThanGPS() {
        #expect(RiderDistance.between(f(home, 40), f(at(35), 40)) == .nearby)
        #expect(RiderDistance.between(f(home, 80), f(at(620), 80)).text?.hasPrefix("About") == true)
        #expect(RiderDistance.between(f(home), f(at(300), 5, 90)) == .unknown)
        #expect(RiderDistance.between(nil, f(home)) == .unknown)
        #expect(RiderDistance.between(f(home), f(at(300), 900)) == .unknown)
    }
    @Test func positionIsRelativeToTheViewer() {
        #expect(RelativePosition.of(at(500), from: home, course: 0) == .ahead)
        #expect(RelativePosition.of(home, from: at(500), course: 0) == .behind)
        #expect(RelativePosition.of(at(0, 500), from: home, course: 0) == .right)
        #expect(RelativePosition.of(at(0, 500), from: home, course: nil) == .compass("east"))
    }
    @Test func aheadFollowsTheRoadNotTheCompass() {
        // A hairpin: the rider further along the road is physically south of me.
        let road = [home, at(1_000), at(1_000, 400), at(0, 400)], cum = PackGeometry.cumulativeLengths(road)
        #expect(RelativePosition.of(at(200, 400), from: at(800), course: 0, route: road, cumulative: cum) == .ahead)
    }
}

@Suite struct SeparationEngineTests {
    let a = UUID(), b = UUID(), c = UUID(), t0 = Date(timeIntervalSince1970: 1_000_000)
    private func obs(_ id: UUID, _ s: PackStatus, speed: Double = 12) -> SeparationEngine.Observation { .init(id: id, status: s, speed: speed) }
    /// Runs every 4 s from `from` to `to`; returns the events.
    private func run(_ e: inout SeparationEngine, _ from: Double, _ to: Double, _ o: [SeparationEngine.Observation]) -> [SeparationEngine.Event] {
        stride(from: from, through: to, by: 4).flatMap { e.update(o, roster: [a, b, c], now: t0.addingTimeInterval($0)) }
    }
    private func separated(_ e: [SeparationEngine.Event]) -> Int { e.filter { if case .separated = $0 { true } else { false } }.count }

    /// Everybody has been riding together for a while before second 0.
    private func together(_ e: inout SeparationEngine) {
        _ = run(&e, -60, -4, [obs(a, .withGroup), obs(b, .withGroup), obs(c, .withGroup)])
    }

    @Test func oneAlertThenRegroupedOnce() {
        var e = SeparationEngine()
        together(&e)
        let far = [obs(a, .withGroup), obs(b, .withGroup), obs(c, .behind(gap: 1_200))]
        #expect(run(&e, 0, 24, far).isEmpty)                 // not yet: could be a blip
        #expect(separated(run(&e, 28, 300, far)) == 1)       // told once, not every few seconds
        #expect(e.states[c]?.level == .falling)
        let near = [obs(a, .withGroup), obs(b, .withGroup), obs(c, .withGroup)]
        let back = run(&e, 304, 400, near)
        #expect(back == [.regrouped(id: c)])
        #expect(e.states[c]?.level == .together)
    }
    @Test func shortBlipsNeverAlert() {
        var e = SeparationEngine(), all: [SeparationEngine.Event] = []
        for k in 0..<20 {
            let t = Double(k) * 24
            all += run(&e, t, t + 8, [obs(a, .withGroup), obs(c, .behind(gap: 1_000))])
            all += run(&e, t + 12, t + 20, [obs(a, .withGroup), obs(c, .withGroup)])
        }
        #expect(all.isEmpty)
    }
    @Test func trafficLightNeedsLonger() {
        var e = SeparationEngine()
        together(&e)
        let waiting = [obs(a, .withGroup), obs(b, .withGroup), obs(c, .behind(gap: 900), speed: 0)]
        #expect(run(&e, 0, 112, waiting).isEmpty)
        #expect(separated(run(&e, 116, 180, waiting)) == 1)
    }
    @Test func groupBreakIsNotSeparation() {
        var e = SeparationEngine()
        let stop = [obs(a, .withGroup, speed: 0), obs(b, .withGroup, speed: 0), obs(c, .behind(gap: 1_500))]
        #expect(run(&e, 0, 300, stop).isEmpty)
    }
    @Test func offlineIsUnavailableNeverSeparated() {
        var e = SeparationEngine()
        _ = run(&e, 0, 20, [obs(a, .withGroup), obs(b, .withGroup), obs(c, .withGroup)])
        #expect(run(&e, 24, 600, [obs(a, .withGroup), obs(b, .withGroup)]).isEmpty)
        #expect(e.states[c]?.level == .unavailable)
    }
    @Test func plannedSplitIsSilentUntilTheyAreBack() {
        var e = SeparationEngine()
        e.markIntended(c)
        let far = [obs(a, .withGroup), obs(b, .withGroup), obs(c, .apart(gap: 3_000))]
        #expect(run(&e, 0, 300, far).isEmpty)
        #expect(e.states[c]?.level == .separated)
        _ = run(&e, 304, 340, [obs(a, .withGroup), obs(b, .withGroup), obs(c, .withGroup)])
        #expect(!e.intended.contains(c))
    }
    @Test func distancesFollowTheGroupsSpeed() {
        let road = SeparationConfig.road
        #expect(road.adapted(toSpeed: nil) == road)
        #expect(road.adapted(toSpeed: 3).falling == 500)            // slow town traffic: never below 500 m
        #expect(road.adapted(toSpeed: 40 / 3.6).falling == 850)
        #expect(road.adapted(toSpeed: 60 / 3.6).falling == 1_250)
        #expect(road.adapted(toSpeed: 110 / 3.6).falling == 1_500)  // highway: never above 1.5 km
        let fast = road.adapted(toSpeed: 30)
        #expect(fast.slight < fast.falling && fast.falling < fast.separated)
        #expect(road.tuned(["falling_m": 1_000]).adapted(toSpeed: nil).falling == 1_000)
    }
    @Test func trafficLightDoesNotChangeTheDistance() {
        var p = GroupPace()
        for t in stride(from: 0.0, through: 60, by: 4) { p.update([25, 25, 24], now: t0.addingTimeInterval(t)) }
        for t in stride(from: 64.0, through: 180, by: 4) { p.update([0, 0, 0], now: t0.addingTimeInterval(t)) }
        #expect((p.speed ?? 0) > 24)
        for t in stride(from: 184.0, through: 800, by: 4) { p.update([9, 9, 9], now: t0.addingTimeInterval(t)) }
        #expect((p.speed ?? 0) < 10)                                // settles on town speed
    }
    @Test func catchingUpIsLeftAlone() {
        var e = SeparationEngine(), all: [SeparationEngine.Event] = []
        together(&e)
        for t in stride(from: 0.0, through: 120, by: 4) {            // 2 km back, closing 9 m every second
            all += e.update([obs(a, .withGroup), obs(b, .withGroup), obs(c, .behind(gap: 2_000 - t * 9))], roster: [a, b, c], now: t0.addingTimeInterval(t))
        }
        #expect(all.isEmpty)
        #expect(e.states[c]?.level == .falling)                      // the riders list still says so
    }
    @Test func remindsOnlyWhenMuchWorse() {
        var e = SeparationEngine()
        together(&e)
        func far(_ m: Double) -> [SeparationEngine.Observation] { [obs(a, .withGroup), obs(b, .withGroup), obs(c, .behind(gap: m))] }
        #expect(separated(run(&e, 0, 600, far(1_000))) == 1)
        #expect(run(&e, 604, 2_400, far(1_200)).isEmpty)             // half an hour of the same gap is not news
        #expect(separated(run(&e, 2_404, 2_600, far(1_600))) == 1)
    }
    @Test func ridingAheadNeedsAWiderGap() {
        var e = SeparationEngine()
        together(&e)
        #expect(run(&e, 0, 300, [obs(a, .withGroup), obs(b, .withGroup), obs(c, .ahead(gap: 1_000))]).isEmpty)
        #expect(separated(run(&e, 304, 400, [obs(a, .withGroup), obs(b, .withGroup), obs(c, .ahead(gap: 1_300))])) == 1)
    }
    @Test func stillRidingToTheGroupGetsLonger() {
        var e = SeparationEngine()
        let late = [obs(a, .withGroup), obs(b, .withGroup), obs(c, .behind(gap: 3_000))]
        #expect(run(&e, 0, 176, late).isEmpty)
        #expect(separated(run(&e, 180, 240, late)) == 1)
    }
    @Test func organiserGetsOneMessageForEverybody() {
        var b1 = AlertBundler()
        func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }
        #expect(b1.update(new: [a], stillApart: [a], now: at(0)).isEmpty)
        #expect(b1.update(new: [b], stillApart: [a, b], now: at(4)).isEmpty)
        #expect(b1.update(new: [], stillApart: [a, b], now: at(8)) == [a, b])
        #expect(b1.update(new: [c], stillApart: [a, b, c], now: at(12)).isEmpty)
        #expect(b1.update(new: [], stillApart: [a, b, c], now: at(60)).isEmpty)   // too soon after the last one
        #expect(b1.update(new: [], stillApart: [a, b, c], now: at(98)) == [c])
        _ = b1.update(new: [a], stillApart: [a], now: at(200))
        #expect(b1.update(new: [], stillApart: [], now: at(300)).isEmpty)          // back already: nothing to say
    }
    @Test func remoteTuningStaysSane() {
        let t = SeparationConfig.road.tuned(["falling_m": 1, "slight_m": 99_999, "cooldown_s": 0])
        #expect(t.falling == 200 && t.slight <= t.falling && t.cooldown == 60)
        #expect(SeparationConfig.road.tuned([:]) == .road)
    }
}

@Suite struct ConvoyRiderRowTests {
    let me = UUID(), a = UUID(), b = UUID()
    private func person(_ id: UUID, _ n: String, sharing: Bool = true, nav: Bool = true, left: Bool = false) -> ConvoyRider.Person {
        .init(id: id, name: n, sharing: sharing, inNavigation: nav, left: left)
    }
    private func rows(_ p: [ConvoyRider.Person], me m: UUID, at c: Coord, _ heard: [UUID: ConvoyRider.Heard],
                      _ sep: [UUID: SeparationEngine.State] = [:], sos: Set<UUID> = []) -> [ConvoyRider] {
        ConvoyRider.rows(people: p, me: .init(id: m, fix: .init(coord: c, accuracy: 5, age: 0), course: 0), heard: heard,
                         separation: sep, organiser: a, sos: sos)
    }

    @Test func eachViewerSeesTheirOwnDistances() {
        let people = [person(me, "Me"), person(a, "A"), person(b, "B")]
        let mine = rows(people, me: me, at: home, [a: .init(location: live(a, at(300)), age: 1), b: .init(location: live(b, at(2_000)), age: 1)])
        #expect(mine.map(\.id) == [a, b])
        #expect(mine[0].distanceText == "300 m ahead" && mine[1].distanceText == "2.0 km ahead")
        let bs = rows(people, me: b, at: at(2_000), [a: .init(location: live(a, at(300)), age: 1), me: .init(location: live(me, home), age: 1)])
        #expect(bs.first { $0.id == a }?.distanceText == "1.7 km behind")
    }
    @Test func oldPositionsAreNeverPresentedAsLive() {
        let r = rows([person(a, "A"), person(b, "B")], me: me, at: home,
                     [a: .init(location: live(a, at(300)), age: 30), b: .init(location: live(b, at(300)), age: 200)])
        let delayed = r.first { $0.id == a }!, gone = r.first { $0.id == b }!
        #expect(delayed.status == .delayed && delayed.distanceText == "Was 300 m ahead" && delayed.ageText == "30 s ago")
        #expect(gone.status == .unavailable && gone.distanceText == nil && gone.ageText == "3 min ago")
    }
    @Test func stagesAreKeptApart() {
        let r = rows([person(a, "A", sharing: false), person(b, "B", sharing: false, nav: false)], me: me, at: home, [:])
        #expect(r.first { $0.id == a }?.status == .notSharing)
        #expect(r.first { $0.id == b }?.status == .notStarted)
        #expect(rows([person(a, "A")], me: me, at: home, [:])[0].status == .waitingForLocation)
        #expect(rows([person(a, "A", left: true)], me: me, at: home, [:])[0].status == .left)
    }
    @Test func attentionFirst() {
        let people = [person(a, "A"), person(b, "B")]
        let heard: [UUID: ConvoyRider.Heard] = [a: .init(location: live(a, at(50)), age: 1), b: .init(location: live(b, at(-3_000)), age: 1)]
        let sep = [b: SeparationEngine.State(level: .separated, side: .behind, gap: 3_000, since: Date().addingTimeInterval(-240), seenAt: .now)]
        let r = rows(people, me: me, at: home, heard, sep)
        #expect(r[0].id == b && r[0].statusText == "Separated, behind for 4 min")
        #expect(ConvoyRider.summary(r) == "B is behind")
        #expect(rows(people, me: me, at: home, heard, sep, sos: [a])[0].status == .needsHelp)
    }
}

@Suite struct ConsentAndSessionTests {
    @Test func noAnswerMeansNoSharing() throws {
        let d = try #require(UserDefaults(suiteName: "consent-\(UUID())")), ride = UUID()
        #expect(SharingConsent.answer(for: ride, in: d) == nil)
        SharingConsent.record(true, for: ride, in: d)
        #expect(SharingConsent.answer(for: ride, in: d) == true)
        #expect(SharingConsent.answer(for: UUID(), in: d) == nil)     // only this ride
        SharingConsent.forgetAll(in: d)
        #expect(SharingConsent.answer(for: ride, in: d) == nil)
    }
    @Test func decodesTheServersAnswer() throws {
        let u = UUID()
        let json = """
        {"membership":"accepted","epoch":4,"topic":"ride_live_x_4","open":true,"phase":"active","started":true,"is_completed":false,
         "organiser_id":"\(u)","riders":[{"user_id":"\(u)","name":"Asha","status":"riding","sharing":true,"in_navigation":true,"left":false,"key":"abc"}],"sos":[]}
        """
        let s = try JSONDecoder().decode(LiveSession.self, from: Data(json.utf8))
        #expect(s.isMember && s.epoch == 4 && s.riders.first?.sharing == true && s.organiserId == u)
        let none = try JSONDecoder().decode(LiveSession.self, from: Data(#"{"membership":"none"}"#.utf8))
        #expect(!none.isMember && none.riders.isEmpty && none.topic.isEmpty)
    }
    @Test func oneWayPerAlert() {
        var p = RideAlertPrefs()
        #expect(p.delivery(.info, mapVisible: true) == .feedOnly)
        #expect(p.delivery(.important, mapVisible: true) == .card(haptic: true))
        #expect(p.delivery(.important, mapVisible: false) == .notification)
        p.haptics = false; p.quiet = false
        #expect(p.delivery(.important, mapVisible: true) == .card(haptic: false))
        #expect(p.delivery(.info, mapVisible: true) == .card(haptic: false))
        p.important = false
        #expect(p.delivery(.important, mapVisible: false) == .feedOnly)
        #expect(p.delivery(.emergency, mapVisible: false) == .notification && p.delivery(.emergency, mapVisible: true) == .card(haptic: true))
    }
}

@Suite(.serialized) @MainActor struct RouteDetourTests {
    /// 20 km straight north, a point every 100 m.
    let route = (0...200).map { at(Double($0) * 100) }
    private var steps: [NavStep] { [3_000, 9_000, 15_000, 20_000].map { NavStep(instructions: "Turn at \(Int($0))", distance: 100, coordinate: at($0)) } }
    /// Straight lines at 10 m/s, ending in an "arrive" step as Apple does.
    private let straight: RouteDetour.Directions = { a, b in
        let d = PackGeometry.distance(a, b)
        return RouteLeg(coords: [a, b], steps: [NavStep(instructions: "Go", distance: d, coordinate: a), NavStep(instructions: "Arrive", distance: 0, coordinate: b)],
                        meters: d, seconds: d / 10)
    }
    private func nearRoute(_ c: Coord, _ r: [Coord]) -> Double { r.map { PackGeometry.distance($0, c) }.min()! }

    @Test func farStopKeepsTheRouteAndTheStopsBeforeIt() async throws {
        let first = ViaStop(name: "Lunch", coord: at(6_000), planned: true), last = ViaStop(name: "View", coord: at(17_000), planned: true)
        let p = try #require(await RouteDetour.plan(place: ViaStop(name: "Fuel", coord: at(12_000, 800)), route: route, steps: steps, progress: 10,
                                                    rider: at(1_000), stops: [first, last], directions: straight))
        for s in [first.coord, at(12_000, 800), last.coord, at(20_000)] { #expect(nearRoute(s, p.route) < 60) }
        #expect(p.steps.map(\.instructions) == ["Turn at 3000", "Turn at 9000", "Go", "Stop: Fuel", "Go", "Turn at 15000", "Turn at 20000"])
        #expect(p.keptStops == 2 && !p.startsAtRider)
        // Leaves at 11.4 km and rejoins at 12.6 km: 2 × 1,000 m instead of 1,200 m.
        #expect(abs(p.addedMeters - 800) < 120)
        #expect(try #require(p.addedSeconds) > 0)
    }
    @Test func nearStopStartsAtTheRiderButNeverSkipsAnother() async throws {
        let p = try #require(await RouteDetour.plan(place: ViaStop(name: "ATM", coord: at(1_800, 200)), route: route, steps: steps, progress: 10,
                                                    rider: at(1_000), stops: [], directions: straight))
        #expect(p.startsAtRider)
        let between = ViaStop(name: "Chai", coord: at(1_500))
        let q = try #require(await RouteDetour.plan(place: ViaStop(name: "ATM", coord: at(1_800, 200)), route: route, steps: steps, progress: 10,
                                                    rider: at(1_000), stops: [between], directions: straight))
        #expect(!q.startsAtRider && nearRoute(between.coord, q.route) < 60)
    }
    @Test func noConnectionChangesNothing() async {
        let p = await RouteDetour.plan(place: ViaStop(name: "Fuel", coord: at(5_000, 500)), route: route, steps: steps, progress: 0,
                                       rider: home, stops: [], directions: { _, _ in nil })
        #expect(p == nil)
    }
    @Test func reroutingNeverPassesTheNextStop() {
        let stop = ViaStop(name: "Lunch", coord: at(3_200))
        #expect(RouteDetour.rejoin(route: route, progress: 30, rider: at(3_000, 300), stops: [stop]) == 32)
        #expect(RouteDetour.rejoin(route: route, progress: 30, rider: at(3_000, 300), stops: [])! > 32)
        // In the last kilometre the old answer was "straight to the end".
        let late = ViaStop(name: "View", coord: at(19_800))
        #expect(RouteDetour.rejoin(route: route, progress: 195, rider: at(19_500, 100), stops: [late]) == 198)
    }
    @Test func aStopCanBeTakenOutAgain() async throws {
        let p = try #require(await RouteDetour.plan(place: ViaStop(name: "Fuel", coord: at(12_000, 800)), route: route, steps: steps, progress: 0,
                                                    rider: home, stops: [], directions: straight))
        let r = try #require(await RouteDetour.without(p.stop, route: p.route, steps: p.steps, progress: 0, rider: home, stops: [p.stop], directions: straight))
        #expect(nearRoute(at(12_000, 800), r.route) > 700)
        #expect(nearRoute(at(20_000), r.route) < 60)
        #expect(!r.steps.contains { $0.instructions == "Stop: Fuel" })
    }
    @Test func doneStopsAreDropped() {
        let stops = [ViaStop(name: "Passed", coord: at(2_000)), ViaStop(name: "Here", coord: at(5_050)), ViaStop(name: "Next", coord: at(9_000))]
        #expect(RouteDetour.remaining(stops, route: route, progress: 50, rider: at(5_000)).map(\.name) == ["Next"])
    }
    @Test func routeSurvivesARestart() throws {
        let id = UUID()
        RideRoute(coords: route, steps: steps, stops: [ViaStop(name: "Fuel", coord: home)]).save(id)
        let back = try #require(RideRoute.load(id))
        #expect(back.coords.count == 201 && back.steps == back.steps && back.stops.first?.name == "Fuel")
        RideRoute.clear(id)
        #expect(RideRoute.load(id) == nil)
    }
}

@Suite struct NearbyStopTests {
    let route = (0...800).map { at(Double($0) * 100) }
    private func stop(_ id: String, _ c: Coord) -> NearbyStop { .init(id: id, name: id, category: .fuel, coord: c, meters: 0) }

    @Test func alongTheRouteOnlyAheadCloseAndOnce() {
        let cum = PackGeometry.cumulativeLengths(route)
        let found = [stop("behind", at(1_000)), stop("far off", at(20_000, 6_000)), stop("second", at(30_000, 300)),
                     stop("first", at(12_000, 100)), stop("first", at(12_000, 100)), stop("too far ahead", at(79_000))]
        let r = NearbyRoute.filter(found, route: route, cumulative: cum, progress: 100, maxDetour: 3_000)
        #expect(r.map(\.id) == ["first", "second"])
        #expect(abs(r[0].aheadMeters! - 2_000) < 60 && abs(r[0].offRouteMeters! - 100) < 10)
    }
    @Test func searchesAFewPointsOnly() {
        let s = NearbyRoute.samples(route, cumulative: PackGeometry.cumulativeLengths(route), progress: 0)
        #expect(s.points.count == 6 && s.radiusKm <= 25)
        #expect(NearbyRoute.samples([], cumulative: [], progress: 0).points.isEmpty)
    }
    @Test func onlyRealFactsAreShown() {
        var p = DiscoverPlace(id: "1", name: "Sri Tyres", region: "", category: .motoShop, coord: home, summary: "", source: "osm")
        let bare = NearbyStop(p, category: .tyres, meters: 10)
        #expect(bare.hours == nil && bare.phone == nil && bare.address == nil)
        #expect(NearbyCategory.tyres.accepts(p))
        p.name = "Royal Motors"
        #expect(!NearbyCategory.tyres.accepts(p) && NearbyCategory.repair.accepts(p))
        p.facts = [.init(label: "Hours", value: "24/7")]
        #expect(NearbyStop(p, category: .repair, meters: 1).hours == "24/7")
        #expect(NearbyStop(p, category: .repair, meters: 1).matches("royal mot"))
    }
}

@Suite @MainActor struct SOSQueueTests {
    @Test func pendingSOSKeepsItsIdAndBestPosition() throws {
        var p = SafetyStore.PendingSOS(rideId: UUID())
        let id = p.id
        p.take(fix(home, age: 30)); p.take(fix(at(100))); p.take(fix(at(900), age: 60))      // older fix doesn't win
        p.take(fix(Coord(lat: 0, lon: 0), age: -1))
        #expect(p.lat == at(100).lat)
        let back = try JSONDecoder().decode(SafetyStore.PendingSOS.self, from: JSONEncoder().encode(p))
        #expect(back.id == id && back == p)
    }
    @Test func retriesSoonAndGivesUpAfterTwoHours() {
        #expect((1...8).map(SafetyStore.PendingSOS.delay(afterAttempt:)) == [1, 2, 4, 8, 15, 15, 15, 15])
        let p = SafetyStore.PendingSOS(pressedAt: .now.addingTimeInterval(-3 * 3_600))
        #expect(!p.isCurrent())
    }
    @Test func alertShowsHowOldThePositionIs() throws {
        let t = Date().timeIntervalSince1970
        let a = try JSONDecoder().decode(SOSAlert.self, from: Data("""
        {"id":"\(UUID())","user_id":"\(UUID())","name":"Asha","ride_id":null,"lat":13.0,"lon":80.0,"accuracy":12,"fix_at":\(t - 420),"created_at":\(t)}
        """.utf8))
        #expect(a.positionAge() == "7 min ago" && a.coordinate != nil && a.rideId == nil)
    }
}
