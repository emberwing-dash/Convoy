// SafetyService.swift — SOS & Safety: emergency contacts, Medical ID and the SOS lifecycle,
// backed by Supabase (emergency_contacts, medical_ids, sos_events + raise_sos / resolve_sos).
import Foundation
import CoreLocation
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
    enum SOSState: Equatable { case idle, sending, sent(id: UUID?, alerted: Int), failed(String) }

    private(set) var contacts: [EmergencyContact] = []
    private(set) var medical = MedicalID()
    private(set) var history: [SOSEvent] = []
    private(set) var phase: Phase = .idle
    var sos: SOSState = .idle
    private(set) var lastFix: CLLocation?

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
            if case .idle = sos, let open = hh.first(where: { $0.isActive && $0.createdAt > Date().addingTimeInterval(-6 * 3600) }) {
                sos = .sent(id: open.id, alerted: 0)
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

    /// Records the SOS with the best location we have and alerts ride members + contacts on Convoy.
    func raiseSOS(rideId: UUID?) async {
        sos = .sending
        let fix = LocationService.shared.currentLocation
        lastFix = fix
        nonisolated struct P: Encodable, Sendable { let p_ride_id: UUID?; let p_lat: Double?; let p_lon: Double?; let p_accuracy: Double? }
        nonisolated struct R: Decodable, Sendable { let sos_id: UUID?; let recipients: Int? }
        do {
            let r: R = try await client.rpc("raise_sos", params: P(p_ride_id: rideId, p_lat: fix?.coordinate.latitude,
                                                                  p_lon: fix?.coordinate.longitude,
                                                                  p_accuracy: fix?.horizontalAccuracy)).execute().value
            sos = .sent(id: r.sos_id, alerted: r.recipients ?? 0)
            Task { await load(force: true) }
        } catch {
            sos = .failed(Self.message(error))
        }
    }

    /// "I'm safe": closes the SOS and tells everyone who was alerted.
    func resolveSOS() async {
        if case .sent(let id?, _) = sos {
            nonisolated struct P: Encodable, Sendable { let p_sos_id: UUID }
            _ = try? await client.rpc("resolve_sos", params: P(p_sos_id: id)).execute()
        }
        sos = .idle
        await load(force: true)
    }

    /// The text that goes to contacts by SMS.
    func smsBody(name: String) -> String {
        var s = "SOS from \(name) on Convoy: I need help."
        if let c = lastFix?.coordinate ?? LocationService.shared.currentLocation?.coordinate {
            s += String(format: " My location: https://maps.apple.com/?q=%.5f,%.5f", c.latitude, c.longitude)
        }
        if let b = medical.bloodType { s += " Blood type \(b)." }
        if !medical.allergies.isEmpty { s += " Allergies: \(medical.allergies.joined(separator: ", "))." }
        return s
    }

    func reset() { contacts = []; medical = MedicalID(); history = []; phase = .idle; sos = .idle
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
