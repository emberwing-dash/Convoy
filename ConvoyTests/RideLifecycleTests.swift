// RideLifecycleTests.swift — only the admin starts a ride; nothing is "live" or "past" before it should be.
import Foundation
import Testing
@testable import Convoy

@MainActor @Suite struct RideLifecycleTests {
    let admin = UUID()
    let member = UUID()

    /// A two-rider crew ride organised by `admin`, seen from `me`.
    func setup(me: UUID, departsIn: TimeInterval, tag: String = "Upcoming", completed: Bool = false) -> (AppState, Ride) {
        let app = AppState()
        app.backendUserId = me
        app.activeRideID = nil
        app.rideDay = false
        app.completedRides = []
        let ride = Ride(title: "Ghats run", place: "Sakleshpur", subtitle: "", tag: tag,
                        departs: Date().addingTimeInterval(departsIn),
                        riders: [Rider(id: admin, name: "Asha", role: "organiser"), Rider(id: member, name: "Ravi")],
                        plan: PlanDraft(to: "Sakleshpur", endCoord: Coord(lat: 12.94, lon: 75.78)),
                        distance: "", duration: "", displayDate: "", displayTime: "",
                        organiser: "Asha", organiserId: admin, rsvp: me == admin ? .organizing : .going,
                        isCompleted: completed)
        app.rides = [ride]
        return (app, ride)
    }

    @Test func adminCanStartOnlyInsideTheWindow() {
        let (a1, r1) = setup(me: admin, departsIn: 3 * 3600)
        if case .scheduled = a1.rideStage(r1) {} else { Issue.record("3 h early should be locked, got \(a1.rideStage(r1))") }
        let (a2, r2) = setup(me: admin, departsIn: 30 * 60)
        #expect(a2.rideStage(r2) == .ready)
        let (a3, r3) = setup(me: admin, departsIn: -2 * 3600)
        #expect(a3.rideStage(r3) == .ready)
    }

    @Test func memberWaitsForTheAdmin() {
        let (a, r) = setup(me: member, departsIn: -30 * 60)
        #expect(a.rideStage(r) == .waiting)
        #expect(!a.isRideAdmin(r))
    }

    @Test func startedRideIsLiveForEveryone() {
        let (a, r) = setup(me: member, departsIn: -30 * 60, tag: "Ongoing")
        #expect(a.rideStage(r) == .live)
    }

    @Test func startedRideNeverBecomesPastBeforeItEnds() {
        // Started yesterday and still going: not finished, not past.
        let (a, r) = setup(me: member, departsIn: -30 * 3600, tag: "Ongoing")
        #expect(!a.isFinished(r))
        #expect(a.rideStage(r) == .live)
        #expect(a.openRides.contains { $0.id == r.id })
    }

    @Test func neverStartedRideIsMissedNotCompleted() {
        let (a, r) = setup(me: admin, departsIn: -3 * 24 * 3600)
        #expect(a.rideStage(r) == .missed)
        #expect(!a.completedRides.contains { $0.id == r.id })
    }

    @Test func endedRideIsCompleted() {
        let (a, r) = setup(me: member, departsIn: -3600, tag: "Ongoing", completed: true)
        #expect(a.rideStage(r) == .completed)
    }

    @Test func freeRideHasNoDestination() {
        let (_, planned) = setup(me: admin, departsIn: 0)
        #expect(!planned.isFreeRide)
        var free = planned
        free.plan = PlanDraft()
        #expect(free.isFreeRide)
    }
}
