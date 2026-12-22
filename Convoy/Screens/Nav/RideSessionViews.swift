// RideSessionViews.swift — small pieces of ride-session UI: rider status tags, the honest tracking
// status chip, ride event cards, the "ride live" pill shown on every other screen, and the hidden
// test-profile switch (Debug builds).
import SwiftUI
import MapKit
import CoreLocation

// MARK: - Ride lifecycle phase badge

struct RideLifecycleBadge: View {
    let phase: RideLifecyclePhase

    private var hue: Color {
        switch phase {
        case .meetup: return Hue.sky
        case .active: return Hue.sage
        case .returnHome: return Hue.honey
        case .completed: return CV.muted
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: phase.symbol).font(.system(size: 10, weight: .bold))
            Text(phase.displayLabel).cvText(11, .bold, color: hue, inter: true)
        }
        .foregroundStyle(hue)
        .padding(.horizontal, 10).frame(height: 28)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(hue.opacity(0.45), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .accessibilityLabel("Ride phase: \(phase.displayLabel)")
    }
}

// MARK: - Meetup status capsule

struct MeetupStatusCapsule: View {
    let status: ParticipantRideStatus
    var isDelayed: Bool = false

    private var hue: Color {
        if isDelayed && (status == .approaching || status == .unknown) { return Hue.rose }
        switch status {
        case .approaching: return Hue.sky
        case .arrived: return Hue.honey
        case .ready: return Hue.sage
        case .riding: return Hue.sage
        case .returning: return Hue.periwinkle
        case .reachedHome: return Hue.sage
        case .notAttending: return CV.dim
        case .unknown: return CV.muted
        }
    }

    private var label: String {
        if isDelayed && (status == .approaching || status == .unknown) { return "Delayed" }
        return status.displayLabel
    }

    private var symbol: String {
        if isDelayed && (status == .approaching || status == .unknown) { return "clock.badge.exclamationmark" }
        return status.symbol
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            Text(label).cvText(11, .bold, color: hue, inter: true)
        }
        .foregroundStyle(hue)
        .padding(.horizontal, 8).frame(height: 22)
        .background(hue.opacity(0.14), in: Capsule())
    }
}

// MARK: - Meetup coordination sheet (Phase A)

struct MeetupSheetView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let ride: Ride
    var onStartOfficialRide: () -> Void

    private var session: ActiveRideSession { .shared }
    private var meetupManager: MeetupManager { .shared }
    private var me: UUID? { app.backendUserId ?? SupabaseManager.shared.currentUserId }
    private var isOrganiser: Bool { app.isRideAdmin(ride) || ActiveRideSession.isOrganiser(ride, me: me) }
    private var meetup: MeetupLocation? { meetupManager.rideId == ride.id ? meetupManager.meetup : ride.resolvedMeetupLocation }

    @State private var routeDistanceText: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let meetup {
                        meetupHeaderCard(meetup)
                        myActionsCard(meetup)
                        participantsCard
                        if isOrganiser {
                            organiserStartCard
                        }
                    } else {
                        ContentUnavailableView(
                            "No meeting point set",
                            systemImage: "mappin.slash",
                            description: Text("Edit the ride to add a starting location so riders can navigate to the meetup.")
                        )
                        .padding(.top, 32)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(CV.bg.ignoresSafeArea())
            .navigationTitle("Meetup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .task(id: ride.id) {
            await session.beginMeetup(rideId: ride.id, app: app)
            if let meetup, let here = LocationService.shared.currentLocation?.coordinate {
                let d = meetup.distance(from: here)
                routeDistanceText = d < 1000 ? "\(Int(d)) m away" : String(format: "%.1f km away", d / 1000)
            }
        }
    }

    private func meetupHeaderCard(_ meetup: MeetupLocation) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconBadge(symbol: "mappin.and.ellipse", color: Hue.sky, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(meetup.name).cvText(17, .bold, inter: true)
                    Text("Arrival radius \(Int(meetup.arrivalRadiusMeters)) m · \(Int(meetup.arrivalDwellSeconds)) s dwell")
                        .cvText(12, color: CV.muted, inter: true)
                }
                Spacer()
                if let routeDistanceText {
                    Text(routeDistanceText).cvText(12, .semibold, color: Hue.sky, inter: true)
                }
            }

            HStack(spacing: 10) {
                Button {
                    let item = MKMapItem(placemark: MKPlacemark(coordinate: meetup.coordinate))
                    item.name = meetup.name
                    item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                } label: {
                    Label("Navigate to meetup", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CV.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(Hue.sky, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                summaryChip("Ready", count: meetupManager.summary.ready, hue: Hue.sage)
                summaryChip("Arrived", count: meetupManager.summary.arrived, hue: Hue.honey)
                summaryChip("On the way", count: meetupManager.summary.approaching, hue: Hue.sky)
            }
        }
        .padding(16)
        .pxCard(radius: 20, tint: Hue.sky)
    }

    private func summaryChip(_ label: String, count: Int, hue: Color) -> some View {
        VStack(spacing: 2) {
            Text("\(count)").cvText(16, .bold, color: hue, inter: true)
            Text(label).cvText(10, .semibold, color: CV.muted, inter: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(hue.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func myActionsCard(_ meetup: MeetupLocation) -> some View {
        let myStatus = me.map { meetupManager.status(for: $0) } ?? .unknown
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Your status").cvText(15, .semibold, inter: true)
                Spacer()
                MeetupStatusCapsule(status: myStatus)
            }

            Text("Reaching the meeting point marks you as arrived. Confirm when you're geared up and ready to roll.")
                .cvText(12, color: CV.muted, inter: true)

            HStack(spacing: 10) {
                if myStatus == .approaching || myStatus == .unknown {
                    Button {
                        session.markSelfArrivedAtMeetup()
                    } label: {
                        Text("I've arrived")
                            .cvText(14, .semibold, color: CV.onAccent, inter: true)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(Hue.honey, in: Capsule())
                    }
                    .buttonStyle(.plain)
                } else if myStatus == .arrived {
                    Button {
                        session.markSelfReady()
                    } label: {
                        Text("I'm ready")
                            .cvText(14, .semibold, color: CV.onAccent, inter: true)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(Hue.sage, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                if myStatus != .notAttending && myStatus != .ready {
                    Button {
                        session.markSelfNotAttending()
                    } label: {
                        Text("Can't make it")
                            .cvText(14, .semibold, color: CV.text.opacity(0.8), inter: true)
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(Color.white.opacity(0.08), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(16)
        .pxCard(radius: 20)
    }

    private var participantsCard: some View {
        let riders = ride.acceptedRiders
        return VStack(alignment: .leading, spacing: 12) {
            Text("Participants (\(riders.count))").cvText(15, .semibold, inter: true)
            ForEach(riders) { r in
                let st = meetupManager.status(for: r.id)
                let delayed = meetupManager.isDelayed(riderId: r.id, expectedDeparture: ride.departs)
                HStack(spacing: 12) {
                    AvatarChip(data: r.avatarData, name: r.name, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(r.name).cvText(14, .semibold, inter: true)
                            if r.id == me {
                                Text("YOU").cvText(9, .bold, color: Hue.sage, inter: true)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Hue.sage.opacity(0.15), in: Capsule())
                            }
                        }
                        if let arrivedAt = meetupManager.arrivalTimes[r.id], st.isAtMeetup {
                            Text("Arrived \(arrivedAt.formatted(date: .omitted, time: .shortened))")
                                .cvText(11, color: CV.muted, inter: true)
                        } else if delayed && (st == .approaching || st == .unknown) {
                            Text("Past scheduled start")
                                .cvText(11, color: Hue.rose, inter: true)
                        }
                    }
                    Spacer()
                    MeetupStatusCapsule(status: st, isDelayed: delayed)
                }
            }
        }
        .padding(16)
        .pxCard(radius: 20)
    }

    private var organiserStartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ready to ride together?").cvText(15, .semibold, inter: true)
            Text("You can start the official group ride even if some invited riders haven't arrived yet. Pack monitoring begins only when the ride starts.")
                .cvText(12, color: CV.muted, inter: true)
            Button {
                dismiss()
                onStartOfficialRide()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill").font(.system(size: 14, weight: .bold))
                    Text("Start Official Group Ride").cvText(15, .bold, color: CV.onAccent, inter: true)
                }
                .foregroundStyle(CV.onAccent)
                .frame(maxWidth: .infinity).frame(height: 50)
                .background(CV.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .pxCard(radius: 20, tint: CV.accent)
    }
}

// MARK: - Return Home sheet (Phase C — optional, independent, private)

struct ReturnHomeSheetView: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let rideId: UUID
    var rideParticipants: [Rider] = []

    private var session: ActiveRideSession { .shared }
    private var returnManager: ReturnJourneyManager { .shared }
    private var me: UUID? { app.backendUserId ?? SupabaseManager.shared.currentUserId }
    private var myJourney: ReturnJourney? { me.flatMap { returnManager.journey(for: rideId, riderId: $0) } }

    @State private var selectedKind: ReturnDestinationKind = .home
    @State private var shareLocation = false
    @State private var customQuery = ""
    @State private var searchResults: [PlaceSearchResult] = []
    @State private var isSearching = false
    @State private var selectedPlace: SavedReturnDestination?
    @State private var routeSummary: (distance: String, eta: String)?
    @State private var showSaveHomeAlert = false
    @State private var newDestName = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let journey = myJourney {
                        if journey.isConfirmedReached {
                            confirmedCard(journey)
                        } else {
                            activeJourneyCard(journey)
                        }
                    } else {
                        optInCard
                    }
                    sharedStatusesCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(CV.bg.ignoresSafeArea())
            .navigationTitle("Return Home")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .onAppear {
            if let existing = myJourney {
                shareLocation = existing.locationSharingEnabled
                loadRoute(to: existing.destination)
            } else if let home = returnManager.homeDestination {
                selectedKind = .home
                selectedPlace = home
            }
        }
    }

    private var optInCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                IconBadge(symbol: "house.fill", color: Hue.honey, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Track your ride home").cvText(17, .bold, inter: true)
                    Text("Optional & private. Pack alerts are off — take your own route.")
                        .cvText(12, color: CV.muted, inter: true)
                }
            }

            Picker("Destination", selection: $selectedKind) {
                ForEach(ReturnDestinationKind.allCases, id: \.self) { kind in
                    Text(kind.displayLabel).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            switch selectedKind {
            case .home:
                if let home = returnManager.homeDestination {
                    savedDestRow(home, selected: selectedPlace?.id == home.id) { selectedPlace = home }
                } else {
                    Text("Search below to set your Home location. It stays private on this device.")
                        .cvText(12, color: CV.muted, inter: true)
                    destinationSearchSection(saveAs: .home)
                }
            case .saved:
                let saved = returnManager.savedDestinations.filter { $0.kind != .home }
                if !saved.isEmpty {
                    ForEach(saved) { d in
                        savedDestRow(d, selected: selectedPlace?.id == d.id) { selectedPlace = d }
                    }
                }
                destinationSearchSection(saveAs: .saved)
            case .custom:
                destinationSearchSection(saveAs: .custom)
            }

            Toggle(isOn: $shareLocation) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share live location").cvText(14, .semibold, inter: true)
                    Text("Optional. Your destination stays private.")
                        .cvText(11, color: CV.muted, inter: true)
                }
            }
            .tint(Hue.sage)

            Button {
                guard let dest = selectedPlace else { return }
                Task {
                    await session.startReturnHome(
                        rideId: rideId,
                        destinationName: dest.name,
                        coordinate: dest.coordinate,
                        kind: dest.kind,
                        locationSharingEnabled: shareLocation,
                        app: app
                    )
                    loadRoute(to: dest.coordinate)
                }
            } label: {
                Text("Start Return Tracking")
                    .cvText(15, .bold, color: CV.onAccent, inter: true)
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background(selectedPlace != nil ? Hue.honey : Color.white.opacity(0.15), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selectedPlace == nil)

            Button {
                Task {
                    await session.dismissReturnHome()
                    dismiss()
                }
            } label: {
                Text("Skip return tracking")
                    .cvText(13, .semibold, color: CV.muted, inter: true)
                    .frame(maxWidth: .infinity).frame(height: 36)
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .pxCard(radius: 20, tint: Hue.honey)
    }

    private func destinationSearchSection(saveAs kind: ReturnDestinationKind) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Search destination", text: $customQuery)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 12).frame(height: 42)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .onSubmit { performSearch() }
                Button {
                    performSearch()
                } label: {
                    if isSearching {
                        ProgressView().tint(.white).frame(width: 42, height: 42)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(CV.text)
                            .frame(width: 42, height: 42)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
                .buttonStyle(.plain)
            }

            ForEach(searchResults.prefix(4)) { result in
                let candidate = SavedReturnDestination(
                    name: result.title,
                    address: result.subtitle,
                    latitude: result.coordinate.latitude,
                    longitude: result.coordinate.longitude,
                    kind: kind
                )
                Button {
                    selectedPlace = candidate
                    if kind == .home || kind == .saved {
                        returnManager.saveDestination(candidate)
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: selectedPlace?.name == result.title ? "checkmark.circle.fill" : kind.symbol)
                            .foregroundStyle(selectedPlace?.name == result.title ? Hue.sage : Hue.honey)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.title).cvText(14, .semibold, inter: true).lineLimit(1)
                            if !result.subtitle.isEmpty {
                                Text(result.subtitle).cvText(11, color: CV.muted, inter: true).lineLimit(1)
                            }
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(Color.white.opacity(selectedPlace?.name == result.title ? 0.12 : 0.05),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func savedDestRow(_ d: SavedReturnDestination, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconBadge(symbol: d.kind.symbol, color: selected ? Hue.sage : Hue.honey, size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(d.name).cvText(14, .semibold, inter: true)
                    if !d.address.isEmpty {
                        Text(d.address).cvText(11, color: CV.muted, inter: true).lineLimit(1)
                    }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Hue.sage)
                }
            }
            .padding(12)
            .background(Color.white.opacity(selected ? 0.12 : 0.06),
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func activeJourneyCard(_ journey: ReturnJourney) -> some View {
        let suggested = me.map { returnManager.arrivalSuggestions.contains($0) } ?? false
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconBadge(symbol: "house.circle.fill", color: suggested ? Hue.sage : Hue.honey, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Returning to \(journey.destinationName)").cvText(16, .bold, inter: true)
                    if let routeSummary {
                        Text("\(routeSummary.distance) · ETA \(routeSummary.eta)")
                            .cvText(12, color: CV.muted, inter: true)
                    } else {
                        Text("Individual route · separation alerts are off")
                            .cvText(12, color: CV.muted, inter: true)
                    }
                }
            }

            if suggested {
                InfoBanner(
                    icon: "location.fill",
                    color: Hue.sage,
                    text: "GPS suggests you're close to \(journey.destinationName). Please confirm below when you're safely home."
                )
            }

            Toggle(isOn: Binding(
                get: { journey.locationSharingEnabled },
                set: { enabled in Task { await session.setReturnLocationSharing(enabled) } }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share live location").cvText(14, .semibold, inter: true)
                    Text(journey.locationSharingEnabled ? "Sharing while returning home" : "Location sharing is off")
                        .cvText(11, color: CV.muted, inter: true)
                }
            }
            .tint(Hue.sage)

            HStack(spacing: 10) {
                Button {
                    let item = MKMapItem(placemark: MKPlacemark(coordinate: journey.destination))
                    item.name = journey.destinationName
                    item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                } label: {
                    Label("Navigate", systemImage: "map.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(CV.text)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(Color.white.opacity(0.1), in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    Task { _ = await session.confirmReachedHome() }
                } label: {
                    Label("I've reached home", systemImage: "checkmark.shield.fill")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(CV.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 46)
                        .background(Hue.sage, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(16)
        .pxCard(radius: 20, tint: suggested ? Hue.sage : Hue.honey)
    }

    private func confirmedCard(_ journey: ReturnJourney) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                IconBadge(symbol: "checkmark.shield.fill", color: Hue.sage, size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You reached home safely!").cvText(17, .bold, inter: true)
                    if let at = journey.reachedHomeAt {
                        Text("Confirmed at \(at.formatted(date: .omitted, time: .shortened))")
                            .cvText(12, color: CV.muted, inter: true)
                    }
                }
            }

            ShareLink(item: ReturnShareMessage.reachedHome) {
                HStack(spacing: 8) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 14, weight: .bold))
                    Text("Share arrival message").cvText(15, .bold, color: CV.onAccent, inter: true)
                }
                .foregroundStyle(CV.onAccent)
                .frame(maxWidth: .infinity).frame(height: 50)
                .background(Hue.sage, in: Capsule())
            }
            .buttonStyle(.plain)
            Text("Opens the iOS share sheet so you can send it on WhatsApp or Messages if you'd like.")
                .cvText(11, color: CV.muted, inter: true)
        }
        .padding(16)
        .pxCard(radius: 20, tint: Hue.sage)
    }

    @ViewBuilder
    private var sharedStatusesCard: some View {
        let statuses = returnManager.sharedStatuses(for: rideId)
        if !statuses.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Return status").cvText(15, .semibold, inter: true)
                ForEach(Array(statuses.keys.sorted { $0.uuidString < $1.uuidString }), id: \.self) { uid in
                    if let st = statuses[uid] {
                        let name = rideParticipants.first(where: { $0.id == uid })?.name ?? (uid == me ? app.displayName : "Rider")
                        HStack {
                            Text(uid == me ? "\(name) (you)" : name).cvText(14, .semibold, inter: true)
                            Spacer()
                            MeetupStatusCapsule(status: st)
                        }
                    }
                }
            }
            .padding(16)
            .pxCard(radius: 20)
        }
    }

    private func performSearch() {
        guard !customQuery.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        isSearching = true
        Task {
            let results = await LocationService.shared.searchPlaces(query: customQuery)
            searchResults = results
            isSearching = false
        }
    }

    private func loadRoute(to destination: CLLocationCoordinate2D) {
        guard let origin = LocationService.shared.currentLocation?.coordinate else { return }
        Task {
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: destination))
            req.transportType = .automobile
            if let route = try? await MKDirections(request: req).calculate().routes.first {
                let km = route.distance / 1000
                let mins = max(1, Int(ceil(route.expectedTravelTime / 60)))
                routeSummary = (String(format: "%.1f km", km), "\(mins) min")
            }
        }
    }
}

// MARK: - Rider status tag

enum RiderStatusTag {
    static func text(_ s: PackStatus) -> String? {
        switch s {
        case .withGroup: return nil
        case .behind(let g): return "Behind \(gap(g))"
        case .ahead(let g): return "Ahead \(gap(g))"
        case .apart(let g): return "Apart \(gap(g))"
        }
    }
    static func hue(_ s: PackStatus) -> Color {
        switch s {
        case .withGroup: return Hue.sage
        case .behind: return Hue.honey
        case .ahead: return Hue.sky
        case .apart: return Hue.rose
        }
    }
    static func gap(_ m: Double) -> String {
        m < 1000 ? "\(max(10, Int(m / 10) * 10)) m" : String(format: "%.1f km", m / 1000)
    }
}

/// "With group" / "Behind 1.2 km" / "Delayed" / "Offline" capsule for the Riders panel.
struct RiderStatusCapsule: View {
    let status: PackStatus?
    let freshness: LiveFreshness?

    var body: some View {
        let (text, hue, symbol) = content
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
            Text(text).cvText(11, .bold, color: hue, inter: true)
        }
        .foregroundStyle(hue)
        .padding(.horizontal, 8).frame(height: 22)
        .background(hue.opacity(0.14), in: Capsule())
    }

    private var content: (String, Color, String) {
        switch freshness {
        case .offline?, nil: return ("Offline", CV.dim, "wifi.slash")
        case .delayed?: return ("Delayed", Hue.honey, "clock.badge.exclamationmark")
        case .live?:
            guard let status else { return ("Live", Hue.sage, "dot.radiowaves.left.and.right") }
            switch status {
            case .withGroup: return ("With group", Hue.sage, "person.3.fill")
            case .behind(let g): return ("Behind \(RiderStatusTag.gap(g))", Hue.honey, "arrow.down")
            case .ahead(let g): return ("Ahead \(RiderStatusTag.gap(g))", Hue.sky, "arrow.up")
            case .apart(let g): return ("Apart \(RiderStatusTag.gap(g))", Hue.rose, "arrow.triangle.branch")
            }
        }
    }
}

// MARK: - Tracking status chip (on the ride map)

/// Always tells the truth about sharing: green when live, amber/red with the reason otherwise.
struct TrackingStatusChip: View {
    let status: ActiveRideSession.TrackingStatus

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: status.symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(status.hue)
                .symbolEffect(.pulse, isActive: status == .live)
            Text(status.label).cvText(12, .semibold, color: CV.text, inter: true)
        }
        .padding(.horizontal, 12).frame(height: 30)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(status.hue.opacity(0.45), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Location sharing: \(status.label)")
    }
}

// MARK: - Ride event card (stop added, rider arrived…)

struct RideEventCard: View {
    let item: RideFeedItem
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil
    var onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            IconBadge(symbol: item.symbol, color: item.hue, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).cvText(14, .semibold, inter: true).lineLimit(2)
                if !item.detail.isEmpty {
                    Text(item.detail).cvText(12, color: CV.muted, inter: true).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let actionTitle, let onAction {
                Button(action: onAction) {
                    Text(actionTitle).cvText(12, .bold, color: CV.onAccent, inter: true)
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(item.hue, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(CV.muted).frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(12)
        .pxCard(radius: 18, tint: item.hue)
        .background(Color(hex: 0x131316), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 14, y: 6)
    }
}

// MARK: - "Ride live" pill (every screen except the ride map)

struct RideLivePill: View {
    @Environment(AppState.self) private var app
    private var session: ActiveRideSession { .shared }
    private var rally: RallyCoordinator { .shared }

    var body: some View {
        let status = session.trackingStatus
        let riders = RideLiveLocationManager.shared.visibleRiders.count + 1
        let myStatus = app.backendUserId.flatMap { rally.displayStatus[$0] }
        Button {
            session.markFeedSeen()
            if app.path.last != .rideNav { app.push(.rideNav) }
        } label: {
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(status.hue.opacity(0.25)).frame(width: 30, height: 30)
                    Image(systemName: status == .live ? "location.fill" : status.symbol)
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(status.hue)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(status == .live ? "Ride live · \(riders) rider\(riders == 1 ? "" : "s")" : status.label)
                        .cvText(13, .bold, inter: true).lineLimit(1)
                    if let myStatus, let tag = RiderStatusTag.text(myStatus) {
                        Text("You're \(tag.lowercased())").cvText(11, .semibold, color: RiderStatusTag.hue(myStatus), inter: true)
                    } else if let card = session.feed.first, session.unseenCount > 0 {
                        Text(card.title).cvText(11, color: CV.muted, inter: true).lineLimit(1)
                    } else {
                        Text("Tap to open the map").cvText(11, color: CV.muted, inter: true)
                    }
                }
                Spacer(minLength: 4)
                if session.unseenCount > 0 {
                    Text("\(session.unseenCount)").cvText(11, .bold, color: CV.onAccent, inter: true)
                        .frame(minWidth: 20).frame(height: 20)
                        .background(Hue.honey, in: Capsule())
                }
                Image(systemName: "map.fill").font(.system(size: 13, weight: .semibold)).foregroundStyle(Hue.periwinkle)
            }
            .padding(.leading, 8).padding(.trailing, 14).frame(height: 50)
            .background(.ultraThinMaterial, in: Capsule())
            .background(Color(hex: 0x131316).opacity(0.7), in: Capsule())
            .overlay(Capsule().strokeBorder(status.hue.opacity(0.4), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
            .environment(\.colorScheme, .dark)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Ride in progress. Open the ride map")
    }
}

/// Small round "back to the ride" button on pushed screens during a ride. The ring shows the
/// sharing status; a badge counts ride events you haven't seen.
struct RideLiveMiniButton: View {
    @Environment(AppState.self) private var app
    private var session: ActiveRideSession { .shared }

    var body: some View {
        let status = session.trackingStatus
        Button {
            session.markFeedSeen()
            app.push(.rideNav)
        } label: {
            ZStack {
                Circle().fill(Color(hex: 0x131316))
                Circle().fill(status.hue.opacity(0.18))
                Circle().strokeBorder(status.hue.opacity(0.8), lineWidth: 2)
                Image(systemName: status == .live ? "location.fill" : status.symbol)
                    .font(.system(size: 18, weight: .bold)).foregroundStyle(status.hue)
            }
            .frame(width: 52, height: 52)
            .overlay(alignment: .topTrailing) {
                if session.unseenCount > 0 {
                    Text("\(session.unseenCount)").cvText(10, .bold, color: CV.onAccent, inter: true)
                        .frame(minWidth: 18).frame(height: 18)
                        .background(Hue.honey, in: Capsule())
                        .offset(x: 4, y: -4)
                }
            }
            .shadow(color: .black.opacity(0.5), radius: 12, y: 5)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Ride in progress, \(status.label). Back to the ride map")
    }
}

// MARK: - Hidden test-profile switch (Debug builds)

#if DEBUG
/// Developer setting (Debug builds only): how far apart riders must be before group alerts fire.
/// Tap the chip to choose. Release builds always use the road distance.
struct RallyProfileChip: View {
    private var profile: RallyCoordinator.RallyProfile { RallyCoordinator.shared.currentProfile }

    var body: some View {
        Menu {
            Section("Group alert distance (testing only)") {
                Button {
                    choose(.testing)
                } label: {
                    Label("Test · \(Int(RallyCoordinator.RallyProfile.testing.splitGap)) m — two phones nearby", systemImage: profile == .testing ? "checkmark" : "figure.walk")
                }
                Button {
                    choose(.road)
                } label: {
                    Label("Road · \(Int(RallyCoordinator.RallyProfile.road.splitGap)) m — a real ride", systemImage: profile == .road ? "checkmark" : "road.lanes")
                }
            }
            Section {
                Text("Alerts fire when riders are more than this apart for a few seconds. Applies to every phone on this ride.")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: profile == .testing ? "ruler" : "road.lanes").font(.system(size: 10, weight: .bold))
                Text(profile.label).cvText(11, .bold, color: profile == .testing ? CV.onAccent : CV.text, tracking: 0.4, inter: true)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .foregroundStyle(profile == .testing ? CV.onAccent : CV.text)
            .padding(.horizontal, 10).frame(height: 28)
            .background(profile == .testing ? AnyShapeStyle(Hue.honey) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
            .environment(\.colorScheme, .dark)
        }
        .accessibilityLabel("Group alert distance \(profile.label). Double tap to change.")
    }

    private func choose(_ p: RallyCoordinator.RallyProfile) {
        ActiveRideSession.shared.setAlertProfile(p)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
#endif
