// SafetyService.swift — SOS & Safety: emergency contacts, Medical ID and the SOS lifecycle,
// backed by Supabase (emergency_contacts, medical_ids, sos_events + raise_sos / resolve_sos).
import Foundation
import CoreLocation
import UIKit
import Supabase

nonisolated struct EmergencyContact: Identifiable, Hashable, Codable, Sendable {
    var id: UUID = UUID()
    var name: String
    var phone: String
    var relation: String = ""
    var linkedUserId: UUID? = nil
    var isPrimary: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, name, phone, relation
        case linkedUserId = "linked_user_id", isPrimary = "is_primary"
    }

    /// Digits with an optional leading +, the shape the backend accepts.
    static func normalise(_ phone: String) -> String {
        let t = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = t.filter(\.isNumber)
        return (t.hasPrefix("+") ? "+" : "") + digits
    }
    static func isValid(_ phone: String) -> Bool { (6...15).contains(normalise(phone).filter(\.isNumber).count) }

    var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        return parts.compactMap(\.first).map(String.init).joined().uppercased()
    }
}

nonisolated struct MedicalID: Codable, Hashable, Sendable {
    var bloodType: String? = nil
    var organDonor: Bool = false
    var allergies: [String] = []
    var medications: [String] = []
    var conditions: [String] = []
    var notes: String = ""

    enum CodingKeys: String, CodingKey {
        case bloodType = "blood_type", organDonor = "organ_donor", allergies, medications, conditions, notes
    }
    static let bloodTypes = ["A+", "A-", "B+", "B-", "AB+", "AB-", "O+", "O-"]
    var isEmpty: Bool { bloodType == nil && allergies.isEmpty && medications.isEmpty && conditions.isEmpty && notes.isEmpty && !organDonor }
}

nonisolated struct SOSEvent: Identifiable, Decodable, Hashable, Sendable {
    let id: UUID
    let lat: Double?
    let lon: Double?
    let status: String?
    let createdAt: Date
    let resolvedAt: Date?
    let rideId: UUID?
    enum CodingKeys: String, CodingKey {
        case id, lat, lon, status
        case createdAt = "created_at", resolvedAt = "resolved_at", rideId = "ride_id"
    }
    var isActive: Bool { (status ?? "active") == "active" && resolvedAt == nil }
}

@MainActor @Observable
final class SafetyStore {
    static let shared = SafetyStore()

    enum Phase: Equatable { case idle, loading, loaded, failed(String) }
    enum SOSState: Equatable {
        case idle, sending
        /// No connection yet: this phone keeps trying by itself until it is through or the rider cancels.
        case waiting(attempts: Int)
        case sent(id: UUID?, alerted: Int)
        case failed(String)
    }

    /// One press of the button. Kept on disk until the server has it, so closing the app doesn't lose it, and
    /// sent with the same id every time, so it can never become two alarms.
    nonisolated struct PendingSOS: Codable, Equatable, Sendable {
        var id = UUID()
        var rideId: UUID?
        var lat: Double?
        var lon: Double?
        var accuracy: Double?
        var fixAt: Date?
        var pressedAt = Date()

        /// An alarm nobody could be told about for this long is not raised out of the blue any more.
        static let lifetime: TimeInterval = 2 * 3600
        func isCurrent(now: Date = .now) -> Bool { now.timeIntervalSince(pressedAt) < Self.lifetime }
        /// Seconds before the next try: quick at first, then steady.
        static func delay(afterAttempt n: Int) -> TimeInterval { [1, 2, 4, 8, 15][min(max(n, 1), 5) - 1] }

        mutating func take(_ l: CLLocation?) {
            guard let l, l.horizontalAccuracy >= 0, fixAt.map({ l.timestamp > $0 }) ?? true,
                  LiveLocationRules.isValid(lat: l.coordinate.latitude, lon: l.coordinate.longitude) else { return }
            lat = l.coordinate.latitude; lon = l.coordinate.longitude; accuracy = l.horizontalAccuracy; fixAt = l.timestamp
        }
    }

    private(set) var contacts: [EmergencyContact] = []
    private(set) var medical = MedicalID()
    private(set) var history: [SOSEvent] = []
    private(set) var phase: Phase = .idle
    var sos: SOSState = .idle
    private(set) var lastFix: CLLocation?
    /// Riders of the group / contacts on Convoy the server alerted for the open SOS.
    private(set) var alertedRiders = 0
    private(set) var alertedContacts = 0
    private var sendTask: Task<Void, Never>?
    private var followTask: Task<Void, Never>?
    private static let pendingKey = "sos.pending", resolveKey = "sos.pendingResolve"

    private var client: SupabaseClient { SupabaseManager.shared.client }
    private var uid: UUID? { client.auth.currentUser?.id }

    /// Contacts, primary first.
    var sortedContacts: [EmergencyContact] { contacts.sorted { ($0.isPrimary ? 0 : 1, $0.name) < ($1.isPrimary ? 0 : 1, $1.name) } }

    /// What's still missing before SOS is fully useful.
    var readiness: (done: Int, total: Int) {
        let steps = [!contacts.isEmpty, medical.bloodType != nil, LocationService.shared.isAuthorized]
        return (steps.filter { $0 }.count, steps.count)
    }

    // MARK: Load

    func load(force: Bool = false) async {
        guard uid != nil else { phase = .failed("Sign in to set up SOS."); return }
        if phase == .loaded && !force { return }
        if contacts.isEmpty { phase = .loading }
        do {
            async let c: [EmergencyContact] = client.from("emergency_contacts")
                .select("id,name,phone,relation,linked_user_id,is_primary").order("created_at").execute().value
            async let m: [MedicalID] = client.from("medical_ids")
                .select("blood_type,organ_donor,allergies,medications,conditions,notes").execute().value
            async let h: [SOSEvent] = client.from("sos_events")
                .select("id,lat,lon,status,created_at,resolved_at,ride_id")
                .eq("user_id", value: uid!).order("created_at", ascending: false).limit(50).execute().value
            let (cc, mm, hh) = try await (c, m, h)
            contacts = cc; medical = mm.first ?? MedicalID(); history = hh
            phase = .loaded
            if case .idle = sos, UserDefaults.standard.data(forKey: Self.resolveKey) == nil, let open = hh.first(where: { $0.isActive && $0.createdAt > Date().addingTimeInterval(-6 * 3600) }) {
                sos = .sent(id: open.id, alerted: 0)
                follow(open.id)
            }
        } catch {
            phase = .failed(Self.message(error))
        }
    }

    // MARK: Contacts

    func save(_ contact: EmergencyContact) async throws {
        guard let uid else { throw SafetyError.signedOut }
        nonisolated struct Row: Encodable, Sendable {
            let id: UUID; let user_id: UUID; let name: String; let phone: String
            let relation: String; let linked_user_id: UUID?; let is_primary: Bool
        }
        var c = contact
        c.name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        c.phone = EmergencyContact.normalise(c.phone)
        guard !c.name.isEmpty else { throw SafetyError.invalid("Add a name.") }
        guard EmergencyContact.isValid(c.phone) else { throw SafetyError.invalid("Enter a valid phone number.") }
        // Only one primary: clear the old one first.
        if c.isPrimary, let old = contacts.first(where: { $0.isPrimary && $0.id != c.id }) {
            try await client.from("emergency_contacts").update(["is_primary": false]).eq("id", value: old.id).execute()
        }
        let row = Row(id: c.id, user_id: uid, name: c.name, phone: c.phone, relation: c.relation,
                      linked_user_id: c.linkedUserId, is_primary: c.isPrimary)
        do { try await client.from("emergency_contacts").upsert(row).execute() }
        catch { throw SafetyError.from(error) }
        if c.isPrimary { contacts = contacts.map { var x = $0; x.isPrimary = false; return x } }
        if let i = contacts.firstIndex(where: { $0.id == c.id }) { contacts[i] = c } else { contacts.append(c) }
    }

    func delete(_ contact: EmergencyContact) async throws {
        do { try await client.from("emergency_contacts").delete().eq("id", value: contact.id).execute() }
        catch { throw SafetyError.from(error) }
        contacts.removeAll { $0.id == contact.id }
    }

    // MARK: Medical ID

    func save(_ m: MedicalID) async throws {
        guard let uid else { throw SafetyError.signedOut }
        nonisolated struct Row: Encodable, Sendable {
            let user_id: UUID; let blood_type: String?; let organ_donor: Bool
            let allergies: [String]; let medications: [String]; let conditions: [String]; let notes: String; let updated_at: Date
        }
        let clean = { (a: [String]) in Array(a.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(20)) }
        let row = Row(user_id: uid, blood_type: m.bloodType, organ_donor: m.organDonor,
                      allergies: clean(m.allergies), medications: clean(m.medications), conditions: clean(m.conditions),
                      notes: String(m.notes.prefix(500)), updated_at: Date())
        do { try await client.from("medical_ids").upsert(row).execute() }
        catch { throw SafetyError.from(error) }
        medical = MedicalID(bloodType: row.blood_type, organDonor: row.organ_donor, allergies: row.allergies,
                            medications: row.medications, conditions: row.conditions, notes: row.notes)
    }

    // MARK: SOS

    /// Raises an SOS: riders on the ride and emergency contacts who use Convoy are alerted by the server.
    /// Without a connection it keeps trying; the screen offers a text message and 112 meanwhile.
    func raiseSOS(rideId: UUID?) async {
        if case .sending = sos { return }
        if case .waiting = sos { return }
        var p = PendingSOS(rideId: rideId)
        lastFix = LocationService.shared.currentLocation
        p.take(lastFix)
        Self.save(p, Self.pendingKey)
        UserDefaults.standard.removeObject(forKey: Self.resolveKey)
        sos = .sending
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        send(p)
        await sendTask?.value
    }

    private func send(_ first: PendingSOS) {
        sendTask?.cancel()
        sendTask = Task { [weak self] in
            var p = first, attempt = 0
            while !Task.isCancelled, let self {
                guard p.isCurrent() else { Self.save(PendingSOS?.none, Self.pendingKey); self.sos = .failed("There was no connection for too long. Call 112 or text your contacts."); return }
                p.take(LocationService.shared.currentLocation)
                if let l = LocationService.shared.currentLocation { self.lastFix = l }
                do {
                    let r = try await self.raise(p)
                    guard !Task.isCancelled else { return }
                    Self.save(PendingSOS?.none, Self.pendingKey)
                    self.alertedRiders = r.riders ?? 0; self.alertedContacts = r.contacts ?? 0
                    self.sos = .sent(id: r.sos_id, alerted: r.recipients ?? 0)
                    if let id = r.sos_id { self.follow(id) }
                    Task { await self.load(force: true) }
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    attempt += 1
                    // Only a server that answers "no" ends it; everything else is worth another try.
                    if error is PostgrestError, attempt >= 4 {
                        Self.save(PendingSOS?.none, Self.pendingKey)
                        self.sos = .failed(Self.message(error)); return
                    }
                    self.sos = .waiting(attempts: attempt)
                    try? await Task.sleep(for: .seconds(PendingSOS.delay(afterAttempt: attempt)))
                }
            }
        }
    }

    nonisolated private struct Raised: Decodable, Sendable { let sos_id: UUID?; let recipients: Int?; let riders: Int?; let contacts: Int? }

    private func raise(_ p: PendingSOS) async throws -> Raised {
        nonisolated struct Old: Encodable, Sendable { let p_ride_id: UUID?; let p_lat: Double?; let p_lon: Double?; let p_accuracy: Double? }
        nonisolated struct New: Encodable, Sendable {
            let p_ride_id: UUID?; let p_lat: Double?; let p_lon: Double?; let p_accuracy: Double?
            let p_client_id: UUID; let p_fix_at: Date?
        }
        do {
            return try await client.rpc("raise_sos", params: New(p_ride_id: p.rideId, p_lat: p.lat, p_lon: p.lon, p_accuracy: p.accuracy,
                                                                 p_client_id: p.id, p_fix_at: p.fixAt)).execute().value
        } catch where SupabaseManager.isMissingFunction(error) {
            return try await client.rpc("raise_sos", params: Old(p_ride_id: p.rideId, p_lat: p.lat, p_lon: p.lon, p_accuracy: p.accuracy)).execute().value
        }
    }

    /// While the SOS is open, the people alerted see where the rider is now (one row, overwritten).
    private func follow(_ id: UUID) {
        followTask?.cancel()
        LocationService.shared.startTracking()      // does nothing when a ride already owns GPS
        followTask = Task { [weak self] in
            nonisolated struct P: Encodable, Sendable { let p_sos_id: UUID; let p_lat: Double; let p_lon: Double; let p_accuracy: Double; let p_fix_at: Date }
            nonisolated struct R: Decodable, Sendable { let status: String }
            var sent = self?.lastFix
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, !Task.isCancelled, case .sent(let open?, _) = self.sos, open == id else { return }
                guard let l = LocationService.shared.currentLocation, l.horizontalAccuracy >= 0,
                      LiveLocationRules.isValid(lat: l.coordinate.latitude, lon: l.coordinate.longitude), l.timestamp > (sent?.timestamp ?? .distantPast) else { continue }
                // Moved, much more accurate, or two minutes on: worth telling.
                if let s = sent, l.distance(from: s) < 25, l.horizontalAccuracy > s.horizontalAccuracy / 2,
                   l.timestamp.timeIntervalSince(s.timestamp) < 120 { continue }
                do {
                    let r: R = try await self.client.rpc("update_sos_location", params: P(
                        p_sos_id: id, p_lat: l.coordinate.latitude, p_lon: l.coordinate.longitude,
                        p_accuracy: l.horizontalAccuracy, p_fix_at: l.timestamp)).execute().value
                    if r.status == "not_active" { return }
                    sent = l; self.lastFix = l
                } catch where SupabaseManager.isMissingFunction(error) { return } catch { continue }
            }
        }
    }

    /// Stops trying to send an SOS that hasn't gone out ("sent by mistake").
    func cancelUnsentSOS() async {
        sendTask?.cancel(); sendTask = nil
        guard let p: PendingSOS = Self.load(Self.pendingKey) else { sos = .idle; return }
        Self.save(PendingSOS?.none, Self.pendingKey)
        sos = .idle
        // The last try may have reached the server without its answer reaching us: close that one too.
        await load(force: true)
        if case .sent(let id?, _) = sos, let e = history.first(where: { $0.id == id }), e.createdAt >= p.pressedAt.addingTimeInterval(-60) { await resolveSOS() }
    }

    /// "I'm safe": closes the SOS and tells everyone who was alerted. Repeated until the server has it.
    func resolveSOS() async {
        followTask?.cancel(); followTask = nil
        if case .sent(let id?, _) = sos { Self.save(id, Self.resolveKey) }
        sos = .idle; alertedRiders = 0; alertedContacts = 0
        await flushResolve()
        await load(force: true)
    }

    private func flushResolve() async {
        nonisolated struct P: Encodable, Sendable { let p_sos_id: UUID }
        guard let id: UUID = Self.load(Self.resolveKey) else { return }
        for attempt in 1...5 {
            do {
                try await client.rpc("resolve_sos", params: P(p_sos_id: id)).execute()
                UserDefaults.standard.removeObject(forKey: Self.resolveKey); return
            } catch {
                if error is PostgrestError { UserDefaults.standard.removeObject(forKey: Self.resolveKey); return }
                try? await Task.sleep(for: .seconds(PendingSOS.delay(afterAttempt: attempt)))
            }
        }
    }

    /// App opened again: carry on with an SOS (or an "I'm safe") that hadn't reached the server.
    func resumePending() async {
        guard uid != nil else { return }
        await flushResolve()
        if let p: PendingSOS = Self.load(Self.pendingKey), sendTask == nil || sos == .idle { sos = .sending; send(p) }
        else if case .sent(let id?, _) = sos, followTask == nil { follow(id) }
    }

    private static func save<T: Encodable>(_ v: T?, _ key: String) {
        if let v, let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
    }
    private static func load<T: Decodable>(_ key: String) -> T? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }

    /// Contacts the server can't reach (not on Convoy): they get a text message from this phone.
    var textOnlyContacts: [EmergencyContact] { sortedContacts.filter { $0.linkedUserId == nil } }

    /// The text that goes to contacts by SMS.
    func smsBody(name: String, now: Date = .now) -> String {
        var s = "SOS from \(name) on Convoy: I need help."
        if let l = LocationService.shared.currentLocation ?? lastFix {
            let minutes = Int(now.timeIntervalSince(l.timestamp) / 60)
            s += minutes >= 2 ? " Where I was \(minutes) min ago:" : " My location:"
            s += String(format: " https://maps.apple.com/?q=%.5f,%.5f", l.coordinate.latitude, l.coordinate.longitude)
        }
        if let b = medical.bloodType { s += " Blood type \(b)." }
        if !medical.allergies.isEmpty { s += " Allergies: \(medical.allergies.joined(separator: ", "))." }
        return s
    }

    func reset() {
        sendTask?.cancel(); sendTask = nil; followTask?.cancel(); followTask = nil
        UserDefaults.standard.removeObject(forKey: Self.pendingKey); UserDefaults.standard.removeObject(forKey: Self.resolveKey)
        alertedRiders = 0; alertedContacts = 0
        contacts = []; medical = MedicalID(); history = []; phase = .idle; sos = .idle
        EmergencyCardStore.shared.wipe() }

    static func message(_ error: Error) -> String { SafetyError.from(error).localizedDescription }
}

enum SafetyError: LocalizedError {
    case signedOut, invalid(String), server(String)
    var errorDescription: String? {
        switch self {
        case .signedOut: "Sign in to use SOS."
        case .invalid(let m): m
        case .server(let m): m
        }
    }
    static func from(_ error: Error) -> SafetyError {
        if let e = error as? SafetyError { return e }
        let text = "\(error)"
        if text.contains("contact_limit") { return .server("You can add up to 10 emergency contacts.") }
        if text.contains("PGRST205") || text.contains("does not exist") {
            return .server("SOS isn't set up on the server yet.")
        }
        if (error as? URLError) != nil { return .server("No connection. Check your network and try again.") }
        return .server("Something went wrong. Please try again.")
    }
}
