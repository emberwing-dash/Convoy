// SafetyViews.swift — SOS & Safety: the Home SOS button, the SOS sheet (hold to send, live state,
// "Am I covered?", quick actions, emergency numbers), emergency contacts, Medical ID and SOS history.
// Screens use native grouped lists and system navigation so they read like iOS Settings / Health.
import SwiftUI
import MessageUI
import CoreLocation

private let sosRed = Color(hex: 0xFF453A)
private let rowBG = Color(hex: 0x1C1C1E)

// MARK: - Home button

/// Round glass button with a red warning triangle; sits in the Home header next to bell + profile.
struct SOSHeaderButton: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(sosRed)
                .frame(width: 48, height: 48)
                .background(Color(hex: 0x3A2424).opacity(0.55), in: Circle())
                .liquidGlass(Circle(), tint: sosRed.opacity(0.06))
                .overlay {
                    if case .sent = SafetyStore.shared.sos { Circle().strokeBorder(sosRed, lineWidth: 2) }
                }
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("SOS and safety")
    }
}

// MARK: - SOS sheet

struct SOSSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var store = SafetyStore.shared
    @State private var texting = false
    @State private var pushed: SafetyPage?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 28) {
                    hero
                    if store.sos == .idle { coverage }
                    quickActions
                    services
                }
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 36)
            }
            .scrollIndicators(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle("SOS & Safety")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
            .navigationDestination(item: $pushed) { page($0) }
        }
        .tint(.white)
        .task {
            LocationService.shared.requestPermission()
            if LocationService.shared.currentLocation == nil { LocationService.shared.startTracking() }
            await store.load(force: true)
        }
        .onChange(of: store.sos) { old, new in
            // iPhones never send a text by themselves. The message is ready and one tap away the moment the SOS
            // is out, or as soon as it is clear that it can't get out.
            let out = if case .sent(_, let n) = new, old == .sending || old.isWaiting { n >= 0 } else { false }
            let stuck = if case .waiting(let n) = new { n == 2 } else { false }
            if (out && !store.textOnlyContacts.isEmpty) || (stuck && !store.contacts.isEmpty) { texting = true }
        }
        .sheet(isPresented: $texting) {
            SMSComposer(recipients: textRecipients, body: store.smsBody(name: app.displayName))
                .ignoresSafeArea()
        }
    }

    /// Contacts on Convoy were alerted by the server; the rest get the text. If nothing got out, everyone does.
    private var textRecipients: [String] {
        if case .sent = store.sos, !store.textOnlyContacts.isEmpty { return store.textOnlyContacts.map(\.phone) }
        return store.sortedContacts.map(\.phone)
    }

    @ViewBuilder private func page(_ p: SafetyPage) -> some View {
        switch p {
        case .contacts: EmergencyContactsView()
        case .medical: MedicalIDView()
        case .qr: EmergencyQRView()
        case .history: SOSHistoryView()
        }
    }

    // MARK: Hero

    @ViewBuilder private var hero: some View {
        switch store.sos {
        case .idle:
            VStack(spacing: 18) {
                HoldToSOS { Task { await store.raiseSOS(rideId: app.activeRideID) } }
                Text(app.activeRideID != nil ? "Hold to alert your ride group and contacts" : "Hold to alert your emergency contacts")
                    .font(.system(size: 15)).foregroundStyle(.secondary)
            }
            .padding(.top, 12)
        case .sending:
            VStack(spacing: 16) {
                ProgressView().controlSize(.large).tint(sosRed).frame(width: 200, height: 200)
                Text("Sending SOS…").font(.system(size: 17, weight: .semibold))
            }
            .padding(.top, 12)
        case .waiting(let attempts):
            waitingPanel(attempts: attempts)
        case .sent(_, let alerted):
            activePanel(alerted: alerted)
        case .failed(let m):
            failedPanel(m)
        }
    }

    private func activePanel(alerted: Int) -> some View {
        VStack(spacing: 20) {
            PulsingBeacon()
            VStack(spacing: 6) {
                Text("SOS is active").font(.system(size: 26, weight: .bold))
                Text(sentSummary(alerted))
                    .font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let c = (store.lastFix ?? LocationService.shared.currentLocation)?.coordinate {
                    Label(String(format: "%.5f, %.5f", c.latitude, c.longitude), systemImage: "location.fill")
                        .font(.system(size: 13, weight: .medium).monospacedDigit()).foregroundStyle(.tertiary)
                        .padding(.top, 2)
                }
            }
            VStack(spacing: 10) {
                if store.contacts.isEmpty {
                    Button { pushed = .contacts } label: { wideButton("Add emergency contacts", "person.badge.plus", style: .primary) }
                } else {
                    Button { texting = true } label: { wideButton("Text my contacts", "message.fill", style: .primary) }
                }
                HStack(spacing: 10) {
                    Button { call("112") } label: { wideButton("Call 112", "phone.fill", style: .tinted(sosRed)) }
                    Button { Task { await store.resolveSOS() } } label: { wideButton("I'm safe", "checkmark", style: .tinted(CV.green)) }
                }
            }
            .buttonStyle(PressScale())
        }
        .padding(.top, 8)
    }

    /// Exactly who was alerted. "Alerted" means Convoy sent it, not that somebody has read it.
    private func sentSummary(_ alerted: Int) -> String {
        guard alerted > 0 else { return "Saved, but nobody on Convoy could be alerted. Text your contacts so they know." }
        var who: [String] = []
        if store.alertedRiders > 0 { who.append("\(store.alertedRiders) rider\(store.alertedRiders == 1 ? "" : "s") on your ride") }
        if store.alertedContacts > 0 { who.append("\(store.alertedContacts) emergency contact\(store.alertedContacts == 1 ? "" : "s") on Convoy") }
        let names = who.isEmpty ? "\(alerted) \(alerted == 1 ? "person" : "people") on Convoy" : who.joined(separator: " and ")
        return "Alert sent to \(names). They see where you are until you tap I'm safe."
    }

    private func waitingPanel(attempts: Int) -> some View {
        VStack(spacing: 18) {
            ProgressView().controlSize(.large).tint(sosRed).frame(width: 96, height: 96).background(sosRed.opacity(0.14), in: Circle())
            VStack(spacing: 6) {
                Text("Not sent yet").font(.title2.bold())
                Text("No connection. Convoy keeps trying, also if you leave this screen. A text or a call may get through first.")
                    .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            VStack(spacing: 10) {
                Button { call("112") } label: { wideButton("Call 112", "phone.fill", style: .tinted(sosRed)) }
                if !store.contacts.isEmpty {
                    Button { texting = true } label: { wideButton("Text my contacts", "message.fill", style: .primary) }
                }
                Button { Task { await store.cancelUnsentSOS() } } label: { wideButton("Cancel SOS", "xmark", style: .tinted(.white)) }
            }
            .buttonStyle(PressScale())
        }
        .padding(.top, 8)
        .accessibilityElement(children: .contain)
    }

    private func failedPanel(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.icloud.fill").font(.system(size: 40)).foregroundStyle(sosRed)
                .frame(width: 96, height: 96).background(sosRed.opacity(0.14), in: Circle())
            VStack(spacing: 6) {
                Text("SOS didn't send").font(.system(size: 22, weight: .bold))
                Text(message).font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            HStack(spacing: 10) {
                Button { Task { await store.raiseSOS(rideId: app.activeRideID) } } label: { wideButton("Try again", "arrow.clockwise", style: .primary) }
                Button { call("112") } label: { wideButton("Call 112", "phone.fill", style: .tinted(sosRed)) }
            }
            .buttonStyle(PressScale())
            if !store.contacts.isEmpty {
                Button("Text my contacts instead") { texting = true }.font(.system(size: 15, weight: .semibold))
            }
        }
        .padding(.top, 8)
    }

    // MARK: Am I covered?

    private struct Step { let done: Bool; let title: String; let detail: String; let page: SafetyPage?; let cta: String }

    private var steps: [Step] {
        let located = LocationService.shared.isAuthorized
        return [
            Step(done: !store.contacts.isEmpty, title: "Emergency contact",
                 detail: store.contacts.isEmpty ? "Who should we alert?" : "\(store.contacts.count) added", page: .contacts, cta: "Add a contact"),
            Step(done: store.medical.bloodType != nil, title: "Medical ID",
                 detail: store.medical.bloodType.map { "Blood type \($0)" } ?? "Add your blood type", page: .medical, cta: "Add blood type"),
            Step(done: located, title: "Location",
                 detail: located ? "Shared with your SOS" : "Allow so SOS can share where you are", page: nil, cta: "Allow location")
        ]
    }

    private var coverage: some View {
        let s = steps
        let left = s.filter { !$0.done }.count
        let next = s.first { !$0.done }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: left == 0 ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(.system(size: 26)).foregroundStyle(left == 0 ? CV.green : Color(hex: 0xFF9F0A))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Am I covered?").font(.system(size: 17, weight: .semibold))
                    Text(left == 0 ? "Yes. SOS is ready to go." : "Not yet · \(left) to finish")
                        .font(.system(size: 14)).foregroundStyle(.secondary)
                }
            }
            .padding(16)
            Divider().padding(.leading, 16)
            ForEach(Array(s.enumerated()), id: \.offset) { i, step in
                if i > 0 { Divider().padding(.leading, 52) }
                stepRow(step)
            }
            if let next {
                Button { open(next.page) } label: {
                    Text(next.cta)
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity).frame(height: 50).background(.white, in: Capsule())
                }
                .buttonStyle(PressScale())
                .padding(16)
            }
        }
        .background(rowBG, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func stepRow(_ step: Step) -> some View {
        Button { open(step.page) } label: {
            HStack(spacing: 14) {
                Image(systemName: step.done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22)).foregroundStyle(step.done ? CV.green : Color.white.opacity(0.35))
                VStack(alignment: .leading, spacing: 2) {
                    Text(step.title).font(.system(size: 16)).foregroundStyle(.white)
                    Text(step.detail).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16).padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func open(_ page: SafetyPage?) {
        if let page { pushed = page }
        else if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
    }

    // MARK: Quick actions

    private var quickActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Quick actions")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                Button { pushed = .contacts } label: {
                    tile("person.2.fill", Color(hex: 0x0A84FF), "Contacts",
                         store.contacts.isEmpty ? "None yet" : "\(store.contacts.count) contact\(store.contacts.count == 1 ? "" : "s")")
                }
                Button { pushed = .medical } label: {
                    tile("heart.text.square.fill", sosRed, "Medical ID", store.medical.bloodType.map { "Blood \($0)" } ?? "Not set up")
                }
                Button { pushed = .qr } label: {
                    tile("qrcode", Color(hex: 0xBF5AF2), "Emergency QR",
                         EmergencyCardStore.shared.generated == nil ? "Works offline" : (EmergencyCardStore.shared.isOutdated ? "Out of date" : "Ready"))
                }
                Button { pushed = .history } label: {
                    tile("clock.arrow.circlepath", Color(hex: 0xFF9F0A), "SOS history",
                         "\(store.history.count) alert\(store.history.count == 1 ? "" : "s")")
                }
            }
            .buttonStyle(PressScale())
            ShareLink(item: locationText) {
                HStack(spacing: 14) {
                    Image(systemName: "location.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(CV.green)
                        .frame(width: 34, height: 34).background(CV.green.opacity(0.16), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Share my location").font(.system(size: 16)).foregroundStyle(.white)
                        Text("Send a map link to anyone").font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "square.and.arrow.up").font(.system(size: 15)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(rowBG, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(PressScale())
        }
    }

    private var locationText: String {
        guard let c = LocationService.shared.currentLocation?.coordinate else { return "I'm riding with Convoy." }
        return String(format: "My location: https://maps.apple.com/?q=%.5f,%.5f", c.latitude, c.longitude)
    }

    private func tile(_ symbol: String, _ tint: Color, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 30, height: 30, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                Text(detail).font(.system(size: 13)).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(rowBG, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(tint.opacity(0.28), lineWidth: 1))
    }

    // MARK: Emergency services (India)

    private var services: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle("Emergency services")
            VStack(spacing: 0) {
                serviceRow("112", "Emergency", "Police, fire and ambulance", "sos", sosRed)
                Divider().padding(.leading, 62)
                serviceRow("108", "Ambulance", "Free for road accidents", "cross.case.fill", Color(hex: 0xFF375F))
                Divider().padding(.leading, 62)
                serviceRow("1033", "Highway helpline", "National Highways, 24×7", "road.lanes", Color(hex: 0xFF9F0A))
                Divider().padding(.leading, 62)
                serviceRow("100", "Police", "Theft and accidents", "shield.fill", Color(hex: 0x0A84FF))
            }
            .background(rowBG, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text("Calls go straight from your phone. Convoy doesn't connect or record them.")
                .font(.system(size: 12)).foregroundStyle(.tertiary).padding(.horizontal, 4)
        }
    }

    private func serviceRow(_ number: String, _ title: String, _ detail: String, _ symbol: String, _ tint: Color) -> some View {
        Button { call(number) } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 34, height: 34).background(tint.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16)).foregroundStyle(.white)
                    Text(detail).font(.system(size: 13)).foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    Text(number).font(.system(size: 17, weight: .bold).monospacedDigit())
                    Image(systemName: "phone.fill").font(.system(size: 12))
                }
                .foregroundStyle(tint)
            }
            .padding(.horizontal, 14).padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Call \(title), \(number)")
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.system(size: 22, weight: .bold)).padding(.horizontal, 4)
    }

    enum WideStyle { case primary, tinted(Color) }
    private func wideButton(_ title: String, _ symbol: String, style: WideStyle) -> some View {
        let (fg, bg): (Color, Color) = switch style {
        case .primary: (.black, .white)
        case .tinted(let c): (c, c.opacity(0.16))
        }
        return Label(title, systemImage: symbol)
            .font(.system(size: 16, weight: .semibold)).foregroundStyle(fg)
            .frame(maxWidth: .infinity).frame(height: 52)
            .background(bg, in: Capsule())
    }

    private func call(_ number: String) {
        if let u = URL(string: "tel://\(number)") { UIApplication.shared.open(u) }
    }
}

enum SafetyPage: Hashable, Identifiable { case contacts, medical, qr, history; var id: Self { self } }

// MARK: - Hold to send

/// A big red button that must be held for 2 seconds, so a pocket tap never sends an SOS.
private struct HoldToSOS: View {
    var onTrigger: () -> Void
    @State private var progress: CGFloat = 0
    @State private var holding = false
    private let size: CGFloat = 196

    var body: some View {
        ZStack {
            Circle().fill(sosRed.opacity(0.12)).frame(width: size + 56, height: size + 56)
            Circle().fill(sosRed.opacity(0.22)).frame(width: size + 24, height: size + 24)
            Circle().fill(sosRed).frame(width: size, height: size)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1.5))
            Circle().trim(from: 0, to: progress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: size + 24, height: size + 24)
            VStack(spacing: 4) {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 42, weight: .semibold))
                Text(holding ? "Hold…" : "SOS").font(.system(size: 36, weight: .bold, design: .rounded))
                    .contentTransition(.opacity)
            }
            .foregroundStyle(.white)
        }
        .scaleEffect(holding ? 0.95 : 1)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: holding)
        .onLongPressGesture(minimumDuration: 2, maximumDistance: 60) {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            holding = false; progress = 0
            onTrigger()
        } onPressingChanged: { pressing in
            holding = pressing
            if pressing {
                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                withAnimation(.linear(duration: 2)) { progress = 1 }
            } else {
                withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("SOS. Hold for 2 seconds to send")
        .accessibilityAction { onTrigger() }
    }
}

private struct PulsingBeacon: View {
    @State private var on = false
    var body: some View {
        ZStack {
            ForEach(0..<3) { i in
                Circle().fill(sosRed.opacity(0.25))
                    .frame(width: 120, height: 120)
                    .scaleEffect(on ? 1.9 : 1).opacity(on ? 0 : 1)
                    .animation(.easeOut(duration: 2.2).repeatForever(autoreverses: false).delay(Double(i) * 0.7), value: on)
            }
            Circle().fill(sosRed).frame(width: 120, height: 120)
            Image(systemName: "dot.radiowaves.left.and.right").font(.system(size: 40, weight: .semibold)).foregroundStyle(.white)
        }
        .frame(height: 230)
        .onAppear { on = true }
    }
}

// MARK: - Shared list styling

private extension View {
    /// Native inset-grouped list on Convoy's black background with system navigation.
    func safetyList(_ title: String) -> some View {
        self.scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .tint(.white)
    }
}

// MARK: - Emergency contacts

struct EmergencyContactsView: View {
    @State private var store = SafetyStore.shared
    @State private var editing: EmergencyContact?
    @State private var error: String?

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "shield.lefthalf.filled").font(.system(size: 24)).foregroundStyle(Color(hex: 0x0A84FF))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Who gets your SOS").font(.system(size: 16, weight: .semibold))
                        Text("Contacts linked to a Convoy friend get an instant alert with your location. Everyone else gets your SOS text.")
                            .font(.system(size: 14)).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }
            .listRowBackground(Color(hex: 0x0A84FF).opacity(0.12))

            if store.contacts.isEmpty {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 44)).foregroundStyle(.secondary)
                        Text("No emergency contacts").font(.system(size: 18, weight: .semibold))
                        Text("Add someone who should know if you're in trouble on the road.")
                            .font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button { editing = EmergencyContact(name: "", phone: "", isPrimary: true) } label: {
                            Text("Add contact").font(.system(size: 16, weight: .semibold)).foregroundStyle(.black)
                                .padding(.horizontal, 26).frame(height: 46).background(.white, in: Capsule())
                        }
                        .buttonStyle(.plain).padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 22)
                }
                .listRowBackground(rowBG)
            } else {
                let primary = store.sortedContacts.filter(\.isPrimary)
                let others = store.sortedContacts.filter { !$0.isPrimary }
                if !primary.isEmpty {
                    Section("Primary") { ForEach(primary) { row($0) }.onDelete { delete(primary, $0) } }
                        .listRowBackground(rowBG)
                }
                if !others.isEmpty {
                    Section("Others") { ForEach(others) { row($0) }.onDelete { delete(others, $0) } }
                        .listRowBackground(rowBG)
                }
                Section {
                    Button { editing = EmergencyContact(name: "", phone: "") } label: {
                        Label("Add contact", systemImage: "plus.circle.fill").font(.system(size: 16, weight: .medium))
                    }
                    .disabled(store.contacts.count >= 10)
                } footer: {
                    Text("\(store.contacts.count) of 10 · Swipe left on a contact to remove it.")
                }
                .listRowBackground(rowBG)
            }
            if let error { Section { Text(error).foregroundStyle(sosRed) }.listRowBackground(rowBG) }
        }
        .listStyle(.insetGrouped)
        .safetyList("Emergency contacts")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = EmergencyContact(name: "", phone: "", isPrimary: store.contacts.isEmpty) } label: {
                    Image(systemName: "plus")
                }
                .disabled(store.contacts.count >= 10)
                .accessibilityLabel("Add contact")
            }
        }
        .task { await store.load() }
        .sheet(item: $editing) { c in ContactEditor(contact: c, isNew: !store.contacts.contains { $0.id == c.id }) }
    }

    private func row(_ c: EmergencyContact) -> some View {
        HStack(spacing: 14) {
            Button { editing = c } label: {
                HStack(spacing: 14) {
                    Text(c.initials.isEmpty ? "?" : c.initials)
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(LinearGradient(colors: [Color(hex: 0x8E8E93), Color(hex: 0x5A5A5F)], startPoint: .top, endPoint: .bottom), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(c.name).font(.system(size: 17)).foregroundStyle(.white).lineLimit(1)
                            if c.linkedUserId != nil {
                                Image(systemName: "bell.badge.fill").font(.system(size: 12)).foregroundStyle(CV.green)
                                    .accessibilityLabel("Gets Convoy alerts")
                            }
                        }
                        Text([c.relation, c.phone].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 14)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { if let u = URL(string: "tel://\(c.phone)") { UIApplication.shared.open(u) } } label: {
                Image(systemName: "phone.fill").font(.system(size: 15)).foregroundStyle(.white)
                    .frame(width: 36, height: 36).background(CV.green, in: Circle())
            }
            .buttonStyle(.borderless).accessibilityLabel("Call \(c.name)")
        }
        .padding(.vertical, 4)
    }

    private func delete(_ list: [EmergencyContact], _ idx: IndexSet) {
        for i in idx {
            let c = list[i]
            Task { do { try await store.delete(c) } catch { self.error = error.localizedDescription } }
        }
    }
}

private struct ContactEditor: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var contact: EmergencyContact
    let isNew: Bool
    @State private var busy = false
    @State private var error: String?
    @State private var confirmDelete = false
    private let relations = ["Family", "Partner", "Parent", "Sibling", "Friend", "Doctor", "Other"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $contact.name).textContentType(.name)
                    TextField("Phone number", text: $contact.phone).keyboardType(.phonePad).textContentType(.telephoneNumber)
                } footer: {
                    if !contact.phone.isEmpty && !EmergencyContact.isValid(contact.phone) {
                        Text("Enter 6 to 15 digits, with the country code if it's not an Indian number.").foregroundStyle(sosRed)
                    }
                }
                .listRowBackground(rowBG)

                Section {
                    Picker("Relationship", selection: $contact.relation) {
                        Text("None").tag("")
                        ForEach(relations, id: \.self) { Text($0).tag($0) }
                    }
                    Toggle("Primary contact", isOn: $contact.isPrimary).tint(CV.green)
                } footer: {
                    Text("Your primary contact is listed first in your SOS.")
                }
                .listRowBackground(rowBG)

                if !app.friends.isEmpty {
                    Section {
                        Picker("Convoy friend", selection: $contact.linkedUserId) {
                            Text("Not linked").tag(UUID?.none)
                            ForEach(app.friends) { f in
                                Text(f.display_name.isEmpty ? "@\(f.username)" : f.display_name).tag(Optional(f.id))
                            }
                        }
                    } header: {
                        Text("Instant alerts")
                    } footer: {
                        Text("A linked friend gets a critical alert with your location the moment you send SOS, even on silent.")
                    }
                    .listRowBackground(rowBG)
                }

                if let error { Section { Text(error).foregroundStyle(sosRed) }.listRowBackground(rowBG) }

                if !isNew {
                    Section {
                        Button("Remove contact", role: .destructive) { confirmDelete = true }
                            .frame(maxWidth: .infinity)
                    }
                    .listRowBackground(rowBG)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(isNew ? "New contact" : "Edit contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() }
                    else {
                        Button("Save") { save() }.fontWeight(.semibold)
                            .disabled(contact.name.trimmingCharacters(in: .whitespaces).isEmpty || !EmergencyContact.isValid(contact.phone))
                    }
                }
            }
            .confirmationDialog("Remove \(contact.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    Task {
                        do { try await SafetyStore.shared.delete(contact); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }
            } message: {
                Text("They won't be alerted when you send SOS.")
            }
        }
        .tint(.white)
        .presentationDragIndicator(.visible)
    }

    private func save() {
        busy = true; error = nil
        Task {
            do { try await SafetyStore.shared.save(contact); dismiss() }
            catch { self.error = error.localizedDescription }
            busy = false
        }
    }
}

// MARK: - Medical ID

struct MedicalIDView: View {
    @State private var store = SafetyStore.shared
    @State private var draft = MedicalID()
    @State private var loaded = false
    @State private var busy = false
    @State private var error: String?
    @State private var savedFlash = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "heart.text.square.fill").font(.system(size: 34)).foregroundStyle(sosRed)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.medical.bloodType.map { "Blood type \($0)" } ?? "Medical ID")
                            .font(.system(size: 18, weight: .semibold))
                        Text("Added to your SOS text so helpers and medics know what matters. Only you can see it in Convoy.")
                            .font(.system(size: 13)).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 6)
            }
            .listRowBackground(rowBG)

            Section {
                Picker("Blood type", selection: $draft.bloodType) {
                    Text("Not set").tag(String?.none)
                    ForEach(MedicalID.bloodTypes, id: \.self) { Text($0).tag(Optional($0)) }
                }
                Toggle("Organ donor", isOn: $draft.organDonor).tint(CV.green)
            } header: {
                Text("Critical information")
            }
            .listRowBackground(rowBG)

            ListEditor(title: "Allergies", addLabel: "Add allergy", placeholder: "e.g. Penicillin", items: $draft.allergies)
            ListEditor(title: "Medications", addLabel: "Add medication", placeholder: "e.g. Insulin", items: $draft.medications)
            ListEditor(title: "Medical conditions", addLabel: "Add condition", placeholder: "e.g. Asthma", items: $draft.conditions)

            Section {
                TextField("Anything else a medic should know", text: $draft.notes, axis: .vertical).lineLimit(3...6)
            } header: {
                Text("Notes for responders")
            } footer: {
                Text("\(draft.notes.count)/500")
            }
            .listRowBackground(rowBG)

            if let error { Section { Text(error).foregroundStyle(sosRed) }.listRowBackground(rowBG) }
        }
        .safetyList("Medical ID")
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if busy { ProgressView() }
                else if savedFlash { Image(systemName: "checkmark").foregroundStyle(CV.green) }
                else { Button("Save") { save() }.fontWeight(.semibold).disabled(!dirty) }
            }
        }
        .task {
            await store.load()
            if !loaded { draft = store.medical; loaded = true }
        }
        .onChange(of: draft.notes) { _, v in if v.count > 500 { draft.notes = String(v.prefix(500)) } }
    }

    private var dirty: Bool { loaded && draft != store.medical }

    private func save() {
        busy = true; error = nil
        Task {
            do {
                try await store.save(draft); draft = store.medical
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                savedFlash = true
                busy = false
                try? await Task.sleep(for: .seconds(1.5)); savedFlash = false
            } catch { self.error = error.localizedDescription; busy = false }
        }
    }
}

/// A Form section listing items (swipe to delete) with an "Add …" row that turns into a text field.
private struct ListEditor: View {
    let title: String
    let addLabel: String
    let placeholder: String
    @Binding var items: [String]
    @State private var adding = false
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        Section {
            if items.isEmpty && !adding {
                Text("None").foregroundStyle(.tertiary)
            }
            ForEach(items, id: \.self) { Text($0) }
                .onDelete { items.remove(atOffsets: $0) }
            if adding {
                HStack {
                    TextField(placeholder, text: $text).focused($focused).submitLabel(.done).onSubmit(commit)
                    Button("Add", action: commit).fontWeight(.semibold).disabled(trimmed.isEmpty)
                }
            } else if items.count < 20 {
                Button { adding = true; focused = true } label: {
                    Label(addLabel, systemImage: "plus.circle.fill").foregroundStyle(.white)
                }
            }
        } header: {
            Text(title)
        }
        .listRowBackground(rowBG)
        .onChange(of: focused) { _, f in if !f { commit(); adding = false } }
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func commit() {
        if !trimmed.isEmpty, items.count < 20, !items.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            items.append(String(trimmed.prefix(60)))
        }
        text = ""
    }
}

// MARK: - History

struct SOSHistoryView: View {
    @State private var store = SafetyStore.shared

    var body: some View {
        List {
            if store.history.isEmpty {
                Section {
                    VStack(spacing: 14) {
                        Image(systemName: "checkmark.shield.fill").font(.system(size: 52)).foregroundStyle(CV.green)
                        Text("No SOS alerts").font(.system(size: 20, weight: .semibold))
                        Text("You haven't sent an SOS. Any you send show up here with where you were.")
                            .font(.system(size: 15)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(store.history) { row($0) }
                } footer: {
                    Text("Your last 50 alerts. Only you can see this list.")
                }
                .listRowBackground(rowBG)
            }
        }
        .listStyle(.insetGrouped)
        .safetyList("SOS history")
        .refreshable { await store.load(force: true) }
        .task { await store.load(force: true) }
    }

    private func row(_ e: SOSEvent) -> some View {
        HStack(spacing: 14) {
            Image(systemName: e.isActive ? "dot.radiowaves.left.and.right" : "checkmark")
                .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(e.isActive ? sosRed : Color(hex: 0x3A3A3C), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(e.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 16))
                Text(e.isActive ? "Active" : e.resolvedAt.map { "Marked safe at \($0.formatted(date: .omitted, time: .shortened))" } ?? "Closed")
                    .font(.system(size: 13)).foregroundStyle(e.isActive ? sosRed : .secondary)
            }
            Spacer()
            if let lat = e.lat, let lon = e.lon, let u = URL(string: String(format: "https://maps.apple.com/?q=%.5f,%.5f", lat, lon)) {
                Link(destination: u) { Image(systemName: "map").font(.system(size: 16)).foregroundStyle(.white) }
                    .buttonStyle(.borderless).accessibilityLabel("Open location in Maps")
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - SMS

/// Messages composer prefilled with the SOS text; falls back to the sms: URL when the composer isn't available.
struct SMSComposer: UIViewControllerRepresentable {
    let recipients: [String]
    let body: String
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIViewController {
        guard MFMessageComposeViewController.canSendText() else {
            let vc = UIViewController()
            DispatchQueue.main.async {
                let q = body.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                if let u = URL(string: "sms:/open?addresses=\(recipients.joined(separator: ","))&body=\(q)") {
                    UIApplication.shared.open(u)
                }
                dismiss()
            }
            return vc
        }
        let vc = MFMessageComposeViewController()
        vc.recipients = recipients
        vc.body = body
        vc.messageComposeDelegate = context.coordinator
        return vc
    }
    func updateUIViewController(_ vc: UIViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(dismiss: dismiss) }

    final class Coordinator: NSObject, MFMessageComposeViewControllerDelegate {
        let dismiss: DismissAction
        init(dismiss: DismissAction) { self.dismiss = dismiss }
        func messageComposeViewController(_ c: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) { dismiss() }
    }
}

private extension SafetyStore.SOSState {
    var isWaiting: Bool { if case .waiting = self { return true } else { return false } }
}
