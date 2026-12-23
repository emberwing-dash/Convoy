// ConvoyRiders.swift — one honest line per rider for the Convoy Riders sheet, worked out for the rider
// holding this phone (every phone shows its own distances). Pure, so every case is tested.
import Foundation

nonisolated struct ConvoyRider: Identifiable, Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case needsHelp
        case separated, falling, slight, together
        /// Live, but not enough known (often this phone's own GPS) to say whether they are with the group.
        case live
        /// A recent position, but not a live one.
        case delayed
        /// Sharing, but nothing current: lost signal, phone off, no GPS.
        case unavailable
        case waitingForLocation
        case notSharing, notStarted, left

        var hasLivePosition: Bool { [.separated, .falling, .slight, .together, .live].contains(self) }
    }

    let id: UUID
    var name: String
    var isOrganiser = false
    var status: Status
    var side: SeparationEngine.Side = .behind
    var distance: RiderDistance = .unknown
    var position: RelativePosition = .unknown
    /// Seconds since their position was true (nil = never heard).
    var age: TimeInterval?
    /// How long they have been apart.
    var apartFor: TimeInterval?
    var intendedSplit = false

    struct Person: Sendable { var id: UUID; var name: String; var sharing: Bool; var inNavigation: Bool; var left: Bool }
    struct Heard: Sendable { var location: RiderLiveLocation; var age: TimeInterval }
    struct Me: Sendable { var id: UUID?; var fix: RiderDistance.Fix?; var course: Double?; var route: [Coord] = []; var cumulative: [Double] = [] }

    static func rows(people: [Person], me: Me, heard: [UUID: Heard], separation: [UUID: SeparationEngine.State],
                     organiser: UUID?, sos: Set<UUID> = [], intended: Set<UUID> = [], now: Date = .now) -> [ConvoyRider] {
        people.filter { $0.id != me.id }.map { p in
            var r = ConvoyRider(id: p.id, name: p.name, isOrganiser: p.id == organiser, status: .notStarted)
            r.intendedSplit = intended.contains(p.id)
            let h = heard[p.id]
            r.age = h?.age
            if p.left { r.status = .left }
            else if !p.inNavigation && h == nil { r.status = .notStarted }
            else if !p.sharing && h == nil { r.status = .notSharing }
            else if let h {
                switch LiveFreshness.of(age: h.age) {
                case .offline: r.status = .unavailable
                case .delayed: r.status = .delayed
                case .live:
                    let s = separation[p.id]
                    switch s?.level {
                    case .separated?: r.status = .separated
                    case .falling?: r.status = .falling
                    case .slight?: r.status = .slight
                    case .together?: r.status = .together
                    case .unavailable?, nil: r.status = .live
                    }
                    if let s, let since = s.since { r.side = s.side; r.apartFor = now.timeIntervalSince(since) }
                }
                if r.status != .unavailable {
                    let c = Coord(lat: h.location.latitude, lon: h.location.longitude)
                    r.distance = .between(me.fix, .init(coord: c, accuracy: h.location.accuracy ?? 50, age: h.age))
                    if let mine = me.fix, r.distance != .unknown, r.distance != .nearby {
                        r.position = .of(c, from: mine.coord, course: me.course, route: me.route, cumulative: me.cumulative)
                    }
                }
            } else { r.status = .waitingForLocation }
            if sos.contains(p.id) { r.status = .needsHelp }
            return r
        }
        .sorted { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            // Rounded distances, so the list doesn't shuffle with every GPS wobble.
            let da = a.distance.metres ?? .infinity, db = b.distance.metres ?? .infinity
            return da != db ? da < db : a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    /// Who needs attention comes first.
    private var rank: Int {
        switch status {
        case .needsHelp: 0
        case .separated: intendedSplit ? 5 : 1
        case .falling: intendedSplit ? 5 : 2
        case .unavailable: 3
        case .slight: 4
        case .delayed, .together, .live: 5
        case .waitingForLocation: 6
        case .notSharing: 7
        case .notStarted: 8
        case .left: 9
        }
    }

    var statusText: String {
        switch status {
        case .needsHelp: return "Needs help"
        case .separated, .falling:
            if intendedSplit { return "Split off on purpose" }
            let what = switch side {
            case .behind: status == .separated ? "Separated, behind" : "Falling behind"
            case .ahead: "Ahead of the group"
            case .apart: "Away from the group"
            }
            guard let apartFor, apartFor >= 60 else { return what }
            return "\(what) for \(Int(apartFor / 60)) min"
        case .slight: return "Slightly separated"
        case .together: return distance == .nearby ? "Nearby" : "With the group"
        case .live: return distance == .nearby ? "Nearby" : "Live"
        case .delayed: return "Signal delayed"
        case .unavailable: return "Location unavailable"
        case .waitingForLocation: return "Waiting for their location"
        case .notSharing: return "Not sharing location"
        case .notStarted: return "Not in navigation yet"
        case .left: return "Left navigation"
        }
    }

    /// "350 m ahead". For a delayed position: "Was about 350 m ahead". nil when it can't be told.
    var distanceText: String? {
        guard let d = distance.text else { return nil }
        if distance == .nearby { return status == .delayed ? "Was nearby" : nil }
        let full = [d, position.text].compactMap { $0 }.joined(separator: " ")
        return status == .delayed ? "Was \(full.prefix(1).lowercased() + full.dropFirst())" : full
    }

    var ageText: String? {
        guard let age, status != .left else { return nil }
        if age < 5 { return "now" }
        if age < 60 { return "\(Int(age)) s ago" }
        return age < 3_600 ? "\(Int(age / 60)) min ago" : "over an hour ago"
    }

    /// One sentence for the whole group (collapsed sheet, map button).
    static func summary(_ rows: [ConvoyRider]) -> String {
        if let r = rows.first(where: { $0.status == .needsHelp }) { return "\(r.name) needs help" }
        let apart = rows.filter { ($0.status == .separated || $0.status == .falling) && !$0.intendedSplit }
        if apart.count == 1 { return apart[0].side == .behind ? "\(apart[0].name) is behind" : "\(apart[0].name) is apart" }
        if apart.count > 1 { return "\(apart.count) riders apart" }
        let gone = rows.filter { $0.status == .unavailable }.count
        if gone > 0 { return gone == 1 ? "1 rider without signal" : "\(gone) riders without signal" }
        let live = rows.filter { $0.status.hasLivePosition }.count
        if live == 0 { return rows.isEmpty ? "No other riders" : "Nobody on the map yet" }
        return rows.allSatisfy({ $0.status == .together }) ? "All together" : live == rows.count ? "\(live) live" : "\(live) of \(rows.count) live"
    }
}
