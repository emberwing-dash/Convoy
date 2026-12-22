import Foundation
import Observation
import CoreLocation

/// Independent return journeys. Different routes are expected and must never trigger RallyCoordinator.
/// Private destination coordinates are persisted locally on this device only and are never broadcast
/// to other riders or stored in shared Supabase tables.
@MainActor
@Observable
final class ReturnJourneyManager {
    static let shared = ReturnJourneyManager()

    struct PersistedState: Codable, Sendable {
        var journeys: [UUID: ReturnJourney]
        var arrivalSuggestions: [UUID]
        var remoteStatuses: [UUID: [UUID: ParticipantRideStatus]]
        var remoteStatusTimes: [UUID: [UUID: Date]]
        var savedDestinations: [SavedReturnDestination]
    }

    private let defaults: UserDefaults
    private let storageKey: String

    init(defaults: UserDefaults = .standard, storageKey: String = "ride.return.state") {
        self.defaults = defaults
        self.storageKey = storageKey
        restoreFromLocal()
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
        journeys[riderId] = journey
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
        guard let data = defaults.data(forKey: storageKey),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        journeys = state.journeys
        arrivalSuggestions = Set(state.arrivalSuggestions)
        remoteStatuses = state.remoteStatuses
        remoteStatusTimes = state.remoteStatusTimes
        savedDestinations = state.savedDestinations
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
        defaults.removeObject(forKey: storageKey)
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
            defaults.set(data, forKey: storageKey)
        }
    }
}
