// PlanSavedMapViews.swift — D14 hand-off to the existing planner, D15b trip, D16 Saved, D18 Explore on map.
import SwiftUI
import MapKit

// MARK: - D14 · Plan this ride → existing planner

struct PlanHandoffView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    let target: PlanTarget

    private enum Start: Hashable { case origin, routeStart, custom }
    @State private var start: Start?
    @State private var custom: DiscoveryOrigin?
    @State private var excluded: Set<String> = []
    @State private var searching = false

    private var route: DiscoverRoute? { if case .route(let id) = target { store.route(id) ?? app.savedRoutes.first { $0.id == id } } else { nil } }
    private var place: DiscoverPlace? { if case .place(let id) = target { store.place(id) ?? app.savedPlaces.first { $0.id == id } } else { nil } }

    /// Ordered stops and the destination for this target.
    private var legs: (stops: [RouteStop], end: RouteStop)? {
        if let r = route { return (r.stops, r.end) }
        if let p = place { return ([], RouteStop(name: "\(p.name), \(p.region.components(separatedBy: ",")[0])", category: p.category, coord: p.coord)) }
        guard let last = store.trip.last else { return nil }
        return (store.trip.dropLast().map { RouteStop(name: $0.name, category: $0.category, coord: $0.coord) },
                RouteStop(name: last.name, category: last.category, coord: last.coord))
    }

    var body: some View {
        DiscoverScroll(bottomInset: 120) {
            DiscoverHeader(title: "Plan this ride").padding(.top, 8)
            Text("We'll open your ride planner with this filled in. You can change anything there.")
                .cvText(15, color: CV.muted, lineHeight: 21, inter: true).padding(.top, 8)
            if let legs {
                summary.padding(.top, 18)
                Eyebrow(text: "Start from").padding(.top, 22).padding(.bottom, 8)
                VStack(spacing: 0) {
                    if let o = store.origin {
                        startRow(.origin, symbol: "location", title: o.name.components(separatedBy: ",")[0], subtitle: "Your Discover start")
                    }
                    if let r = route {
                        startRow(.routeStart, symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "Route start", subtitle: r.start.name)
                    }
                    if let custom {
                        startRow(.custom, symbol: "mappin.and.ellipse", title: custom.name.components(separatedBy: ",")[0], subtitle: "Picked for this ride")
                    }
                    ListRow(symbol: "plus", title: "Pick another place", subtitle: "Search any city or address") { searching = true }
                }
                .padding(.horizontal, 14).background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                Eyebrow(text: legs.stops.isEmpty ? "Destination" : "Stops carried over · in order").padding(.top, 22).padding(.bottom, 8)
                VStack(spacing: 0) {
                    ForEach(Array(legs.stops.enumerated()), id: \.offset) { i, s in
                        let on = !excluded.contains(s.name)
                        ListRow(symbol: on ? "checkmark" : "minus", title: s.name,
                                subtitle: "Stop \(i + 1)" + (s.km.map { " · \(Int($0)) km" } ?? "")) {
                            if on { excluded.insert(s.name) } else { excluded.remove(s.name) }
                        } trailing: {
                            Image(systemName: on ? "checkmark" : "circle").font(.system(size: 13, weight: .bold))
                                .foregroundStyle(on ? CV.accent : CV.dim)
                        }
                        .opacity(on ? 1 : 0.5)
                        .accessibilityValue(on ? "Included" : "Left out")
                    }
                    ListRow(symbol: "mappin.circle", title: legs.end.name,
                            subtitle: "Destination" + (route?.estimate.map { " · \($0.distanceText)" } ?? ""))
                }
                .padding(.horizontal, 14).background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                InfoNote(text: legs.stops.isEmpty
                         ? "Add stops in the planner — nothing is shared until you invite riders."
                         : "Untick a stop to leave it out. Reorder or add stops in the planner — nothing is shared until you invite riders.")
                    .padding(.top, 12)
            } else {
                DiscoverStateView(symbol: "map", title: "Nothing to plan yet", message: "Add places to a trip, or open a route or place first.")
            }
        }
        .overlay(alignment: .bottom) {
            if legs != nil {
                PlanRideButton(title: "Continue to planner") { continueToPlanner() }
                    .disabled(startChoice == nil).opacity(startChoice == nil ? 0.5 : 1)
                    .padding(.horizontal, 20).padding(.bottom, 12)
                    .background(LinearGradient(colors: [CV.bg.opacity(0), CV.bg], startPoint: .top, endPoint: .center).ignoresSafeArea())
            }
        }
        .sheet(isPresented: $searching) {
            PlaceSearchSheet(title: "Start from") { o in custom = o; start = .custom }
        }
        .onAppear { if start == nil { start = store.origin != nil ? .origin : route != nil ? .routeStart : nil } }
    }

    private var startChoice: (name: String, coord: Coord?)? {
        switch start {
        case .origin?: store.origin.map { ($0.name, $0.coord) }
        case .routeStart?: route.map { ($0.start.name, $0.start.coord) }
        case .custom?: custom.map { ($0.name, $0.coord) }
        case nil: nil
        }
    }

    @ViewBuilder private var summary: some View {
        if let r = route {
            RouteRow(title: r.title, subtitle: r.fromTo, detail: r.rowLine, photo: r.photos.first, coord: r.end.coord) { app.pop() }
        } else if let p = place {
            RouteRow(title: p.name, subtitle: p.region, detail: store.rideLine(p), photo: p.photos.first, coord: p.coord) { app.pop() }
        } else {
            RouteRow(title: "Your trip", subtitle: store.trip.map(\.name).joined(separator: " → "),
                     detail: "\(store.trip.count) \(store.trip.count == 1 ? "place" : "places")",
                     photo: store.trip.first?.photos.first, coord: store.trip.first?.coord) { app.pop() }
        }
    }

    private func startRow(_ s: Start, symbol: String, title: String, subtitle: String) -> some View {
        ListRow(symbol: symbol, title: title, subtitle: subtitle) { start = s } trailing: {
            if start == s { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(CV.accent) }
        }
    }

    private func continueToPlanner() {
        guard let legs, let s = startChoice else { return }
        let name = route?.title ?? place.map { "Ride to \($0.name)" } ?? store.tripSeed()?.name ?? "Discover ride"
        let seed = PlanSeed(name: name, start: s.name, startCoord: s.coord,
                            destination: legs.end.name, destinationCoord: legs.end.coord,
                            stops: legs.stops.filter { !excluded.contains($0.name) }.map { .init(name: $0.name, coord: $0.coord) },
                            discoverRoute: route?.id)
        app.startPlan(seed)
        app.push(.planDetails)
    }
}

/// City / address search used for a one-off start (Apple Maps search, no account needed).
struct PlaceSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var onPick: (DiscoveryOrigin) -> Void
    @State private var query = ""
    @State private var results: [PlaceSearchResult] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).cvText(24, .bold, inter: true)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(CV.muted)
                TextField("", text: $query, prompt: Text("Search any city or address").foregroundStyle(CV.dim))
                    .foregroundStyle(CV.text).autocorrectionDisabled()
            }
            .font(.system(size: 15)).padding(.horizontal, 14).frame(height: 44).glassRounded(14)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(results) { r in
                        ListRow(symbol: "mappin.and.ellipse", title: r.title, subtitle: r.subtitle) {
                            onPick(DiscoveryOrigin(name: r.subtitle.isEmpty ? r.title : "\(r.title), \(r.subtitle)",
                                                   coord: Coord(lat: r.coordinate.latitude, lon: r.coordinate.longitude)))
                            dismiss()
                        }
                    }
                }
            }
        }
        .padding(20)
        .background(CV.bg)
        .presentationDragIndicator(.visible)
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(250))
            results = await LocationService.shared.searchPlaces(query: query)
        }
    }
}

// MARK: - D15b · Your trip

struct TripSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    private var store: DiscoverStore { .shared }

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Your trip").cvText(24, .bold, inter: true)
                Spacer()
                Button("Clear") { store.trip.removeAll(); dismiss() }.cvText(14, .medium, color: CV.muted, inter: true)
            }
            .padding(.horizontal, 20).padding(.top, 24)
            Text("Drag to reorder. Start comes from Discover; change it in the planner.").cvText(13, color: CV.muted, inter: true)
                .padding(.horizontal, 20).padding(.top, 4)
            List {
                HStack(spacing: 12) {
                    Text("S").cvText(12, .bold, color: CV.onAccent, inter: true).frame(width: 24, height: 24).background(CV.accent, in: Circle())
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.origin.map { $0.name.components(separatedBy: ",")[0] } ?? "Choose in the planner").cvText(15, .semibold, inter: true)
                        Text("Start").cvText(12, color: CV.muted, inter: true)
                    }
                }
                .listRowBackground(CV.surface)
                .moveDisabled(true)
                ForEach(Array(store.trip.enumerated()), id: \.element.id) { i, p in
                    HStack(spacing: 12) {
                        Text("\(i + 1)").cvText(12, .bold, inter: true).frame(width: 24, height: 24).background(CV.accent, in: Circle())
                        DiscoverImage(photo: p.photos.first, coord: p.coord).frame(width: 40, height: 40)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(p.name).cvText(15, .semibold, inter: true).lineLimit(1)
                            Text("\(p.region.components(separatedBy: ",")[0]) · \(p.category.label)").cvText(12, color: CV.muted, inter: true).lineLimit(1)
                        }
                        Spacer()
                        Button { withAnimation { store.trip.removeAll { $0.id == p.id } } } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(CV.muted)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(p.name)")
                    }
                    .listRowBackground(CV.surface)
                }
                .onMove { store.trip.move(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .environment(\.editMode, .constant(.active))
            VStack(alignment: .leading, spacing: 10) {
                Button { dismiss(); app.push(.discoverPlaces) } label: {
                    Label("Add another stop from Discover", systemImage: "plus").cvText(14, .medium, inter: true)
                }
                .buttonStyle(.plain)
                DiscoverButton(title: "Plan ride with \(store.trip.count) \(store.trip.count == 1 ? "stop" : "stops")") {
                    dismiss(); app.push(.planHandoff(.trip))
                }
                .disabled(store.trip.isEmpty)
                DiscoverButton(title: "Keep for later", style: .secondary) { dismiss() }
                Text("Your trip stays on this phone until you plan it or clear it.").cvText(11, color: CV.dim, inter: true)
            }
            .padding(.horizontal, 20).padding(.bottom, 12)
        }
        .background(CV.bg)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - D16 · Saved

struct SavedView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    @State private var scope = "Places"

    var body: some View {
        DiscoverScroll {
            DiscoverHeader(title: "Saved", subtitle: "Places and routes you want to ride").padding(.top, 8)
            ChipBar(items: ["Places", "Routes"], selection: $scope) { $0 }.padding(.top, 16)
            if scope == "Places" {
                if app.savedPlaces.isEmpty { empty } else {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(app.savedPlaces) { p in
                            PlaceCard(place: p, rideLine: store.rideLine(p), width: nil, height: 230, saved: true,
                                      onSave: { withAnimation { app.toggleSaved(p) } }) { app.push(.placeDetail(p.id)) }
                        }
                    }
                    .padding(.top, 16)
                }
            } else {
                if app.savedRoutes.isEmpty { empty } else {
                    VStack(spacing: 10) {
                        ForEach(app.savedRoutes) { r in
                            RouteCard(route: r, width: nil, photoHeight: 130, saved: true,
                                      onSave: { withAnimation { app.toggleSaved(r) } }) { app.push(.routeDetail(r.id)) }
                        }
                    }
                    .padding(.top, 16)
                }
            }
            if !(app.savedPlaces.isEmpty && app.savedRoutes.isEmpty) {
                Text(app.backendUserId == nil ? "Saved on this phone." : "Saved on this phone and synced to your Convoy account.")
                    .cvText(12, color: CV.dim, inter: true).padding(.top, 20)
            }
        }
    }

    private var empty: some View {
        DiscoverStateView(symbol: "bookmark", title: "Nothing saved yet",
                          message: "Tap the bookmark on any place or route — or swipe through Surprise me.",
                          primary: ("Try Surprise me", { app.push(.surprise) }))
            .padding(.top, 60)
    }
}

// MARK: - D18 · Explore on map

/// Explore on map: a calm map that shows only the best few places (or routes) in view, spaced so pins
/// never pile up. Moving the map refreshes the picks; a strip at the bottom lists them.
struct ExploreMapView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }

    enum Mode: String, CaseIterable { case places = "Places", routes = "Routes" }
    @State private var mode: Mode = .places
    @State private var text = ""
    @State private var position: MapCameraPosition = .automatic
    @State private var region: MKCoordinateRegion?
    @State private var picks: [DiscoverPlace] = []
    @State private var routePicks: [DiscoverRoute] = []
    @State private var selected: String?
    @FocusState private var searching: Bool
    @State private var searchOpen = false
    @State private var barWidth: CGFloat = 360
    @Namespace private var modeNS

    var body: some View {
        Map(position: $position) {
            if mode == .routes {
                ForEach(routePicks) { r in
                    let on = selected == r.id
                    MapPolyline(coordinates: r.geometry.map(\.cl))
                        .stroke(on ? CV.route : CV.route.opacity(selected == nil ? 0.75 : 0.3), lineWidth: on ? 5 : 3)
                    Annotation("", coordinate: r.start.coord.cl) {
                        RouteStartPin(on: on).onTapGesture { select(r.id) }
                    }
                }
            } else {
                ForEach(picks) { p in
                    Annotation("", coordinate: p.coord.cl, anchor: .center) {
                        PlacePin(place: p, on: selected == p.id).onTapGesture { select(p.id) }
                    }
                }
            }
            if let o = store.origin {
                Annotation("", coordinate: o.coord.cl) {
                    Circle().fill(Hue.sky).frame(width: 14, height: 14)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 3)).shadow(color: .black.opacity(0.4), radius: 3)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .preferredColorScheme(.dark)
        .onMapCameraChange(frequency: .onEnd) { ctx in region = ctx.region; refresh() }
        .ignoresSafeArea()
        .safeAreaInset(edge: .top) { topBar }
        .safeAreaInset(edge: .bottom) { bottom }
        .toolbar(.hidden, for: .navigationBar)
        .ignoresSafeArea(.keyboard)
        .onAppear(perform: start)
        .task { await store.loadIfNeeded(); refresh() }
        .onChange(of: store.places.count) { refresh() }
        .onChange(of: mode) { selected = nil; refresh() }
        .onChange(of: text) { refresh() }
    }

    // MARK: Top

    /// Back · Places/Routes, with a round glass search bubble on the right. Tapping the bubble stretches it
    /// leftwards into a full search bar with a springy overshoot; the mode switch slips underneath.
    private var topBar: some View {
        VStack(spacing: 10) {
            ZStack(alignment: .trailing) {
                HStack(spacing: 10) {
                    CircleBackButton { app.pop() }
                    Spacer(minLength: 0)
                    if !searchOpen {
                        modeSwitch
                            .transition(.opacity)
                        Spacer(minLength: 0)
                    }
                    Color.clear.frame(width: 44, height: 44)
                }
                searchBubble(fullWidth: barWidth - 54)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            if searchOpen {
                modeSwitch
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }
        }
        .padding(.horizontal, 16).padding(.top, 4)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width - 32 }) { barWidth = $0 }
    }

    private func searchBubble(fullWidth: CGFloat) -> some View {
        HStack(spacing: 8) {
            Button(action: { if !searchOpen { openSearch() } }) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(searchOpen ? CV.muted : CV.text)
                    .frame(width: searchOpen ? 22 : 44, height: 44)
                    .overlay(alignment: .topTrailing) {
                        if !searchOpen && !text.isEmpty { Circle().fill(Hue.sky).frame(width: 9, height: 9).offset(x: -9, y: 9) }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Search places and routes")

            if searchOpen {
                TextField("", text: $text, prompt: Text("Search places and routes").foregroundStyle(CV.dim))
                    .font(.system(size: 16)).foregroundStyle(CV.text).autocorrectionDisabled()
                    .focused($searching).submitLabel(.search)
                    .onSubmit { searching = false }
                    .transition(.opacity)
                Button(action: closeSearch) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundStyle(CV.text)
                        .frame(width: 30, height: 30)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close search")
                .transition(.scale(scale: 0.3).combined(with: .opacity))
            }
        }
        .padding(.leading, searchOpen ? 14 : 0).padding(.trailing, searchOpen ? 7 : 0)
        .frame(width: searchOpen ? max(fullWidth, 44) : 44, height: 44, alignment: .leading)
        .liquidGlass(Capsule())
    }

    private var modeSwitch: some View {
        HStack(spacing: 4) {
            ForEach(Mode.allCases, id: \.self) { m in
                let on = mode == m
                Button { withAnimation(.snappy(duration: 0.25)) { mode = m } } label: {
                    Text(m.rawValue).cvText(13, .semibold, color: on ? CV.onAccent : CV.text, inter: true)
                        .frame(width: 80, height: 32)
                        .background { if on { Capsule().fill(Color.white).matchedGeometryEffect(id: "mode", in: modeNS) } }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3).liquidGlass(Capsule())
    }

    private func openSearch() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        // One spring with a little overshoot reads as a bubble; the keyboard waits until it has settled,
        // so the two animations never fight for the same frames.
        withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { searchOpen = true }
        Task { try? await Task.sleep(for: .milliseconds(450)); searching = true }
    }

    private func closeSearch() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        searching = false
        withAnimation(.spring(response: 0.42, dampingFraction: 0.74)) { searchOpen = false; text = "" }
    }

    // MARK: Bottom

    @ViewBuilder private var bottom: some View {
        VStack(spacing: 10) {
            if let id = selected, let p = picks.first(where: { $0.id == id }), mode == .places {
                PlaceMapCard(place: p, ride: rideText(p), onClose: { withAnimation(.snappy) { selected = nil } }) { app.push(.placeDetail(p.id)) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let id = selected, let r = routePicks.first(where: { $0.id == id }), mode == .routes {
                RouteMapCard2(route: r, onClose: { withAnimation(.snappy) { selected = nil } }) { app.push(.routeDetail(r.id)) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else {
                strip
            }
        }
        .padding(.bottom, 8)
        .animation(.snappy(duration: 0.3), value: selected)
    }

    @ViewBuilder private var strip: some View {
        let count = mode == .places ? picks.count : routePicks.count
        if count == 0 {
            Text(text.isEmpty ? "Nothing to show here. Zoom out or move the map." : "No \(mode.rawValue.lowercased()) match \"\(text)\" in this area.")
                .cvText(13, color: CV.muted, inter: true)
                .padding(.horizontal, 16).frame(height: 40).liquidGlass(Capsule())
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    if mode == .places {
                        ForEach(picks.prefix(12)) { p in
                            MiniPlaceCard(place: p, ride: rideText(p)).onTapGesture { focus(p.coord, id: p.id) }
                        }
                    } else {
                        ForEach(routePicks.prefix(12)) { r in
                            MiniRouteCard(route: r).onTapGesture { focus(r.start.coord, id: r.id) }
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollClipDisabled()
        }
    }

    // MARK: Logic

    private func rideText(_ p: DiscoverPlace) -> String? {
        store.estimates[p.id] != nil ? store.rideLine(p) : nil
    }

    private func start() {
        let r: MKCoordinateRegion = store.origin.map {
            MKCoordinateRegion(center: $0.coord.cl, span: .init(latitudeDelta: 3, longitudeDelta: 3))
        } ?? MKCoordinateRegion(center: .init(latitude: 22.5, longitude: 79), span: .init(latitudeDelta: 26, longitudeDelta: 26))
        position = .region(r)
        region = r
        refresh()
    }

    private func select(_ id: String) {
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.snappy) { selected = selected == id ? nil : id }
    }

    private func focus(_ c: Coord, id: String) {
        select(id)
        if let r = region {
            withAnimation(.easeInOut(duration: 0.4)) { position = .region(MKCoordinateRegion(center: c.cl, span: r.span)) }
        }
    }

    /// The best places in view (at most 18), spaced apart so pins never overlap.
    private func refresh() {
        guard let r = region else { return }
        let q = text.trimmingCharacters(in: .whitespaces)
        if mode == .places {
            let pool = q.isEmpty ? store.places : store.search(q).places
            let lon0 = r.center.longitude - r.span.longitudeDelta / 2
            // Leave the strips under the search bar (top) and the cards (bottom) empty.
            let top = r.center.latitude + r.span.latitudeDelta * 0.33, bottom = r.center.latitude - r.span.latitudeDelta * 0.36
            let left = lon0 + r.span.longitudeDelta * 0.05, right = lon0 + r.span.longitudeDelta * 0.95
            let inView = pool.filter { p in !p.isClosed && !p.category.isService
                && p.coord.lat < top && p.coord.lat > bottom && p.coord.lon > left && p.coord.lon < right }
                .sorted { score($0) > score($1) }
            // Best first; skip any place too close to one already shown, so pins never touch.
            let gapLat = r.span.latitudeDelta * 0.07, gapLon = r.span.longitudeDelta * 0.16
            var chosen: [DiscoverPlace] = []
            for p in inView {
                if chosen.count == 18 { break }
                if chosen.contains(where: { abs($0.coord.lat - p.coord.lat) < gapLat && abs($0.coord.lon - p.coord.lon) < gapLon }) { continue }
                chosen.append(p)
            }
            picks = chosen
            if let s = selected, !picks.contains(where: { $0.id == s }) { selected = nil }
        } else {
            let pool = (q.isEmpty ? store.routes : store.search(q).routes).filter(\.hasGeometry)
            routePicks = Array(pool.filter { rt in rt.geometry.contains { r.contains($0) } }
                .sorted { store.facts($0).fame > store.facts($1).fame }.prefix(15))
            if let s = selected, !routePicks.contains(where: { $0.id == s }) { selected = nil }
        }
    }

    private func score(_ p: DiscoverPlace) -> Double {
        (p.fame ?? 0) + (p.photos.isEmpty ? 0 : 0.3) + (p.hasRealName ? 0.1 : 0)
    }
}

// MARK: - Map pieces

private extension PlaceCategory {
    /// Map pin colour by kind of place: water blue, mountains green, heritage gold, everything else violet.
    var mapTint: Color {
        switch self {
        case .lake, .waterfall, .beach, .waterfront: Hue.sky
        case .viewpoint, .mountainPass, .peak, .valley, .hillStation, .hillRoad: Hue.sage
        case .forest, .nationalPark: Hue.teal
        case .historical, .fort, .temple: Hue.honey
        default: Hue.periwinkle
        }
    }
}

private struct PlacePin: View {
    let place: DiscoverPlace
    let on: Bool
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: place.category.symbol)
                .font(.system(size: on ? 15 : 12, weight: .bold)).foregroundStyle(.white)
                .frame(width: on ? 38 : 28, height: on ? 38 : 28)
                .background(place.category.mapTint, in: Circle())
                .overlay(Circle().strokeBorder(.white, lineWidth: on ? 3 : 2))
                .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
            if on {
                Text(place.name).cvText(12, .semibold, color: .white, inter: true).lineLimit(1)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(.black.opacity(0.75), in: Capsule())
                    .fixedSize()
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: on)
        .contentShape(Rectangle())
    }
}

private struct RouteStartPin: View {
    let on: Bool
    var body: some View {
        Image(systemName: "flag.fill").font(.system(size: on ? 13 : 11, weight: .bold)).foregroundStyle(.white)
            .frame(width: on ? 34 : 26, height: on ? 34 : 26)
            .background(CV.route, in: Circle())
            .overlay(Circle().strokeBorder(.white, lineWidth: 2))
            .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: on)
    }
}

private struct MiniPlaceCard: View {
    let place: DiscoverPlace
    let ride: String?
    var body: some View {
        HStack(spacing: 10) {
            DiscoverImage(photo: place.photos.first, coord: place.coord, thumbWidth: 250)
                .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(place.name).cvText(14, .semibold, color: CV.text, inter: true).lineLimit(1)
                HStack(spacing: 4) {
                    Circle().fill(place.category.mapTint).frame(width: 6, height: 6)
                    Text(ride ?? place.category.label).cvText(12, color: CV.muted, inter: true).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8).frame(width: 230)
        .liquidGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
    }
}

private struct MiniRouteCard: View {
    let route: DiscoverRoute
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(route.title).cvText(14, .semibold, color: CV.text, inter: true).lineLimit(1)
            Text(route.estimate.map { "\(Int(($0.distanceM / 1000).rounded())) km · \(route.fromTo)" } ?? route.fromTo)
                .cvText(12, color: CV.muted, inter: true).lineLimit(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 12).frame(width: 230, alignment: .leading)
        .liquidGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
    }
}

private struct PlaceMapCard: View {
    let place: DiscoverPlace
    let ride: String?
    var onClose: () -> Void
    var onOpen: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            DiscoverImage(photo: place.photos.first, coord: place.coord, thumbWidth: 250)
                .frame(width: 76, height: 76).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(place.name).cvText(16, .bold, color: CV.text, inter: true).lineLimit(2)
                Text("\(place.category.label) · \(place.region.components(separatedBy: ",")[0])")
                    .cvText(12, color: CV.muted, inter: true).lineLimit(1)
                if let ride { Text(ride).cvText(12, .semibold, color: place.category.mapTint, inter: true).lineLimit(1) }
            }
            Spacer(minLength: 4)
            VStack(spacing: 8) {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(CV.muted)
                        .frame(width: 28, height: 28).background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                Button(action: onOpen) {
                    Image(systemName: "arrow.right").font(.system(size: 13, weight: .bold)).foregroundStyle(CV.onAccent)
                        .frame(width: 36, height: 36).background(Color.white, in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .liquidGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .padding(.horizontal, 16)
    }
}

private struct RouteMapCard2: View {
    let route: DiscoverRoute
    var onClose: () -> Void
    var onOpen: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill")
                .font(.system(size: 18, weight: .semibold)).foregroundStyle(CV.route)
                .frame(width: 52, height: 52).background(CV.route.opacity(0.15), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(route.title).cvText(16, .bold, color: CV.text, inter: true).lineLimit(2)
                Text(route.fromTo).cvText(12, color: CV.muted, inter: true).lineLimit(1)
                if let e = route.estimate {
                    Text("\(Int((e.distanceM / 1000).rounded())) km · \(RouteTime.text(e.durationS))")
                        .cvText(12, .semibold, color: CV.route, inter: true)
                }
            }
            Spacer(minLength: 4)
            VStack(spacing: 8) {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(CV.muted)
                        .frame(width: 28, height: 28).background(Color.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                Button(action: onOpen) {
                    Image(systemName: "arrow.right").font(.system(size: 13, weight: .bold)).foregroundStyle(CV.onAccent)
                        .frame(width: 36, height: 36).background(Color.white, in: Circle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .liquidGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .padding(.horizontal, 16)
    }
}

private enum RouteTime {
    static func text(_ s: Double) -> String {
        let m = Int((s / 60).rounded()), h = m / 60
        return h > 0 ? "\(h) h \(m % 60) min" : "\(m) min"
    }
}

private extension MKCoordinateRegion {
    func contains(_ c: Coord) -> Bool {
        abs(c.lat - center.latitude) <= span.latitudeDelta / 2 && abs(c.lon - center.longitude) <= span.longitudeDelta / 2
    }
    func approximatelyEquals(_ o: MKCoordinateRegion) -> Bool {
        abs(center.latitude - o.center.latitude) < span.latitudeDelta * 0.1
            && abs(center.longitude - o.center.longitude) < span.longitudeDelta * 0.1
            && abs(span.latitudeDelta - o.span.latitudeDelta) < span.latitudeDelta * 0.2
    }
}
