// RideLifecycle.swift — one set of rules for where a planned ride is in its life.
//
//   scheduled  → before the start window opens (countdown, nobody can start)
//   ready      → the admin can start it (from 60 min before departure)
//   waiting    → a rider is waiting for the admin to start it (never shown as live)
//   live       → the admin started it (server tag "Ongoing"); riders can join the live map
//   ridingHere → this phone is in the ride
//   missed     → never started and the day is over; it leaves Home but never counts as a past ride
//   completed  → ended by the admin (or the solo rider); the only rides that become past rides
//
// A started ride never drops off on its own: it stays live until it is ended (or the server closes it).
import Foundation

enum RideStage: Equatable {
    case scheduled(opensAt: Date)
    case ready
    case waiting
    case live
    case ridingHere
    case missed
    case completed
}

extension AppState {
    /// The admin may start a ride this long before its departure time.
    static let rideStartWindow: TimeInterval = 60 * 60

    /// The ride's admin: the organiser, or anyone riding solo.
    func isRideAdmin(_ r: Ride) -> Bool {
        if let oid = r.organiserId, let me = backendUserId ?? SupabaseManager.shared.currentUserId { return oid == me || r.isSolo }
        return r.organiser.lowercased() == "you" || r.rsvp == .organizing || r.isSolo
    }

    /// The admin has started the ride (the server sets the tag when they do).
    func isStarted(_ r: Ride) -> Bool { r.id == activeRideID || r.tag == "Ongoing" }

    func rideStage(_ r: Ride, now: Date = .now) -> RideStage {
        if ActiveRideSession.shared.isActive, ActiveRideSession.shared.rideId == r.id { return .ridingHere }
        if r.isCompleted || completedRides.contains(where: { $0.id == r.id }) { return .completed }
        if isStarted(r) { return .live }
        if isFinished(r) { return .missed }
        let opens = r.departs.addingTimeInterval(-Self.rideStartWindow)
        if isRideAdmin(r) { return (now >= opens || rideDay) ? .ready : .scheduled(opensAt: opens) }
        return now >= opens ? .waiting : .scheduled(opensAt: opens)
    }
}
