import Foundation

/// Overall lifecycle of an organised ride.
/// This is intentionally separate from the existing AppState.RidePhase,
/// which represents the local navigation state (.starting / .navigating),
/// and from RideStage in RideLifecycle.swift.
enum RideLifecyclePhase: String, Codable, CaseIterable, Hashable, Sendable {
    case meetup
    case active
    case returnHome
    case completed

    var displayLabel: String {
        switch self {
        case .meetup: return "Meetup"
        case .active: return "Active Ride"
        case .returnHome: return "Return Home"
        case .completed: return "Completed"
        }
    }

    var symbol: String {
        switch self {
        case .meetup: return "mappin.and.ellipse"
        case .active: return "bicycle"
        case .returnHome: return "house.fill"
        case .completed: return "flag.checkered"
        }
    }

    /// Valid forward transitions. Completion is reachable from any non-completed phase
    /// so the lifecycle never hangs waiting for riders who did not opt into return tracking.
    func canTransition(to next: RideLifecyclePhase) -> Bool {
        if self == next { return false }
        switch (self, next) {
        case (.meetup, .active), (.meetup, .completed),
             (.active, .returnHome), (.active, .completed),
             (.returnHome, .completed):
            return true
        default:
            return false
        }
    }
}

/// Persistable snapshot of the overall ride lifecycle.
struct RideLifecycleSnapshot: Codable, Hashable, Sendable {
    let rideId: UUID
    var phase: RideLifecyclePhase
    var meetupStartedAt: Date?
    var officialRideStartedAt: Date?
    var returnHomeStartedAt: Date?
    var completedAt: Date?
    var updatedAt: Date?

    init(
        rideId: UUID,
        phase: RideLifecyclePhase = .meetup,
        meetupStartedAt: Date? = .now,
        officialRideStartedAt: Date? = nil,
        returnHomeStartedAt: Date? = nil,
        completedAt: Date? = nil,
        updatedAt: Date? = .now
    ) {
        self.rideId = rideId
        self.phase = phase
        self.meetupStartedAt = meetupStartedAt
        self.officialRideStartedAt = officialRideStartedAt
        self.returnHomeStartedAt = returnHomeStartedAt
        self.completedAt = completedAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        rideId = try c.decode(UUID.self, forKey: .rideId)
        phase = try c.decodeIfPresent(RideLifecyclePhase.self, forKey: .phase) ?? .meetup
        meetupStartedAt = try c.decodeIfPresent(Date.self, forKey: .meetupStartedAt)
        officialRideStartedAt = try c.decodeIfPresent(Date.self, forKey: .officialRideStartedAt)
        returnHomeStartedAt = try c.decodeIfPresent(Date.self, forKey: .returnHomeStartedAt)
        completedAt = try c.decodeIfPresent(Date.self, forKey: .completedAt)
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt)
    }
}
