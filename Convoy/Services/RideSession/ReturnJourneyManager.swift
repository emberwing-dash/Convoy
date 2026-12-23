import Foundation
import Observation
import CoreLocation

/// Independent return journeys. Different routes are expected and must never trigger RallyCoordinator.
/// Private destination coordinates are persisted locally on this device only and are never broadcast
/// to other riders or stored in shared Supabase tables. On the phone they live in a protected file
/// (see `ProtectedFileStore`), not in UserDefaults.
@MainActor
@Observable
final class ReturnJourneyManager {
    static let shared = ReturnJourneyManager(store: .appSupport("return-journeys.json"))

    struct PersistedState: Codable, Sendable {
        var journeys: [UUID: ReturnJourney]
        var arrivalSuggestions: [UUID]
        var remoteStatuses: [UUID: [UUID: ParticipantRideStatus]]
        var remoteStatusTimes: [UUID: [UUID: Date]]
        var savedDestinations: [SavedReturnDestination]
    }

    private enum Storage {
        case file(ProtectedFileStore)
        case defaults(UserDefaults, String)
    }
    private let storage: Storage

    /// Production: a protected file. A value saved in UserDefaults by earlier builds is moved into it.
    init(store: ProtectedFileStore, legacyDefaults: UserDefaults = .standard, legacyKey: String = "ride.return.state") {
        store.adoptLegacy(from: legacyDefaults, key: legacyKey)
        storage = .file(store)
        restoreFromLocal()
    }

    /// Tests only: keeps state in an isolated UserDefaults suite.
    init(defaults: UserDefaults, storageKey: String = "ride.return.state") {
        storage = .defaults(defaults, storageKey)
        restoreFromLocal()
    }

    private func loadData() -> Data? {
        switch storage {
        case .file(let f): return f.load()
        case .defaults(let d, let k): return d.data(forKey: k)
        }
    }

    private func saveData(_ data: Data) {
        switch storage {
        case .file(let f): try? f.save(data)
        case .defaults(let d, let k): d.set(data, forKey: k)
        }
    }

    private func removeData() {
        switch storage {
        case .file(let f): f.remove()
        case .defaults(let d, let k): d.removeObject(forKey: k)
        }
    }

    private(set) var journeys: [UUID: ReturnJourney] = [:]
    private(set) var arrivalSuggestions: Set<UUID> = []
    /// Shared status updates from other riders (rideId → [riderId: status]). No private destination data.
    private(set) var remoteStatuses: [UUID: [UUID: ParticipantRideStatus]] = [:]
    private(set) var remoteStatusTimes: [UUID: [UUID: Date]] = [:]
    /// Per-device saved return destinations (Home + other saved spots). Never synced publicly.
    private(set) var savedDestinations: [SavedReturnDestination] = []

    var homeDestination: SavedReturnDestination? {
        savedDestinations.first { $0.kind == .home }
    }

    func saveDestination(_ dest: SavedReturnDestination) {
        if dest.kind == .home {
            savedDestinations.removeAll { $0.kind == .home }
            savedDestinations.insert(dest, at: 0)
        } else {
            savedDestinations.removeAll { $0.id == dest.id }
            savedDestinations.append(dest)
        }
        persist()
    }

    func deleteDestination(id: UUID) {
        savedDestinations.removeAll { $0.id == id }
        persist()
    }

    func start(_ journey: ReturnJourney) {
        journeys[journey.riderId] = journey
        arrivalSuggestions.remove(journey.riderId)
        persist()
    }

    func updateLocation(
        riderId: UUID,
        location: CLLocation,
        arrivalRadiusMeters: CLLocationDistance = 150,
        maximumHorizontalAccuracy: CLLocationAccuracy = 100
    ) -> Bool {
        guard let journey = journeys[riderId],
              !journey.isConfirmedReached else { return false }

        let near = HomeArrivalTracker.isNearDestination(
            location: location,
            journey: journey,
            radiusMeters: arrivalRadiusMeters,
            maximumHorizontalAccuracy: maximumHorizontalAccuracy
        )
        if near {
            arrivalSuggestions.insert(riderId)
            var updated = journey
            updated.arrivalSuggestedAt = updated.arrivalSuggestedAt ?? .now
            journeys[riderId] = updated
            persist()
        } else {
            if arrivalSuggestions.remove(riderId) != nil {
                persist()
            }
        }
        return near
    }

    /// Explicit rider confirmation. Never infer that someone is safe solely from GPS.
    @discardableResult
    func confirmReachedHome(riderId: UUID, at date: Date = .now) -> ReturnJourney? {
        guard var journey = journeys[riderId], !journey.isConfirmedReached else { return nil }
        journey.reachedHomeAt = date
        journey.locationSharingEnabled = false
        // The trip is over: keep "reached home" for the screens, but not where home is.
        // (Saved destinations the rider chose to keep are separate and stay.)
        var kept = journey
        kept.destinationLatitude = 0
        kept.destinationLongitude = 0
        journeys[riderId] = kept
        arrivalSuggestions.remove(riderId)
        recordRemoteStatus(.reachedHome, rideId: journey.rideId, riderId: riderId, at: date)
        persist()
        return journey
    }

    func setLocationSharing(_ enabled: Bool, riderId: UUID) {
        guard var journey = journeys[riderId], !journey.isConfirmedReached else { return }
        journey.locationSharingEnabled = enabled
        journeys[riderId] = journey
        persist()
    }

    func recordRemoteStatus(_ status: ParticipantRideStatus, rideId: UUID, riderId: UUID, at date: Date = .now) {
        var rideMap = remoteStatuses[rideId] ?? [:]
        rideMap[riderId] = status
        remoteStatuses[rideId] = rideMap

        var timeMap = remoteStatusTimes[rideId] ?? [:]
        timeMap[riderId] = date
        remoteStatusTimes[rideId] = timeMap
        persist()
    }

    func sharedStatuses(for rideId: UUID) -> [UUID: ParticipantRideStatus] {
        remoteStatuses[rideId] ?? [:]
    }

    func journey(for riderId: UUID) -> ReturnJourney? {
        journeys[riderId]
    }

    func activeJourney(for rideId: UUID, riderId: UUID) -> ReturnJourney? {
        guard let j = journeys[riderId], j.rideId == rideId, !j.isConfirmedReached else { return nil }
        return j
    }

    func journey(for rideId: UUID, riderId: UUID) -> ReturnJourney? {
        guard let j = journeys[riderId], j.rideId == rideId else { return nil }
        return j
    }

    func restoreFromLocal() {
        guard let data = loadData(),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        journeys = state.journeys
        arrivalSuggestions = Set(state.arrivalSuggestions)
        remoteStatuses = state.remoteStatuses
        remoteStatusTimes = state.remoteStatusTimes
        savedDestinations = state.savedDestinations
        pruneFinished()
    }

    /// How long a finished (confirmed) journey's "reached home" is kept for the ride screens.
    static let finishedRetention: TimeInterval = 7 * 24 * 3600

    /// Drops journeys confirmed more than a week ago, and every shared status for those rides.
    func pruneFinished(now: Date = .now) {
        let stale = journeys.filter { j in
            guard let at = j.value.reachedHomeAt else { return false }
            return now.timeIntervalSince(at) > Self.finishedRetention
        }
        guard !stale.isEmpty else { return }
        for (rider, j) in stale {
            journeys.removeValue(forKey: rider)
            remoteStatuses.removeValue(forKey: j.rideId)
            remoteStatusTimes.removeValue(forKey: j.rideId)
        }
        arrivalSuggestions = Set(arrivalSuggestions.filter { journeys[$0] != nil })
        persist()
    }

    func clear(rideId: UUID) {
        journeys = journeys.filter { $0.value.rideId != rideId }
        arrivalSuggestions = Set(arrivalSuggestions.filter { journeys[$0] != nil })
        remoteStatuses.removeValue(forKey: rideId)
        remoteStatusTimes.removeValue(forKey: rideId)
        persist()
    }

    func reset(keepSavedDestinations: Bool = false) {
        journeys = [:]
        arrivalSuggestions = []
        remoteStatuses = [:]
        remoteStatusTimes = [:]
        if !keepSavedDestinations { savedDestinations = [] }
        removeData()
        if keepSavedDestinations && !savedDestinations.isEmpty { persist() }
    }

    private func persist() {
        let state = PersistedState(
            journeys: journeys,
            arrivalSuggestions: Array(arrivalSuggestions),
            remoteStatuses: remoteStatuses,
            remoteStatusTimes: remoteStatusTimes,
            savedDestinations: savedDestinations
        )
        if let data = try? JSONEncoder().encode(state) {
            saveData(data)
        }
    }
}
