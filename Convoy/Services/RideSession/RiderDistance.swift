// RiderDistance.swift — how far another rider is from THIS rider, said only as exactly as GPS allows.
import Foundation

nonisolated enum RiderDistance: Equatable, Sendable {
    /// Closer than both phones' GPS error can tell apart.
    case nearby
    /// Rounded metres. `rough` when GPS was poor on either side.
    case away(Double, rough: Bool)
    /// One of the positions is missing, too old or too inaccurate. Never guess.
    case unknown

    struct Fix: Sendable {
        var coord: Coord
        var accuracy: Double
        /// Seconds since the position was true.
        var age: TimeInterval
    }

    /// Positions older than this are not used for a distance.
    static let maxAge: TimeInterval = LiveFreshness.offlineAfter
    static let maxAccuracy: Double = 500

    static func between(_ me: Fix?, _ other: Fix?) -> RiderDistance {
        guard let me, let other, me.age < maxAge, other.age < maxAge,
              me.accuracy >= 0, other.accuracy >= 0, me.accuracy <= maxAccuracy, other.accuracy <= maxAccuracy,
              LiveLocationRules.isValid(lat: me.coord.lat, lon: me.coord.lon),
              LiveLocationRules.isValid(lat: other.coord.lat, lon: other.coord.lon) else { return .unknown }
        let d = PackGeometry.distance(me.coord, other.coord)
        let noise = (me.accuracy * me.accuracy + other.accuracy * other.accuracy).squareRoot()
        if d <= max(15, noise) { return .nearby }
        return .away(round(d, noise: noise), rough: noise > 60)
    }

    /// Steps grow with the distance and are never finer than the GPS error.
    static func round(_ d: Double, noise: Double = 0) -> Double {
        let natural: Double = d < 100 ? 10 : d < 1_000 ? 50 : d < 10_000 ? 100 : 1_000
        let step = [10.0, 50, 100, 500, 1_000].first { $0 >= max(natural, noise) } ?? 1_000
        return max(step, (d / step).rounded() * step)
    }

    static func text(metres m: Double) -> String {
        m < 1_000 ? "\(Int(m)) m" : m < 10_000 ? String(format: "%.1f km", m / 1_000) : "\(Int((m / 1_000).rounded())) km"
    }

    var text: String? {
        switch self {
        case .nearby: return "Nearby"
        case .away(let m, let rough): return (rough ? "About " : "") + Self.text(metres: m)
        case .unknown: return nil
        }
    }
    var metres: Double? { if case .away(let m, _) = self { return m }; return self == .nearby ? 0 : nil }
}

/// Where the other rider is as seen from this rider.
nonisolated enum RelativePosition: Equatable, Sendable {
    case ahead, behind, left, right
    /// Standing still, or no route to compare: a compass direction ("north-east of you").
    case compass(String)
    case unknown

    /// Riders this close to the planned road are compared along it.
    static let routeLimit = 150.0

    static func of(_ other: Coord, from me: Coord, course: Double?, route: [Coord] = [], cumulative: [Double] = []) -> RelativePosition {
        if route.count > 1, let a = PackGeometry.project(me, onto: route, cumulative: cumulative), a.off <= routeLimit,
           let b = PackGeometry.project(other, onto: route, cumulative: cumulative), b.off <= routeLimit, abs(b.s - a.s) > 15 {
            return b.s > a.s ? .ahead : .behind
        }
        let bearing = PackGeometry.bearing(me, other)
        guard let course else {
            let names = ["north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west"]
            return .compass(names[Int((bearing + 22.5) / 45) % 8])
        }
        let angle = (bearing - course + 540).truncatingRemainder(dividingBy: 360) - 180
        return abs(angle) <= 60 ? .ahead : abs(angle) >= 120 ? .behind : angle > 0 ? .right : .left
    }

    var text: String? {
        switch self {
        case .ahead: return "ahead"
        case .behind: return "behind"
        case .left: return "to your left"
        case .right: return "to your right"
        case .compass(let c): return "\(c) of you"
        case .unknown: return nil
        }
    }
    var symbol: String {
        switch self {
        case .ahead: return "arrow.up"
        case .behind: return "arrow.down"
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        case .compass, .unknown: return "location.circle"
        }
    }
}
