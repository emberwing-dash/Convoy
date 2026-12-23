// RiderGarage.swift — the mascot's rider tiers on the level screen. Every 20 levels the mascot
// gets a new outfit and gear, up to the Legend tier at level 100.
import Foundation

enum RiderTier: Int, CaseIterable, Identifiable, Sendable, Comparable {
    case rookie, street, trail, cafe, track, legend

    var id: Int { rawValue }
    static func < (a: RiderTier, b: RiderTier) -> Bool { a.rawValue < b.rawValue }

    /// First level of this tier: 1, then every 20 levels up to 100.
    var startLevel: Int { rawValue == 0 ? 1 : rawValue * 20 }

    /// The tier's name, shown under the mascot.
    var name: String {
        switch self {
        case .rookie: "Rookie"
        case .street: "Street"
        case .trail: "Trail"
        case .cafe: "Café"
        case .track: "Track"
        case .legend: "Legend"
        }
    }

    /// The outfit the mascot wears from this tier on.
    var gearName: String {
        switch self {
        case .rookie: "Starter suit"
        case .street: "Street jacket"
        case .trail: "Trail kit"
        case .cafe: "Café leathers"
        case .track: "Race suit"
        case .legend: "Legend cape"
        }
    }

    static func forLevel(_ level: Int) -> RiderTier {
        allCases.last { $0.startLevel <= max(1, level) } ?? .rookie
    }

    var next: RiderTier? { RiderTier(rawValue: rawValue + 1) }

    /// Levels left until the next tier, nil once at Legend.
    func levelsToNext(from level: Int) -> Int? { next.map { max(0, $0.startLevel - level) } }

    /// Progress through this tier by XP, 0…1 (1 at Legend).
    func progress(xp: Int) -> Double {
        guard let next else { return 1 }
        let a = RiderLevel.start(startLevel), b = RiderLevel.start(next.startLevel)
        return min(1, max(0, Double(xp - a) / Double(max(1, b - a))))
    }
}
