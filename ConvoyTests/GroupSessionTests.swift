// GroupSessionTests.swift — a group ride on this phone, fed with the server's answers. Under test the backend is an
// address that never answers, so these also cover "started without a connection".
import Testing
import Foundation
import SwiftUI
@testable import Convoy

/// Inside the lifecycle suite: both use the app's one ride session, so they must not run at the same time.
extension RideLifecycleHardeningTests {
@Suite(.serialized) @MainActor struct GroupSessionTests {
    let me = UUID(), a = UUID(), b = UUID(), rideId = UUID()
    private var session: ActiveRideSession { .shared }
    private var live: RideLiveLocationManager { .shared }

    private func start(organiser: UUID) async -> AppState {
        let app = AppState()
        app.backendUserId = me
        var ride = Ride(id: rideId, title: "Test ride", place: "Yelagiri", subtitle: "", tag: "Ongoing", departs: .now, riders: [],
                        distance: "1 km", duration: "1 min", displayDate: "", displayTime: "", organiser: "x")
        ride.riders = [(me, "Me"), (a, "Asha"), (b, "Ravi")].map { Rider(id: $0.0, name: $0.1, status: .accepted) }
        ride.organiserId = organiser
        ride.rsvp = .going
        app.rides = [ride]
        await session.stopLocal()
        SharingConsent.forget(rideId)
        await session.start(rideId: rideId, app: app)
        return app
    }
    private func server(_ membership: String = "accepted", key: String? = nil, asha: Bool = true, completed: Bool = false, epoch: Int = 1) -> LiveSession {
        LiveSession(membership: membership, epoch: epoch, topic: "ride_live_\(rideId)_\(epoch)", open: true, started: true, isCompleted: completed,
                    organiserId: a, riders: [
            .init(userId: me, name: "Me", status: "riding", sharing: session.sharesLocation, inNavigation: true, left: false, key: key ?? live.signer.publicKey),
            .init(userId: a, name: "Asha", status: "riding", sharing: asha, inNavigation: true, left: false, key: "k")])
    }
    private func hear(_ id: UUID) {
        live.allowedSenders.insert(id)
        live.receive(RiderLiveLocation(userId: id, name: "Asha", latitude: 12.9, longitude: 80.2, heading: 0, speedKmh: 30,
                                       timestamp: Date().timeIntervalSince1970, course: nil, accuracy: 5, fixAge: 0), me: me)
    }

    @Test func nothingIsSharedBeforeTheRiderAnswers() async {
        let app = await start(organiser: a)
        #expect(session.isActive && !session.sharesLocation && session.needsSharingAnswer)
        #expect(session.trackingStatus == .notSharing)
        await session.setLocationSharing(false)
        #expect(!session.needsSharingAnswer && !session.sharesLocation)
        await session.setLocationSharing(true)
        #expect(session.sharesLocation && SharingConsent.answer(for: rideId) == true)
        await session.stopLocal(); _ = app
    }
    @Test func removedRiderLosesTheGroupButKeepsDirections() async {
        let app = await start(organiser: a)
        await session.setLocationSharing(true)
        await session.apply(server())
        hear(a)
        #expect(live.otherRidersLocations[a] != nil)
        await session.apply(LiveSession(membership: "none"))
        #expect(session.accessLost == .removed && session.isActive)
        #expect(!session.sharesLocation && !session.needsSharingAnswer)
        #expect(live.otherRidersLocations.isEmpty && live.allowedSenders.isEmpty && live.connection == .denied)
        #expect(SharingConsent.answer(for: rideId) == nil)
        // An answer that was still on its way can't bring access back.
        await session.apply(server())
        #expect(session.accessLost == .removed && live.allowedSenders.isEmpty)
        await session.setLocationSharing(true)
        #expect(!session.sharesLocation)
        await session.stopLocal(); _ = app
    }
    @Test func cancelledRideSaysSo() async {
        let app = await start(organiser: a)
        await session.apply(LiveSession(membership: "gone"))
        #expect(session.accessLost == .cancelled)
        await session.stopLocal(); _ = app
    }
    @Test func aRiderWhoStopsSharingDisappears() async {
        let app = await start(organiser: a)
        await session.apply(server())
        hear(a)
        await session.apply(server(asha: false))
        #expect(live.otherRidersLocations[a] == nil)
        await session.stopLocal(); _ = app
    }
    @Test func onlyOnePhonePerAccountShares() async {
        let app = await start(organiser: a)
        await session.setLocationSharing(true)
        await session.apply(server())
        #expect(!session.sharingElsewhere)
        await session.apply(server(key: "another phone"))
        #expect(session.sharingElsewhere && session.trackingStatus == .otherPhone)
        #expect(!live.isLocationBroadcastAllowed)
        await session.stopLocal(); _ = app
    }
    @Test func anUnsentStartIsNotMarkedAsSent() async {
        let app = await start(organiser: me)
        #expect(session.isOrganiser)
        #expect(!StorageService.shared.wasRideStartAnnounced(id: rideId))     // no server answered: the watcher tries again
        await session.stopLocal(); _ = app
    }
    @Test func smallNewsStaysQuiet() async {
        let app = await start(organiser: a)
        session.isNavVisible = true
        session.currentCard = nil
        session.note(symbol: "person", hue: .white, title: "Asha is back with the group")
        #expect(session.currentCard == nil && session.feed.first?.title == "Asha is back with the group")
        session.isNavVisible = false
        await session.stopLocal(); _ = app
    }
}
}
