// RideLifecyclePhaseTests.swift — Tests for the Meetup, Active Ride, Return Home, and Completed lifecycle.
import Foundation
import CoreLocation
import Testing
@testable import Convoy

@MainActor
@Suite("Ride lifecycle — meetup, active, return-home, completed")
struct RideLifecyclePhaseTests {
    private let meetupCoord = CLLocationCoordinate2D(latitude: 12.9716, longitude: 77.5946)
    private let homeCoord = CLLocationCoordinate2D(latitude: 12.9352, longitude: 77.6245)

    private func makeDefaults(name: String) -> UserDefaults {
        let suite = "convoy.test.\(name).\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        return d
    }

    private func loc(
        lat: Double,
        lon: Double,
        accuracy: CLLocationAccuracy = 10,
        timestamp: Date = .now
    ) -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lon),
            altitude: 0,
            horizontalAccuracy: accuracy,
            verticalAccuracy: accuracy,
            timestamp: timestamp
        )
    }

    private func offsetMeters(from base: CLLocationCoordinate2D, north meters: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: base.latitude + meters / 111_195.0, longitude: base.longitude)
    }

    // 1. Meetup arrival inside and outside the configured radius.
    @Test func meetupArrivalInsideAndOutsideRadius() {
        let meetup = MeetupLocation(
            name: "Cafe Coffee Day",
            latitude: meetupCoord.latitude,
            longitude: meetupCoord.longitude,
            arrivalRadiusMeters: 120,
            arrivalDwellSeconds: 10
        )

        let inside = loc(lat: offsetMeters(from: meetupCoord, north: 50).latitude, lon: meetupCoord.longitude)
        let outside = loc(lat: offsetMeters(from: meetupCoord, north: 200).latitude, lon: meetupCoord.longitude)

        #expect(MeetupArrivalTracker.isInside(location: inside, meetup: meetup))
        #expect(!MeetupArrivalTracker.isInside(location: outside, meetup: meetup))
    }

    // 2. Poor GPS accuracy does not trigger arrival.
    @Test func poorGPSAccuracyDoesNotTriggerArrival() {
        let meetup = MeetupLocation(
            name: "Shell Pump",
            latitude: meetupCoord.latitude,
            longitude: meetupCoord.longitude,
            arrivalRadiusMeters: 120,
            arrivalDwellSeconds: 0
        )

        let exactButNoisy = loc(lat: meetupCoord.latitude, lon: meetupCoord.longitude, accuracy: 250)
        let negativeAccuracy = loc(lat: meetupCoord.latitude, lon: meetupCoord.longitude, accuracy: -1)

        #expect(!MeetupArrivalTracker.isInside(location: exactButNoisy, meetup: meetup))
        #expect(!MeetupArrivalTracker.isInside(location: negativeAccuracy, meetup: meetup))
    }

    // 3. Arrival requires the configured dwell period.
    @Test func arrivalRequiresConfiguredDwellPeriod() {
        let defaults = makeDefaults(name: "dwell")
        let manager = MeetupManager(defaults: defaults, storageKey: "meetup")
        let rideId = UUID(), riderId = UUID()
        let meetup = MeetupLocation(
            name: "Toll Plaza",
            latitude: meetupCoord.latitude,
            longitude: meetupCoord.longitude,
            arrivalRadiusMeters: 120,
            arrivalDwellSeconds: 12
        )
        manager.configure(rideId: rideId, meetup: meetup, participantIDs: [riderId], preserveExisting: false)

        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let inside = loc(lat: meetupCoord.latitude, lon: meetupCoord.longitude, accuracy: 8, timestamp: t0)

        #expect(!manager.updateLocation(riderId: riderId, location: inside, now: t0))
        #expect(manager.status(for: riderId) == .approaching)

        #expect(!manager.updateLocation(riderId: riderId, location: inside, now: t0.addingTimeInterval(11)))
        #expect(manager.status(for: riderId) == .approaching)

        // Leaving resets dwell timer.
        let outside = loc(lat: offsetMeters(from: meetupCoord, north: 300).latitude, lon: meetupCoord.longitude, accuracy: 8)
        #expect(!manager.updateLocation(riderId: riderId, location: outside, now: t0.addingTimeInterval(11.5)))

        // Re-entering starts dwell again.
        #expect(!manager.updateLocation(riderId: riderId, location: inside, now: t0.addingTimeInterval(12)))
        #expect(manager.updateLocation(riderId: riderId, location: inside, now: t0.addingTimeInterval(25)))
        #expect(manager.status(for: riderId) == .arrived)
    }

    // 4. Arrived and ready are separate statuses.
    @Test func arrivedAndReadyAreSeparateStatuses() {
        let defaults = makeDefaults(name: "ready")
        let manager = MeetupManager(defaults: defaults, storageKey: "meetup")
        let rideId = UUID(), riderId = UUID()
        let meetup = MeetupLocation(
            name: "Start Point",
            latitude: meetupCoord.latitude,
            longitude: meetupCoord.longitude,
            arrivalRadiusMeters: 120,
            arrivalDwellSeconds: 0
        )
        manager.configure(rideId: rideId, meetup: meetup, participantIDs: [riderId], preserveExisting: false)

        // Cannot mark ready before arriving.
        #expect(!manager.markReady(riderId: riderId))
        #expect(manager.status(for: riderId) == .approaching)

        let inside = loc(lat: meetupCoord.latitude, lon: meetupCoord.longitude, accuracy: 5)
        #expect(manager.updateLocation(riderId: riderId, location: inside))
        #expect(manager.status(for: riderId) == .arrived)
        #expect(manager.status(for: riderId) != .ready)

        // Explicit ready confirmation moves to `.ready`.
        #expect(manager.markReady(riderId: riderId))
        #expect(manager.status(for: riderId) == .ready)
    }

    // 5. Official ride start transitions from meetup to active.
    @Test func officialRideStartTransitionsFromMeetupToActive() {
        let defaults = makeDefaults(name: "transition")
        let lifecycle = RideLifecycleManager(defaults: defaults, keyPrefix: "lc")
        let rideId = UUID()

        let snap = lifecycle.beginMeetup(rideId: rideId)
        #expect(snap.phase == .meetup)
        #expect(!lifecycle.isActiveRide)

        #expect(lifecycle.startOfficialRide())
        #expect(lifecycle.phase == .active)
        #expect(lifecycle.isActiveRide)
        #expect(lifecycle.snapshot?.officialRideStartedAt != nil)

        // Starting again is invalid / rejected.
        #expect(!lifecycle.startOfficialRide())
    }

    // 6. Return-home transition stops separation monitoring (RallyCoordinator).
    @Test func returnHomeTransitionStopsRallyCoordinator() {
        let rideId = UUID()
        let app = AppState()
        app.backendUserId = UUID()

        RideLifecycleManager.shared.restore(RideLifecycleSnapshot(rideId: rideId, phase: .active))
        RallyCoordinator.shared.start(app: app, rideId: rideId)
        #expect(RideLifecycleManager.shared.beginReturnHome())
        #expect(RideLifecycleManager.shared.phase == .returnHome)

        // Attempting to start RallyCoordinator during returnHome must stop immediately.
        RallyCoordinator.shared.start(app: app, rideId: rideId)
        #expect(RallyCoordinator.shared.lastResult == nil)
        #expect(RallyCoordinator.shared.displayStatus.isEmpty)

        // Cleanup shared state so other tests start clean.
        RallyCoordinator.shared.stop()
        RideLifecycleManager.shared.clear()
    }

    // 7. Different return routes never generate separation alerts.
    @Test func differentReturnRoutesNeverGenerateSeparationAlerts() {
        let rideId = UUID()
        let riderA = UUID(), riderB = UUID()
        let defaults = makeDefaults(name: "routes")
        let manager = ReturnJourneyManager(defaults: defaults, storageKey: "ret")

        let journeyA = ReturnJourney(
            rideId: rideId, riderId: riderA, destinationName: "Home A",
            destinationLatitude: 12.90, destinationLongitude: 77.50, locationSharingEnabled: true
        )
        let journeyB = ReturnJourney(
            rideId: rideId, riderId: riderB, destinationName: "Home B",
            destinationLatitude: 13.20, destinationLongitude: 77.80, locationSharingEnabled: true
        )
        manager.start(journeyA)
        manager.start(journeyB)

        // Riders are 40+ km apart going home; no separation state exists.
        RideLifecycleManager.shared.restore(RideLifecycleSnapshot(rideId: rideId, phase: .returnHome))
        let app = AppState()
        RallyCoordinator.shared.start(app: app, rideId: rideId)
        #expect(RallyCoordinator.shared.activeBanner == nil)
        #expect(RallyCoordinator.shared.displayStatus.isEmpty)
        #expect(manager.journey(for: riderA)?.isConfirmedReached == false)
        #expect(manager.journey(for: riderB)?.isConfirmedReached == false)

        RideLifecycleManager.shared.clear()
    }

    // 8. GPS proximity suggests arrival without automatically confirming safety.
    @Test func gpsProximitySuggestsArrivalWithoutConfirmingSafety() {
        let defaults = makeDefaults(name: "suggest")
        let manager = ReturnJourneyManager(defaults: defaults, storageKey: "ret")
        let rideId = UUID(), riderId = UUID()
        let journey = ReturnJourney(
            rideId: rideId, riderId: riderId, destinationName: "Home",
            destinationLatitude: homeCoord.latitude, destinationLongitude: homeCoord.longitude,
            destinationKind: .home, locationSharingEnabled: false
        )
        manager.start(journey)

        let atHome = loc(lat: homeCoord.latitude, lon: homeCoord.longitude, accuracy: 8)
        let suggested = manager.updateLocation(riderId: riderId, location: atHome)

        #expect(suggested)
        #expect(manager.arrivalSuggestions.contains(riderId))
        #expect(manager.journey(for: riderId)?.arrivalSuggestedAt != nil)
        #expect(manager.journey(for: riderId)?.reachedHomeAt == nil)
        #expect(manager.journey(for: riderId)?.isConfirmedReached == false)
    }

    // 9. Explicit home-arrival confirmation.
    @Test func explicitHomeArrivalConfirmation() {
        let defaults = makeDefaults(name: "confirm")
        let manager = ReturnJourneyManager(defaults: defaults, storageKey: "ret")
        let rideId = UUID(), riderId = UUID()
        manager.start(ReturnJourney(
            rideId: rideId, riderId: riderId, destinationName: "Home",
            destinationLatitude: homeCoord.latitude, destinationLongitude: homeCoord.longitude,
            destinationKind: .home
        ))

        let confirmedAt = Date(timeIntervalSince1970: 1_800_005_000)
        let confirmed = manager.confirmReachedHome(riderId: riderId, at: confirmedAt)
        #expect(confirmed?.reachedHomeAt == confirmedAt)
        #expect(confirmed?.isConfirmedReached == true)
        #expect(!manager.arrivalSuggestions.contains(riderId))
        #expect(manager.sharedStatuses(for: rideId)[riderId] == .reachedHome)

        // Confirming twice returns nil (idempotent).
        #expect(manager.confirmReachedHome(riderId: riderId) == nil)
    }

    // 10. Location-sharing opt-out.
    @Test func locationSharingOptOutStopsBroadcast() {
        let defaults = makeDefaults(name: "privacy")
        let manager = ReturnJourneyManager(defaults: defaults, storageKey: "ret")
        let rideId = UUID(), riderId = UUID()
        manager.start(ReturnJourney(
            rideId: rideId, riderId: riderId, destinationName: "Home",
            destinationLatitude: homeCoord.latitude, destinationLongitude: homeCoord.longitude,
            locationSharingEnabled: true
        ))
        #expect(manager.journey(for: riderId)?.locationSharingEnabled == true)

        manager.setLocationSharing(false, riderId: riderId)
        #expect(manager.journey(for: riderId)?.locationSharingEnabled == false)

        RideLiveLocationManager.shared.setLocationBroadcastEnabled(false)
        #expect(!RideLiveLocationManager.shared.isLocationBroadcastAllowed)
        RideLiveLocationManager.shared.setLocationBroadcastEnabled(true)
    }

    // 11. Lifecycle restoration after app relaunch.
    @Test func lifecycleRestoresAfterAppRelaunch() {
        let defaults = makeDefaults(name: "restore")
        let rideId = UUID(), riderId = UUID()

        let firstLifecycle = RideLifecycleManager(defaults: defaults, keyPrefix: "lc")
        firstLifecycle.beginMeetup(rideId: rideId)
        _ = firstLifecycle.startOfficialRide()
        _ = firstLifecycle.beginReturnHome()

        let firstReturn = ReturnJourneyManager(defaults: defaults, storageKey: "ret")
        firstReturn.start(ReturnJourney(
            rideId: rideId, riderId: riderId, destinationName: "Home",
            destinationLatitude: homeCoord.latitude, destinationLongitude: homeCoord.longitude,
            destinationKind: .home, locationSharingEnabled: false
        ))

        // Simulate fresh app launch reading from the same persistent store.
        let restoredLifecycle = RideLifecycleManager(defaults: defaults, keyPrefix: "lc")
        let restoredReturn = ReturnJourneyManager(defaults: defaults, storageKey: "ret")

        #expect(restoredLifecycle.snapshot?.rideId == rideId)
        #expect(restoredLifecycle.phase == .returnHome)
        #expect(restoredReturn.journey(for: riderId)?.destinationName == "Home")
        #expect(restoredReturn.journey(for: riderId)?.locationSharingEnabled == false)
    }

    // 12. Duplicate event and notification handling + backward-compatible decoding.
    @Test func duplicateEventAndBackwardCompatibleWireDecoding() throws {
        let defaults = makeDefaults(name: "dedupe")
        let meetupManager = MeetupManager(defaults: defaults, storageKey: "meetup")
        let rideId = UUID(), riderId = UUID()
        let meetup = MeetupLocation(
            name: "Base Camp",
            latitude: meetupCoord.latitude,
            longitude: meetupCoord.longitude
        )
        meetupManager.configure(rideId: rideId, meetup: meetup, participantIDs: [riderId], preserveExisting: false)

        // Arrival notification fires once per rider.
        #expect(meetupManager.consumeArrivalNotification(for: riderId))
        #expect(!meetupManager.consumeArrivalNotification(for: riderId))

        // Delayed notification fires once per rider.
        let pastDeparture = Date().addingTimeInterval(-3600)
        let firstDelayed = meetupManager.consumeDelayedRiderIDs(expectedDeparture: pastDeparture)
        #expect(firstDelayed == [riderId])
        #expect(meetupManager.consumeDelayedRiderIDs(expectedDeparture: pastDeparture).isEmpty)

        // Stable notification identifiers.
        let a1 = ConvoyNotificationKind.meetupArrived(name: "Ravi", meetupName: "CCD").defaultIdentifier
        let a2 = ConvoyNotificationKind.meetupArrived(name: "Ravi", meetupName: "CCD").defaultIdentifier
        #expect(a1 == a2)

        // Unknown future event kind decodes safely without crashing.
        let sender = UUID()
        let unknownJSON = """
        {"kind":"futureEventV99","senderId":"\(sender.uuidString)","senderName":"Alex"}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(RideWireEvent.self, from: unknownJSON)
        #expect(decoded.kind == .unknown)
        #expect(decoded.senderId == sender)

        // Legacy v1 payload without schemaVersion/participantStatus still decodes cleanly.
        let legacyJSON = """
        {"kind":"riderArrived","senderId":"\(sender.uuidString)","senderName":"Legacy"}
        """.data(using: .utf8)!
        let legacy = try JSONDecoder().decode(RideWireEvent.self, from: legacyJSON)
        #expect(legacy.kind == .riderArrived)
        #expect(legacy.participantStatus == nil)

        // Return-home event encodes without any private destination coordinate keys.
        let returnEvent = RideWireEvent(
            kind: .returnHomeStarted,
            senderId: sender,
            senderName: "Alex",
            participantStatus: .returning
        )
        let encoded = String(data: try JSONEncoder().encode(returnEvent), encoding: .utf8)!
        #expect(!encoded.contains("destinationLatitude"))
        #expect(!encoded.contains("destinationLongitude"))
        #expect(!encoded.contains("destinationName"))
    }
}
