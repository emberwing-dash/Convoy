import Foundation
import Observation
import CoreLocation

/// Tracks meetup readiness for a ride. The caller supplies fresh rider locations and persists
/// status changes through the app's existing backend/realtime layer.
@MainActor
@Observable
final class MeetupManager {
    static let shared = MeetupManager()

    struct PersistedState: Codable, Sendable {
        var rideId: UUID
        var meetup: MeetupLocation
        var statuses: [UUID: ParticipantRideStatus]
        var arrivalTimes: [UUID: Date]
        var lastUpdatedAt: [UUID: Date]
        var arrivedNotifiedIDs: [UUID]
        var delayedNotifiedIDs: [UUID]
        /// Optional so state saved by earlier builds still decodes (missing = not sharing).
        var locationSharingEnabled: Bool?
    }

    struct Summary: Equatable, Sendable {
        var approaching: Int = 0
        var arrived: Int = 0
        var ready: Int = 0
        var notAttending: Int = 0
        var unknown: Int = 0
        var total: Int { approaching + arrived + ready + notAttending + unknown }
    }

    private let defaults: UserDefaults
    private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = "ride.meetup.state") {
        self.defaults = defaults
        self.storageKey = storageKey
        restoreFromLocal()
    }

    private(set) var rideId: UUID?
    private(set) var meetup: MeetupLocation?
    private(set) var statuses: [UUID: ParticipantRideStatus] = [:]
    private(set) var arrivalTimes: [UUID: Date] = [:]
    private(set) var lastUpdatedAt: [UUID: Date] = [:]
    private var insideSince: [UUID: Date] = [:]
    private var arrivedNotifiedIDs: Set<UUID> = []
    private var delayedNotifiedIDs: Set<UUID> = []
    /// The rider's own choice to show their live position to the group before the ride starts.
    /// Off until they turn it on; arrival is still detected on this phone either way and only the
    /// status ("arrived", "ready") is shared.
    private(set) var locationSharingEnabled = false

    func setLocationSharing(_ enabled: Bool) {
        locationSharingEnabled = enabled
        persist()
    }

    var arrivedRiderIDs: Set<UUID> {
        Set(statuses.compactMap { $0.value == .arrived || $0.value == .ready ? $0.key : nil })
    }

    var readyRiderIDs: Set<UUID> {
        Set(statuses.compactMap { $0.value == .ready ? $0.key : nil })
    }

    /// Organiser may always start the official ride without waiting for every invited rider.
    var canStartOfficialRide: Bool { rideId != nil && meetup != nil }

    var summary: Summary {
        var s = Summary()
        for value in statuses.values {
            switch value {
            case .approaching: s.approaching += 1
            case .arrived: s.arrived += 1
            case .ready: s.ready += 1
            case .notAttending: s.notAttending += 1
            case .unknown, .riding, .returning, .reachedHome: s.unknown += 1
            }
        }
        return s
    }

    /// Configures meetup tracking for a ride. Preserves existing participant statuses when called
    /// again for the same ride (e.g. when returning to the screen).
    func configure(rideId: UUID, meetup: MeetupLocation, participantIDs: [UUID], preserveExisting: Bool = true) {
        if preserveExisting, self.rideId == rideId {
            self.meetup = meetup
            for id in participantIDs where statuses[id] == nil {
                statuses[id] = .approaching
            }
            persist()
            return
        }
        self.rideId = rideId
        self.meetup = meetup
        statuses = Dictionary(uniqueKeysWithValues: participantIDs.map { ($0, .approaching) })
        arrivalTimes = [:]
        lastUpdatedAt = [:]
        insideSince = [:]
        arrivedNotifiedIDs = []
        delayedNotifiedIDs = []
        locationSharingEnabled = false
        persist()
    }

    func setStatus(_ status: ParticipantRideStatus, for riderId: UUID, at date: Date = .now) {
        // Accept status updates for known participants; also track newly accepted riders dynamically.
        statuses[riderId] = status
        lastUpdatedAt[riderId] = date
        if status == .notAttending || status == .unknown {
            insideSince[riderId] = nil
        }
        if status == .arrived || status == .ready {
            arrivalTimes[riderId] = arrivalTimes[riderId] ?? date
        }
        persist()
    }

    /// Call with fresh fixes only. Arrival is suggested after a continuous dwell period.
    /// It does not mark the rider ready to start; that is a separate user/organiser action.
    @discardableResult
    func updateLocation(
        riderId: UUID,
        location: CLLocation,
        now: Date = .now,
        maximumHorizontalAccuracy: CLLocationAccuracy = 100
    ) -> Bool {
        guard let meetup, let currentStatus = statuses[riderId],
              currentStatus == .approaching || currentStatus == .unknown else { return false }

        lastUpdatedAt[riderId] = now

        guard MeetupArrivalTracker.isInside(
            location: location,
            meetup: meetup,
            maximumHorizontalAccuracy: maximumHorizontalAccuracy
        ) else {
            insideSince[riderId] = nil
            if currentStatus == .unknown, location.horizontalAccuracy >= 0,
               location.horizontalAccuracy <= maximumHorizontalAccuracy {
                statuses[riderId] = .approaching
                persist()
            }
            return false
        }

        let start = insideSince[riderId] ?? now
        insideSince[riderId] = start
        guard now.timeIntervalSince(start) >= meetup.arrivalDwellSeconds else { return false }

        statuses[riderId] = .arrived
        arrivalTimes[riderId] = now
        persist()
        return true
    }

    /// Explicitly marks an arrived rider as ready to start the official ride.
    @discardableResult
    func markReady(riderId: UUID, at date: Date = .now) -> Bool {
        guard statuses[riderId] == .arrived else { return false }
        statuses[riderId] = .ready
        lastUpdatedAt[riderId] = date
        persist()
        return true
    }

    /// Explicitly marks a rider as not attending the ride.
    func markNotAttending(riderId: UUID, at date: Date = .now) {
        statuses[riderId] = .notAttending
        insideSince[riderId] = nil
        lastUpdatedAt[riderId] = date
        persist()
    }

    /// Returns true once per rider when they arrive so the organiser isn't spammed by duplicate events.
    func consumeArrivalNotification(for riderId: UUID) -> Bool {
        guard arrivedNotifiedIDs.insert(riderId).inserted else { return false }
        persist()
        return true
    }

    /// Detects participants who are still approaching/unknown well after departure and have not been alerted yet.
    func consumeDelayedRiderIDs(expectedDeparture: Date, now: Date = .now, graceSeconds: TimeInterval = 15 * 60) -> [UUID] {
        guard now >= expectedDeparture.addingTimeInterval(graceSeconds) else { return [] }
        let newlyDelayed = statuses.compactMap { riderId, status -> UUID? in
            guard status == .approaching || status == .unknown else { return nil }
            guard !delayedNotifiedIDs.contains(riderId) else { return nil }
            return riderId
        }.sorted { $0.uuidString < $1.uuidString }
        if !newlyDelayed.isEmpty {
            delayedNotifiedIDs.formUnion(newlyDelayed)
            persist()
        }
        return newlyDelayed
    }

    func isDelayed(riderId: UUID, expectedDeparture: Date, now: Date = .now, graceSeconds: TimeInterval = 15 * 60) -> Bool {
        guard let status = statuses[riderId], status == .approaching || status == .unknown else { return false }
        return now >= expectedDeparture.addingTimeInterval(graceSeconds)
    }

    func status(for riderId: UUID) -> ParticipantRideStatus {
        statuses[riderId] ?? .unknown
    }

    func restoreFromLocal() {
        guard let data = defaults.data(forKey: storageKey),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        rideId = state.rideId
        meetup = state.meetup
        statuses = state.statuses
        arrivalTimes = state.arrivalTimes
        lastUpdatedAt = state.lastUpdatedAt
        arrivedNotifiedIDs = Set(state.arrivedNotifiedIDs)
        delayedNotifiedIDs = Set(state.delayedNotifiedIDs)
        locationSharingEnabled = state.locationSharingEnabled ?? false
        insideSince = [:]
    }

    func reset() {
        rideId = nil
        meetup = nil
        statuses = [:]
        arrivalTimes = [:]
        lastUpdatedAt = [:]
        insideSince = [:]
        arrivedNotifiedIDs = []
        delayedNotifiedIDs = []
        locationSharingEnabled = false
        defaults.removeObject(forKey: storageKey)
    }

    private func persist() {
        guard let rideId, let meetup else { return }
        let state = PersistedState(
            rideId: rideId,
            meetup: meetup,
            statuses: statuses,
            arrivalTimes: arrivalTimes,
            lastUpdatedAt: lastUpdatedAt,
            arrivedNotifiedIDs: Array(arrivedNotifiedIDs),
            delayedNotifiedIDs: Array(delayedNotifiedIDs),
            locationSharingEnabled: locationSharingEnabled
        )
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: storageKey)
        }
    }
}
