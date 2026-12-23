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
        pruneStaleRideKeys()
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
        pruneStaleRideKeys()
        return true
    }

    /// Takes the server's phase for a ride when it is further along than this phone's
    /// (the server only moves forward). Returns whether anything changed.
    @discardableResult
    func adoptServerPhase(_ server: RideLifecyclePhase, rideId: UUID, at date: Date = .now) -> Bool {
        let local = snapshot?.rideId == rideId ? snapshot : nil
        if let local, local.phase == server || !local.phase.canTransition(to: server) { return false }
        var next = local ?? RideLifecycleSnapshot(rideId: rideId, phase: server, meetupStartedAt: nil, updatedAt: date)
        next.phase = server
        next.updatedAt = date
        switch server {
        case .meetup: break
        case .active: next.officialRideStartedAt = next.officialRideStartedAt ?? date
        case .returnHome: next.returnHomeStartedAt = next.returnHomeStartedAt ?? date
        case .completed: next.completedAt = next.completedAt ?? date
        }
        snapshot = next
        persist(next)
        if server == .completed { pruneStaleRideKeys() }
        return true
    }

    /// Per-ride snapshots are only needed while a ride is in progress. Deletes every saved
    /// per-ride key except the current ride's, and the current ride's too once it is completed.
    func pruneStaleRideKeys() {
        let keep: String? = snapshot.flatMap { $0.phase == .completed ? nil : rideKey($0.rideId) }
        let prefix = "\(keyPrefix)."
        for key in defaults.dictionaryRepresentation().keys
        where key.hasPrefix(prefix) && key != currentKey && key != keep
            && UUID(uuidString: String(key.dropFirst(prefix.count))) != nil {
            defaults.removeObject(forKey: key)
        }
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
