// GroupNavigationAPI.swift — what the server says about a live ride, and the calls that change it.
//
// The server owns the truth: who is on the ride, which channel it uses right now, who agreed to share
// their location, and each phone's public signing key. Messages on the channel are only hints to ask again.
// Backend: supabase/migrations/20261223000000_group_navigation.sql. On a server without it every call
// answers `.unsupported` and the session falls back to the earlier behaviour.
import Foundation
import CoreLocation
import Supabase

nonisolated struct LiveSession: Decodable, Sendable, Equatable {
    struct Member: Decodable, Sendable, Equatable, Identifiable {
        let userId: UUID
        let name: String
        let status: String?
        let sharing: Bool
        let inNavigation: Bool
        let left: Bool
        let key: String?
        var id: UUID { userId }
        enum CodingKeys: String, CodingKey {
            case userId = "user_id", name, status, sharing, inNavigation = "in_navigation", left, key
        }
    }

    /// "accepted" while this account is on the ride; "none"/"declined"/"invited" otherwise; "gone" when cancelled.
    let membership: String
    var epoch = 0
    var topic = ""
    var open = false
    var phase: String? = nil
    var started = false
    var isCompleted = false
    var organiserId: UUID? = nil
    var riders: [Member] = []

    var isMember: Bool { membership == "accepted" }

    enum CodingKeys: String, CodingKey {
        case membership, epoch, topic, open, phase, started, riders
        case isCompleted = "is_completed", organiserId = "organiser_id"
    }
    init(membership: String, epoch: Int = 0, topic: String = "", open: Bool = false, phase: String? = nil,
         started: Bool = false, isCompleted: Bool = false, organiserId: UUID? = nil, riders: [Member] = []) {
        self.membership = membership; self.epoch = epoch; self.topic = topic; self.open = open; self.phase = phase
        self.started = started; self.isCompleted = isCompleted; self.organiserId = organiserId; self.riders = riders
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        membership = try c.decode(String.self, forKey: .membership)
        epoch = try c.decodeIfPresent(Int.self, forKey: .epoch) ?? 0
        topic = try c.decodeIfPresent(String.self, forKey: .topic) ?? ""
        open = try c.decodeIfPresent(Bool.self, forKey: .open) ?? false
        phase = try c.decodeIfPresent(String.self, forKey: .phase)
        started = try c.decodeIfPresent(Bool.self, forKey: .started) ?? false
        isCompleted = try c.decodeIfPresent(Bool.self, forKey: .isCompleted) ?? false
        organiserId = try c.decodeIfPresent(UUID.self, forKey: .organiserId)
        riders = try c.decodeIfPresent([Member].self, forKey: .riders) ?? []
    }
}

nonisolated enum LiveSessionResult: Sendable {
    case session(LiveSession)
    /// The server doesn't have the group-navigation migration yet.
    case unsupported
    /// This account isn't an accepted member, or the ride is over.
    case refused
    /// No answer (offline, timeout). Try again later; nothing may be assumed.
    case failed
}

nonisolated enum GroupNavigationAPI {
    private struct RideParam: Encodable, Sendable { let p_ride_id: UUID }

    static func session(rideId: UUID) async -> LiveSessionResult {
        await run { try await $0.rpc("ride_live_session", params: RideParam(p_ride_id: rideId)).execute().value }
    }

    /// Opens the group ride on this phone. `share` is the rider's own answer on the consent screen.
    static func enter(rideId: UUID, share: Bool, publicKey: String) async -> LiveSessionResult {
        struct P: Encodable, Sendable { let p_ride_id: UUID; let p_share: Bool; let p_signing_key: String }
        return await run {
            try await $0.rpc("enter_ride_navigation", params: P(p_ride_id: rideId, p_share: share, p_signing_key: publicKey))
                .execute().value
        }
    }

    private static func run(_ call: (SupabaseClient) async throws -> LiveSession) async -> LiveSessionResult {
        do { return .session(try await call(SupabaseManager.shared.client)) }
        catch where SupabaseManager.isMissingFunction(error) { return .unsupported }
        catch { return isRefusal(error) ? .refused : .failed }
    }

    static func isRefusal(_ error: Error) -> Bool {
        if let e = error as? PostgrestError { return ["42501", "22023", "P0002"].contains(e.code ?? "") }
        return false
    }

    /// Returns false when it must be tried again.
    static func setSharing(rideId: UUID, share: Bool) async -> Bool {
        struct P: Encodable, Sendable { let p_ride_id: UUID; let p_share: Bool }
        return await done { try await $0.rpc("set_ride_location_sharing", params: P(p_ride_id: rideId, p_share: share)).execute() }
    }
    static func leaveNavigation(rideId: UUID) async -> Bool {
        await done { try await $0.rpc("leave_ride_navigation", params: RideParam(p_ride_id: rideId)).execute() }
    }
    private static func done(_ call: (SupabaseClient) async throws -> Void) async -> Bool {
        do { try await call(SupabaseManager.shared.client); return true }
        catch { return SupabaseManager.isMissingFunction(error) || isRefusal(error) }
    }

    /// Organiser: starts the ride for everyone and tells them, in one transaction. Safe to repeat.
    static func start(rideId: UUID) async throws {
        do { try await SupabaseManager.shared.client.rpc("start_group_ride", params: RideParam(p_ride_id: rideId)).execute() }
        catch where SupabaseManager.isMissingFunction(error) {
            try await SupabaseManager.shared.markRideStarted(rideId: rideId)
            try? await SupabaseManager.shared.transitionRideLifecycle(rideId: rideId, phase: .active)
        }
    }

    /// Organiser: ends the ride for everyone. Safe to repeat.
    static func end(rideId: UUID) async throws {
        do { try await SupabaseManager.shared.client.rpc("end_group_ride", params: RideParam(p_ride_id: rideId)).execute() }
        catch where SupabaseManager.isMissingFunction(error) {
            try await SupabaseManager.shared.completeGroupRide(rideId: rideId)
            try? await SupabaseManager.shared.transitionRideLifecycle(rideId: rideId, phase: .returnHome)
        }
    }

    /// Leaves the trip. False = the server has no such function yet.
    static func leaveTrip(rideId: UUID) async throws -> Bool {
        do { try await SupabaseManager.shared.client.rpc("leave_ride", params: RideParam(p_ride_id: rideId)).execute(); return true }
        catch where SupabaseManager.isMissingFunction(error) { return false }
    }

    static func removeMember(rideId: UUID, userId: UUID) async throws {
        struct P: Encodable, Sendable { let p_ride_id: UUID; let p_user_id: UUID }
        do {
            try await SupabaseManager.shared.client
                .rpc("remove_ride_member", params: P(p_ride_id: rideId, p_user_id: userId)).execute()
        } catch where SupabaseManager.isMissingFunction(error) {
            try await SupabaseManager.shared.client.from("ride_members").delete()
                .eq("ride_id", value: rideId).eq("user_id", value: userId).execute()
        }
    }
}

/// Remembers, per ride, the rider's own answer to "share my live location with this group?".
/// No answer means no sharing.
nonisolated enum SharingConsent {
    private static func key(_ ride: UUID) -> String { "ride.shareConsent.\(ride.uuidString.lowercased())" }
    static func answer(for ride: UUID, in d: UserDefaults = .standard) -> Bool? { d.object(forKey: key(ride)) as? Bool }
    static func record(_ share: Bool, for ride: UUID, in d: UserDefaults = .standard) { d.set(share, forKey: key(ride)) }
    static func forget(_ ride: UUID, in d: UserDefaults = .standard) { d.removeObject(forKey: key(ride)) }
    static func forgetAll(in d: UserDefaults = .standard) {
        for k in d.dictionaryRepresentation().keys where k.hasPrefix("ride.shareConsent.") { d.removeObject(forKey: k) }
    }
}
