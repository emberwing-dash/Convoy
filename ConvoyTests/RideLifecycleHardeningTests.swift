// RideLifecycleHardeningTests.swift — the pre-merge fixes on top of feature/NavigationAndTracking:
// server timestamps, server-phase adoption, per-ride key cleanup, the meetup sharing choice,
// protected storage for home destinations, and the reached-home inbox kind.
import Foundation
import Testing
@testable import Convoy

@MainActor
@Suite("Ride lifecycle — pre-merge hardening", .serialized)
struct RideLifecycleHardeningTests {
    private func makeDefaults(_ name: String) -> UserDefaults {
        let suite = "convoy.test.hardening.\(name).\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        return d
    }

    private func tempStore() -> ProtectedFileStore {
        ProtectedFileStore(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("convoy-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("return.json"))
    }

    // MARK: Server timestamps

    @Test func serverTimestampsParseWithAndWithoutFractionalSeconds() throws {
        let micro = try #require(ServerTimestamp.parse("2026-12-22T10:41:52.123456+00:00"))
        let whole = try #require(ServerTimestamp.parse("2026-12-22T10:41:52+00:00"))
        #expect(abs(micro.timeIntervalSince(whole) - 0.123) < 0.001)
        #expect(ServerTimestamp.parse("2026-12-22T10:41:52Z") == whole)
        #expect(ServerTimestamp.parse("2026-12-22 16:11:52.5+05:30")?.timeIntervalSince(whole) == 0.5)
        #expect(ServerTimestamp.parse("2026-12-22 10:41:52+00") == whole)
        #expect(ServerTimestamp.parse(nil) == nil)
        #expect(ServerTimestamp.parse("") == nil)
        #expect(ServerTimestamp.parse("yesterday") == nil)
        // The bug: the formatter the branch used returns nil for what Postgres actually sends.
        #expect(ISO8601DateFormatter().date(from: "2026-12-22T10:41:52.123456+00:00") == nil)
    }

    // MARK: Phase rules match the server

    @Test func clientTransitionsMatchTheServerRule() {
        // Same pairs as transition_ride_lifecycle (supabase/migrations/20261222010000_ride_lifecycle_hardening.sql).
        let server: Set<String> = ["meetup>active", "meetup>completed", "active>returnHome", "active>completed", "returnHome>completed"]
        for from in RideLifecyclePhase.allCases {
            for to in RideLifecyclePhase.allCases where from != to {
                #expect(from.canTransition(to: to) == server.contains("\(from.rawValue)>\(to.rawValue)"),
                        "\(from.rawValue) -> \(to.rawValue)")
            }
        }
    }

    @Test func serverPhaseIsAdoptedOnlyWhenItIsAhead() {
        let lc = RideLifecycleManager(defaults: makeDefaults("adopt"), keyPrefix: "lc")
        let ride = UUID()
        lc.beginMeetup(rideId: ride)
        #expect(lc.adoptServerPhase(.active, rideId: ride))
        #expect(lc.phase == .active && lc.snapshot?.officialRideStartedAt != nil)
        #expect(!lc.adoptServerPhase(.meetup, rideId: ride))          // never backwards
        #expect(lc.phase == .active)
        #expect(!lc.adoptServerPhase(.active, rideId: ride))          // same phase: nothing to do
        #expect(lc.adoptServerPhase(.completed, rideId: ride))
        #expect(lc.phase == .completed && lc.snapshot?.completedAt != nil)
        // A ride this phone never saw starts from the server's phase.
        let other = UUID()
        #expect(lc.adoptServerPhase(.returnHome, rideId: other))
        #expect(lc.snapshot?.rideId == other && lc.phase == .returnHome)
    }

    // MARK: Completed ride state is cleaned up

    @Test func completedRidesLeaveNoPerRideKeys() {
        let d = makeDefaults("prune")
        let old1 = UUID(), old2 = UUID()
        d.set(Data("x".utf8), forKey: "lc.\(old1.uuidString.lowercased())")
        d.set(Data("x".utf8), forKey: "lc.\(old2.uuidString.lowercased())")
        d.set("keep", forKey: "lc.notARide")
        let lc = RideLifecycleManager(defaults: d, keyPrefix: "lc")    // init prunes leftovers
        #expect(d.data(forKey: "lc.\(old1.uuidString.lowercased())") == nil)
        #expect(d.data(forKey: "lc.\(old2.uuidString.lowercased())") == nil)
        #expect(d.string(forKey: "lc.notARide") == "keep")             // only ride keys are touched

        let ride = UUID()
        let key = "lc.\(ride.uuidString.lowercased())"
        lc.ensureActive(rideId: ride)
        #expect(d.data(forKey: key) != nil)                            // kept while the ride runs
        lc.beginReturnHome()
        #expect(lc.complete())
        #expect(d.data(forKey: key) == nil)                            // gone once completed
    }

    // MARK: Meetup location sharing

    @Test func meetupLocationSharingIsOffUntilTheRiderTurnsItOn() {
        let d = makeDefaults("share")
        let m = MeetupManager(defaults: d, storageKey: "meetup")
        let ride = UUID()
        let point = MeetupLocation(name: "Toll Plaza", latitude: 12.97, longitude: 77.59)
        m.configure(rideId: ride, meetup: point, participantIDs: [UUID()])
        #expect(!m.locationSharingEnabled)
        m.setLocationSharing(true)
        #expect(MeetupManager(defaults: d, storageKey: "meetup").locationSharingEnabled)   // survives relaunch
        m.configure(rideId: ride, meetup: point, participantIDs: [])
        #expect(m.locationSharingEnabled)                              // same ride: choice kept
        m.configure(rideId: UUID(), meetup: point, participantIDs: [])
        #expect(!m.locationSharingEnabled)                             // a new ride asks again
        m.setLocationSharing(true)
        m.reset()
        #expect(!m.locationSharingEnabled)
        #expect(!MeetupManager(defaults: d, storageKey: "meetup").locationSharingEnabled)
    }

    @Test func meetupStateSavedByTheBranchStillLoads() throws {
        // State written before the sharing choice existed has no such key: it loads as "not sharing".
        let d = makeDefaults("legacyMeetup")
        let ride = UUID(), rider = UUID()
        let old = """
        {"rideId":"\(ride.uuidString)","meetup":{"id":"\(UUID().uuidString)","name":"Cafe","latitude":1,"longitude":2,"arrivalRadiusMeters":120,"arrivalDwellSeconds":12},
         "statuses":["\(rider.uuidString)","arrived"],"arrivalTimes":[],"lastUpdatedAt":[],"arrivedNotifiedIDs":[],"delayedNotifiedIDs":[]}
        """
        d.set(Data(old.utf8), forKey: "meetup")
        let m = MeetupManager(defaults: d, storageKey: "meetup")
        #expect(m.rideId == ride)
        #expect(m.status(for: rider) == .arrived)
        #expect(!m.locationSharingEnabled)
    }

    // MARK: Home destinations are not in UserDefaults

    @Test func protectedFileIsExcludedFromBackupAndReadable() throws {
        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        #expect(store.load() == nil)
        try store.save(Data("secret".utf8))
        #expect(store.load() == Data("secret".utf8))
        let values = try store.url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        #expect(values.isExcludedFromBackup == true)
        let attrs = try FileManager.default.attributesOfItem(atPath: store.url.path)
        if let protection = attrs[.protectionKey] as? FileProtectionType {   // reported on devices
            #expect(protection == .completeUntilFirstUserAuthentication)
        }
        store.remove()
        #expect(store.load() == nil)
    }

    @Test func homeDestinationMovesOutOfUserDefaults() throws {
        let d = makeDefaults("legacyReturn")
        let store = tempStore()
        defer { try? FileManager.default.removeItem(at: store.url.deletingLastPathComponent()) }
        // An earlier build kept the home address in UserDefaults.
        let legacy = ReturnJourneyManager(defaults: d, storageKey: "ride.return.state")
        legacy.saveDestination(SavedReturnDestination(name: "Home", address: "12 MG Road", latitude: 12.93, longitude: 77.62, kind: .home))
        #expect(d.data(forKey: "ride.return.state") != nil)

        let m = ReturnJourneyManager(store: store, legacyDefaults: d, legacyKey: "ride.return.state")
        #expect(m.homeDestination?.address == "12 MG Road")             // nothing lost
        #expect(d.data(forKey: "ride.return.state") == nil)             // and nothing left in UserDefaults
        m.saveDestination(SavedReturnDestination(name: "Office", address: "Whitefield", latitude: 12.97, longitude: 77.75, kind: .saved))
        #expect(d.dictionaryRepresentation().values.contains { ($0 as? Data).map { String(decoding: $0, as: UTF8.self).contains("Whitefield") } ?? false } == false)
        #expect(ReturnJourneyManager(store: store, legacyDefaults: d).savedDestinations.count == 2)   // read back from the file

        m.reset(keepSavedDestinations: false)                           // what sign-out / account deletion run
        #expect(store.load() == nil)
        #expect(ReturnJourneyManager(store: store, legacyDefaults: d).homeDestination == nil)
    }

    @Test func reachingHomeForgetsWhereHomeIs() throws {
        let m = ReturnJourneyManager(defaults: makeDefaults("forget"), storageKey: "ret")
        let ride = UUID(), me = UUID()
        m.start(ReturnJourney(rideId: ride, riderId: me, destinationName: "Home",
                              destinationLatitude: 12.93, destinationLongitude: 77.62, destinationKind: .home, locationSharingEnabled: true))
        let done = try #require(m.confirmReachedHome(riderId: me))
        #expect(done.destinationLatitude == 12.93)                      // the caller still gets the trip
        let kept = try #require(m.journey(for: ride, riderId: me))
        #expect(kept.isConfirmedReached && kept.destinationLatitude == 0 && kept.destinationLongitude == 0)
        #expect(!kept.locationSharingEnabled)
    }

    @Test func finishedJourneysArePrunedAfterAWeek() throws {
        let m = ReturnJourneyManager(defaults: makeDefaults("prune"), storageKey: "ret")
        let ride = UUID(), me = UUID()
        m.start(ReturnJourney(rideId: ride, riderId: me, destinationName: "Home",
                              destinationLatitude: 1, destinationLongitude: 2, destinationKind: .home))
        m.recordRemoteStatus(.reachedHome, rideId: ride, riderId: UUID())
        _ = m.confirmReachedHome(riderId: me, at: Date().addingTimeInterval(-8 * 24 * 3600))
        m.pruneFinished()
        #expect(m.journey(for: ride, riderId: me) == nil)
        #expect(m.remoteStatuses[ride] == nil)
    }

    // MARK: Sign-out and account deletion leave nothing behind

    @Test func signOutCleanupWipesLifecycleStateAndHomeAddress() async throws {
        // AppState.signOut() runs this, and both sign-out and account deletion (AccountSession) call it.
        let ride = UUID(), me = UUID()
        MeetupManager.shared.configure(rideId: ride, meetup: MeetupLocation(name: "Cafe", latitude: 1, longitude: 2), participantIDs: [me])
        MeetupManager.shared.setLocationSharing(true)
        RideLifecycleManager.shared.beginMeetup(rideId: ride)
        ReturnJourneyManager.shared.saveDestination(SavedReturnDestination(name: "Home", address: "12 MG Road", latitude: 12.93, longitude: 77.62, kind: .home))
        ReturnJourneyManager.shared.start(ReturnJourney(rideId: ride, riderId: me, destinationName: "Home",
                                                        destinationLatitude: 12.93, destinationLongitude: 77.62, destinationKind: .home))
        let file = ProtectedFileStore.appSupport("return-journeys.json")
        #expect(file.load() != nil)

        await ActiveRideSession.shared.resetAllLifecycleState()

        #expect(file.load() == nil)
        #expect(ReturnJourneyManager.shared.homeDestination == nil && ReturnJourneyManager.shared.journeys.isEmpty)
        #expect(MeetupManager.shared.rideId == nil && !MeetupManager.shared.locationSharingEnabled)
        #expect(RideLifecycleManager.shared.snapshot == nil)
        let d = UserDefaults.standard
        #expect(d.data(forKey: "ride.meetup.state") == nil)
        #expect(d.data(forKey: "ride.lifecycle.current") == nil)
        #expect(d.data(forKey: "ride.lifecycle.\(ride.uuidString.lowercased())") == nil)
        #expect(d.data(forKey: "ride.return.state") == nil)
        #expect(!ActiveRideSession.shared.isMeetupActive && !ActiveRideSession.shared.isReturnHomeTracking)
    }

    // MARK: Reached-home push in the inbox

    @Test func reachedHomeNoticeShowsInTheInbox() throws {
        let kind = try #require(InboxKind(rawValue: "ride_reached_home"))
        #expect(NotificationType(inbox: kind) == .rideUpdated)
        #expect(NotificationType(inbox: kind).isRideRelated)
    }
}
