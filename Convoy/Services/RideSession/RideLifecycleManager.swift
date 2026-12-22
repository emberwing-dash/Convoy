import Foundation
import Observation

/// Overall ride lifecycle state owner (meetup → active → returnHome → completed).
/// Persists snapshots locally for relaunch restoration; remote Supabase sync is triggered
/// by ActiveRideSession / AppState so this manager stays deterministic and testable.
@MainActor
@Observable
final class RideLifecycleManager {
    static let shared = RideLifecycleManager()

    private let defaults: UserDefaults
    private let keyPrefix: String
    private var currentKey: String { "\(keyPrefix).current" }
    private func rideKey(_ rideId: UUID) -> String { "\(keyPrefix).\(rideId.uuidString.lowercased())" }

    init(defaults: UserDefaults = .standard, keyPrefix: String = "ride.lifecycle") {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
        restoreFromLocal()
    }

    private(set) var snapshot: RideLifecycleSnapshot?

    var phase: RideLifecyclePhase? { snapshot?.phase }
    var isActiveRide: Bool { phase == .active }
    var isMeetup: Bool { phase == .meetup }
    var isReturnHome: Bool { phase == .returnHome }

    @discardableResult
    func beginMeetup(rideId: UUID, at date: Date = .now) -> RideLifecycleSnapshot {
        if let existing = snapshot, existing.rideId == rideId, existing.phase != .completed {
            return existing
        }
        let next = RideLifecycleSnapshot(rideId: rideId, phase: .meetup, meetupStartedAt: date, updatedAt: date)
        snapshot = next
        persist(next)
        return next
    }

    @discardableResult
    func startOfficialRide(at date: Date = .now) -> Bool {
        guard var current = snapshot, current.phase.canTransition(to: .active) else { return false }
        current.phase = .active
        current.officialRideStartedAt = date
        current.updatedAt = date
        snapshot = current
        persist(current)
        return true
    }

    /// Starts (or transitions to) `.active` for a ride when launching directly without a prior meetup step.
    @discardableResult
    func ensureActive(rideId: UUID, at date: Date = .now) -> RideLifecycleSnapshot {
        if let current = snapshot, current.rideId == rideId {
            if current.phase == .active { return current }
            if current.phase == .meetup {
                _ = startOfficialRide(at: date)
                return snapshot!
            }
        }
        let next = RideLifecycleSnapshot(
            rideId: rideId,
            phase: .active,
            meetupStartedAt: nil,
            officialRideStartedAt: date,
            updatedAt: date
        )
        snapshot = next
        persist(next)
        return next
    }

    @discardableResult
    func beginReturnHome(at date: Date = .now) -> Bool {
        guard var current = snapshot, current.phase.canTransition(to: .returnHome) else { return false }
        current.phase = .returnHome
        current.returnHomeStartedAt = date
        current.updatedAt = date
        snapshot = current
        persist(current)
        return true
    }

    @discardableResult
    func complete(at date: Date = .now) -> Bool {
        guard var current = snapshot, current.phase.canTransition(to: .completed) else { return false }
        current.phase = .completed
        current.completedAt = date
        current.updatedAt = date
        snapshot = current
        persist(current)
        return true
    }

    func restore(_ value: RideLifecycleSnapshot?) {
        snapshot = value
        if let value {
            persist(value)
        } else {
            defaults.removeObject(forKey: currentKey)
        }
    }

    func snapshot(for rideId: UUID) -> RideLifecycleSnapshot? {
        if let current = snapshot, current.rideId == rideId { return current }
        guard let data = defaults.data(forKey: rideKey(rideId)) else { return nil }
        return try? JSONDecoder().decode(RideLifecycleSnapshot.self, from: data)
    }

    func restoreFromLocal() {
        guard let data = defaults.data(forKey: currentKey),
              let saved = try? JSONDecoder().decode(RideLifecycleSnapshot.self, from: data) else {
            return
        }
        snapshot = saved
    }

    func clear() {
        if let rideId = snapshot?.rideId {
            defaults.removeObject(forKey: rideKey(rideId))
        }
        defaults.removeObject(forKey: currentKey)
        snapshot = nil
    }

    private func persist(_ value: RideLifecycleSnapshot) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: currentKey)
        defaults.set(data, forKey: rideKey(value.rideId))
    }
}
