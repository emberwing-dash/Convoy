// SeparationEngine.swift — decides when a rider has really dropped away from the group.
//
// Input: every few seconds, where each rider sits relative to the main group (PackGeometry.chain).
// Output: a calm level per rider and, rarely, an alert. What keeps false alarms down:
//   • several valid observations in a row AND a minimum time apart;
//   • a wider distance to become separated than to be "together" again (hysteresis);
//   • standing at a light or a short stop needs much longer before it counts, and when the whole main
//     group has stopped too it doesn't count at all;
//   • distances follow the group's own speed: about 75 seconds of riding, so 500 m in town, 1.5 km on a highway;
//   • a rider who is already closing the gap is left alone, and riding ahead needs a wider gap than falling behind;
//   • somebody who hasn't been with the group yet (still riding to it) gets much longer;
//   • one alert per separation. A reminder only when it has become much worse, and never soon after the last;
//   • "split on purpose" silences a rider;
//   • no news from a rider is "location unavailable", never "separated".
import Foundation

nonisolated enum SeparationLevel: Int, Codable, Sendable, Comparable {
    case together, slight, falling, separated, unavailable
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

nonisolated struct SeparationConfig: Equatable, Sendable {
    /// Gap from which a rider is "slightly separated" (no alert).
    var slight: Double = 400
    /// Gap from which a rider is falling behind / away from the group (alert after `sustain`).
    var falling: Double = 800
    /// Gap from which it is a clear separation.
    var separated: Double = 2_000
    /// A level is only left again when the gap is this much smaller than the distance that started it.
    var margin: Double = 150
    /// Apart this long before anyone is told.
    var sustain: TimeInterval = 30
    /// The same while the rider stands still (traffic light, photo, phone call).
    var stoppedSustain: TimeInterval = 120
    /// The same for a rider who hasn't been with the group on this ride yet.
    var joiningSustain: TimeInterval = 180
    /// Valid observations in a row needed as well.
    var observations = 3
    /// Together this long before it counts as regrouped.
    var regroup: TimeInterval = 15
    /// Reminder while still apart, at most this often, and only when the gap has grown by `worse`.
    var cooldown: TimeInterval = 600
    /// Never two alerts about one rider closer together than this.
    var minimumGap: TimeInterval = 300
    var worse: Double = 1.5
    /// Riding ahead is often on purpose (scouting, a photo stop): the gap must be this much wider.
    var aheadFactor: Double = 1.5

    static let road = SeparationConfig()

    /// The same distances for the speed the group is riding at (metres per second). `falling` is what
    /// 75 seconds of riding comes to at about 38 km/h; slower groups are told sooner, faster ones later.
    func adapted(toSpeed v: Double?) -> SeparationConfig {
        guard let v else { return self }
        // Steps of 50 m, so the distance doesn't creep with every change of pace.
        let metres = ((min(max(v * 75, 500), 1_500)) / 50).rounded() * 50
        let f = metres / 800
        var c = self
        c.slight *= f; c.falling *= f; c.separated *= f; c.margin *= f
        return c
    }

    /// Remote tuning (`app_config.separation`), kept inside sane limits.
    func tuned(_ v: [String: Double]) -> SeparationConfig {
        func pick(_ k: String, _ now: Double, _ r: ClosedRange<Double>) -> Double {
            v[k].map { min(max($0, r.lowerBound), r.upperBound) } ?? now
        }
        var c = self
        c.falling = pick("falling_m", falling, 200...5_000)
        c.slight = min(pick("slight_m", slight, 100...3_000), c.falling)
        c.separated = max(pick("separated_m", separated, 400...20_000), c.falling)
        c.sustain = pick("sustain_s", sustain, 5...300)
        c.stoppedSustain = max(pick("stopped_sustain_s", stoppedSustain, 10...900), c.sustain)
        c.cooldown = pick("cooldown_s", cooldown, 60...7_200)
        return c
    }
}

/// The pace the group has been riding at. Changes slowly, and standing still doesn't count: a traffic light
/// on the highway must not turn highway distances into town distances.
nonisolated struct GroupPace: Sendable {
    private(set) var speed: Double?
    private var at: Date?

    mutating func update(_ speeds: [Double], now: Date) {
        let moving = speeds.filter { $0 > 3 }.sorted()
        defer { at = now }
        guard !moving.isEmpty else { return }
        let median = moving[moving.count / 2]
        guard let old = speed, let at else { speed = median; return }
        speed = old + (median - old) * (1 - exp(-min(10, max(0, now.timeIntervalSince(at))) / 60))
    }
}

/// The organiser gets one message about everybody who dropped away, not one per rider.
nonisolated struct AlertBundler: Sendable {
    /// Wait this long for others who dropped away in the same moment.
    var gather: TimeInterval = 8
    /// Never two messages closer together than this.
    var pause: TimeInterval = 90
    private var waiting: Set<UUID> = []
    private var since: Date?
    private var last = Date.distantPast

    init() {}

    /// `stillApart`: riders who are away right now; whoever is back needs no message any more.
    mutating func update(new: [UUID], stillApart: Set<UUID>, now: Date) -> Set<UUID> {
        waiting.formUnion(new); waiting.formIntersection(stillApart)
        guard !waiting.isEmpty else { since = nil; return [] }
        if since == nil { since = now }
        guard now.timeIntervalSince(since!) >= gather, now.timeIntervalSince(last) >= pause else { return [] }
        defer { waiting = []; since = nil; last = now }
        return waiting
    }
}

nonisolated struct SeparationEngine: Sendable {
    enum Side: Sendable, Equatable { case behind, ahead, apart }

    struct Observation: Sendable {
        var id: UUID
        var status: PackStatus
        /// Metres per second.
        var speed: Double
        /// Metres to the closest other rider, whoever that is.
        var neighbourGap: Double = 0
    }
    struct State: Sendable, Equatable {
        var level: SeparationLevel = .together
        var side: Side = .behind
        /// Metres to the nearest rider of the main group (last valid observation).
        var gap: Double = 0
        /// When the current separation began.
        var since: Date? = nil
        var seenAt: Date
    }
    enum Event: Sendable, Equatable {
        case separated(id: UUID, side: Side, gap: Double, since: Date)
        case regrouped(id: UUID)
    }

    private struct Track: Sendable {
        var state: State
        var apartSince: Date?
        var count = 0
        var togetherSince: Date?
        var alerted = false
        var lastAlert = Date.distantPast
        var lastAlertGap = 0.0
        /// Has ridden with the group on this ride.
        var joined = false
        /// The last half minute, to see whether they are catching up.
        var trend: [(at: Date, gap: Double)] = []

        mutating func isClosing(_ gap: Double, now: Date) -> Bool {
            trend.append((now, gap))
            trend.removeAll { now.timeIntervalSince($0.at) > 30 }
            guard let first = trend.first, now.timeIntervalSince(first.at) >= 12 else { return false }
            return first.gap - gap >= max(30, first.gap * 0.04)
        }
    }

    var config: SeparationConfig
    private var tracks: [UUID: Track] = [:]
    /// Riders whose separation is intended ("they took another road"). Cleared when they are back.
    private(set) var intended: Set<UUID> = []

    init(config: SeparationConfig = .road) { self.config = config }

    var states: [UUID: State] { tracks.mapValues(\.state) }
    mutating func markIntended(_ id: UUID) { intended.insert(id) }
    mutating func reset() { tracks = [:]; intended = [] }

    /// `observations`: riders with a valid, fresh position. `roster`: everyone sharing on the ride.
    mutating func update(_ observations: [Observation], roster: Set<UUID>, now: Date) -> [Event] {
        var events: [Event] = []
        let seen = Dictionary(observations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for id in tracks.keys where !roster.contains(id) && seen[id] == nil { tracks[id] = nil }

        // Riders without a valid position: unknown. Their counters start again when they are back.
        for id in roster where seen[id] == nil {
            guard var t = tracks[id] else { continue }
            t.state.level = .unavailable
            t.apartSince = nil; t.count = 0; t.togetherSince = nil; t.trend = []
            tracks[id] = t
        }

        // The whole main group standing still = a planned stop; nobody is "falling behind" then.
        let main = observations.filter { $0.status.isWithGroup }
        let groupStopped = !main.isEmpty && main.allSatisfy { $0.speed < 1.5 }

        for o in observations {
            var t = tracks[o.id] ?? Track(state: State(seenAt: now))
            defer { tracks[o.id] = t }
            t.state.seenAt = now
            t.state.gap = o.status.gap
            let closing = t.isClosing(o.status.gap, now: now)
            switch o.status {
            case .behind: t.state.side = .behind
            case .ahead: t.state.side = .ahead
            case .apart: t.state.side = .apart
            case .withGroup: break
            }

            let wasApart = t.alerted || t.state.level == .falling || t.state.level == .separated
            let threshold = wasApart ? config.falling - config.margin : config.falling
            guard !o.status.isWithGroup, o.status.gap >= threshold else {
                t.apartSince = nil; t.count = 0; t.joined = true
                if t.togetherSince == nil { t.togetherSince = now }
                let settled = now.timeIntervalSince(t.togetherSince!) >= config.regroup
                if wasApart && !settled {                   // hold the last level until clearly back
                    if t.state.level == .unavailable { t.state.level = .slight }
                    continue
                }
                t.state.level = max(o.status.gap, o.neighbourGap) >= config.slight ? .slight : .together
                t.state.since = nil
                if settled {
                    if t.alerted { events.append(.regrouped(id: o.id)); t.alerted = false }
                    intended.remove(o.id)
                }
                continue
            }

            t.togetherSince = nil
            if t.apartSince == nil { t.apartSince = now }
            t.count += 1
            let apart = now.timeIntervalSince(t.apartSince!)
            let needed = max(o.speed < 1.5 ? config.stoppedSustain : config.sustain, t.joined ? 0 : config.joiningSustain)
            guard t.count >= config.observations, apart >= needed || wasApart else {
                if !wasApart || t.state.level == .unavailable { t.state.level = .slight }
                continue
            }
            t.state.level = o.status.gap >= config.separated ? .separated : .falling
            t.state.since = t.state.since ?? t.apartSince
            guard !intended.contains(o.id), !groupStopped, !closing else { continue }
            guard t.state.side != .ahead || o.status.gap >= config.falling * config.aheadFactor else { continue }
            let sinceLast = now.timeIntervalSince(t.lastAlert)
            if (!t.alerted && sinceLast >= config.minimumGap)
                || (t.alerted && sinceLast >= config.cooldown && o.status.gap >= t.lastAlertGap * config.worse) {
                t.alerted = true; t.lastAlert = now; t.lastAlertGap = o.status.gap
                events.append(.separated(id: o.id, side: t.state.side, gap: o.status.gap, since: t.state.since!))
            }
        }
        return events
    }
}
