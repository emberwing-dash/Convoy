// EmergencyQRView.swift — the offline Emergency QR: set up what goes on the sticker, review it, generate it,
// share or print it, and scan someone else's. Everything here works without internet (EmergencyCard.swift).
import SwiftUI
import UIKit

private let red = Color(hex: 0xFF453A)
private let green = Color(hex: 0x30D158)
private let orange = Color(hex: 0xFF9F0A)
private let blue = Color(hex: 0x0A84FF)
private let purple = Color(hex: 0xBF5AF2)
private let rowBG = Color(hex: 0x1C1C1E)

// MARK: - Main screen

struct EmergencyQRView: View {
    @Environment(AppState.self) private var app
    @State private var store = EmergencyCardStore.shared
    @State private var safety = SafetyStore.shared
    @State private var editing = false
    @State private var showQR = false
    @State private var scanning = false
    @State private var scanned: ScanResult?
    @State private var confirmDelete = false

    var body: some View {
        List {
            if let g = store.generated { generatedSections(g) } else { introSections }
            Section {
                row("qrcode.viewfinder", blue, "Scan an Emergency QR", "Convoy reads it even without internet") { scanning = true }
            } footer: {
                Text("Found a hurt rider? Convoy reads their sticker without internet.")
            }
            .listRowBackground(rowBG)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Emergency QR")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .tint(.white)
        .task {
            await safety.load()
            store.prefill(name: app.displayName, medical: safety.medical, contacts: safety.contacts)
        }
        .sheet(isPresented: $editing) {
            EmergencyCardEditor { showQR = true }
        }
        .sheet(isPresented: $showQR) { EmergencyQRSheet { showQR = false; editing = true } }
        .sheet(isPresented: $scanning) {
            QRScanSheet(isPresented: $scanning, title: "Scan Emergency QR",
                        subtitle: "Point at a rider's helmet sticker", hint: "Works without internet") { code in
                scanning = false
                scanned = EmergencyQRCodec.decode(code)
            }
        }
        .sheet(item: Binding(get: { scanned.map(ScanBox.init) }, set: { scanned = $0?.result })) { box in
            NavigationStack { ScanResultView(result: box.result) }
                .presentationDragIndicator(.visible).presentationCornerRadius(32)
        }
        .confirmationDialog("Delete the QR from this phone?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete QR", role: .destructive) { store.deleteQR() }
        } message: {
            Text("Printed stickers keep working: the information is inside them. Peel them off if you no longer want them read.")
        }
    }

    // Not generated yet
    @ViewBuilder private var introSections: some View {
        Section {
            VStack(spacing: 14) {
                ZStack {
                    Circle().fill(purple.opacity(0.16)).frame(width: 104, height: 104)
                    Image(systemName: "qrcode").font(.system(size: 44, weight: .semibold)).foregroundStyle(purple)
                }
                Text("Emergency QR sticker").font(.system(size: 24, weight: .bold))
                Text("Stick it on your helmet or bike. Anyone can scan it with their phone camera to see your emergency contacts and medical details. No app needed.")
                    .font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
        }
        .listRowBackground(Color.clear)

        Section("How it works") {
            step("checklist", "Choose what to show", "Only the details you switch on go on the sticker.")
            step("printer.fill", "Print and stick", "On your helmet, tank or bike.")
            step("camera.fill", "Anyone can scan it", "It opens a page with your details and one-tap calls to your contacts.")
        }
        .listRowBackground(rowBG)

        Section {
            Button { editing = true } label: {
                Text("Set up my Emergency QR").font(.system(size: 17, weight: .semibold)).foregroundStyle(.black)
                    .frame(maxWidth: .infinity).frame(height: 52).background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
        } footer: {
            Text("Your details stay on this phone and inside the QR. They're never uploaded or stored on a server.")
                .frame(maxWidth: .infinity).multilineTextAlignment(.center)
        }
        .listRowBackground(Color.clear)
    }

    private func step(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(purple)
                .frame(width: 32, height: 32).background(purple.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold))
                Text(detail).font(.system(size: 14)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    // Generated
    @ViewBuilder private func generatedSections(_ g: GeneratedQR) -> some View {
        Section {
            Button { showQR = true } label: {
                HStack(spacing: 16) {
                    if let cg = EmergencyQRCodec.image(g.payload, scale: 4) {
                        Image(decorative: cg, scale: 1).interpolation(.none).resizable().scaledToFit()
                            .padding(6).frame(width: 84, height: 84)
                            .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        StatusPill(outdated: store.isOutdated)
                        Text(g.card.name.isEmpty ? "Your sticker" : g.card.name).font(.system(size: 19, weight: .bold)).foregroundStyle(.white)
                        Text("Made \(g.createdAt.formatted(date: .abbreviated, time: .omitted)) · \(g.payload.utf8.count) bytes")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
        .listRowBackground(rowBG)

        if store.isOutdated {
            Section {
                Button { editing = true } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(orange)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Your sticker is out of date").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                            Text("You changed your details. Printed stickers still show the old ones. Make a new QR and replace them.")
                                .font(.system(size: 14)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .listRowBackground(orange.opacity(0.12))
        }

        Section("On your sticker") {
            ForEach(g.card.published, id: \.self) { f in
                LabeledContent(f.label) { Text(summary(f, g.card)).multilineTextAlignment(.trailing) }
            }
        }
        .listRowBackground(rowBG)

        Section {
            row("square.and.pencil", blue, "Edit details", "Then make a new QR") { editing = true }
            row("qrcode", purple, "Show QR", "Share, save or print") { showQR = true }
            Button(role: .destructive) { confirmDelete = true } label: {
                Label("Delete QR from this phone", systemImage: "trash")
            }
        }
        .listRowBackground(rowBG)
    }

    private func summary(_ f: CardField, _ c: EmergencyCard) -> String {
        switch f {
        case .blood: return c.blood.text ?? ""
        case .contacts: return c.contacts.map(\.name).joined(separator: ", ")
        default:
            if let t = c.text(f) { return t }
            switch c.list(f) {
            case .unknown: return "Unknown"
            case .noneKnown: return "None known"
            case .items(let i): return i.joined(separator: ", ")
            default: return ""
            }
        }
    }

    private func row(_ symbol: String, _ tint: Color, _ title: String, _ sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 34, height: 34).background(tint.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16)).foregroundStyle(.white)
                    Text(sub).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
            }
        }
    }
}

private struct ScanBox: Identifiable { let result: ScanResult; var id: String { "\(result)" } }

private struct StatusPill: View {
    let outdated: Bool
    var body: some View {
        HStack(spacing: 5) {
            Text(outdated ? "Out of date" : "Up to date").font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(outdated ? orange : green)
        .padding(.horizontal, 9).frame(height: 24)
        .background((outdated ? orange : green).opacity(0.14), in: Capsule())
    }
}

// MARK: - Editor

struct EmergencyCardEditor: View {
    var onGenerated: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var store = EmergencyCardStore.shared
    @State private var safety = SafetyStore.shared
    @State private var card = EmergencyCard()
    @State private var reviewing = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label {
                        Text("Anyone who scans or photographs your sticker can read everything on it. Only switched-on details are included.")
                            .font(.system(size: 14)).foregroundStyle(.secondary)
                    } icon: { Image(systemName: "eye.fill").foregroundStyle(orange) }
                }
                .listRowBackground(orange.opacity(0.10))

                Section("You") {
                    textRow(.name, "Full name")
                    textRow(.preferredName, "What to call you")
                    birthRow
                }
                Section {
                    bloodRow
                } header: { Text("Blood") } footer: { Text("Choose Unknown if you're not sure. Never guess.") }

                listSection(.allergies, "e.g. Penicillin, peanuts")
                listSection(.medicationAllergies, "e.g. Aspirin")
                listSection(.conditions, "e.g. Asthma, diabetes")
                listSection(.medications, "e.g. Insulin")
                listSection(.warnings, "e.g. Pacemaker fitted")
                listSection(.history, "e.g. Spinal surgery 2021")

                contactsSection

                Section("More") {
                    textRow(.instructions, "e.g. Don't remove my helmet", multiline: true)
                    textRow(.communication, "e.g. Hard of hearing, speaks Tamil", multiline: true)
                    textRow(.region, "e.g. India")
                    textRow(.notes, "Anything else", multiline: true)
                }

                Section { SizeMeter(card: card) }
            }
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Sticker details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Review") { store.saveDraft(card); reviewing = true }.fontWeight(.semibold)
                        .disabled(card.published.isEmpty)
                }
            }
            .navigationDestination(isPresented: $reviewing) {
                ReviewView(card: card) { dismiss(); onGenerated() }
            }
            .tint(.white)
        }
        .onAppear { card = store.draft }
        .onDisappear { store.saveDraft(card) }
    }

    private func includeBinding(_ f: CardField) -> Binding<Bool> {
        Binding(get: { card.included.contains(f) },
                set: { if $0 { card.included.insert(f) } else { card.included.remove(f) } })
    }

    private func includeToggle(_ f: CardField) -> some View {
        Toggle(f.label, isOn: includeBinding(f)).tint(green).font(.system(size: 16, weight: .medium))
    }

    @ViewBuilder private func textRow(_ f: CardField, _ prompt: String, multiline: Bool = false) -> some View {
        includeToggle(f)
        if card.included.contains(f) {
            let b = Binding(get: { card.text(f) ?? "" },
                            set: { card.setText(f, $0.replacingOccurrences(of: "\n", with: " ")) })
            TextField(prompt, text: b, axis: multiline ? .vertical : .horizontal)
                .foregroundStyle(.white).lineLimit(multiline ? 4 : 1)
        }
    }

    @ViewBuilder private var birthRow: some View {
        includeToggle(.birthDate)
        if card.included.contains(.birthDate) {
            let f = DateFormatter.ymd
            DatePicker("Born", selection: Binding(
                get: { f.date(from: card.birthDate) ?? Date() },
                set: { card.birthDate = f.string(from: $0) }), in: ...Date(), displayedComponents: .date)
            if card.birthDate.isEmpty {
                Text("Pick your date of birth.").font(.system(size: 13)).foregroundStyle(orange)
            }
        }
    }

    private enum BloodChoice: Hashable { case none, unknown, group(ABO) }

    @ViewBuilder private var bloodRow: some View {
        includeToggle(.blood)
        if card.included.contains(.blood) {
            let choice = Binding<BloodChoice>(
                get: {
                    switch card.blood { case .notProvided: .none; case .unknown: .unknown; case .known(let g, _): .group(g) }
                },
                set: {
                    switch $0 {
                    case .none: card.blood = .notProvided
                    case .unknown: card.blood = .unknown
                    case .group(let g):
                        if case .known(_, let rh) = card.blood { card.blood = .known(g, rh) } else { card.blood = .known(g, .unknown) }
                    }
                })
            Picker("Group", selection: choice) {
                Text("Not set").tag(BloodChoice.none)
                Text("Unknown").tag(BloodChoice.unknown)
                ForEach(ABO.allCases, id: \.self) { Text($0.rawValue).tag(BloodChoice.group($0)) }
            }
            if case .known(let g, let rh) = card.blood {
                Picker("Rh factor", selection: Binding(get: { rh }, set: { card.blood = .known(g, $0) })) {
                    Text("Positive (+)").tag(Rh.positive)
                    Text("Negative (−)").tag(Rh.negative)
                    Text("Unknown").tag(Rh.unknown)
                }
            }
        }
    }

    private enum ListChoice: Hashable { case notProvided, unknown, noneKnown, items }

    @ViewBuilder private func listSection(_ f: CardField, _ placeholder: String) -> some View {
        Section {
            includeToggle(f)
            if card.included.contains(f) {
                let value = card.list(f) ?? .notProvided
                Picker("Status", selection: Binding<ListChoice>(
                    get: {
                        switch value { case .notProvided: .notProvided; case .unknown: .unknown; case .noneKnown: .noneKnown; case .items: .items }
                    },
                    set: {
                        switch $0 {
                        case .notProvided: card.setList(f, .notProvided)
                        case .unknown: card.setList(f, .unknown)
                        case .noneKnown: card.setList(f, .noneKnown)
                        case .items: if case .items = value {} else { card.setList(f, .items([])) }
                        }
                    })) {
                    Text("Not set").tag(ListChoice.notProvided)
                    Text("Unknown").tag(ListChoice.unknown)
                    Text("None known").tag(ListChoice.noneKnown)
                    Text("List them").tag(ListChoice.items)
                }
                if case .items(let items) = value {
                    ItemsEditor(items: Binding(get: { items }, set: { card.setList(f, .items($0)) }), placeholder: placeholder)
                }
            }
        }
    }

    @ViewBuilder private var contactsSection: some View {
        Section {
            includeToggle(.contacts)
            if card.included.contains(.contacts) {
                ForEach($card.contacts) { $c in ContactFields(contact: $c) }
                    .onDelete { card.contacts.remove(atOffsets: $0) }
                    .onMove { card.contacts.move(fromOffsets: $0, toOffset: $1) }
                if card.contacts.count < CardLimits.contactCount {
                    Button { card.contacts.append(ICEContact()) } label: {
                        Label("Add contact", systemImage: "plus.circle.fill").foregroundStyle(.white)
                    }
                    let missing = safety.contacts.filter { s in !card.contacts.contains { $0.phone == EmergencyCard.normalisePhone(s.phone) } }
                    if !missing.isEmpty {
                        Menu {
                            ForEach(missing) { s in
                                Button("\(s.name) · \(s.phone)") {
                                    card.contacts.append(ICEContact(name: s.name, relationship: s.relation, phone: EmergencyCard.normalisePhone(s.phone)))
                                }
                            }
                        } label: { Label("Add from my SOS contacts", systemImage: "person.crop.circle.badge.plus").foregroundStyle(blue) }
                    }
                }
            }
        } header: { Text("Emergency contacts") } footer: {
            Text("In order: the first is called first. Swipe to remove. Include the country code, e.g. +91.")
        }
    }
}

private struct ContactFields: View {
    @Binding var contact: ICEContact
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Name", text: $contact.name).font(.system(size: 16, weight: .semibold))
            TextField("Relationship (e.g. Sister)", text: $contact.relationship).foregroundStyle(.secondary)
            HStack {
                Image(systemName: "phone.fill").foregroundStyle(green).font(.system(size: 13))
                TextField("+91 98765 43210", text: Binding(get: { contact.phone }, set: { contact.phone = EmergencyCard.normalisePhone($0) }))
                    .keyboardType(.phonePad)
            }
            HStack {
                Image(systemName: "phone").foregroundStyle(.secondary).font(.system(size: 13))
                TextField("Second number (optional)", text: Binding(get: { contact.altPhone }, set: { contact.altPhone = EmergencyCard.normalisePhone($0) }))
                    .keyboardType(.phonePad)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct ItemsEditor: View {
    @Binding var items: [String]
    let placeholder: String
    @State private var text = ""
    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { i, item in
            HStack {
                Text(item)
                Spacer()
                Button { items.remove(at: i) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(red) }
                    .buttonStyle(.plain)
            }
        }
        if items.count < CardLimits.itemCount {
            HStack {
                TextField(placeholder, text: $text).submitLabel(.done).onSubmit(add)
                Button("Add", action: add).fontWeight(.semibold).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
    private func add() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        items.append(t); text = ""
    }
}

/// Live payload size and anything that blocks generation.
private struct SizeMeter: View {
    let card: EmergencyCard
    var body: some View {
        let result = Result { () throws(EmergencyQRCodec.EncodeError) -> String in try EmergencyQRCodec.encode(card) }
        VStack(alignment: .leading, spacing: 10) {
            switch result {
            case .success(let payload):
                let bytes = payload.utf8.count
                let comfy = bytes <= CardLimits.comfortableBytes
                HStack {
                    Text("QR size").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("\(bytes) / \(CardLimits.maxBytes) bytes").font(.system(size: 14).monospacedDigit()).foregroundStyle(.secondary)
                }
                ProgressView(value: Double(bytes), total: Double(CardLimits.maxBytes)).tint(comfy ? green : orange)
                Text(comfy ? "Fits comfortably. Scans well from a 5 cm sticker." : "Fits, but the code is dense. Print it at least 6 cm wide, or shorten some details.")
                    .font(.system(size: 13)).foregroundStyle(comfy ? Color.secondary : orange)
            case .failure(.invalid(let issues)):
                Label("Fix before generating", systemImage: "exclamationmark.circle.fill").foregroundStyle(red).font(.system(size: 15, weight: .semibold))
                ForEach(issues, id: \.self) { Text("• " + $0.message).font(.system(size: 13)).foregroundStyle(.secondary) }
            case .failure(.nothingToShare):
                Text("Switch on and fill in at least one detail.").font(.system(size: 14)).foregroundStyle(.secondary)
            case .failure(.tooLarge(let bytes, let biggest)):
                Label("Too much for one QR (\(bytes) / \(CardLimits.maxBytes) bytes)", systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(red).font(.system(size: 15, weight: .semibold))
                Text("Nothing is cut off automatically. Shorten or switch off: " + biggest.prefix(3).map { "\($0.0.label) (\($0.1) bytes)" }.joined(separator: ", "))
                    .font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Review and consent

private struct ReviewView: View {
    let card: EmergencyCard
    var onDone: () -> Void
    @State private var store = EmergencyCardStore.shared
    @State private var confirm = false
    @State private var error: String?

    var body: some View {
        let payload = try? EmergencyQRCodec.encode(card)
        List {
            Section {
                Text("Anyone who scans your sticker sees exactly this, on a page that opens from the code.")
                    .font(.system(size: 14)).foregroundStyle(.secondary)
            }
            .listRowBackground(Color.clear)
            Section("What the page shows") {
                ForEach(Array(EmergencyQRCodec.noteLines(card).enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(size: 14, design: .monospaced))
                }
            }
            .listRowBackground(rowBG)
            Section {
                LabeledContent("Size", value: payload.map { "\($0.utf8.count) bytes" } ?? "—")
                LabeledContent("Stored on a server", value: "No")
                LabeledContent("Helper needs", value: "Internet to open the page")
            }
            .listRowBackground(rowBG)
            Section {
                Button { confirm = true } label: {
                    Text(store.generated == nil ? "Generate QR" : "Replace my QR")
                        .font(.system(size: 17, weight: .semibold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 52).background(.white, in: Capsule())
                }
                .buttonStyle(.plain).disabled(payload == nil)
                if let error { Text(error).foregroundStyle(red).font(.system(size: 14)) }
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(store.generated == nil ? "Generate your Emergency QR?" : "Replace your Emergency QR?",
                            isPresented: $confirm, titleVisibility: .visible) {
            Button(store.generated == nil ? "Generate" : "Replace") {
                do { try store.generate(); onDone() } catch { self.error = "Couldn't generate the QR. Check the details." }
            }
        } message: {
            Text("Anyone who scans or photographs it can read these details. Stickers you've already printed can't update themselves: replace them with the new one.")
        }
    }
}

// MARK: - Result sheet (bottom sheet)

struct EmergencyQRSheet: View {
    var onEdit: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var store = EmergencyCardStore.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                if let g = store.generated {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("My Emergency QR").font(.system(size: 22, weight: .bold))
                            Text("Anyone can scan it with their phone camera to open a page with your details and call your contacts.")
                                .font(.system(size: 15)).foregroundStyle(.secondary)
                        }
                        card(g)
                        if store.isOutdated {
                            Label("Your details changed. Make a new QR and replace printed stickers.", systemImage: "exclamationmark.triangle.fill")
                                .font(.system(size: 14, weight: .medium)).foregroundStyle(orange)
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("Emergency QR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(32)
        .tint(.white)
    }

    private func card(_ g: GeneratedQR) -> some View {
        VStack(spacing: 18) {
            HStack(spacing: 10) {
                Text("STICKER").font(.system(size: 12, weight: .heavy)).foregroundStyle(.white)
                    .padding(.horizontal, 9).frame(height: 26).background(purple, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(g.card.name.isEmpty ? "Emergency QR" : g.card.name).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Text(store.isOutdated ? "Out of date" : "Up to date").font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(store.isOutdated ? orange : green)
            }
            if let cg = EmergencyQRCodec.image(g.payload) {
                Image(decorative: cg, scale: 1).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 196, height: 196)
                    .padding(16)
                    .background(.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .accessibilityLabel("Emergency QR code")
            }
            VStack(spacing: 4) {
                Text("Scan with any phone camera")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                Text("Your details are inside the code, not on a server")
                    .font(.system(size: 13)).foregroundStyle(.tertiary)
            }
            actions(g)
        }
        .padding(18)
        .background(Color(hex: 0x1C1C1E), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func actions(_ g: GeneratedQR) -> some View {
        let img = EmergencySticker.render(card: g.card, payload: g.payload)
        return HStack(spacing: 10) {
            if let img {
                ShareLink(item: Image(uiImage: img), preview: SharePreview("Emergency QR", image: Image(uiImage: img))) {
                    tile("square.and.arrow.up", "Share")
                }
                Button { printSticker(img) } label: { tile("printer.fill", "Print") }
            }
            Button { onEdit() } label: { tile("arrow.triangle.2.circlepath", store.isOutdated ? "Update" : "Edit") }
        }
        .buttonStyle(PressScale())
    }

    private func tile(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
            Text(title).font(.system(size: 15, weight: .semibold))
        }
        .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 74)
        .background(Color(hex: 0x2C2C2E), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func printSticker(_ image: UIImage) {
        let p = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.outputType = .photo; info.jobName = "Emergency QR"
        p.printInfo = info; p.printingItem = image
        p.present(animated: true)
    }
}

// MARK: - Sticker

struct EmergencySticker: View {
    let card: EmergencyCard
    let payload: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "staroflife.fill").font(.system(size: 14, weight: .bold))
                Text("EMERGENCY · SCAN WITH ANY CAMERA").font(.system(size: 13, weight: .heavy)).tracking(0.4)
            }
            .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 42).background(red)
            VStack(spacing: 12) {
                if let cg = EmergencyQRCodec.image(payload) {
                    Image(decorative: cg, scale: 1).interpolation(.none).resizable().scaledToFit()
                }
                VStack(spacing: 4) {
                    Text(card.name.isEmpty ? "Convoy rider" : card.name).font(.system(size: 19, weight: .bold)).foregroundStyle(.black)
                    HStack(spacing: 6) {
                        if card.published.contains(.blood), let b = card.blood.text {
                            Text("Blood \(b)").font(.system(size: 12, weight: .bold)).foregroundStyle(red)
                                .padding(.horizontal, 7).frame(height: 20).background(red.opacity(0.12), in: Capsule())
                        }
                        Text("Scan for emergency contacts").font(.system(size: 12)).foregroundStyle(Color(hex: 0x6E6E73))
                    }
                }
            }
            .padding(18)
        }
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Emergency QR sticker")
    }

    /// Print-resolution image.
    static func render(card: EmergencyCard, payload: String) -> UIImage? {
        let r = ImageRenderer(content: EmergencySticker(card: card, payload: payload).frame(width: 340).padding(24).background(Color.white))
        r.scale = 3
        return r.uiImage
    }
}

// MARK: - Scan result (offline)

struct ScanResultView: View {
    let result: ScanResult
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            switch result {
            case .card(let c): card(c)
            case .notConvoy: message("qrcode", "Not an Emergency QR", "This code isn't a Convoy Emergency QR, so Convoy won't open it.")
            case .unsupported(let v): message("arrow.down.app", "Newer Emergency QR", "This sticker uses format v\(v). Update Convoy to read it, or open it with the phone's camera.")
            case .invalid(let why): message("exclamationmark.triangle", "Can't read this code", why + " Try scanning again.")
            }
            Section {
                callButton("Call 112 · Emergency", "112", red)
            } footer: { Text("112 is India's emergency number. Elsewhere, call your local number.") }
            .listRowBackground(Color.clear)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.black.ignoresSafeArea())
        .navigationTitle("Emergency info")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .tint(.white)
    }

    @ViewBuilder private func card(_ c: EmergencyCard) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(c.name.isEmpty ? (c.preferredName.isEmpty ? "Rider" : c.preferredName) : c.name).font(.system(size: 28, weight: .bold))
                if !c.preferredName.isEmpty && !c.name.isEmpty { Text("Goes by \(c.preferredName)").foregroundStyle(.secondary) }
                Text("Details provided by the rider. Not verified.").font(.system(size: 13)).foregroundStyle(orange)
            }
            .padding(.vertical, 4)
        }
        .listRowBackground(Color.clear)

        Section("Emergency contacts") {
            if c.contacts.isEmpty {
                Text("No emergency contacts on this sticker. Call 112.").foregroundStyle(.secondary)
            }
            ForEach(Array(c.contacts.enumerated()), id: \.offset) { i, x in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(x.name).font(.system(size: 17, weight: .semibold))
                        if i == 0 {
                            Text("FIRST").font(.system(size: 10, weight: .heavy)).foregroundStyle(orange)
                                .padding(.horizontal, 6).frame(height: 18).background(orange.opacity(0.15), in: Capsule())
                        }
                        Spacer()
                        if !x.relationship.isEmpty { Text(x.relationship).foregroundStyle(.secondary) }
                    }
                    ForEach([x.phone, x.altPhone].filter { !$0.isEmpty }, id: \.self) { n in
                        if EmergencyCard.isValidPhone(n) {
                            callButton(n, n, green)
                        } else {
                            Label("\(n) (not a valid number)", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .listRowBackground(rowBG)

        let medical: [CardField] = [.blood, .allergies, .medicationAllergies, .conditions, .medications, .warnings, .history]
        let shown = medical.filter { c.included.contains($0) }
        Section("Medical") {
            if shown.isEmpty { Text("No medical details on this sticker.").foregroundStyle(.secondary) }
            ForEach(shown, id: \.self) { f in
                LabeledContent(f.label) {
                    Text(value(f, c)).multilineTextAlignment(.trailing)
                        .foregroundStyle(f == .blood || f == .warnings ? red : .primary)
                }
            }
        }
        .listRowBackground(rowBG)

        let extra: [CardField] = [.birthDate, .instructions, .communication, .region, .notes].filter { c.included.contains($0) }
        if !extra.isEmpty {
            Section("Also") {
                ForEach(extra, id: \.self) { f in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(f.label).font(.system(size: 13)).foregroundStyle(.secondary)
                        Text(c.text(f) ?? "")
                    }
                }
            }
            .listRowBackground(rowBG)
        }
    }

    private func value(_ f: CardField, _ c: EmergencyCard) -> String {
        if f == .blood { return c.blood.text ?? "Not given" }
        switch c.list(f) {
        case .unknown: return "Unknown"
        case .noneKnown: return "None known"
        case .items(let i): return i.isEmpty ? "Not given" : i.joined(separator: ", ")
        default: return "Not given"
        }
    }

    private func message(_ symbol: String, _ title: String, _ body: String) -> some View {
        Section {
            VStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 36)).foregroundStyle(.secondary)
                Text(title).font(.system(size: 20, weight: .bold))
                Text(body).font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 16)
        }
        .listRowBackground(Color.clear)
    }

    /// Only digits and + ever reach a tel: link (numbers are validated before this is shown).
    private func callButton(_ title: String, _ number: String, _ tint: Color) -> some View {
        Button {
            if let u = URL(string: "tel:" + number.filter { $0.isNumber || $0 == "+" }) { openURL(u) }
        } label: {
            Label(title, systemImage: "phone.fill").font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 46).background(tint, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

extension DateFormatter {
    static let ymd: DateFormatter = {
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f
    }()
}
