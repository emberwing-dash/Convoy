// RallyCoordinator.swift — keeps the convoy together.
//
// Riders are ordered by distance along the planned route; wherever two neighbours are further apart than
// the split gap, the convoy is in groups ("gap chain", docs/group-ride/ARCHITECTURE_AND_PLAN.md §3). The
// largest group (tie → the organiser's, then the front-most) is the main group. Nobody assumes the organiser
// rides in front. SeparationEngine turns those observations into calm levels and rare alerts.
//
// Every phone runs the same maths on the same shared positions:
//   • the rider concerned is told, and the organiser is told who has dropped away (nobody else is alerted);
//   • everyone sees each rider's level in the Convoy Riders sheet and on the map.
// How it is told depends on what the rider is doing: one quiet banner (and at most one haptic) while the ride
// map is open, one notification when it isn't. Never both. Speech only if the rider asked for it.
//
// Distances follow the group's speed (SeparationConfig.adapted); `app_config.separation` can tune them
// without an app release. An alert waits while a turn is close, so it never competes with the next instruction.
// `PackGeometry.analyze` (v1 circle) is kept for reference and its tests.
import Foundation
import CoreLocation
import SwiftUI
import UserNotifications

// MARK: - Pure geometry (unit-tested)

/// One rider's position as the pack algorithm sees it.
struct PackFix: Hashable, Sendable {
    let id: UUID
    let name: String
    let coord: Coord
    /// Course over ground in degrees (0 = north), or nil when unknown / standing still.
    let course: Double?
    /// GPS horizontal accuracy in metres (nil = unknown, treated as exact).
    var accuracy: Double? = nil
}

/// Where a rider sits relative to the pack.
enum PackPosition: Hashable, Sendable { case inside, ahead, behind }

struct PackResult: Sendable {
    /// The rider (or, for an even count, the point between the two middle riders) at the centre.
    let centre: Coord
    let centreRiderId: UUID?
    /// Great-circle distance of each rider from the centre, in metres.
    let distance: [UUID: Double]
    /// Inside / ahead / behind for each rider (before any hysteresis).
    let position: [UUID: PackPosition]
}

enum PackGeometry {
    static let earthRadius = 6_371_000.0

    /// Haversine great-circle distance in metres.
    nonisolated static func distance(_ a: Coord, _ b: Coord) -> Double {
        let φ1 = a.lat * .pi / 180, φ2 = b.lat * .pi / 180
        let dφ = (b.lat - a.lat) * .pi / 180, dλ = (b.lon - a.lon) * .pi / 180
        let h = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// Initial bearing from a to b in degrees (0…360).
    nonisolated static func bearing(_ a: Coord, _ b: Coord) -> Double {
        let φ1 = a.lat * .pi / 180, φ2 = b.lat * .pi / 180, dλ = (b.lon - a.lon) * .pi / 180
        let y = sin(dλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(dλ)
        let θ = atan2(y, x) * 180 / .pi
        return (θ + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Circular mean of headings in degrees, or nil when they cancel out.
    nonisolated static func meanHeading(_ degrees: [Double]) -> Double? {
        guard !degrees.isEmpty else { return nil }
        let s = degrees.reduce(0) { $0 + sin($1 * .pi / 180) }
        let c = degrees.reduce(0) { $0 + cos($1 * .pi / 180) }
        guard hypot(s, c) / Double(degrees.count) > 0.3 else { return nil }   // riders going every which way
        return (atan2(s, c) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Signed distance of `p` along `heading` measured from `origin` (metres; + = ahead).
    nonisolated static func alongTrack(_ p: Coord, from origin: Coord, heading: Double) -> Double {
        let d = distance(origin, p)
        guard d > 0.01 else { return 0 }
        let angle = (bearing(origin, p) - heading) * .pi / 180
        return d * cos(angle)
    }

    /// Progress along a route polyline: (metres from the route start, metres off the route).
    nonisolated static func project(_ p: Coord, onto route: [Coord], cumulative: [Double]) -> (s: Double, off: Double)? {
        guard route.count > 1, cumulative.count == route.count else { return nil }
        let cosLat = cos(p.lat * .pi / 180), m = 111_320.0
        let px = p.lon * m * cosLat, py = p.lat * m
        var best = (s: 0.0, off: Double.greatestFiniteMagnitude)
        for i in 0..<(route.count - 1) {
            let a = route[i], b = route[i + 1]
            let ax = a.lon * m * cosLat, ay = a.lat * m, bx = b.lon * m * cosLat, by = b.lat * m
            let dx = bx - ax, dy = by - ay, len2 = dx * dx + dy * dy
            guard len2 > 0.0001 else { continue }
            let t = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / len2))
            let off = hypot(px - (ax + t * dx), py - (ay + t * dy))
            if off < best.off { best = (cumulative[i] + t * (cumulative[i + 1] - cumulative[i]), off) }
        }
        return best
    }

    nonisolated static func cumulativeLengths(_ route: [Coord]) -> [Double] {
        guard route.count > 1 else { return [] }
        var acc = [0.0]
        for i in 1..<route.count { acc.append(acc[i - 1] + distance(route[i - 1], route[i])) }
        return acc
    }

    /// Classifies every rider against the circle around the centre rider.
    ///
    /// 1. Order riders by progress along the direction of travel — distance along the planned
    ///    route when they're on it, otherwise along the pack's average heading (or the bearing
    ///    to the destination when nobody is moving).
    /// 2. The middle rider in that order is the centre; their position is the midpoint.
    ///    With an even count the midpoint lies halfway between the two middle riders.
    /// 3. A rider further than `radius` (haversine) from the midpoint is outside — ahead when
    ///    they are further along than the centre, behind otherwise.
    nonisolated static func analyze(_ fixes: [PackFix], radius: Double = 500,
                                    route: [Coord] = [], cumulative: [Double] = [],
                                    destination: Coord? = nil,
                                    offRouteLimit: Double = 300) -> PackResult? {
        guard fixes.count >= 2 else { return nil }

        // Progress along the route for riders that are on it.
        var routeS: [UUID: Double] = [:]
        if route.count > 1 {
            for f in fixes {
                if let p = project(f.coord, onto: route, cumulative: cumulative), p.off <= offRouteLimit { routeS[f.id] = p.s }
            }
        }
        let useRoute = routeS.count == fixes.count

        // Otherwise: progress along the pack's direction of travel.
        let centroid = Coord(lat: fixes.map(\.coord.lat).reduce(0, +) / Double(fixes.count),
                             lon: fixes.map(\.coord.lon).reduce(0, +) / Double(fixes.count))
        let heading = meanHeading(fixes.compactMap(\.course))
            ?? destination.map { bearing(centroid, $0) }
            ?? 0
        func progress(_ f: PackFix) -> Double {
            useRoute ? (routeS[f.id] ?? 0) : alongTrack(f.coord, from: centroid, heading: heading)
        }

        let ordered = fixes.sorted { progress($0) == progress($1) ? $0.id.uuidString < $1.id.uuidString : progress($0) < progress($1) }
        let mid = ordered.count / 2
        let centre: Coord
        let centreId: UUID?
        let centreProgress: Double
        if ordered.count % 2 == 1 {
            centre = ordered[mid].coord; centreId = ordered[mid].id; centreProgress = progress(ordered[mid])
        } else {
            let a = ordered[mid - 1], b = ordered[mid]
            centre = Coord(lat: (a.coord.lat + b.coord.lat) / 2, lon: (a.coord.lon + b.coord.lon) / 2)
            centreId = nil
            centreProgress = (progress(a) + progress(b)) / 2
        }

        var dist: [UUID: Double] = [:], pos: [UUID: PackPosition] = [:]
        for f in fixes {
            let d = distance(centre, f.coord)
            dist[f.id] = d
            if d <= radius { pos[f.id] = .inside }
            else { pos[f.id] = progress(f) >= centreProgress ? .ahead : .behind }
        }
        return PackResult(centre: centre, centreRiderId: centreId, distance: dist, position: pos)
    }
}

// MARK: - Gap-chain analysis (v2, pure, unit-tested)

/// A rider's place relative to the main group.
enum PackStatus: Hashable, Sendable {
    case withGroup
    case behind(gap: Double)
    case ahead(gap: Double)
    /// Far from the group sideways (e.g. on a parallel road) rather than ahead or behind.
    case apart(gap: Double)

    var gap: Double {
        switch self {
        case .withGroup: return 0
        case .behind(let g), .ahead(let g), .apart(let g): return g
        }
    }
    var isWithGroup: Bool { if case .withGroup = self { return true } else { return false } }
}

struct PackChainResult: Sendable {
    /// Riders from the back of the convoy to the front.
    let order: [UUID]
    /// Groups from back to front.
    let groups: [[UUID]]
    let mainGroupIndex: Int
    let status: [UUID: PackStatus]
    /// Distance along the route (or along the direction of travel) per rider, metres.
    let progress: [UUID: Double]
    let usedRoute: Bool
}

extension PackGeometry {
    /// Splits the convoy wherever two consecutive riders are more than `gap` apart.
    ///
    /// - The gap between neighbours is the larger of the along-route difference and the straight
    ///   line between them, so riders on a parallel road are not "together" just because they
    ///   project onto the same point of the route.
    /// - The main group is the largest group; ties go to the group with the organiser, then to the
    ///   front-most group.
    nonisolated static func chain(_ fixes: [PackFix], gap: Double,
                                  route: [Coord] = [], cumulative: [Double] = [],
                                  destination: Coord? = nil, organiserId: UUID? = nil,
                                  routeLimit: Double = 3_000,
                                  noiseFactor: Double = 0) -> PackChainResult? {
        guard fixes.count >= 2 else { return nil }

        // 1. Progress along the route when everyone is reasonably near it, else along the heading.
        var routeS: [UUID: Double] = [:]
        if route.count > 1 {
            for f in fixes {
                if let p = project(f.coord, onto: route, cumulative: cumulative), p.off <= routeLimit { routeS[f.id] = p.s }
            }
        }
        let usedRoute = routeS.count == fixes.count
        let centroid = Coord(lat: fixes.map(\.coord.lat).reduce(0, +) / Double(fixes.count),
                             lon: fixes.map(\.coord.lon).reduce(0, +) / Double(fixes.count))
        let heading = meanHeading(fixes.compactMap(\.course))
            ?? destination.map { bearing(centroid, $0) }
            ?? 0
        var progress: [UUID: Double] = [:]
        for f in fixes {
            progress[f.id] = usedRoute ? routeS[f.id]! : alongTrack(f.coord, from: centroid, heading: heading)
        }

        // 2. Order back → front and split on big gaps.
        let ordered = fixes.sorted {
            let a = progress[$0.id]!, b = progress[$1.id]!
            return a == b ? $0.id.uuidString < $1.id.uuidString : a < b
        }
        // GPS noise: two phones in the same spot can report positions tens of metres apart. The part
        // of a gap that could be explained by both fixes' reported accuracy is not counted.
        func separation(_ a: PackFix, _ b: PackFix) -> (total: Double, along: Double) {
            let along = abs(progress[b.id]! - progress[a.id]!)
            let raw = max(along, distance(a.coord, b.coord))
            let ea = a.accuracy ?? 0, eb = b.accuracy ?? 0
            let noise = noiseFactor * (ea * ea + eb * eb).squareRoot()
            return (max(0, raw - noise), max(0, along - noise))
        }
        var groups: [[PackFix]] = [[ordered[0]]]
        for i in 1..<ordered.count {
            if separation(ordered[i - 1], ordered[i]).total > gap { groups.append([ordered[i]]) }
            else { groups[groups.count - 1].append(ordered[i]) }
        }

        // 3. Main group.
        var main = 0
        for (i, g) in groups.enumerated() {
            let best = groups[main]
            let hasOrg = organiserId.map { id in g.contains { $0.id == id } } ?? false
            let bestHasOrg = organiserId.map { id in best.contains { $0.id == id } } ?? false
            if g.count > best.count || (g.count == best.count && hasOrg && !bestHasOrg)
                || (g.count == best.count && hasOrg == bestHasOrg && i > main) {
                main = i
            }
        }

        // 4. Status per rider.
        var status: [UUID: PackStatus] = [:]
        let mainGroup = groups[main]
        for (i, g) in groups.enumerated() {
            for f in g {
                if i == main { status[f.id] = .withGroup; continue }
                // Gap to the nearest rider of the main group.
                let nearest = mainGroup.map { separation(f, $0) }.min { $0.total < $1.total }!
                if nearest.along < gap * 0.5 && nearest.total > gap {
                    status[f.id] = .apart(gap: nearest.total)
                } else {
                    status[f.id] = i < main ? .behind(gap: nearest.total) : .ahead(gap: nearest.total)
                }
            }
        }
        return PackChainResult(order: ordered.map(\.id), groups: groups.map { $0.map(\.id) },
                               mainGroupIndex: main, status: status, progress: progress, usedRoute: usedRoute)
    }
}

// MARK: - Coordinator (runs for the whole ride session, whatever screen is open)

@MainActor
@Observable
final class RallyCoordinator {
    static let shared = RallyCoordinator()
    private init() {}

    // MARK: Configuration

    /// Fixes worse than this are ignored (m); smaller errors are allowed for (noiseFactor).
    private static let maxAccuracy = 150.0
    /// How much of the two riders' combined GPS error is discounted from a gap.
    private static let noiseFactor = 0.7

    /// `app_config.separation` (metres and seconds), cached for offline starts. Empty = built-in values.
    static var remoteTuning: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: "rally.tuning") as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "rally.tuning") }
    }

    /// Positions older than this are ignored (same window as "Offline" on the map).
    let staleAfter: TimeInterval = LiveFreshness.offlineAfter

    // MARK: Published state

    /// Banner shown on the ride map.
    var activeBanner: RallyWarning?
    private(set) var lastResult: PackChainResult?
    /// Status shown for every rider (with hysteresis, so it doesn't flicker).
    private(set) var displayStatus: [UUID: PackStatus] = [:]
    /// Separation level, gap and duration per rider, for the Convoy Riders sheet.
    private(set) var separation: [UUID: SeparationEngine.State] = [:]

    enum Direction: Hashable, Sendable { case ahead, behind, apart }

    struct RallyWarning: Identifiable, Hashable {
        enum Audience: Hashable { case me, organiser(names: [String]) }
        /// Who it is about.
        let riders: Set<UUID>
        let id = UUID()
        let direction: Direction
        let audience: Audience
        let gapMeters: Double
        let firedAt: Date
    }

    // MARK: Internal state

    private weak var app: AppState?
    private var rideId: UUID?
    private var organiserId: UUID?
    private var tickTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?
    private var engine = SeparationEngine()
    private var pace = GroupPace()
    private var bundler = AlertBundler()
    /// An alert that came up just before a turn.
    private var held: (warning: RallyWarning, speech: String)?
    /// Set by the ride map: the rider is about to turn and needs the instruction, not news.
    var turnIsClose = false {
        didSet {
            guard oldValue, !turnIsClose, let h = held else { return }
            held = nil
            if isStillApart(h.warning.riders), ActiveRideSession.shared.isNavVisible { show(h.warning, speech: h.speech) }
        }
    }
    private var smoothed: [UUID: Coord] = [:]
    private var route: [Coord] = []
    private var cumulative: [Double] = []

    // MARK: Lifecycle

    func start(app: AppState, rideId: UUID) {
        // Separation monitoring runs ONLY during the active group ride — never during meetup,
        // return-home travel, or after completion.
        if let snap = RideLifecycleManager.shared.snapshot, snap.rideId == rideId, snap.phase != .active {
            stop()
            return
        }
        if self.rideId == rideId, tickTask != nil { return }
        stop()
        self.app = app
        self.rideId = rideId
        loadRoute()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                self?.tick()
            }
        }
    }

    func stop() {
        tickTask?.cancel(); tickTask = nil
        bannerTask?.cancel(); bannerTask = nil
        rideId = nil; app = nil; organiserId = nil
        activeBanner = nil; lastResult = nil; displayStatus = [:]; separation = [:]
        engine.reset(); pace = GroupPace(); bundler = AlertBundler(); held = nil; turnIsClose = false; smoothed = [:]; route = []; cumulative = []
    }

    func dismissBanner() {
        bannerTask?.cancel(); bannerTask = nil
        withAnimation(.easeOut(duration: 0.2)) { activeBanner = nil }
    }

    /// The planned road, to tell "ahead" from "behind" along it.
    var routeForPositions: ([Coord], [Double]) { (route, cumulative) }

    /// "They split off on purpose": no more alerts about this rider until they are back with the group.
    func markIntendedSplit(_ id: UUID) {
        engine.markIntended(id)
        if case .organiser = activeBanner?.audience { dismissBanner() }
    }
    func isIntendedSplit(_ id: UUID) -> Bool { engine.intended.contains(id) }

    private func loadRoute() {
        guard let app, let rideId, let ride = app.rides.first(where: { $0.id == rideId }) else { return }
        organiserId = ride.organiserId ?? (ride.organiser == "you" ? app.backendUserId : nil)
        route = ride.plan.selected?.coords ?? ride.plan.routes[ride.plan.style]?.coords ?? []
        cumulative = PackGeometry.cumulativeLengths(route)
    }

    // MARK: Tick

    private func tick() {
        guard let app, let rideId else { return }
        // Extra safety check: stop immediately if lifecycle left `.active` (e.g. return-home started).
        if let snap = RideLifecycleManager.shared.snapshot, snap.rideId == rideId, snap.phase != .active {
            stop()
            return
        }
        if route.isEmpty || organiserId == nil { loadRoute() }
        guard let myId = app.backendUserId else { return }
        let now = Date()
        let live = RideLiveLocationManager.shared

        var fixes: [PackFix] = [], speed: [UUID: Double] = [:]
        if let loc = LocationService.shared.currentLocation,
           loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= Self.maxAccuracy,
           now.timeIntervalSince(loc.timestamp) < staleAfter {
            fixes.append(PackFix(id: myId, name: app.displayName, coord: smooth(myId, Coord(loc.coordinate)),
                                 course: loc.course >= 0 && loc.speed > 1.5 ? loc.course : nil,
                                 accuracy: loc.horizontalAccuracy))
            speed[myId] = max(0, loc.speed)
        }
        for (uid, r) in live.otherRidersLocations where uid != myId {
            // Only positions that are still live: a delayed rider is "no news", not "falling behind".
            guard let age = live.secondsSinceHeard(uid), age < LiveFreshness.liveWindow else { continue }
            if let acc = r.accuracy, acc > Self.maxAccuracy { continue }
            fixes.append(PackFix(id: uid, name: r.name, coord: smooth(uid, Coord(lat: r.latitude, lon: r.longitude)),
                                 course: r.course ?? (r.speedKmh > 5 ? r.heading : nil),
                                 accuracy: r.accuracy))
            speed[uid] = Double(r.speedKmh) / 3.6
        }

        let ride = app.rides.first { $0.id == rideId }
        pace.update(Array(speed.values), now: now)
        let config = SeparationConfig.road.tuned(Self.remoteTuning).adapted(toSpeed: pace.speed)
        if engine.config != config { engine.config = config }
        // Split a little below the alert distance: the engine decides with its own margins.
        let result = fixes.contains { $0.id == myId }
            ? PackGeometry.chain(fixes, gap: config.falling - config.margin, route: route, cumulative: cumulative,
                                 destination: ride?.plan.endCoord, organiserId: organiserId, noiseFactor: Self.noiseFactor)
            : nil
        lastResult = result

        let observations: [SeparationEngine.Observation] = result == nil ? [] : fixes.map { f in
            let nearest = fixes.filter { $0.id != f.id }.map { PackGeometry.distance($0.coord, f.coord) }.min() ?? 0
            return .init(id: f.id, status: result!.status[f.id] ?? .withGroup, speed: speed[f.id] ?? 0, neighbourGap: nearest)
        }
        let roster = Set(live.otherRidersLocations.keys).union([myId])
        let events = engine.update(observations, roster: roster, now: now)
        separation = engine.states
        displayStatus = engine.states.filter { $0.value.level != .unavailable }.mapValues { st in
            guard st.level == .falling || st.level == .separated else { return .withGroup }
            switch st.side {
            case .behind: return .behind(gap: st.gap)
            case .ahead: return .ahead(gap: st.gap)
            case .apart: return .apart(gap: st.gap)
            }
        }

        let names = Dictionary(fixes.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        var away: [UUID] = []
        for event in events {
            switch event {
            case .separated(let id, let side, let gap, _):
                let direction: Direction = side == .behind ? .behind : side == .ahead ? .ahead : .apart
                if id == myId { deliverToMe(myId, direction: direction, gap: gap) }
                else if organiserId == myId { away.append(id) }
            case .regrouped(let id):
                if id == myId || organiserId == myId { regrouped(id == myId ? nil : names[id] ?? "A rider") }
            }
        }
        let apart = Set(engine.states.filter { $0.value.level == .falling || $0.value.level == .separated }.keys)
        let due = bundler.update(new: away, stillApart: apart, now: now)
        let alerts = due.compactMap { id -> (id: UUID, name: String, direction: Direction, gap: Double)? in
            guard let s = engine.states[id] else { return nil }
            return (id, names[id] ?? "A rider", s.side == .behind ? .behind : s.side == .ahead ? .ahead : .apart, s.gap)
        }
        if !alerts.isEmpty { deliverToOrganiser(alerts.sorted { $0.gap > $1.gap }) }
    }

    private func isStillApart(_ ids: Set<UUID>) -> Bool {
        ids.contains { id in
            guard let l = engine.states[id]?.level else { return false }
            return l == .falling || l == .separated
        }
    }

    private func smooth(_ id: UUID, _ c: Coord) -> Coord {
        guard let prev = smoothed[id], PackGeometry.distance(prev, c) < 250 else { smoothed[id] = c; return c }
        // A big jump is taken as-is (tunnel exit, new ride); small ones are blended.
        let s = Coord(lat: prev.lat * 0.4 + c.lat * 0.6, lon: prev.lon * 0.4 + c.lon * 0.6)
        smoothed[id] = s
        return s
    }

    // MARK: Delivery

    private func deliverToMe(_ me: UUID, direction: Direction, gap: Double) {
        let kind: ConvoyNotificationKind = switch direction {
        case .ahead: .rallyAhead(meters: Int(gap))
        case .behind: .rallyBehind(meters: Int(gap))
        case .apart: .rallyApart(meters: Int(gap))
        }
        deliver(RallyWarning(riders: [me], direction: direction, audience: .me, gapMeters: gap, firedAt: .now), kind, id: "rally_me",
                speech: direction == .behind ? "You're behind the group." :
                        direction == .ahead ? "You're ahead of the group." : "You're away from the group.")
    }

    private func deliverToOrganiser(_ alerts: [(id: UUID, name: String, direction: Direction, gap: Double)]) {
        let behind = alerts.contains { $0.direction == .behind }
        let gap = alerts.map(\.gap).max() ?? 0
        let names = alerts.map(\.name)
        deliver(RallyWarning(riders: Set(alerts.map(\.id)), direction: behind ? .behind : alerts[0].direction,
                             audience: .organiser(names: names), gapMeters: gap, firedAt: .now),
                .rallyOrganiser(names: names, behind: behind, meters: Int(gap)), id: "rally_organiser",
                speech: names.count == 1 ? "\(names[0]) is \(behind ? "behind" : "away from the group")."
                                         : "\(names.count) riders are away from the group.")
    }

    /// One alert, one way: the banner when the ride map is on screen, otherwise one notification.
    private func deliver(_ warning: RallyWarning, _ kind: ConvoyNotificationKind, id: String, speech: String) {
        let prefs = RideAlertPrefs.current
        guard prefs.important else { return }
        if ActiveRideSession.shared.isNavVisible, UIApplication.shared.applicationState == .active {
            // My own alert stays on top.
            if warning.audience != .me, activeBanner?.audience == .me || held?.warning.audience == .me { return }
            if turnIsClose { held = (warning, speech) } else { show(warning, speech: speech) }
        } else {
            Task { await NotificationService.shared.post(kind, id: id) }
        }
    }

    /// Good news is quiet: the banner goes away and the feed notes it.
    private func regrouped(_ name: String?) {
        if let banner = activeBanner, (name == nil) == (banner.audience == .me), !isStillApart(banner.riders) { dismissBanner() }
        UNUserNotificationCenter.current()
            .removeDeliveredNotifications(withIdentifiers: [name == nil ? "rally_me" : "rally_organiser"])
        ActiveRideSession.shared.note(symbol: "person.3.fill", hue: Hue.sage,
                                      title: name.map { "\($0) is back with the group" } ?? "You're back with the group")
    }

    private func show(_ warning: RallyWarning, speech: String) {
        let prefs = RideAlertPrefs.current
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { activeBanner = warning }
        if prefs.haptics {
            if warning.audience == .me { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
            else { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
        }
        if prefs.spoken { speak(speech) }
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(7))
            guard !Task.isCancelled, self?.activeBanner?.id == warning.id else { return }
            self?.dismissBanner()
        }
    }

    private func speak(_ text: String) {
        guard UIApplication.shared.applicationState == .active || ActiveRideSession.shared.isActive else { return }
        NavigationVoice.shared.speak(text)
    }
}

// MARK: - Banner

/// The group pill opened up for a few seconds: who, and how far. Tap for the riders, swipe up to put it away.
struct RallyBannerView: View {
    let warning: RallyCoordinator.RallyWarning
    var onOpen: () -> Void
    var onDismiss: () -> Void

    private var hue: Color {
        switch warning.direction {
        case .behind: Hue.honey
        case .ahead: Hue.sky
        case .apart: Hue.rose
        }
    }
    private var symbol: String {
        switch warning.direction {
        case .behind: "arrow.down"
        case .ahead: "arrow.up"
        case .apart: "arrow.triangle.branch"
        }
    }
    private var place: String {
        switch warning.direction {
        case .behind: "behind"
        case .ahead: "ahead"
        case .apart: "away from the group"
        }
    }
    private var title: String {
        switch warning.audience {
        case .me: return warning.direction == .apart ? "You're away from the group" : "You're \(place)"
        case .organiser(let names):
            if names.count > 1 { return "\(names.count) riders are away" }
            return "\(names.first ?? "A rider") is \(place)"
        }
    }
    /// Never asks anybody to ride faster.
    private var detail: String {
        let gap = RiderStatusTag.gap(warning.gapMeters)
        switch warning.audience {
        case .me: return warning.direction == .behind ? "\(gap) · no rush, ride your pace" : gap
        case .organiser(let names): return names.count > 1 ? "Up to \(gap)" : warning.direction == .behind ? "\(gap) · wait if it's safe" : gap
        }
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.subheadline.bold()).foregroundStyle(hue)
                    .frame(width: 34, height: 34).background(hue.opacity(0.22), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Text(detail).font(.footnote).monospacedDigit().foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
            }
            .padding(.leading, 7).padding(.trailing, 18).frame(minHeight: 50)
            .rideGlass(Capsule())
        }
        .buttonStyle(PressScale())
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .gesture(DragGesture(minimumDistance: 12).onEnded { if $0.translation.height < -10 { onDismiss() } })
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows the riders")
        .accessibilityAction(named: "Dismiss", onDismiss)
    }
}
