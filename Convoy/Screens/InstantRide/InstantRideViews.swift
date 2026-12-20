// InstantRideViews.swift — one tap from the tab bar to riding.
//
// Flow: red arrow beside the tab bar → 3 s countdown (cancel, or pick a destination first) → free ride.
// A free ride has no destination: GPS, recording, SOS and the ride summary all run through the same
// ActiveRideSession / RideRecorder as planned rides. It stays on this phone (never posted), so nothing
// is shared with anyone. At any point the rider can pick a place and switch to turn-by-turn navigation
// (the existing RideNavView), and ending the ride opens the usual summary.
import SwiftUI
import MapKit

// MARK: - Model helpers

extension Ride {
    /// A ride with no destination: shown on the free-ride screen instead of turn-by-turn navigation.
    var isFreeRide: Bool { plan.endCoord == nil && plan.to.trimmingCharacters(in: .whitespaces).isEmpty }
}

extension AppState {
    /// Starts a solo ride right now. With a destination it opens turn-by-turn navigation, without one the free ride.
    func startInstantRide(to destination: MKMapItem? = nil) async {
        let here = LocationService.shared.currentLocation
        var startName = ""
        if let here { startName = await LocationService.shared.reverseGeocode(coordinate: here.coordinate) }
        let me = backendUserId ?? UUID()
        var plan = PlanDraft(name: "", from: startName, starts: .now)
        plan.startCoord = here.map { Coord($0.coordinate) }
        let title: String
        if let destination {
            let name = destination.name ?? "Destination"
            plan.to = [name, destination.placemark.locality].compactMap { $0 }.joined(separator: ", ")
            plan.endCoord = Coord(destination.placemark.coordinate)
            plan.routeSet = true
            title = "Ride to \(name)"
        } else {
            title = "Instant ride"
        }
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        let t = DateFormatter()
        t.dateFormat = "h:mm a"
        let ride = Ride(title: title, place: destination?.name ?? "", subtitle: "Solo ride",
                        tag: "Ongoing", departs: .now,
                        riders: [Rider(id: me, name: displayName, avatarData: avatarImageData, status: .accepted, role: "organiser")],
                        plan: plan, distance: "—", duration: "—",
                        displayDate: f.string(from: .now), displayTime: t.string(from: .now),
                        organiserId: me, listMeta: "Solo ride")
        rides.append(ride)
        StorageService.shared.saveRide(ride)
        // Local-only ride: never announce it to the server (there is no one to tell).
        StorageService.shared.markRideStartAnnounced(id: ride.id)
        startRide(id: ride.id)
        // Open the ride screen once the session is running, so the countdown can't show (or fire) again.
        for _ in 0..<40 where !ActiveRideSession.shared.isActive { try? await Task.sleep(for: .milliseconds(50)) }
        if path.last == .instantRide { path.removeLast() }
        push(.rideNav)
    }

    /// Mid free ride: navigate to a place from here, then show turn-by-turn navigation.
    func navigateActiveRide(to item: MKMapItem) {
        guard let id = activeRideID, let idx = rides.firstIndex(where: { $0.id == id }) else { return }
        let name = item.name ?? "Destination"
        rides[idx].plan.to = [name, item.placemark.locality].compactMap { $0 }.joined(separator: ", ")
        rides[idx].plan.endCoord = Coord(item.placemark.coordinate)
        rides[idx].plan.startCoord = LocationService.shared.currentLocation.map { Coord($0.coordinate) }
        rides[idx].plan.routeSet = true
        rides[idx].place = name
        rides[idx].title = "Ride to \(name)"
        StorageService.shared.saveRide(rides[idx])
        // Re-open the ride screen so it is rebuilt as navigation.
        if path.last == .rideNav { path.removeLast() }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            push(.rideNav)
        }
    }
}

// MARK: - Tab bar button

/// The red arrow beside the tab bar. Starts a ride, or opens the one in progress.
struct InstantRideButton: View {
    @Environment(AppState.self) private var app
    var compact: Bool
    @State private var shown = false
    @State private var taps = 0

    private var riding: Bool { ActiveRideSession.shared.isActive || app.activeRideID != nil }

    var body: some View {
        Button {
            taps += 1
            if riding { ActiveRideSession.shared.markFeedSeen(); app.push(.rideNav) } else { app.push(.instantRide) }
        } label: {
            Image(systemName: riding ? "location.fill" : "location.north.fill")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(CV.route, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
                .shadow(color: CV.route.opacity(0.35), radius: 10, y: 4)
                .contentShape(Circle())
        }
        .buttonStyle(PressScale())
        .scaleEffect(shown ? (compact ? 0.82 : 1) : 0.3)
        .opacity(shown ? 1 : 0)
        .offset(y: compact ? 4 : 0)
        .symbolEffect(.bounce, value: taps)
        .sensoryFeedback(.impact(weight: .medium), trigger: taps)
        .animation(.spring(response: 0.42, dampingFraction: 0.72), value: compact)
        .accessibilityLabel(riding ? "Open ride in progress" : "Start instant ride")
        .onAppear { withAnimation(.spring(response: 0.5, dampingFraction: 0.65).delay(0.15)) { shown = true } }
    }
}

// MARK: - Screen

/// Countdown before an instant ride, then the free-ride dashboard while it runs.
struct InstantRideView: View {
    @Environment(AppState.self) private var app
    @State private var camera: MapCameraPosition = InstantRideView.followMe
    @State private var count = 3
    @State private var starting = false
    @State private var picking = false
    @State private var placeName = ""

    private var session: ActiveRideSession { .shared }
    private var location: LocationService { .shared }
    private var locationOff: Bool { [.denied, .restricted].contains(location.authorizationStatus) }

    /// Follow the rider, zoomed to street level (falls back to the last known fix, never the whole country).
    static var followMe: MapCameraPosition {
        let fallback: MapCameraPosition = LocationService.shared.currentLocation.map {
            .camera(MapCamera(centerCoordinate: $0.coordinate, distance: 1800))
        } ?? .automatic
        return .userLocation(followsHeading: false, fallback: fallback)
    }
    private var live: Bool { session.isActive && (app.activeRide?.isFreeRide ?? false) }

    var body: some View {
        ZStack {
            if live {
                FreeRideDashboard()
            } else {
                map.ignoresSafeArea()
                countdown
            }
        }
        .preferredColorScheme(.dark)
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $picking) {
            InstantDestinationSheet { item in
                picking = false
                if live { app.navigateActiveRide(to: item) } else { begin(item) }
            }
            .presentationDetents([.large])
        }
        .onAppear {
            session.isNavVisible = true
            if location.authorizationStatus == .notDetermined { location.requestPermission() }
        }
        .onDisappear { session.isNavVisible = false }
        .task(id: live) {
            guard !live else { return }
            if let loc = location.currentLocation {
                placeName = await location.reverseGeocode(coordinate: loc.coordinate)
            }
            // Countdown; picking a destination pauses it.
            while count > 0 && !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                if picking || starting { continue }
                withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { count -= 1 }
            }
            if !Task.isCancelled, !starting, !picking { begin(nil) }
        }
    }

    private func begin(_ item: MKMapItem?) {
        // Never start a second ride on top of one that is running or starting.
        guard !starting, !ActiveRideSession.shared.isActive, app.activeRideID == nil else { return }
        starting = true
        Task { await app.startInstantRide(to: item) }
    }

    // MARK: Map

    private var map: some View {
        Map(position: $camera) { UserAnnotation() }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { }
        .overlay { Color.black.opacity(0.55).allowsHitTesting(false) }
    }

    // MARK: Countdown

    private var countdown: some View {
        VStack(spacing: 0) {
            HStack {
                Button { app.pop() } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).foregroundStyle(CV.text)
                        .frame(width: 44, height: 44).liquidGlass(Circle())
                }
                .accessibilityLabel("Cancel")
                Spacer()
            }
            .padding(.horizontal, 20).padding(.top, 8)

            Spacer()

            Text("INSTANT RIDE").cvText(12, .bold, color: CV.red, tracking: 1.6, inter: true)
            Text(starting ? "Go" : "\(count)")
                .font(.system(size: 120, weight: .heavy, design: .rounded))
                .foregroundStyle(CV.text)
                .contentTransition(.numericText(countsDown: true))
                .monospacedDigit()
                .padding(.top, 4)
            Text(starting ? "Starting your ride…" : "Free ride · no destination needed")
                .cvText(16, .medium, color: CV.muted, inter: true)
            if !placeName.isEmpty {
                Label(placeName, systemImage: "location.fill")
                    .cvText(13, .medium, color: CV.dim, inter: true)
                    .lineLimit(1)
                    .padding(.top, 10).padding(.horizontal, 40)
            }

            Spacer()

            VStack(spacing: 12) {
                if locationOff { locationWarning }
                featureRow
                Button { begin(nil) } label: {
                    Text("Start now").cvText(17, .bold, color: CV.onAccent, inter: true)
                        .frame(maxWidth: .infinity).frame(height: 56)
                        .background(CV.accent, in: Capsule())
                }
                .buttonStyle(PressScale())
                Button { picking = true } label: {
                    Label("Pick a destination instead", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .cvText(16, .semibold, inter: true)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(CV.fill, in: Capsule())
                }
                .buttonStyle(PressScale())
            }
            .disabled(starting)
            .padding(.horizontal, 20).padding(.bottom, 24)
        }
    }

    private var locationWarning: some View {
        HStack(spacing: 12) {
            Image(systemName: "location.slash.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(CV.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("Location is off").cvText(15, .semibold, inter: true)
                Text("Turn it on so Convoy can record your ride.").cvText(12, color: CV.muted, inter: true)
            }
            Spacer()
            Button("Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .cvText(14, .bold, color: CV.onAccent, inter: true)
            .padding(.horizontal, 14).frame(height: 34)
            .background(CV.accent, in: Capsule())
        }
        .padding(14)
        .background(CV.surface.opacity(0.9), in: RoundedRectangle(cornerRadius: CV.Radius.card, style: .continuous))
    }

    private var featureRow: some View {
        HStack(spacing: 0) {
            feature("record.circle", "Records route")
            feature("speedometer", "Live speed")
            feature("sos", "SOS ready")
        }
        .padding(.vertical, 14)
        .background(CV.surface.opacity(0.85), in: RoundedRectangle(cornerRadius: CV.Radius.card, style: .continuous))
    }

    private func feature(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(CV.text)
            Text(title).cvText(12, .medium, color: CV.muted, inter: true)
        }
        .frame(maxWidth: .infinity)
    }

}

// MARK: - Destination picker

/// Search any place, or tap a category to find the nearest ones.
struct InstantDestinationSheet: View {
    /// A category to search straight away (e.g. "Fuel").
    var initialCategory: String? = nil
    var onPick: (MKMapItem) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [MKMapItem] = []
    @State private var loading = false
    @State private var category: String?

    private let categories: [(String, String, String)] = [
        ("Fuel", "fuelpump.fill", "petrol pump"), ("Food", "fork.knife", "restaurant"),
        ("Café", "cup.and.saucer.fill", "cafe"), ("Viewpoint", "mountain.2.fill", "viewpoint"),
        ("Hospital", "cross.case.fill", "hospital"), ("Mechanic", "wrench.and.screwdriver.fill", "bike repair"),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(categories, id: \.0) { c in
                                Button { category = c.0; query = ""; Task { await search(c.2) } } label: {
                                    Label(c.0, systemImage: c.1)
                                        .cvText(14, .semibold, color: category == c.0 ? CV.onAccent : CV.text, inter: true)
                                        .padding(.horizontal, 14).frame(height: 38)
                                        .background(category == c.0 ? CV.accent : CV.fill, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .scrollIndicators(.hidden)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                }

                Section {
                    if loading {
                        HStack { Spacer(); ProgressView(); Spacer() }.listRowBackground(Color.clear)
                    } else if results.isEmpty {
                        Text(query.isEmpty && category == nil ? "Search a place or pick a category." : "No places found nearby.")
                            .cvText(14, color: CV.muted, inter: true)
                            .listRowBackground(Color.clear)
                    }
                    ForEach(results, id: \.self) { item in
                        Button { onPick(item) } label: { row(item) }
                            .listRowBackground(CV.surface)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(CV.bg2.ignoresSafeArea())
            .navigationTitle("Where to?")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search places")
            .onSubmit(of: .search) { category = nil; Task { await search(query) } }
            .task(id: query) {
                guard query.count >= 3 else { return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                category = nil
                await search(query)
            }
            .task {
                if let c = initialCategory, let match = categories.first(where: { $0.0 == c }), category == nil {
                    category = c
                    await search(match.2)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ item: MKMapItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.circle.fill").font(.system(size: 26)).foregroundStyle(CV.route)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name ?? "Place").cvText(15, .semibold, inter: true).lineLimit(1)
                Text([item.placemark.subLocality, item.placemark.locality].compactMap { $0 }.joined(separator: ", "))
                    .cvText(12, color: CV.muted, inter: true).lineLimit(1)
            }
            Spacer()
            if let d = distanceKm(item) {
                Text(d < 10 ? String(format: "%.1f km", d) : "\(Int(d)) km").cvText(13, .semibold, color: CV.muted, inter: true)
            }
        }
        .padding(.vertical, 4)
    }

    private func distanceKm(_ item: MKMapItem) -> Double? {
        guard let here = LocationService.shared.currentLocation, let loc = item.placemark.location else { return nil }
        return here.distance(from: loc) / 1000
    }

    private func search(_ text: String) async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { results = []; return }
        loading = true
        defer { loading = false }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = q
        if let here = LocationService.shared.currentLocation {
            req.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 25_000, longitudinalMeters: 25_000)
        }
        let items = (try? await MKLocalSearch(request: req).start().mapItems) ?? []
        results = Array(items.sorted { (distanceKm($0) ?? .infinity) < (distanceKm($1) ?? .infinity) }.prefix(20))
    }
}
