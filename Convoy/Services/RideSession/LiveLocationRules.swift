// LiveLocationRules.swift — which positions may be sent, how often, and which received ones are believed.
import Foundation
import CoreLocation

nonisolated enum LiveLocationRules {
    /// Fixes less certain than this say nothing useful about a group on one road: not sent.
    static let maxSendAccuracy: Double = 150
    /// A fix older than this is not sent again; the others then see the rider's position age honestly.
    static let maxSendAge: TimeInterval = 20
    /// Nobody rides at 100 m/s (360 km/h): a jump faster than this is a GPS error.
    static let maxSpeed: Double = 100

    static func isValid(lat: Double, lon: Double) -> Bool {
        lat.isFinite && lon.isFinite && abs(lat) <= 90 && abs(lon) <= 180 && !(abs(lat) < 0.000_1 && abs(lon) < 0.000_1)
    }

    enum Rejection: Equatable { case invalid, inaccurate, old, jump }

    /// nil = fine to send. `previous` is the last accepted fix.
    static func rejection(_ l: CLLocation, previous: CLLocation?, now: Date = .now) -> Rejection? {
        guard l.horizontalAccuracy >= 0, isValid(lat: l.coordinate.latitude, lon: l.coordinate.longitude) else { return .invalid }
        if l.horizontalAccuracy > maxSendAccuracy { return .inaccurate }
        if now.timeIntervalSince(l.timestamp) > maxSendAge { return .old }
        if let p = previous {
            let dt = l.timestamp.timeIntervalSince(p.timestamp)
            // After a minute without fixes (tunnel, phone restarted) any new place is believable.
            if dt > 0, dt < 60 {
                let d = l.distance(from: p) - l.horizontalAccuracy - p.horizontalAccuracy
                if d / dt > maxSpeed { return .jump }
            }
        }
        return nil
    }

    /// Seconds between two sends. Fewer messages when standing still, in a big group (every message goes
    /// to everybody) and when the battery is being saved. Always below `LiveFreshness.liveWindow` with room for
    /// one lost message, so a healthy phone never shows as delayed.
    static func interval(moving: Bool, riders: Int, lowPower: Bool) -> TimeInterval {
        guard moving else { return 9 }
        let base: TimeInterval = riders > 20 ? 5 : riders > 10 ? 3 : 2
        return lowPower ? min(8, base * 2) : base
    }

    static func shouldSend(_ l: CLLocation, last: (loc: CLLocation, at: Date)?, riders: Int, lowPower: Bool, now: Date = .now) -> Bool {
        guard let last else { return true }
        let elapsed = now.timeIntervalSince(last.at)
        let moved = last.loc.distance(from: l)
        let moving = moved >= max(5, min(20, l.horizontalAccuracy * 0.5))
        // 0.3 s slack: fixes arrive about once a second, not exactly on the beat.
        return elapsed + 0.3 >= interval(moving: moving, riders: riders, lowPower: lowPower)
    }

    /// A received position that can be shown at all.
    static func isBelievable(_ r: RiderLiveLocation) -> Bool {
        isValid(lat: r.latitude, lon: r.longitude) && r.timestamp.isFinite && (0...400).contains(r.speedKmh) && r.heading.isFinite
            && (r.accuracy.map { $0.isFinite && $0 >= 0 && $0 <= 1_000 } ?? true)
            && (r.fixAge.map { $0.isFinite && $0 >= 0 && $0 < 600 } ?? true) && r.name.count <= 80
    }
}
