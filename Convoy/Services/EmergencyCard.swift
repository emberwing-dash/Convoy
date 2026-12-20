// EmergencyCard.swift — the Emergency QR.
//
// The QR is a link to one static page (web/emergency/index.html) with the rider-approved details compressed into the
// link's #fragment. No server, database, token or lookup: the details live only in the sticker, and the page just
// unpacks and shows them. Convoy's own scanner reads the same link fully offline.
// See docs/safety/OFFLINE_EMERGENCY_QR.md.
import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Compression

// MARK: - Model

/// A list field that can say "we don't know" and "none known" separately from "not filled in".
nonisolated enum ListInfo: Codable, Hashable, Sendable {
    case notProvided, unknown, noneKnown, items([String])
    var isProvided: Bool { if case .notProvided = self { false } else { true } }
}

nonisolated enum ABO: String, Codable, CaseIterable, Sendable { case a = "A", b = "B", ab = "AB", o = "O" }
nonisolated enum Rh: String, Codable, CaseIterable, Sendable { case positive = "+", negative = "-", unknown = "?" }

nonisolated enum BloodInfo: Codable, Hashable, Sendable {
    case notProvided, unknown, known(ABO, Rh)
    var isProvided: Bool { if case .notProvided = self { false } else { true } }
    var text: String? {
        switch self {
        case .notProvided: nil
        case .unknown: "Unknown"
        case .known(let g, .unknown): "\(g.rawValue) (Rh unknown)"
        case .known(let g, let rh): g.rawValue + rh.rawValue
        }
    }
}

nonisolated struct ICEContact: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var relationship = ""
    var phone = ""
    var altPhone = ""
    static func == (a: Self, b: Self) -> Bool {
        (a.name, a.relationship, a.phone, a.altPhone) == (b.name, b.relationship, b.phone, b.altPhone)
    }
    func hash(into h: inout Hasher) { h.combine(name); h.combine(relationship); h.combine(phone); h.combine(altPhone) }
}

/// Every field the rider can put on the sticker, in sticker order.
nonisolated enum CardField: String, Codable, CaseIterable, Hashable, Sendable {
    case name, preferredName, birthDate, blood, allergies, medicationAllergies, conditions, medications,
         warnings, history, contacts, instructions, communication, notes, region

    var label: String {
        switch self {
        case .name: "Name"
        case .preferredName: "Preferred name"
        case .birthDate: "Date of birth"
        case .blood: "Blood group"
        case .allergies: "Allergies"
        case .medicationAllergies: "Medication allergies"
        case .conditions: "Conditions"
        case .medications: "Current medications"
        case .warnings: "Warnings"
        case .history: "Medical history"
        case .contacts: "Emergency contacts"
        case .instructions: "Instructions"
        case .communication: "Communication needs"
        case .notes: "Notes"
        case .region: "Region"
        }
    }
    /// Off until the rider turns them on: the more personal fields.
    static let offByDefault: Set<CardField> = [.birthDate, .history, .notes]
}

nonisolated struct EmergencyCard: Codable, Hashable, Sendable {
    static let schemaVersion = 1

    var name = ""
    var preferredName = ""
    var birthDate = ""                      // YYYY-MM-DD or empty
    var blood: BloodInfo = .notProvided
    var allergies: ListInfo = .notProvided
    var medicationAllergies: ListInfo = .notProvided
    var conditions: ListInfo = .notProvided
    var medications: ListInfo = .notProvided
    var warnings: ListInfo = .notProvided
    var history: ListInfo = .notProvided
    var contacts: [ICEContact] = []
    var instructions = ""
    var communication = ""
    var notes = ""
    var region = ""
    var included: Set<CardField> = Set(CardField.allCases).subtracting(CardField.offByDefault)

    func list(_ f: CardField) -> ListInfo? {
        switch f {
        case .allergies: allergies
        case .medicationAllergies: medicationAllergies
        case .conditions: conditions
        case .medications: medications
        case .warnings: warnings
        case .history: history
        default: nil
        }
    }
    mutating func setList(_ f: CardField, _ v: ListInfo) {
        switch f {
        case .allergies: allergies = v
        case .medicationAllergies: medicationAllergies = v
        case .conditions: conditions = v
        case .medications: medications = v
        case .warnings: warnings = v
        case .history: history = v
        default: break
        }
    }
    func text(_ f: CardField) -> String? {
        switch f {
        case .name: name
        case .preferredName: preferredName
        case .birthDate: birthDate
        case .instructions: instructions
        case .communication: communication
        case .notes: notes
        case .region: region
        default: nil
        }
    }
    mutating func setText(_ f: CardField, _ v: String) {
        switch f {
        case .name: name = v
        case .preferredName: preferredName = v
        case .birthDate: birthDate = v
        case .instructions: instructions = v
        case .communication: communication = v
        case .notes: notes = v
        case .region: region = v
        default: break
        }
    }

    /// Does this field have something to put on the sticker?
    func hasValue(_ f: CardField) -> Bool {
        if let t = text(f) { return !t.trimmingCharacters(in: .whitespaces).isEmpty }
        if let l = list(f) { return l.isProvided }
        if f == .blood { return blood.isProvided }
        if f == .contacts { return !contacts.isEmpty }
        return false
    }

    /// Fields that will actually be encoded: switched on and filled in.
    var published: [CardField] { CardField.allCases.filter { included.contains($0) && hasValue($0) } }

    /// The card exactly as a scanner will read it back: only published fields, `included` = published.
    var publicCopy: EmergencyCard {
        var c = EmergencyCard()
        let p = Set(published)
        for f in p {
            if let t = text(f) { c.setText(f, t) }
            if let l = list(f) { c.setList(f, l) }
        }
        if p.contains(.blood) { c.blood = blood }
        if p.contains(.contacts) { c.contacts = contacts.map { var x = $0; x.id = UUID(); return x } }
        c.included = p
        return c
    }
}

// MARK: - Limits and validation (never truncate: reject with a reason)

nonisolated enum CardLimits {
    static let nameLength = 60, relationLength = 30, itemLength = 80, itemCount = 12
    static let textLength = 200, notesLength = 300, regionLength = 40, contactCount = 5
    /// Link length that stays an easy-to-scan code on a 5 cm sticker (QR version ~13 at level M).
    static let comfortableBytes = 400
    /// Hard cap: denser codes are hard to scan from a helmet.
    static let maxBytes = 900
    static let phonePattern = /^\+?[0-9]{3,15}$/
}

nonisolated struct CardIssue: Hashable, Sendable {
    let field: CardField
    let message: String
}

nonisolated extension EmergencyCard {
    static func normalisePhone(_ s: String) -> String {
        let t = s.filter { $0.isNumber || $0 == "+" }
        return t.hasPrefix("+") ? "+" + t.dropFirst().filter(\.isNumber) : t
    }
    static func isValidPhone(_ s: String) -> Bool { (try? CardLimits.phonePattern.wholeMatch(in: s)) != nil }

    /// Problems that stop the QR from being generated. Only checks published fields.
    func issues() -> [CardIssue] {
        var out: [CardIssue] = []
        func line(_ f: CardField, _ v: String, _ max: Int, _ what: String? = nil) {
            if v.contains(where: \.isNewline) { out.append(.init(field: f, message: "\(what ?? f.label) must be on one line.")) }
            if v.count > max { out.append(.init(field: f, message: "\(what ?? f.label) is \(v.count) characters. Shorten it to \(max).")) }
        }
        for f in published {
            switch f {
            case .name, .preferredName: line(f, text(f)!, CardLimits.nameLength)
            case .birthDate:
                let parts = birthDate.split(separator: "-").compactMap { Int($0) }
                if parts.count != 3 || birthDate.count != 10 || !(1900...2100).contains(parts[0]) || !(1...12).contains(parts[1]) || !(1...31).contains(parts[2]) {
                    out.append(.init(field: f, message: "Date of birth must be a real date."))
                }
            case .instructions, .communication: line(f, text(f)!, CardLimits.textLength)
            case .notes: line(f, notes, CardLimits.notesLength)
            case .region: line(f, region, CardLimits.regionLength)
            case .blood: break
            case .contacts:
                if contacts.count > CardLimits.contactCount {
                    out.append(.init(field: f, message: "Up to \(CardLimits.contactCount) contacts fit. Remove \(contacts.count - CardLimits.contactCount)."))
                }
                for (i, c) in contacts.enumerated() {
                    let who = c.name.isEmpty ? "Contact \(i + 1)" : c.name
                    if c.name.trimmingCharacters(in: .whitespaces).isEmpty { out.append(.init(field: f, message: "Contact \(i + 1) needs a name.")) }
                    line(f, c.name, CardLimits.nameLength, "\(who)'s name")
                    line(f, c.relationship, CardLimits.relationLength, "\(who)'s relationship")
                    if !Self.isValidPhone(c.phone) { out.append(.init(field: f, message: "\(who)'s phone number isn't valid.")) }
                    if !c.altPhone.isEmpty && !Self.isValidPhone(c.altPhone) { out.append(.init(field: f, message: "\(who)'s second number isn't valid.")) }
                }
            default:
                if case .items(let items) = list(f)! {
                    if items.isEmpty { out.append(.init(field: f, message: "\(f.label): add an item, or choose Unknown or None known.")) }
                    if items.count > CardLimits.itemCount { out.append(.init(field: f, message: "\(f.label): up to \(CardLimits.itemCount) items fit.")) }
                    for it in items {
                        if it.trimmingCharacters(in: .whitespaces).isEmpty { out.append(.init(field: f, message: "\(f.label) has an empty item.")) }
                        line(f, it, CardLimits.itemLength, "An item in \(f.label)")
                    }
                }
            }
        }
        return out
    }
}

// MARK: - Encoding: a link to a static page, with the details compressed into the #fragment
//
//   https://joydip7.github.io/convoy-sos/#1.<base64url(deflate-raw(json))>
//
// The page is plain HTML with no server, database or lookup: it unpacks the fragment in the browser. Browsers never
// send the fragment to the web host. The helper's phone needs internet once, to load the page itself.

nonisolated enum EmergencyQRCodec {
    /// Where the static helper page is published (web/emergency/index.html).
    static let pageBase = "https://joydip7.github.io/convoy-sos/"
    static let header = "CONVOY EMERGENCY INFO v1"
    static let emergencyLine = "Emergency number in India: 112"

    enum EncodeError: Error, Equatable {
        case invalid([CardIssue])
        case nothingToShare
        case tooLarge(bytes: Int, biggest: [(CardField, Int)])
        static func == (a: Self, b: Self) -> Bool {
            switch (a, b) {
            case (.invalid(let x), .invalid(let y)): x == y
            case (.nothingToShare, .nothingToShare): true
            case (.tooLarge(let x, _), .tooLarge(let y, _)): x == y
            default: false
            }
        }
    }

    /// Short JSON keys (the page uses the same ones).
    static func key(_ f: CardField) -> String {
        switch f {
        case .name: "n"
        case .preferredName: "pn"
        case .birthDate: "dob"
        case .blood: "b"
        case .allergies: "al"
        case .medicationAllergies: "ma"
        case .conditions: "co"
        case .medications: "me"
        case .warnings: "wa"
        case .history: "hi"
        case .contacts: "c"
        case .instructions: "in"
        case .communication: "cm"
        case .notes: "no"
        case .region: "rg"
        }
    }

    /// The JSON object for the published fields. Missing key = not provided.
    static func json(_ c: EmergencyCard) -> [String: Any] {
        var o: [String: Any] = ["v": EmergencyCard.schemaVersion]
        for f in c.published {
            switch f {
            case .blood:
                switch c.blood {
                case .unknown: o["b"] = "?"
                case .known(let g, let rh): o["b"] = g.rawValue + rh.rawValue
                case .notProvided: break
                }
            case .contacts:
                o["c"] = c.contacts.map { x -> [String] in
                    var a = [x.name, x.relationship, x.phone]
                    if !x.altPhone.isEmpty { a.append(x.altPhone) }
                    return a
                }
            default:
                if let t = c.text(f) { o[key(f)] = t }
                switch c.list(f) {
                case .unknown: o[key(f)] = "?"
                case .noneKnown: o[key(f)] = "-"
                case .items(let i): o[key(f)] = i
                default: break
                }
            }
        }
        return o
    }

    /// Plain-English lines: what the helper page shows (used for the Review screen).
    static func noteLines(_ c: EmergencyCard) -> [String] {
        var l: [String] = []
        for f in c.published {
            switch f {
            case .contacts:
                for (i, x) in c.contacts.enumerated() {
                    l.append("Contact \(i + 1): \(x.name)" + (x.relationship.isEmpty ? "" : " (\(x.relationship))")
                             + " · " + [x.phone, x.altPhone].filter { !$0.isEmpty }.joined(separator: " / "))
                }
            case .blood: l.append("Blood group: \(c.blood.text!)")
            default:
                if let t = c.text(f) { l.append("\(f.label): \(t)") }
                switch c.list(f) {
                case .unknown: l.append("\(f.label): Unknown")
                case .noneKnown: l.append("\(f.label): None known")
                case .items(let i): l.append("\(f.label): " + i.joined(separator: ", "))
                default: break
                }
            }
        }
        return l
    }

    /// The exact QR text. Throws instead of trimming anything.
    static func encode(_ card: EmergencyCard) throws(EncodeError) -> String {
        let issues = card.issues()
        if !issues.isEmpty { throw .invalid(issues) }
        if card.published.isEmpty { throw .nothingToShare }
        let url = link(json(card))
        if url.utf8.count > CardLimits.maxBytes { throw .tooLarge(bytes: url.utf8.count, biggest: sizeByField(card)) }
        return url
    }

    static func link(_ o: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        return pageBase + "#\(EmergencyCard.schemaVersion)." + base64url(deflate(data) ?? Data())
    }

    /// Bytes each published field adds to the link, biggest first (to tell the rider what to shorten).
    static func sizeByField(_ c: EmergencyCard) -> [(CardField, Int)] {
        let empty = link(["v": EmergencyCard.schemaVersion]).utf8.count
        return c.published.map { f -> (CardField, Int) in
            var one = c; one.included = [f]
            return (f, link(json(one)).utf8.count - empty)
        }.sorted { $0.1 > $1.1 }
    }

    /// QR image (error correction M: a scratched sticker still reads). nil if it can't be drawn.
    static func image(_ payload: String, scale: CGFloat = 10) -> CGImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(payload.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)) else { return nil }
        return CIContext().createCGImage(out, from: out.extent)
    }

    // Raw DEFLATE (RFC 1951) — the same as the browser's DecompressionStream("deflate-raw").
    static func deflate(_ d: Data) -> Data? { transform(d, COMPRESSION_STREAM_ENCODE, cap: d.count + 512) }
    /// Inflates at most `cap` bytes: anything bigger is rejected, so a crafted code can't blow up memory.
    static func inflate(_ d: Data, cap: Int = 16_384) -> Data? {
        guard let out = transform(d, COMPRESSION_STREAM_DECODE, cap: cap + 1), out.count <= cap else { return nil }
        return out
    }
    private static func transform(_ d: Data, _ op: compression_stream_operation, cap: Int) -> Data? {
        guard !d.isEmpty else { return op == COMPRESSION_STREAM_ENCODE ? Data() : nil }
        let dst = UnsafeMutablePointer<UInt8>.allocate(capacity: cap)
        defer { dst.deallocate() }
        let n = d.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
            let p = src.bindMemory(to: UInt8.self).baseAddress!
            return op == COMPRESSION_STREAM_ENCODE
                ? compression_encode_buffer(dst, cap, p, d.count, nil, COMPRESSION_ZLIB)
                : compression_decode_buffer(dst, cap, p, d.count, nil, COMPRESSION_ZLIB)
        }
        return n == 0 ? nil : Data(bytes: dst, count: n)
    }

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    static func fromBase64url(_ s: String) -> Data? {
        guard s.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        return Data(base64Encoded: t)
    }
}

// MARK: - Decoding (Convoy's scanner). Scanned text is untrusted: parse only, never open or run anything.

nonisolated enum ScanResult: Equatable, Sendable {
    case card(EmergencyCard)
    case notConvoy              // some other QR
    case unsupported(Int)       // a newer Convoy format
    case invalid(String)
}

nonisolated extension EmergencyQRCodec {
    static let maxScanBytes = 4_096

    static func decode(_ raw: String) -> ScanResult {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix(pageBase + "#") else { return .notConvoy }
        guard s.utf8.count <= maxScanBytes else { return .invalid("This code is too large to be a Convoy Emergency QR.") }
        let frag = s.dropFirst(pageBase.count + 1)
        guard let dot = frag.firstIndex(of: "."), let version = Int(frag[..<dot]), version > 0 else {
            return .invalid("The code's format version is unreadable.")
        }
        guard version == EmergencyCard.schemaVersion else { return .unsupported(version) }
        guard let packed = fromBase64url(String(frag[frag.index(after: dot)...])),
              let data = inflate(packed),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .invalid("The code is damaged or incomplete.")
        }
        guard (obj["v"] as? Int) == version else { return .invalid("The code's version doesn't match its contents.") }
        var c = EmergencyCard(); c.included = []

        func str(_ v: Any?) -> String?? {            // nil = absent, .some(nil) = wrong type/too long
            guard let v else { return nil }
            guard let s = v as? String, s.count <= 400, !s.contains(where: \.isNewline) else { return .some(nil) }
            return .some(s)
        }
        for f in CardField.allCases {
            let v = obj[key(f)]
            guard v != nil else { continue }
            switch f {
            case .blood:
                guard case .some(let s?) = str(v) else { return .invalid("The blood group is unreadable.") }
                c.blood = parseBlood(s)
            case .contacts:
                guard let arr = v as? [[String]], arr.count <= 10,
                      arr.allSatisfy({ (3...4).contains($0.count) && $0.allSatisfy { $0.count <= 100 && !$0.contains(where: \.isNewline) } })
                else { return .invalid("The emergency contacts are unreadable.") }
                c.contacts = arr.map { ICEContact(name: $0[0], relationship: $0[1], phone: $0[2], altPhone: $0.count > 3 ? $0[3] : "") }
            default:
                if c.text(f) != nil {
                    guard case .some(let s?) = str(v) else { return .invalid("\(f.label) is unreadable.") }
                    c.setText(f, s)
                } else if let s = v as? String {
                    if s == "?" { c.setList(f, .unknown) } else if s == "-" { c.setList(f, .noneKnown) }
                    else { return .invalid("\(f.label) is unreadable.") }
                } else if let items = v as? [String], items.count <= 30, items.allSatisfy({ $0.count <= 200 && !$0.contains(where: \.isNewline) }) {
                    c.setList(f, .items(items))
                } else { return .invalid("\(f.label) is unreadable.") }
            }
            c.included.insert(f)
        }
        return .card(c)
    }

    /// "O+", "AB-", "B?" (Rh unknown) or "?" (unknown). Anything else is shown as Unknown, never guessed.
    static func parseBlood(_ v: String) -> BloodInfo {
        if v == "?" { return .unknown }
        guard let last = v.last, let rh = Rh(rawValue: String(last)), let g = ABO(rawValue: String(v.dropLast())) else { return .unknown }
        return .known(g, rh)
    }
}

// MARK: - Local storage (this phone only, encrypted at rest by iOS file protection; never uploaded)

nonisolated struct GeneratedQR: Codable, Hashable, Sendable {
    let payload: String
    let card: EmergencyCard       // the approved public copy, for "what's on my sticker"
    let createdAt: Date
}

@MainActor @Observable
final class EmergencyCardStore {
    static let shared = EmergencyCardStore()

    private(set) var draft = EmergencyCard()
    private(set) var generated: GeneratedQR?
    private(set) var hasDraft = false

    private struct Saved: Codable { var draft: EmergencyCard; var generated: GeneratedQR? }
    private let url: URL

    init(fileName: String = "emergency-card.json") {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent(fileName)
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            draft = s.draft; hasDraft = true
            // A QR saved in an older format (e.g. the contact-card test build) is dropped, never shown.
            generated = s.generated.flatMap { $0.payload.hasPrefix(EmergencyQRCodec.pageBase + "#") ? $0 : nil }
        }
    }

    /// The sticker no longer matches what the rider has approved since.
    var isOutdated: Bool {
        guard let g = generated else { return false }
        return (try? EmergencyQRCodec.encode(draft)) != g.payload
    }

    func saveDraft(_ c: EmergencyCard) { draft = c; hasDraft = true; persist() }

    /// Encodes the draft and keeps it as the current sticker. Throws (nothing saved) if invalid or too big.
    @discardableResult
    func generate() throws(EmergencyQRCodec.EncodeError) -> GeneratedQR {
        let payload = try EmergencyQRCodec.encode(draft)
        let g = GeneratedQR(payload: payload, card: draft.publicCopy, createdAt: Date())
        generated = g; persist()
        return g
    }

    func deleteQR() { generated = nil; persist() }

    /// Sign-out: remove everything from this phone.
    func wipe() {
        draft = EmergencyCard(); generated = nil; hasDraft = false
        try? FileManager.default.removeItem(at: url)
    }

    /// First-time fill from the rider's Convoy profile, Medical ID and emergency contacts (local copy only).
    func prefill(name: String, medical: MedicalID, contacts: [EmergencyContact]) {
        guard !hasDraft else { return }
        var c = EmergencyCard()
        c.name = name == "Rider" ? "" : name
        if let b = medical.bloodType {
            let rh: Rh = b.hasSuffix("+") ? .positive : (b.hasSuffix("-") ? .negative : .unknown)
            if let g = ABO(rawValue: String(b.filter(\.isLetter))) { c.blood = .known(g, rh) }
        }
        func items(_ a: [String]) -> ListInfo { let x = a.filter { !$0.isEmpty }; return x.isEmpty ? .notProvided : .items(x) }
        c.allergies = items(medical.allergies)
        c.medications = items(medical.medications)
        c.conditions = items(medical.conditions)
        c.notes = medical.notes
        c.contacts = contacts.sorted { ($0.isPrimary ? 0 : 1) < ($1.isPrimary ? 0 : 1) }.prefix(CardLimits.contactCount)
            .map { ICEContact(name: $0.name, relationship: $0.relation, phone: EmergencyCard.normalisePhone($0.phone)) }
        draft = c
    }

    private func persist() {
        guard let d = try? JSONEncoder().encode(Saved(draft: draft, generated: generated)) else { return }
        try? d.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
