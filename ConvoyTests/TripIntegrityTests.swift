import Testing
import Foundation
@testable import Convoy

/// App-side regressions from the 2026-12 trip / live-location audit. Server rules are covered by
/// supabase/tests/trip_integrity (local Postgres).
@MainActor
struct TripIntegrityTests {
    private func loc(_ id: UUID, _ t: TimeInterval = Date().timeIntervalSince1970) -> RiderLiveLocation {
        RiderLiveLocation(userId: id, name: "Rider", latitude: 12.97, longitude: 77.59, heading: 0, speedKmh: 30, timestamp: t)
    }

    @Test func liveLocationIgnoresSendersOutsideTheRoster() {
        let live = RideLiveLocationManager.shared
        let me = UUID(), member = UUID(), stranger = UUID()
        live.allowedSenders = [member]
        live.receive(loc(stranger), me: me)
        #expect(live.otherRidersLocations[stranger] == nil)
        live.receive(loc(member), me: me)
        #expect(live.otherRidersLocations[member] != nil)
        live.forgetPosition(of: member)
        live.allowedSenders = []
    }

    @Test func emptyRosterTrustsNobody() {
        let live = RideLiveLocationManager.shared
        live.allowedSenders = []
        var unknown: UUID?
        live.onUnknownSender = { unknown = $0 }
        let someone = UUID()
        live.receive(loc(someone), me: UUID())
        #expect(live.otherRidersLocations[someone] == nil, "an empty roster used to accept anyone")
        #expect(unknown == someone, "the session is asked to refresh the roster")
        live.onUnknownSender = nil
    }

    @Test func riderWhoStopsSharingLeavesTheMap() {
        let live = RideLiveLocationManager.shared
        let r = UUID()
        live.allowedSenders = [r]
        live.receive(loc(r), me: UUID())
        #expect(live.otherRidersLocations[r] != nil)
        live.forgetPosition(of: r)
        #expect(live.otherRidersLocations[r] == nil && live.lastHeard[r] == nil)
        live.allowedSenders = []
    }

    @Test func outOfOrderPositionsAreDropped() {
        let live = RideLiveLocationManager.shared
        let r = UUID(); let now = Date().timeIntervalSince1970
        live.allowedSenders = [r]
        live.receive(loc(r, now), me: UUID())
        live.receive(loc(r, now - 30), me: UUID())
        #expect(live.otherRidersLocations[r]?.timestamp == now)
        live.forgetPosition(of: r)
        live.allowedSenders = []
    }

    @Test func sharingStoppedEventRoundTripsAndOldAppsIgnoreIt() throws {
        let e = RideWireEvent(kind: .sharingStopped, senderId: UUID(), senderName: "A")
        let data = try JSONEncoder().encode(e)
        #expect(try JSONDecoder().decode(RideWireEvent.self, from: data).kind == .sharingStopped)
        // An unknown kind from a newer version never breaks decoding.
        var obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        obj["kind"] = "somethingFromTheFuture"
        let back = try JSONDecoder().decode(RideWireEvent.self, from: JSONSerialization.data(withJSONObject: obj))
        #expect(back.kind == .unknown)
    }

    @Test func missingServerFunctionIsRecognised() {
        struct E: Error, CustomStringConvertible { let description: String }
        #expect(SupabaseManager.isMissingFunction(E(description: "PostgrestError(code: PGRST202, message: Could not find the function public.invite_riders_to_ride)")))
        #expect(!SupabaseManager.isMissingFunction(E(description: "PostgrestError(code: 22023, message: Ride is full)")))
    }

    @Test func inviteResultDecodesServerShape() throws {
        let a = UUID(), b = UUID()
        let json = #"{"ride_id":"\#(UUID())","invited":["\#(a)"],"already":[],"accepted":["\#(b)"],"failed":[]}"#
        let r = try JSONDecoder().decode(SupabaseManager.InviteResult.self, from: Data(json.utf8))
        #expect(r.invited == [a] && r.accepted == [b] && r.failed.isEmpty)
    }
}
