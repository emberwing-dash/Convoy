// SOSAlertStore.swift — SOS alerts from other people: riders on my rides, and anyone who made me their
// emergency contact. The push wakes the phone; this is what the app then shows, kept current while it is open.
import Foundation
import CoreLocation
import UIKit
import Supabase

nonisolated struct SOSAlert: Decodable, Identifiable, Hashable, Sendable {
    let id: UUID
    let userId: UUID
    let name: String
    let rideId: UUID?
    let lat: Double?
    let lon: Double?
    let accuracy: Double?
    let fixAt: TimeInterval
    let createdAt: TimeInterval
    enum CodingKeys: String, CodingKey {
        case id, name, lat, lon, accuracy, userId = "user_id", rideId = "ride_id", fixAt = "fix_at", createdAt = "created_at"
    }
    var coordinate: CLLocationCoordinate2D? {
        guard let lat, let lon, LiveLocationRules.isValid(lat: lat, lon: lon) else { return nil }
        return .init(latitude: lat, longitude: lon)
    }
    /// "Position from just now" / "from 7 min ago": never presents an old spot as current.
    func positionAge(now: Date = .now) -> String {
        let m = Int(max(0, now.timeIntervalSince1970 - fixAt) / 60)
        return m < 1 ? "just now" : m < 60 ? "\(m) min ago" : "\(m / 60) h \(m % 60) min ago"
    }
}

@MainActor @Observable
final class SOSAlertStore {
    static let shared = SOSAlertStore()
    private init() {}

    private(set) var alerts: [SOSAlert] = []
    /// The alert open on screen.
    var shown: SOSAlert?
    /// Alerts whose banner this rider put away (the map marker stays).
    private(set) var seen: Set<UUID> = []
    private var loadedAt = Date.distantPast
    private var loading = false
    /// Something changed while a request was under way: its answer may already be old.
    private var again = false

    var banner: SOSAlert? { alerts.first { !seen.contains($0.id) } }
    func putAway(_ id: UUID) { seen.insert(id) }

    func refresh(ifOlderThan age: TimeInterval = 0) async {
        if loading { again = true; return }
        guard Date().timeIntervalSince(loadedAt) >= age, SupabaseManager.shared.currentUserId != nil else { return }
        loading = true
        defer { loading = false }
        repeat { again = false; await load() } while again
    }

    private func load() async {
        // No answer keeps what is shown: an open SOS must not vanish because this phone lost signal.
        guard let rows: [SOSAlert] = try? await SupabaseManager.shared.client.rpc("active_sos_for_me").execute().value else { return }
        loadedAt = Date()
        let known = Set(alerts.map(\.id))
        if rows.contains(where: { !known.contains($0.id) }), UIApplication.shared.applicationState == .active {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        alerts = rows
        // An SOS that ended stays open and says so; it doesn't vanish on someone riding to help.
        if let open = shown, let latest = rows.first(where: { $0.id == open.id }) { shown = latest }
    }

    /// From a tapped notification.
    func open(rideId: UUID?) async {
        await refresh()
        shown = alerts.first { $0.rideId == rideId } ?? alerts.first
    }

    func reset() { alerts = []; shown = nil; seen = []; loadedAt = .distantPast }
}
