// DiscoverView.swift — D01 landing, D02 origin picker, shared Discover chrome.
import SwiftUI
import MapKit

/// D01 · Discover landing.
struct DiscoverView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    @State private var pickingOrigin = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 28) {
                    if store.phase == .offline {
                        DiscoverStateView(symbol: "wifi.slash", title: "You're offline",
                                          message: "Discover needs a connection the first time it loads. Your saved places and routes still work.",
                                          primary: ("Open saved", { app.push(.discoverSaved) }),
                                          secondary: ("Try again", { Task { await store.load() } }))
                    } else if store.phase == .failed {
                        DiscoverStateView(symbol: "exclamationmark.circle", title: "Couldn't load Discover",
                                          message: "Something went wrong on our side. Your saved places still work.",
                                          primary: ("Try again", { Task { await store.load() } }),
                                          secondary: ("Open saved", { app.push(.discoverSaved) }))
                    } else {
                        OfflineBanner()
                        tiles
                        if store.phase != .loaded { skeleton }
                        else if store.places.isEmpty && store.routes.isEmpty { emptyCatalogue }
                        else if store.origin == nil { locationCard }
                        if !store.isOnline {
                            Text("Saving still works offline and syncs when you reconnect.").cvText(11, color: CV.dim, inter: true)
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 22)
            }
            .padding(.bottom, store.trip.isEmpty ? 120 : 190)
        }
        .scrollIndicators(.hidden)
        .background { TopoBackground(glow: false) }
        .originPicker(isPresented: $pickingOrigin)
        .tripBar(bottom: 86)
        .task { await store.loadIfNeeded(); app.retryPendingSavedSync() }
        .onChange(of: store.isOnline) { _, online in if online { app.retryPendingSavedSync() } }
    }

    /// Release builds before the Stage 5 data source is connected: say so plainly.
    private var emptyCatalogue: some View {
        DiscoverStateView(symbol: "map", title: "Places and routes are on the way",
                          message: "We're adding real places and rider routes. Meanwhile you can plan any ride from the Ride tab.",
                          primary: ("Plan a ride", { app.tab = .ride }))
    }

    // MARK: Header — minimal, on the app's contour background (no stock-looking hero photo)

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text("Discover").cvText(34, .bold, tracking: -0.8, inter: true)
                Spacer()
                HStack(spacing: 10) {
                    RoundIconButton(symbol: "map.fill", size: 40, tint: Hue.periwinkle) { app.push(.discoverMap) }.accessibilityLabel("Explore on map")
                    RoundIconButton(symbol: "bookmark.fill", size: 40, tint: Hue.honey) { app.push(.discoverSaved) }.accessibilityLabel("Saved")
                }
            }
            Text("Routes, scenic places and rider essentials around you.")
                .cvText(15, color: CV.muted, lineHeight: 20, inter: true)
                .padding(.top, 6)
                .fixedSize(horizontal: false, vertical: true)
            OriginPill(title: store.origin == nil ? "Choose where you ride from" : "From \(store.originName)") { pickingOrigin = true }
                .padding(.top, 16)
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }

    // MARK: Entry points — four dedicated experiences, nothing else competes with them

    private var tiles: some View {
        let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        let popularLine: String = {
            let n = store.popularRoutes(.near).items.count
            return store.origin == nil || store.phase != .loaded ? "Famous rides & places" : "\(n) famous rides in reach"
        }()
        let weekendLine: String = {
            let n = store.weekendRoutes(.near).items.count
            return store.origin == nil || store.phase != .loaded ? "Two-day rides & getaways" : "\(n) two-day rides nearby"
        }()
        return VStack(alignment: .leading, spacing: 0) {
            sectionTitle("Pick a direction", "Curated rides and places across India")
            LazyVGrid(columns: cols, spacing: 12) {
                PhotoEntryCard(asset: "dm_forest", title: "Popular routes & places", subtitle: popularLine, symbol: "star.fill", tint: Hue.honey) { app.push(.hub(.popular)) }
                PhotoEntryCard(asset: "dm_munnar", title: "Scenic", subtitle: "Photo-worthy stops", symbol: "camera.macro", tint: Hue.sage) { app.push(.hub(.scenic)) }
                PhotoEntryCard(asset: "dm_sonamarg", title: "Weekend trips", subtitle: weekendLine, symbol: "tent.fill", tint: Hue.teal) { app.push(.hub(.weekend)) }
                PhotoEntryCard(asset: "dm_key", title: "Adventure routes", subtitle: "High passes & off-road", symbol: "flame.fill", tint: Hue.ember) { app.push(.hub(.adventure)) }
            }
            sectionTitle("Around you", store.origin == nil ? "Choose a start to see what's close" : "Live from \(store.originName)").padding(.top, 30)
            HStack(spacing: 12) {
                EssentialsCard { app.push(.hub(.essentials)) }
                SurpriseCard { app.push(.surprise) }
            }
        }
    }

    private func sectionTitle(_ t: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(t).cvText(20, .bold, tracking: -0.3)
            Text(sub).cvText(13, color: CV.muted, inter: true)
        }
        .padding(.bottom, 14)
    }

    private var locationCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            IconBadge(symbol: "location.slash.fill", color: Hue.periwinkle, size: 40)
            Text("Pick a city to see what's near it").cvText(16, .semibold, inter: true)
            Text("We need a start to measure ride times. Routes, scenic places and Surprise me (Anywhere) still work across India.")
                .cvText(13, color: CV.muted, inter: true)
            DiscoverButton(title: "Choose a city", height: 46) { pickingOrigin = true }.padding(.top, 6)
        }
        .padding(16)
        .glassRounded(18)
    }

    private var skeleton: some View {
        // Flexible widths: fixed 140 pt tiles were wider than the screen and stretched the whole page on first open.
        HStack(spacing: 10) { ForEach(0..<2, id: \.self) { _ in Skeleton().frame(maxWidth: .infinity).frame(height: 196) } }
    }
}

/// Every Discover push destination, kept out of MainShell so Discover changes don't touch it.
struct DiscoverDestination: View {
    let route: Route
    var body: some View {
        Group {
            switch route {
            case .discoverSearch: DiscoverSearchView()
            case .discoverSaved: SavedView()
            case .discoverMap: ExploreMapView()
            case .discoverRoutes(let c): RoutesBrowseView(collection: c ?? (DiscoverStore.shared.popularRoutes.isEmpty ? .nearMe : .popular))
            case .discoverPlaces: PlacesBrowseView()
            case .placeCategory(let c): PlaceCategoryView(category: c)
            case .placeDetail(let id): PlaceDetailView(id: id)
            case .routeDetail(let id): RouteDetailView(id: id)
            case .scenic: ScenicView()
            case .explore(let s): ExploreView(scope: s)
            case .hub(let h): DiscoverHubView(hub: h)
            case .scenicCollection(let id): ScenicCollectionView(id: id)
            case .surprise: SurpriseFeedView(mode: SurpriseMode(rawValue: UserDefaults.standard.string(forKey: "discover.surpriseMode") ?? "") ?? .mixed)
            case .surpriseFeed(let m): SurpriseFeedView(mode: m)
            case .planHandoff(let t): PlanHandoffView(target: t)
            default: EmptyView()
            }
        }
        .task { await DiscoverStore.shared.loadIfNeeded() }
    }
}

// MARK: - D02 · Origin picker

struct OriginPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private var store: DiscoverStore { .shared }
    @State private var query = ""
    @State private var suggester = PlaceSuggester(pointsOfInterest: false)
    @State private var picking: String?
    @FocusState private var focused: Bool

    /// City centres of popular riding bases (for the empty state; the rider can search any place).
    private static let popular = [
        DiscoveryOrigin(name: "Bengaluru, Karnataka", coord: Coord(lat: 12.9716, lon: 77.5946)),
        DiscoveryOrigin(name: "Chennai, Tamil Nadu", coord: Coord(lat: 13.0827, lon: 80.2707)),
        DiscoveryOrigin(name: "Mumbai, Maharashtra", coord: Coord(lat: 19.0760, lon: 72.8777)),
        DiscoveryOrigin(name: "Delhi, NCT", coord: Coord(lat: 28.6139, lon: 77.2090)),
        DiscoveryOrigin(name: "Hyderabad, Telangana", coord: Coord(lat: 17.3850, lon: 78.4867)),
        DiscoveryOrigin(name: "Pune, Maharashtra", coord: Coord(lat: 18.5204, lon: 73.8567)),
        DiscoveryOrigin(name: "Kolkata, West Bengal", coord: Coord(lat: 22.5726, lon: 88.3639)),
        DiscoveryOrigin(name: "Kochi, Kerala", coord: Coord(lat: 9.9312, lon: 76.2673)),
        DiscoveryOrigin(name: "Guwahati, Assam", coord: Coord(lat: 26.1445, lon: 91.7362)),
        DiscoveryOrigin(name: "Leh, Ladakh", coord: Coord(lat: 34.1526, lon: 77.5771)),
    ]

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty { idle.transition(.opacity) }
                    else { results.transition(.opacity) }
                }
                .padding(.horizontal, 20).padding(.bottom, 30)
                .animation(.snappy(duration: 0.25), value: query.isEmpty)
                .animation(.snappy(duration: 0.2), value: suggester.suggestions)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(CV.bg)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .onChange(of: query) { _, q in suggester.update(q) }
        .sensoryFeedback(.selection, trigger: picking)
    }

    // MARK: Header: title, current choice, search

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Ride from").cvText(26, .bold, tracking: -0.5)
                    Text("Distances and ride times are measured from here").cvText(13, color: CV.muted)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(CV.text)
                        .frame(width: 34, height: 34).liquidGlass(Circle())
                }
                .buttonStyle(PressScale()).accessibilityLabel("Close")
            }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(focused ? CV.accent : CV.muted)
                TextField("", text: $query, prompt: Text("Search a city, town or area").foregroundStyle(CV.dim))
                    .foregroundStyle(CV.text).autocorrectionDisabled().textInputAutocapitalization(.words)
                    .submitLabel(.search).focused($focused)
                    .onSubmit { if let first = suggester.suggestions.first { choose(first) } }
                if suggester.searching { ProgressView().controlSize(.small) }
                if !query.isEmpty {
                    Button { withAnimation(.snappy) { query = "" } } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(CV.dim)
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .font(.system(size: 16))
            .padding(.horizontal, 14).frame(height: 48)
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(focused ? CV.accent.opacity(0.6) : CV.hairline, lineWidth: focused ? 1.5 : 1))
            .animation(.snappy(duration: 0.2), value: focused)
        }
        .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 14)
    }

    // MARK: Empty query: current location, recent, popular

    private var idle: some View {
        VStack(alignment: .leading, spacing: 0) {
            if store.locationDenied {
                InfoNote(text: "Location is off for Convoy. Pick a city below, or turn it on in Settings.",
                         symbol: "location.slash", action: ("Open Settings", { openURL(URL(string: UIApplication.openSettingsURLString)!) }), boxed: true)
            } else {
                currentLocationCard
            }
            if !store.recentOrigins.isEmpty {
                label("Recent").padding(.top, 24)
                VStack(spacing: 0) {
                    ForEach(Array(store.recentOrigins.prefix(4).enumerated()), id: \.element.name) { i, o in
                        if i > 0 { Divider().overlay(CV.hairline).padding(.leading, 52) }
                        let parts = o.name.components(separatedBy: ", ")
                        row(symbol: "clock.arrow.circlepath", tint: CV.muted, title: parts[0], subtitle: parts.dropFirst().joined(separator: ", "),
                            selected: isSelected(o), loading: false) { pick(o) }
                    }
                }
                .card()
            }
            label("Popular riding bases").padding(.top, 24)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Self.popular, id: \.name) { o in cityTile(o) }
            }
            Text("Your location is only used to measure distance. It is never shown to other riders.")
                .cvText(11, color: CV.dim).padding(.top, 20)
        }
    }

    private var currentLocationCard: some View {
        let on = store.origin?.isCurrentLocation == true
        return Button {
            picking = "current"
            Task { await store.useCurrentLocation(); if store.origin?.isCurrentLocation == true { dismiss() } else { picking = nil } }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: on ? "location.fill" : "location").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(Hue.sky.gradient, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Use my current location").cvText(16, .semibold)
                    Text(store.locating ? "Finding you…" : on ? (store.origin?.name ?? "") : "Most accurate distances")
                        .cvText(13, color: CV.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if store.locating { ProgressView().controlSize(.small) }
                else if on { selectedMark }
            }
            .padding(14).card()
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? CV.accent.opacity(0.7) : .clear, lineWidth: 1.5))
        }
        .buttonStyle(PressScale())
    }

    private func cityTile(_ o: DiscoveryOrigin) -> some View {
        let parts = o.name.components(separatedBy: ", ")
        let on = isSelected(o)
        return Button { pick(o) } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(parts[0]).cvText(15, .semibold).lineLimit(1)
                    Text(parts.dropFirst().joined(separator: ", ")).cvText(12, color: CV.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if on { selectedMark }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? CV.accent.opacity(0.14) : CV.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? CV.accent.opacity(0.7) : CV.hairline, lineWidth: on ? 1.5 : 1))
        }
        .buttonStyle(PressScale())
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: Typing: live suggestions

    @ViewBuilder private var results: some View {
        if suggester.suggestions.isEmpty {
            if !suggester.searching {
                VStack(spacing: 8) {
                    Image(systemName: "mappin.slash").font(.system(size: 26)).foregroundStyle(CV.dim)
                    Text("No places match \"\(query)\"").cvText(15, .semibold)
                    Text("Try a nearby town or check the spelling.").cvText(13, color: CV.muted)
                }
                .frame(maxWidth: .infinity).padding(.top, 48)
            }
        } else {
            VStack(spacing: 0) {
                ForEach(Array(suggester.suggestions.enumerated()), id: \.element.id) { i, s in
                    if i > 0 { Divider().overlay(CV.hairline).padding(.leading, 52) }
                    Button { choose(s) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "mappin.circle.fill").font(.system(size: 22)).foregroundStyle(Hue.rose)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.attributedTitle(base: CV.text, dim: CV.text.opacity(0.7))).font(.system(size: 16)).lineLimit(1)
                                if !s.subtitle.isEmpty { Text(s.subtitle).cvText(13, color: CV.muted).lineLimit(1) }
                            }
                            Spacer(minLength: 0)
                            if picking == s.id { ProgressView().controlSize(.small) }
                            else { Image(systemName: "arrow.up.left").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.dim) }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .card()
            Text("Suggestions from Apple Maps").cvText(11, color: CV.dim).padding(.top, 10)
        }
    }

    // MARK: Bits

    private func label(_ t: String) -> some View { Text(t.uppercased()).cvText(11, .semibold, color: CV.muted, tracking: 1.2).padding(.bottom, 10) }

    private var selectedMark: some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 20)).foregroundStyle(CV.accent)
            .transition(.scale.combined(with: .opacity))
    }

    private func row(symbol: String, tint: Color, title: String, subtitle: String, selected: Bool, loading: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).cvText(16, .medium).lineLimit(1)
                    if !subtitle.isEmpty { Text(subtitle).cvText(13, color: CV.muted).lineLimit(1) }
                }
                Spacer(minLength: 0)
                if selected { selectedMark }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func isSelected(_ o: DiscoveryOrigin) -> Bool { store.origin?.isCurrentLocation == false && store.origin?.name == o.name }

    private func choose(_ s: PlaceSuggester.Suggestion) {
        picking = s.id
        Task {
            if let r = await suggester.resolve(s) { pick(DiscoveryOrigin(name: r.name, coord: r.coord)) }
            else { picking = nil }
        }
    }

    private func pick(_ o: DiscoveryOrigin) {
        picking = o.name
        Task { await store.setOrigin(o) }
        // A beat so the checkmark lands before the sheet goes.
        Task { try? await Task.sleep(for: .milliseconds(180)); dismiss() }
    }
}

private extension View {
    func card() -> some View {
        background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
    }
}

extension View {
    func originPicker(isPresented: Binding<Bool>) -> some View {
        sheet(isPresented: isPresented) { OriginPickerSheet() }
    }

    /// Floating trip bar (D15) once places have been added to a trip.
    func tripBar(bottom: CGFloat = 20) -> some View { modifier(TripBarModifier(bottom: bottom)) }
}

private struct TripBarModifier: ViewModifier {
    @Environment(AppState.self) private var app
    let bottom: CGFloat
    @State private var showTrip = false
    private var store: DiscoverStore { .shared }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if !store.trip.isEmpty {
                    TripBar(places: store.trip, open: { showTrip = true }, plan: { app.push(.planHandoff(.trip)) })
                        .padding(.horizontal, 20).padding(.bottom, bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: store.trip.count)
            .sheet(isPresented: $showTrip) { TripSheet() }
    }
}

/// Tall photo card for one Discover collection.
private struct PhotoEntryCard: View {
    let asset: String, title: String, subtitle: String, symbol: String, tint: Color
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            LandingArt(assets: [asset], fallback: .routes)
                .frame(maxWidth: .infinity).frame(height: 236).clipped()
                .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.05), location: 0), .init(color: .black.opacity(0.15), location: 0.45),
                                                .init(color: .black.opacity(0.88), location: 1)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .topLeading) {
                    CardBadge(symbols: [(symbol, tint)]).padding(14)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).cvText(19, .bold, tracking: -0.3).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        Text(subtitle).cvText(12, .medium, color: .white.opacity(0.82), inter: true).lineLimit(2)
                    }
                    .multilineTextAlignment(.leading).padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("\(title), \(subtitle)")
    }
}

/// Nearby essentials: a live map of the rider's start with the nearest fuel, food, repair and hospital pinned on it.
private struct EssentialsCard: View {
    var action: () -> Void
    @State private var model = EssentialsModel()
    private var store: DiscoverStore { .shared }
    private let groups: [EssentialGroup] = [.fuel, .food, .repair, .health]
    var body: some View {
        let pins = groups.compactMap { g in model.items(g).first.map { (g, $0) } }
        Button(action: action) {
            LandingArt(assets: ["dm_kolli"], fallback: .routes)
                .frame(maxWidth: .infinity).frame(height: 236).clipped()
                .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .black.opacity(0.15), location: 0.35),
                                                .init(color: .black.opacity(0.92), location: 1)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .topLeading) {
                    CardBadge(symbols: groups.map { ($0.symbol, $0.tint) }).padding(14)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Nearby essentials").cvText(19, .bold, tracking: -0.3).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 5) {
                            Text(line(pins.first { $0.0 == .fuel }?.1.distanceKm)).cvText(12, .medium, color: .white.opacity(0.82), inter: true).lineLimit(2)
                        }
                    }
                    .multilineTextAlignment(.leading).padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressScale())
        .task(id: store.origin?.coord) { await model.load(around: store.origin?.coord, groups: groups, perCategory: 1, minimum: 4) }
        .accessibilityLabel("Nearby essentials")
    }
    private func line(_ fuelKm: Double?) -> String {
        switch model.state {
        case .noStart: return "Fuel, food, repair, hospitals"
        case .unavailable: return "Not available right now"
        case .loading, .idle: return "Finding what's close…"
        case .loaded:
            guard let km = fuelKm else { return "Fuel, food, repair, hospitals" }
            return "Fuel " + (km < 1 ? "\(Int(km * 1000)) m" : String(format: "%.1f km", km)) + " away"
        }
    }
}

/// Muted map snapshot around the start, with one coloured pin per service kind at its real position.
private struct ServicesMapArt: View {
    let center: Coord?
    let pins: [(EssentialGroup, Coord)]
    @State private var snap: MKMapSnapshotter.Snapshot?
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Hue.ember.opacity(0.25), CV.surface], startPoint: .top, endPoint: .bottom)
                if let snap {
                    Image(uiImage: snap.image).resizable().frame(width: geo.size.width, height: geo.size.height)
                    ForEach(pins, id: \.0) { g, c in
                        let p = snap.point(for: c.cl)
                        Image(systemName: g.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(g.tint, in: Circle()).overlay(Circle().strokeBorder(.white, lineWidth: 2))
                            .shadow(color: .black.opacity(0.5), radius: 4, y: 2)
                            .position(x: min(max(p.x, 18), geo.size.width - 18), y: min(max(p.y, 18), geo.size.height - 18))
                    }
                    if let center {
                        let p = snap.point(for: center.cl)
                        Circle().fill(Hue.sky).frame(width: 14, height: 14).overlay(Circle().strokeBorder(.white, lineWidth: 3))
                            .shadow(color: Hue.sky.opacity(0.8), radius: 8).position(p)
                    }
                }
            }
            .task(id: key(geo.size)) { await render(geo.size) }
        }
    }
    private func key(_ s: CGSize) -> String { "\(center?.lat ?? 0)|\(pins.count)|\(Int(s.width))" }
    private func render(_ size: CGSize) async {
        guard let center, size.width > 1 else { return }
        let pts = [center] + pins.map(\.1)
        let lats = pts.map(\.lat), lons = pts.map(\.lon)
        let span = max(0.012, max(lats.max()! - lats.min()!, lons.max()! - lons.min()!) * 2.3)
        let o = MKMapSnapshotter.Options()
        o.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (lats.max()! + lats.min()!) / 2 - span * 0.22, longitude: (lons.max()! + lons.min()!) / 2),
                                      span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span))
        o.size = size; o.scale = 2
        o.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        let c = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted); c.pointOfInterestFilter = .excludingAll
        o.preferredConfiguration = c
        snap = try? await MKMapSnapshotter(options: o).start()
    }
}

/// Surprise me: a photo card that matches the collection cards.
private struct SurpriseCard: View {
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            LandingArt(assets: ["dm_pangong"], fallback: .surprise)
                .frame(maxWidth: .infinity).frame(height: 236).clipped()
                .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.1), location: 0), .init(color: .black.opacity(0.2), location: 0.45),
                                                .init(color: .black.opacity(0.9), location: 1)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .topLeading) {
                    CardBadge(symbols: [("dice.fill", Hue.honey)]).padding(14)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Surprise me").cvText(19, .bold, tracking: -0.3)
                        Text("Somewhere you haven't been").cvText(12, .medium, color: .white.opacity(0.82), inter: true).lineLimit(2)
                    }
                    .multilineTextAlignment(.leading).padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.white.opacity(0.08)))
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("Surprise me, somewhere you haven't been")
    }
}

/// The one badge style on every Discover landing card: tinted icons on a frosted capsule.
private struct CardBadge: View {
    let symbols: [(String, Color)]
    var body: some View {
        HStack(spacing: 9) {
            ForEach(symbols, id: \.0) { s, c in
                Image(systemName: s).font(.system(size: 13, weight: .bold)).foregroundStyle(c)
            }
        }
        .padding(.horizontal, symbols.count > 1 ? 11 : 0)
        .frame(minWidth: 32, minHeight: 32)
        .background(.ultraThinMaterial, in: Capsule())
        .environment(\.colorScheme, .dark)
        .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
    }
}
