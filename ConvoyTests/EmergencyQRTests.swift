// EmergencyQRTests.swift — Emergency QR: model, link encoding (details compressed in the #fragment), size limits, QR image round trip, the
// scanner's parser against bad input, the local store, and regression checks on the SOS models it sits beside.
import Foundation
import CoreImage
import Testing
@testable import Convoy

// MARK: Fixtures

private func fullCard() -> EmergencyCard {
    var c = EmergencyCard()
    c.name = "Asha Kumar"; c.preferredName = "Asha"; c.birthDate = "1994-03-02"
    c.blood = .known(.o, .positive)
    c.allergies = .items(["Penicillin", "Peanuts"])
    c.medicationAllergies = .unknown
    c.conditions = .items(["Asthma"])
    c.medications = .noneKnown
    c.warnings = .items(["Pacemaker fitted"])
    c.history = .items(["Spinal surgery 2021"])
    c.contacts = [ICEContact(name: "Bina Kumar", relationship: "Sister", phone: "+919800000001", altPhone: "+919800000009"),
                  ICEContact(name: "Ravi", relationship: "", phone: "+919800000002")]
    c.instructions = "Don't remove my helmet"
    c.communication = "Speaks Tamil, English"
    c.notes = "Contact lenses; glasses in jacket"
    c.region = "India"
    c.included = Set(CardField.allCases)
    return c
}

/// The biggest card that fits: long name, 3 contacts with two numbers each, long instructions, then medical
/// items (60 chars each) added until one more would push it past the byte cap.
private func words(_ seed: Int, _ n: Int) -> String {
    let w = ["amoxicillin", "latex", "ibuprofen", "shellfish", "pollen", "codeine", "sulfa", "bee", "sting", "dust",
             "aspirin", "nickel", "egg", "soy", "gluten", "penicillin", "morphine", "iodine", "mould", "dairy"]
    var g = UInt64(seed &* 2654435761 &+ 1), out: [String] = []
    while out.joined(separator: " ").count < n { g = g &* 6364136223846793005 &+ 1442695040888963407; out.append(w[Int(g >> 33) % w.count]) }
    return String(out.joined(separator: " ").prefix(n))
}

private func maxCard() -> EmergencyCard {
    var c = EmergencyCard()
    c.name = words(1, 60)
    c.blood = .known(.ab, .negative)
    c.contacts = (1...3).map { ICEContact(name: words($0 + 10, 30), relationship: "Friend",
                                          phone: "+9198000000\($0)0", altPhone: "+9198000001\($0)0") }
    c.instructions = words(2, 120)
    c.included = Set(CardField.allCases).subtracting([.notes, .birthDate, .history])
    for f in [CardField.allergies, .conditions, .medications, .warnings] {
        var items: [String] = []
        while items.count < CardLimits.itemCount {
            var next = c
            let item = words(items.count * 7 + f.rawValue.count, 50)
            next.setList(f, .items(items + [item]))
            guard (try? EmergencyQRCodec.encode(next)) != nil else { break }
            items.append(item); c = next
        }
    }
    return c
}

private func decodeQRImage(_ cg: CGImage) -> String? {
    let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
    return (detector?.features(in: CIImage(cgImage: cg)).first as? CIQRCodeFeature)?.messageString
}

// MARK: Model and encoding

@Suite struct EmergencyCardModelTests {
    @Test func defaultsKeepPersonalFieldsOff() {
        let c = EmergencyCard()
        #expect(!c.included.contains(.notes))
        #expect(!c.included.contains(.birthDate))
        #expect(!c.included.contains(.history))
        #expect(c.included.contains(.contacts))
    }

    @Test func emptyAndExcludedFieldsAreNotPublished() {
        var c = EmergencyCard()
        c.name = "Asha"; c.notes = "private"            // notes off by default
        c.allergies = .notProvided                      // on, but empty
        #expect(c.published == [.name])
        let note = EmergencyQRCodec.noteLines(c).joined(separator: "\n")
        #expect(!note.contains("private"))
        #expect(!note.contains("Allergies"))            // empty never becomes "no allergies"
        #expect(EmergencyQRCodec.json(c).keys.sorted() == ["n", "v"])
    }

    @Test func unknownAndNoneKnownAreDistinct() throws {
        var c = EmergencyCard(); c.name = "A"
        c.allergies = .unknown; c.medications = .noneKnown; c.blood = .unknown
        let note = EmergencyQRCodec.noteLines(c)
        #expect(note.contains("Allergies: Unknown"))
        #expect(note.contains("Current medications: None known"))
        #expect(note.contains("Blood group: Unknown"))
    }

    @Test func bloodRendering() {
        #expect(BloodInfo.known(.o, .positive).text == "O+")
        #expect(BloodInfo.known(.ab, .negative).text == "AB-")
        #expect(BloodInfo.known(.b, .unknown).text == "B (Rh unknown)")
        #expect(BloodInfo.notProvided.text == nil)
    }

    @Test func linkShape() throws {
        let p = try EmergencyQRCodec.encode(fullCard())
        #expect(p.hasPrefix(EmergencyQRCodec.pageBase + "#1."))
        let frag = p.dropFirst(EmergencyQRCodec.pageBase.count + 3)
        #expect(frag.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })   // URL-safe, no ?query
        #expect(!p.contains("?"))
        // Inside: compact JSON with only the selected fields, no ids or tokens.
        let json = String(decoding: EmergencyQRCodec.inflate(EmergencyQRCodec.fromBase64url(String(frag))!)!, as: UTF8.self)
        #expect(json.contains("\"n\":\"Asha Kumar\""))
        #expect(json.contains("\"b\":\"O+\""))
        #expect(json.contains("\"ma\":\"?\"") && json.contains("\"me\":\"-\""))
        #expect(json.contains("[\"Bina Kumar\",\"Sister\",\"+919800000001\",\"+919800000009\"]"))
        #expect(!json.lowercased().contains("uuid") && !json.contains("\"id\""))
    }

    @Test func compressionKeepsTypicalCodeSmall() throws {
        var c = EmergencyCard()
        c.name = "Asha Kumar"; c.blood = .known(.o, .positive); c.allergies = .items(["Penicillin"])
        c.contacts = [ICEContact(name: "Bina", relationship: "Sister", phone: "+919800000001"),
                      ICEContact(name: "Ravi", relationship: "Friend", phone: "+919800000002")]
        let p = try EmergencyQRCodec.encode(c)
        #expect(p.utf8.count <= CardLimits.comfortableBytes)
        print("typical link: \(p.utf8.count) bytes")
    }

    @Test func encodingIsDeterministic() throws {
        #expect(try EmergencyQRCodec.encode(fullCard()) == EmergencyQRCodec.encode(fullCard()))
    }

    @Test func roundTripEveryField() throws {
        let card = fullCard()
        let decoded = EmergencyQRCodec.decode(try EmergencyQRCodec.encode(card))
        #expect(decoded == .card(card.publicCopy))
    }

    @Test func roundTripOnlySelectedFields() throws {
        var card = fullCard()
        card.included = [.name, .blood, .contacts]
        guard case .card(let c) = EmergencyQRCodec.decode(try EmergencyQRCodec.encode(card)) else { Issue.record("not a card"); return }
        #expect(c.included == [.name, .blood, .contacts])
        #expect(c.allergies == .notProvided && c.notes.isEmpty && c.birthDate.isEmpty)
        #expect(c.contacts.count == 2)
    }

    @Test func roundTripTrickyText() throws {
        var c = EmergencyCard()
        c.name = "José O'Neil, Jr.; \"Joe\" \\ 李"
        c.allergies = .items(["- dash start", "Colon: inside", "\"quoted\"", "1. Not a contact", "🥜 peanuts"])
        c.instructions = "Tel: +91 not a phone line #1.abc ?x=1 & <b>"
        c.contacts = [ICEContact(name: "Ana-María Ñ", relationship: "Mum's friend", phone: "+919800000001")]
        let decoded = EmergencyQRCodec.decode(try EmergencyQRCodec.encode(c))
        #expect(decoded == .card(c.publicCopy))
    }
}

// MARK: Validation and size (never truncate)

@Suite struct EmergencyCardLimitTests {
    @Test func rejectsInsteadOfTruncating() {
        var c = EmergencyCard()
        c.name = String(repeating: "x", count: 61)
        #expect(throws: EmergencyQRCodec.EncodeError.self) { try EmergencyQRCodec.encode(c) }
        #expect(c.issues().contains { $0.field == .name })
    }

    @Test func rejectsBadPhonesAndEmptyNames() {
        var c = EmergencyCard()
        c.contacts = [ICEContact(name: "", phone: "12"), ICEContact(name: "B", phone: "+91980000000", altPhone: "abc")]
        let msgs = c.issues().map(\.message)
        #expect(msgs.contains("Contact 1 needs a name."))
        #expect(msgs.contains { $0.contains("phone number isn't valid") })
        #expect(msgs.contains { $0.contains("second number isn't valid") })
    }

    @Test func rejectsTooManyContactsAndItems() {
        var c = EmergencyCard()
        c.contacts = (1...6).map { ICEContact(name: "C\($0)", phone: "+91980000000\($0)") }
        c.allergies = .items((1...13).map { "A\($0)" })
        let fields = c.issues().map(\.field)
        #expect(fields.contains(.contacts) && fields.contains(.allergies))
    }

    @Test func rejectsEmptyListAndBadDate() {
        var c = EmergencyCard()
        c.allergies = .items([]); c.birthDate = "1994-13-40"; c.included.insert(.birthDate)
        let fields = c.issues().map(\.field)
        #expect(fields.contains(.allergies) && fields.contains(.birthDate))
    }

    @Test func rejectsNewlinesInText() {
        var c = EmergencyCard(); c.instructions = "line1\nline2"
        #expect(c.issues().contains { $0.field == .instructions })
    }

    @Test func nothingSelectedIsAnError() {
        #expect(throws: EmergencyQRCodec.EncodeError.nothingToShare) { try EmergencyQRCodec.encode(EmergencyCard()) }
    }

    @Test func oversizeRejectedWithBiggestFields() {
        var c = maxCard()
        c.included.insert(.history)
        c.history = .items((1...12).map { words($0 * 31, 75) })
        do {
            _ = try EmergencyQRCodec.encode(c)
            Issue.record("expected tooLarge")
        } catch .tooLarge(let bytes, let biggest) {
            #expect(bytes > CardLimits.maxBytes)
            #expect(biggest.first?.0 == .history)              // tells the rider what to shorten
            #expect(biggest.count == c.published.count)
        } catch { Issue.record("wrong error \(error)") }
    }

    @Test func maximumCardFitsAndScansBack() throws {
        let c = maxCard()
        #expect(c.issues().isEmpty)
        let p = try EmergencyQRCodec.encode(c)
        let bytes = p.utf8.count
        #expect(bytes <= CardLimits.maxBytes && bytes > CardLimits.maxBytes - 100)   // genuinely near the cap
        print("max tested payload: \(bytes) bytes")
        let img = try #require(EmergencyQRCodec.image(p))
        #expect(decodeQRImage(img) == p)                       // through a real QR image and detector
        #expect(EmergencyQRCodec.decode(p) == .card(c.publicCopy))
    }
}

// MARK: QR image

@Suite struct EmergencyQRImageTests {
    @Test func normalCardImageDecodesToSameText() throws {
        let p = try EmergencyQRCodec.encode(fullCard())
        let img = try #require(EmergencyQRCodec.image(p))
        #expect(decodeQRImage(img) == p)
    }

    @Test func densityGrowsWithPayload() throws {
        var small = EmergencyCard(); small.name = "A"; small.contacts = [ICEContact(name: "B", phone: "+919800000001")]
        let a = try #require(EmergencyQRCodec.image(try EmergencyQRCodec.encode(small), scale: 1))
        let b = try #require(EmergencyQRCodec.image(try EmergencyQRCodec.encode(maxCard()), scale: 1))
        #expect(b.width > a.width)
    }

    @Test func generatorRefusesBeyondQRCapacity() {
        // Level M holds at most 2,331 bytes; our cap (900) is far below it.
        #expect(EmergencyQRCodec.image(String(repeating: "x", count: 3_000)) == nil)
    }
}

// MARK: Scanner (untrusted input)

@Suite struct EmergencyQRScannerTests {
    private func link(_ json: String, version: String = "1") -> String {
        EmergencyQRCodec.pageBase + "#\(version)." + EmergencyQRCodec.base64url(EmergencyQRCodec.deflate(Data(json.utf8))!)
    }

    @Test func ordinaryCodesAreNotConvoy() {
        #expect(EmergencyQRCodec.decode("https://example.com/#1.abc") == .notConvoy)
        #expect(EmergencyQRCodec.decode("https://joydip7.github.io/other/#1.abc") == .notConvoy)
        #expect(EmergencyQRCodec.decode("CONVOY-ABC123") == .notConvoy)
        #expect(EmergencyQRCodec.decode("BEGIN:VCARD\r\nFN:Someone\r\nEND:VCARD") == .notConvoy)
        #expect(EmergencyQRCodec.decode("") == .notConvoy)
    }

    @Test func futureVersionIsUnsupported() {
        #expect(EmergencyQRCodec.decode(link(#"{"v":7}"#, version: "7")) == .unsupported(7))
    }

    @Test func malformedVariantsAreInvalid() throws {
        let base = EmergencyQRCodec.pageBase + "#"
        let cases = [base, base + "1.", base + "x.abc", base + "1.!!!", base + "1.AAAA",
                     link("not json"), link("[1,2]"), link(#"{"v":2}"#), link(#"{"v":1,"n":5}"#),
                     link(#"{"v":1,"c":[["only name"]]}"#), link(#"{"v":1,"al":"maybe"}"#), link(#"{"v":1,"al":[1,2]}"#),
                     link(#"{"v":1,"n":"a\nb"}"#)]
        for p in cases {
            guard case .invalid = EmergencyQRCodec.decode(p) else { Issue.record("accepted: \(p)"); continue }
        }
    }

    @Test func oversizeAndBombsRejected() {
        let huge = EmergencyQRCodec.pageBase + "#1." + String(repeating: "A", count: 5_000)
        guard case .invalid = EmergencyQRCodec.decode(huge) else { Issue.record("huge accepted"); return }
        // 1 MB of spaces compresses to a tiny code: inflating is capped, so it's rejected, not loaded.
        let bomb = link("{\"v\":1,\"n\":\"" + String(repeating: " ", count: 1_000_000) + "\"}")
        #expect(bomb.utf8.count < 4_096)
        guard case .invalid = EmergencyQRCodec.decode(bomb) else { Issue.record("bomb accepted"); return }
        let longName = link(#"{"v":1,"n":""# + String(repeating: "a", count: 600) + #""}"#)
        guard case .invalid = EmergencyQRCodec.decode(longName) else { Issue.record("long name accepted"); return }
    }

    @Test func maliciousStringsStayPlainText() {
        let p = link(#"{"v":1,"n":"<script>alert(1)</script>","in":"javascript:open('x')","c":[["Evil","","tel:+1;call"]]}"#)
        guard case .card(let c) = EmergencyQRCodec.decode(p) else { Issue.record("not parsed"); return }
        #expect(c.name == "<script>alert(1)</script>")        // shown as text, never run
        #expect(c.instructions == "javascript:open('x')")
        #expect(!EmergencyCard.isValidPhone(c.contacts.first?.phone ?? ""))   // not callable
    }

    @Test func noContactsPartialInfoAndUnknownKeys() {
        let p = link(#"{"v":1,"b":"A-","future":"x"}"#)
        guard case .card(let c) = EmergencyQRCodec.decode(p) else { Issue.record("not parsed"); return }
        #expect(c.contacts.isEmpty)
        #expect(c.blood == .known(.a, .negative))
        #expect(c.included == [.blood])                        // unknown keys ignored, not guessed
    }

    @Test func unreadableBloodIsNeverGuessed() {
        #expect(EmergencyQRCodec.parseBlood("Z+") == .unknown)
        #expect(EmergencyQRCodec.parseBlood("O+") == .known(.o, .positive))
        #expect(EmergencyQRCodec.parseBlood("B?") == .known(.b, .unknown))
    }

    @Test func surroundingWhitespaceTolerated() throws {
        let p = try EmergencyQRCodec.encode(fullCard())
        #expect(EmergencyQRCodec.decode(" " + p + "\n") == .card(fullCard().publicCopy))
    }

    @Test func worksWithoutNetwork() throws {
        // Encoding, imaging and parsing are pure functions: no URLSession, no Supabase.
        let p = try EmergencyQRCodec.encode(fullCard())
        _ = EmergencyQRCodec.image(p)
        #expect(EmergencyQRCodec.decode(p) == .card(fullCard().publicCopy))
        #expect(!p.contains("supabase"))
    }
}

// MARK: Local store

@MainActor @Suite struct EmergencyCardStoreTests {
    @Test func generateOutdatedDeleteWipe() throws {
        let store = EmergencyCardStore(fileName: "emergency-card-test-\(UUID().uuidString).json")
        var c = EmergencyCard(); c.name = "Asha"; c.contacts = [ICEContact(name: "B", phone: "+919800000001")]
        store.saveDraft(c)
        try store.generate()
        #expect(store.generated != nil && !store.isOutdated)
        c.name = "Asha K"; store.saveDraft(c)
        #expect(store.isOutdated)                              // printed sticker no longer matches
        store.deleteQR()
        #expect(store.generated == nil)
        store.wipe()
        #expect(!store.hasDraft && store.draft == EmergencyCard())
    }

    @Test func invalidDraftGeneratesNothing() {
        let store = EmergencyCardStore(fileName: "emergency-card-test-\(UUID().uuidString).json")
        var c = EmergencyCard(); c.contacts = [ICEContact(name: "B", phone: "1")]
        store.saveDraft(c)
        #expect(throws: EmergencyQRCodec.EncodeError.self) { try store.generate() }
        #expect(store.generated == nil)
        store.wipe()
    }

    @Test func persistsAcrossLaunches() throws {
        let name = "emergency-card-test-\(UUID().uuidString).json"
        let a = EmergencyCardStore(fileName: name)
        var c = EmergencyCard(); c.name = "Persist"; a.saveDraft(c); try a.generate()
        let b = EmergencyCardStore(fileName: name)
        #expect(b.draft.name == "Persist" && b.generated?.payload == a.generated?.payload)
        b.wipe()
    }

    @Test func prefillUsesExistingSafetyDataWithoutExposingNotes() {
        let store = EmergencyCardStore(fileName: "emergency-card-test-\(UUID().uuidString).json")
        var m = MedicalID(); m.bloodType = "B-"; m.allergies = ["Latex"]; m.notes = "private"
        var primary = EmergencyContact(name: "P", phone: "+91 98000 00001"); primary.isPrimary = true
        let other = EmergencyContact(name: "O", phone: "+919800000002")
        store.prefill(name: "Asha", medical: m, contacts: [other, primary])
        #expect(store.draft.blood == .known(.b, .negative))
        #expect(store.draft.allergies == .items(["Latex"]))
        #expect(store.draft.medications == .notProvided)        // empty stays "not provided", never "none"
        #expect(store.draft.contacts.first?.name == "P")        // primary first
        #expect(store.draft.contacts.first?.phone == "+919800000001")
        #expect(!store.draft.published.contains(.notes))        // copied, but off by default
        store.wipe()
    }
}

// MARK: SOS regression (the models the offline QR sits beside are unchanged)

@Suite struct SOSRegressionTests {
    @Test func contactPhoneRules() {
        #expect(EmergencyContact.isValid("+91 98000 00001"))
        #expect(!EmergencyContact.isValid("12345"))
    }

    @Test func sosEventActiveState() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","lat":12.9,"lon":77.5,"status":"active","created_at":"2026-12-18T10:00:00Z","resolved_at":null,"ride_id":null}"#
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let e = try d.decode(SOSEvent.self, from: Data(json.utf8))
        #expect(e.isActive)
        let resolved = json.replacingOccurrences(of: #""status":"active""#, with: #""status":"resolved""#)
        #expect(!(try d.decode(SOSEvent.self, from: Data(resolved.utf8))).isActive)
    }

    @Test func medicalIDKeys() throws {
        let json = #"{"blood_type":"O+","organ_donor":true,"allergies":["A"],"medications":[],"conditions":[],"notes":""}"#
        let m = try JSONDecoder().decode(MedicalID.self, from: Data(json.utf8))
        #expect(m.bloodType == "O+" && m.organDonor && m.allergies == ["A"])
    }
}
