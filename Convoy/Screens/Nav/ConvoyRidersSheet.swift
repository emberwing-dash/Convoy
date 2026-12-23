// ConvoyRidersSheet.swift — who is riding with you, how far they are from YOU, and how sure that is.
// Also the group button on the map and the question "share your live location with this group?".
import SwiftUI

/// Collects the live data into rows. One place, so the sheet and the map button always agree.
@MainActor
enum ConvoyRidersData {
    static func rows(ride: Ride?, me: UUID?, now: Date = .now) -> [ConvoyRider] {
        let session = ActiveRideSession.shared, live = RideLiveLocationManager.shared
        let rally = RallyCoordinator.shared, location = LocationService.shared
        let people: [ConvoyRider.Person] = session.liveSession?.riders.map {
            .init(id: $0.userId, name: $0.name, sharing: $0.sharing, inNavigation: $0.inNavigation, left: $0.left)
        } ?? (ride?.acceptedRiders ?? []).map {
            // Older servers don't say who has opened the ride: a rider we never heard is simply not on the map yet.
            .init(id: $0.id, name: $0.name, sharing: live.otherRidersLocations[$0.id] != nil,
                  inNavigation: live.otherRidersLocations[$0.id] != nil, left: false)
        }
        var heard: [UUID: ConvoyRider.Heard] = [:]
        for (id, l) in live.otherRidersLocations {
            if let t = live.lastHeard[id] { heard[id] = .init(location: l, age: max(0, now.timeIntervalSince(t))) }
        }
        var mine = ConvoyRider.Me(id: me)
        if let l = location.currentLocation {
            mine.fix = .init(coord: Coord(l.coordinate), accuracy: l.horizontalAccuracy, age: now.timeIntervalSince(l.timestamp))
            mine.course = l.course >= 0 && l.speed > 1.5 ? l.course : nil
        }
        (mine.route, mine.cumulative) = rally.routeForPositions
        return ConvoyRider.rows(people: people, me: mine, heard: heard, separation: rally.separation,
                                organiser: session.liveSession?.organiserId ?? ride?.organiserId,
                                sos: Set(SOSAlertStore.shared.alerts.map(\.userId)),
                                intended: Set(people.map(\.id).filter(rally.isIntendedSplit)), now: now)
    }
}

extension ConvoyRider {
    var hue: Color {
        switch status {
        case .needsHelp: CV.danger
        case .separated, .falling: intendedSplit ? CV.muted : Hue.ember
        case .slight, .delayed: Hue.honey
        case .together, .live: Hue.sage
        default: CV.muted
        }
    }
    var symbol: String {
        switch status {
        case .needsHelp: "sos"
        case .separated, .falling: intendedSplit ? "arrow.triangle.branch" : "exclamationmark.triangle.fill"
        case .slight: "arrow.left.and.right"
        case .together: "checkmark.circle.fill"
        case .live: "dot.radiowaves.left.and.right"
        case .delayed: "clock.badge.exclamationmark"
        case .unavailable: "antenna.radiowaves.left.and.right.slash"
        case .waitingForLocation: "location.magnifyingglass"
        case .notSharing: "eye.slash"
        case .notStarted: "hourglass"
        case .left: "rectangle.portrait.and.arrow.right"
        }
    }
}

// MARK: - Sheet

struct ConvoyRidersSheet: View {
    let ride: Ride?
    let onFocus: (UUID) -> Void
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var removing: ConvoyRider?
    @State private var removeFailed = false
    private var session: ActiveRideSession { .shared }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let rows = ConvoyRidersData.rows(ride: ride, me: app.backendUserId, now: t.date)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header(rows)
                    notice
                    sharing
                    if rows.isEmpty { empty } else {
                        LazyVStack(spacing: 8) { ForEach(rows) { row($0) } }
                            .animation(.snappy(duration: 0.3), value: rows.map(\.id))
                    }
                    if rows.contains(where: { $0.distanceText != nil }) {
                        Text("Distances are in a straight line from you, rounded to what GPS allows.")
                            .font(.footnote).foregroundStyle(CV.muted)
                    }
                }
                .padding(.horizontal, 16).padding(.top, 26).padding(.bottom, 32)
            }
        }
        .scrollIndicators(.hidden)
        .preferredColorScheme(.dark)
        .presentationDetents([.height(250), .medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationBackground(RideHUD.sheet)
        .presentationCornerRadius(30)
        .task { await session.refreshSession() }
        .confirmationDialog("Remove \(removing?.name ?? "this rider") from the ride?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { r in
            Button("Remove from ride", role: .destructive) {
                guard let id = ride?.id else { return }
                Task { if await app.removeRider(r.id, from: id) { await session.refreshSession() } else { removeFailed = true } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("They're told, their place is free again, and they can no longer see the group on the live map.")
        }
        .alert("Couldn't remove the rider", isPresented: $removeFailed) { Button("OK", role: .cancel) {} } message: {
            Text(app.lastSocialError ?? "Check your connection and try again.")
        }
    }

    private func canRemove(_ r: ConvoyRider) -> Bool {
        guard let ride else { return false }
        return app.isRideAdmin(ride) && !r.isOrganiser && r.id != app.backendUserId && r.status != .left
    }

    private func header(_ rows: [ConvoyRider]) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Convoy riders").font(.title2.bold()).foregroundStyle(CV.text)
                Text(ConvoyRider.summary(rows)).font(.subheadline).foregroundStyle(rows.first?.hue ?? CV.muted)
                    .contentTransition(.opacity)
            }
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.subheadline.bold()).foregroundStyle(CV.text)
                    .frame(width: 44, height: 44).background(.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain).accessibilityLabel("Close")
        }
    }

    /// Offline, reconnecting or no longer on the ride: said once, above the list.
    @ViewBuilder private var notice: some View {
        if session.accessLost != nil {
            banner("person.crop.circle.badge.xmark", session.accessLost == .cancelled ? "This ride was cancelled." : "You're no longer on this ride.")
        } else if !session.networkAvailable {
            banner("wifi.slash", "You're offline. Riders update when you're connected again.")
        } else if [.reconnecting, .offline].contains(RideLiveLocationManager.shared.connection), session.sharesLive {
            banner("arrow.triangle.2.circlepath", "Reconnecting to the group…")
        }
    }

    private func banner(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol).font(.subheadline.weight(.medium)).foregroundStyle(Hue.honey)
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(Hue.honey.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var sharing: some View {
        Toggle(isOn: Binding(get: { session.sharesLocation && !session.sharingElsewhere },
                             set: { on in Task { await session.setLocationSharing(on) } })) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Share my location").font(.body.weight(.semibold)).foregroundStyle(CV.text)
                Text(session.sharingElsewhere ? "Your other phone is sharing. Turn on to use this one."
                     : session.sharesLocation ? "Riders on this ride see you until you turn it off, leave, or the ride ends."
                     : "Nobody on this ride can see where you are.")
                    .font(.footnote).foregroundStyle(CV.muted)
            }
        }
        .tint(Hue.ember)
        .disabled(session.accessLost != nil || !session.isActive)
        .padding(14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "person.2").font(.title).foregroundStyle(CV.muted)
            Text("No other riders yet").font(.headline).foregroundStyle(CV.text)
            Text("Riders show up here once they join this trip.").font(.subheadline).foregroundStyle(CV.muted)
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.vertical, 24)
    }

    private func row(_ r: ConvoyRider) -> some View {
        let canShow = r.status.hasLivePosition || r.status == .delayed
        return HStack(spacing: 12) {
            Button { onFocus(r.id) } label: {
                // Very large text: the distance goes under the name instead of squeezing it.
                let layout = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    AvatarChip(data: ride?.riders.first { $0.id == r.id }?.avatarData, name: r.name, size: 46)
                        .overlay(Circle().strokeBorder(r.hue, lineWidth: 2))
                        .opacity(r.status.hasLivePosition || r.status == .needsHelp ? 1 : 0.6)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(r.name).font(.body.weight(.semibold)).foregroundStyle(CV.text).lineLimit(1)
                            if r.isOrganiser {
                                Image(systemName: "crown.fill").font(.caption2).foregroundStyle(Hue.honey).accessibilityLabel("Organiser")
                            }
                        }
                        Label(r.statusText, systemImage: r.symbol).font(.subheadline.weight(.medium)).foregroundStyle(r.hue)
                            .labelStyle(TightLabel())
                    }
                    if !textSize.isAccessibilitySize { Spacer(minLength: 4) }
                    VStack(alignment: textSize.isAccessibilitySize ? .leading : .trailing, spacing: 3) {
                        if let d = r.distanceText {
                            Text(d).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(CV.text)
                                .multilineTextAlignment(.trailing).contentTransition(.numericText())
                        }
                        if let a = r.ageText { Text(a).font(.caption).monospacedDigit().foregroundStyle(CV.muted) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).allowsHitTesting(canShow)
            .accessibilityElement(children: .combine)
            .accessibilityHint(canShow ? "Shows them on the map" : "")
            let canSplit = (r.status == .separated || r.status == .falling) && !r.intendedSplit
            if canSplit || canRemove(r) {
                Menu {
                    if canSplit {
                        Button("Split off on purpose", systemImage: "arrow.triangle.branch") { RallyCoordinator.shared.markIntendedSplit(r.id) }
                    }
                    if canRemove(r) {
                        Button("Remove from ride", systemImage: "person.badge.minus", role: .destructive) { removing = r }
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.body.bold()).foregroundStyle(CV.muted).frame(width: 36, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Options for \(r.name)")
            }
        }
        .padding(12)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

private struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) { configuration.icon.imageScale(.small); configuration.title }
    }
}

// MARK: - Map button

/// The group at a glance on the ride map. Tap for the riders.
struct ConvoyGroupPill: View {
    let ride: Ride?
    let me: UUID?
    let onTap: () -> Void
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { t in
            let rows = ConvoyRidersData.rows(ride: ride, me: me, now: t.date)
            let hue = rows.first.map { $0.status.hasLivePosition || $0.status == .needsHelp ? $0.hue : CV.muted } ?? CV.muted
            Button(action: onTap) {
                HStack(spacing: 7) {
                    Image(systemName: "person.3.fill").font(.caption.bold()).foregroundStyle(hue)
                    Text(ConvoyRider.summary(rows)).font(.footnote.weight(.semibold)).foregroundStyle(CV.text).lineLimit(1)
                }
                .padding(.horizontal, 12).frame(minHeight: 34)
                .rideGlass(Capsule())
                .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Convoy riders. \(ConvoyRider.summary(rows))")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

// MARK: - Consent

/// Asked once per group ride, before anything is shared.
struct ShareLocationSheet: View {
    let rideTitle: String
    let riders: Int
    let onAnswer: (Bool) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "location.fill.viewfinder").font(.system(size: 34, weight: .semibold)).foregroundStyle(Hue.ember)
                    .frame(width: 72, height: 72).background(Hue.ember.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 6) {
                    Text("Share your live location?").font(.title.bold()).foregroundStyle(CV.text)
                    Text("With the \(riders == 2 ? "other rider" : "\(max(1, riders - 1)) other riders") on \(rideTitle).").font(.body).foregroundStyle(CV.muted)
                }
                VStack(alignment: .leading, spacing: 14) {
                    point("play.circle", "Starts when you tap Share, also while your phone is locked.")
                    point("person.2", "Only accepted riders on this trip can see it.")
                    point("stop.circle", "Stops when you turn it off, leave navigation, or the ride ends.")
                    point("clock.arrow.circlepath", "Convoy doesn't keep a history of the positions you share.")
                }
                VStack(spacing: 10) {
                    Button { onAnswer(true) } label: {
                        Text("Share my location").font(.headline).foregroundStyle(CV.onAccent).frame(maxWidth: .infinity, minHeight: 54)
                            .background(Hue.ember, in: Capsule())
                    }
                    Button { onAnswer(false) } label: {
                        Text("Ride without sharing").font(.headline).foregroundStyle(CV.text).frame(maxWidth: .infinity, minHeight: 54)
                            .background(.white.opacity(0.1), in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                Text("You can change this any time from Convoy riders.").font(.footnote).foregroundStyle(CV.muted)
                    .frame(maxWidth: .infinity)
            }
            .padding(24).padding(.top, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationBackground(RideHUD.sheet)
        .presentationCornerRadius(30)
        .interactiveDismissDisabled()
    }

    private func point(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Hue.ember).frame(width: 24)
            Text(text).font(.body).foregroundStyle(CV.text)
        }
        .accessibilityElement(children: .combine)
    }
}
