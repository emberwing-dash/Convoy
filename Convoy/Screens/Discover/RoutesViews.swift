// RoutesViews.swift — D03 browse, D04 filters, D05 search, D06 route detail.
import SwiftUI

struct RouteFilters: Equatable {
    enum Distance: String, CaseIterable { case under100 = "Under 100 km", to250 = "100–250 km", to500 = "250–500 km", over500 = "500 km +" }
    var distance: Distance?
    var lengths: Set<String> = []
    var scenery: Set<String> = []
    var onlyVerified = false
    var isEmpty: Bool { self == RouteFilters() }

    func apply(_ routes: [DiscoverRoute]) -> [DiscoverRoute] {
        routes.filter { r in
            let km = (r.estimate?.distanceM ?? -1) / 1000
            let distOK: Bool = switch distance {
            case nil: true
            case .under100?: km >= 0 && km < 100
            case .to250?: km >= 100 && km < 250
            case .to500?: km >= 250 && km < 500
            case .over500?: km >= 500
            }
            return distOK
                && (lengths.isEmpty || r.estimate.map { lengths.contains($0.tripLength.rawValue) } == true)
                && (scenery.isEmpty || !scenery.isDisjoint(with: r.tags))
                && (!onlyVerified || r.verification == .riderVerified)
        }
    }
}

// MARK: - D03 · Routes browse

struct RoutesBrowseView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    @State var collection: RouteCollection
    @State private var filters = RouteFilters()
    @State private var showFilters = false
    @State private var pickingOrigin = false

    init(collection: RouteCollection) { _collection = State(initialValue: collection) }

    var body: some View {
        let list = filters.apply(store.routes(in: collection))
        DiscoverScroll {
            DiscoverHeader(title: "Routes", subtitle: "Real roads, timed for motorcycles") {
                RoundIconButton(symbol: "magnifyingglass", dark: false) { app.push(.discoverSearch) }
                RoundIconButton(symbol: filters.isEmpty ? "slider.horizontal.3" : "slider.horizontal.below.square.filled.and.square", dark: false) { showFilters = true }
            }
            .padding(.top, 8)
            OriginPill(title: store.origin == nil ? "Choose a start" : "From \(store.originName)") { pickingOrigin = true }.padding(.top, 14)
            ChipBar(items: RouteCollection.allCases, selection: $collection) { $0.rawValue }.padding(.top, 16)
            OfflineBanner().padding(.top, 14)

            if store.phase == .loading {
                Skeleton().frame(height: 250).padding(.top, 18)
            } else if store.phase == .failed {
                DiscoverStateView(symbol: "exclamationmark.circle", title: "Couldn't load routes",
                                  message: "Something went wrong on our side. Your saved routes still work.",
                                  primary: ("Try again", { Task { await store.load() } }),
                                  secondary: ("Open saved routes", { app.push(.discoverSaved) }))
            } else if let first = list.first {
                RouteCard(route: first, width: nil, photoHeight: 150, saved: app.isSaved(first), onSave: { app.toggleSaved(first) }) {
                    app.push(.routeDetail(first.id))
                }
                .padding(.top, 18)
                if list.count > 1 {
                    Text("More \(collection.rawValue.lowercased()) routes").cvText(19, .semibold, inter: true).padding(.top, 26).padding(.bottom, 12)
                    VStack(spacing: 10) {
                        // Each photo once per list; a route reusing another's photo shows its map instead.
                        let rows = Self.uniquePhotos(list)
                        ForEach(rows.dropFirst(), id: \.route.id) { row in
                            let r = row.route
                            RouteRow(title: r.title, subtitle: r.fromTo, detail: r.rowLine, photo: row.photo, coord: r.end.coord) {
                                app.push(.routeDetail(r.id))
                            }
                        }
                    }
                }
            } else {
                DiscoverStateView(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "No routes here yet",
                                  message: filters.isEmpty ? "Try another collection or start city." : "No route matches these filters.",
                                  primary: filters.isEmpty ? ("Change start", { pickingOrigin = true }) : ("Clear filters", { filters = RouteFilters() }))
            }
            InfoNote(text: "Distances and times use two-wheeler routing from the route start. \"Popular\" counts real plans and rides by Convoy riders and only appears when there are enough of them.")
                .padding(.top, 24)
        }
        .sheet(isPresented: $showFilters) { RouteFiltersSheet(filters: $filters, base: store.routes(in: collection)) }
        .originPicker(isPresented: $pickingOrigin)
    }
}

extension RoutesBrowseView {
    static func uniquePhotos(_ routes: [DiscoverRoute]) -> [(route: DiscoverRoute, photo: PhotoRef?)] {
        var seen: Set<PhotoRef.Source> = []
        return routes.map { r in
            guard let p = r.photos.first else { return (r, nil) }
            return seen.insert(p.source).inserted ? (r, p) : (r, nil)
        }
    }
}

// MARK: - D04 · Filters

struct RouteFiltersSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var filters: RouteFilters
    let base: [DiscoverRoute]
    @State private var draft = RouteFilters()

    var body: some View {
        let count = draft.apply(base).count
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Filter routes").cvText(22, .bold, inter: true)
                Spacer()
                Button("Reset") { draft = RouteFilters() }.cvText(14, .medium, color: CV.muted, inter: true).buttonStyle(.plain)
            }
            group("Distance") {
                ForEach(RouteFilters.Distance.allCases, id: \.self) { d in
                    Chip(title: d.rawValue, selected: draft.distance == d) { draft.distance = draft.distance == d ? nil : d }
                }
            }
            group("Trip length") {
                ForEach([RideEstimate.TripLength.day, .weekend, .multiDay], id: \.self) { l in
                    Chip(title: l.rawValue, selected: draft.lengths.contains(l.rawValue)) { toggle(&draft.lengths, l.rawValue) }
                }
            }
            group("Scenery") {
                ForEach(["Coastal", "Hills", "Forest", "Lakes", "Heritage", "Mountain"], id: \.self) { s in
                    Chip(title: s, selected: draft.scenery.contains(s)) { toggle(&draft.scenery, s) }
                }
            }
            Toggle(isOn: $draft.onlyVerified) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Only rider-verified routes").cvText(14, .semibold, inter: true)
                    Text("Ridden end-to-end by Convoy riders").cvText(12, color: CV.muted, inter: true)
                }
            }
            .tint(CV.success).padding(.top, 22)
            Spacer(minLength: 20)
            DiscoverButton(title: count == 0 ? "No routes match" : "Show \(count) \(count == 1 ? "route" : "routes")") {
                filters = draft; dismiss()
            }
            .disabled(count == 0).opacity(count == 0 ? 0.5 : 1)
        }
        .padding(20)
        .background(CV.bg)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear { draft = filters }
    }

    private func toggle(_ set: inout Set<String>, _ v: String) { if set.contains(v) { set.remove(v) } else { set.insert(v) } }

    private func group<C: View>(_ title: String, @ViewBuilder _ chips: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Eyebrow(text: title)
            FlowLayout(spacing: 8) { chips() }
        }
        .padding(.top, 20)
    }
}

/// Wrapping row of chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        rows(proposal.width ?? .infinity, subviews).last.map { CGSize(width: proposal.width ?? $0.maxX, height: $0.maxY) } ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for f in rows(bounds.width, subviews) { subviews[f.index].place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: .unspecified) }
    }
    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [(index: Int, minX: CGFloat, minY: CGFloat, maxX: CGFloat, maxY: CGFloat)] {
        var out: [(Int, CGFloat, CGFloat, CGFloat, CGFloat)] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for (i, s) in subviews.enumerated() {
            let size = s.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            out.append((i, x, y, x + size.width, y + size.height))
            x += size.width + spacing; rowH = max(rowH, size.height)
        }
        return out.map { (index: $0.0, minX: $0.1, minY: $0.2, maxX: $0.3, maxY: $0.4) }
    }
}

// MARK: - D05 · Search

struct DiscoverSearchView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    @State private var text = ""
    @State private var hits = DiscoverStore.SearchHits()
    @State private var maps = PlaceSuggester(pointsOfInterest: true)
    @State private var recents = RecentSearches.all
    /// A place picked from map suggestions: show Convoy's places around it.
    @State private var pinned: (name: String, coord: Coord)?
    @State private var resolving: String?
    @FocusState private var focused: Bool

    private static let browse: [(String, PlaceCategory)] = [
        ("Waterfalls", .waterfall), ("Lakes", .lake), ("Viewpoints", .viewpoint), ("Mountain passes", .mountainPass),
        ("Beaches", .beach), ("Forts", .fort), ("Hill stations", .hillStation), ("Valleys", .valley),
    ]

    private var query: String { text.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            searchBar
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let pinned { pinnedSection(pinned).transition(.opacity) }
                    else if query.isEmpty { idle.transition(.opacity) }
                    else { resultsList.transition(.opacity) }
                }
                .padding(.horizontal, 20).padding(.bottom, 40)
                .animation(.snappy(duration: 0.22), value: query.isEmpty)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background { TopoBackground(glow: false) }
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { focused = true }
        .task { await store.loadIfNeeded(); hits = store.rankedSearch(query) }
        .task(id: query) {
            // Short debounce, then rank off the render path.
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(90)) }
            guard !Task.isCancelled else { return }
            hits = store.rankedSearch(query)
        }
        .onChange(of: text) { _, t in pinned = nil; maps.update(t, near: store.origin?.coord) }
    }

    // MARK: Search bar

    private var searchBar: some View {
        HStack(spacing: 10) {
            CircleBackButton { app.pop() }
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .semibold)).foregroundStyle(focused ? CV.accent : CV.muted)
                TextField("", text: $text, prompt: Text("Search places, routes, towns").foregroundStyle(CV.dim))
                    .foregroundStyle(CV.text).focused($focused).autocorrectionDisabled().submitLabel(.search)
                    .onSubmit { RecentSearches.add(query); recents = RecentSearches.all }
                if maps.searching && !query.isEmpty { ProgressView().controlSize(.small) }
                if !text.isEmpty {
                    Button { withAnimation(.snappy) { text = "" }; focused = true } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(CV.dim) }
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .font(.system(size: 16)).padding(.horizontal, 14).frame(height: 46).glassRounded(16)
        }
        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 6)
    }

    // MARK: Nothing typed: recents + browse

    private var idle: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !recents.isEmpty {
                HStack {
                    sectionLabel("Recent")
                    Spacer()
                    Button("Clear") { RecentSearches.clear(); withAnimation(.snappy) { recents = [] } }
                        .cvText(13, .semibold, color: CV.accent).buttonStyle(.plain)
                }
                .padding(.top, 18)
                VStack(spacing: 0) {
                    ForEach(Array(recents.prefix(5).enumerated()), id: \.element) { i, r in
                        if i > 0 { Divider().overlay(CV.hairline).padding(.leading, 48) }
                        Button { text = r } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "clock.arrow.circlepath").font(.system(size: 14, weight: .semibold)).foregroundStyle(CV.muted).frame(width: 24)
                                Text(r).cvText(15).lineLimit(1)
                                Spacer()
                                Image(systemName: "arrow.up.left").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.dim)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 13).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .searchCard()
            }
            sectionLabel("Browse").padding(.top, 22)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Self.browse, id: \.0) { title, cat in
                    Button { text = cat.label } label: {
                        HStack(spacing: 10) {
                            Image(systemName: cat.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(ScenicKind.of(cat)?.tint ?? Hue.periwinkle)
                                .frame(width: 32, height: 32).background((ScenicKind.of(cat)?.tint ?? Hue.periwinkle).opacity(0.15), in: Circle())
                            Text(title).cvText(14, .semibold).lineLimit(1).minimumScaleFactor(0.85)
                            Spacer(minLength: 0)
                        }
                        .padding(10).frame(maxWidth: .infinity)
                        .searchCard(radius: 16)
                    }
                    .buttonStyle(PressScale())
                }
            }
            Text("Search covers Convoy's routes and places, plus any town or landmark on Apple Maps.")
                .cvText(12, color: CV.dim).padding(.top, 18)
        }
    }

    // MARK: Typing: Convoy matches first, then map suggestions

    @ViewBuilder private var resultsList: some View {
        let topPlaces = Array(hits.places.prefix(12))
        if hits.isEmpty && maps.suggestions.isEmpty && !maps.searching {
            noResults
        }
        if !topPlaces.isEmpty {
            sectionLabel("Places").padding(.top, 16)
            VStack(spacing: 0) {
                ForEach(Array(topPlaces.enumerated()), id: \.element.id) { i, p in
                    if i > 0 { Divider().overlay(CV.hairline).padding(.leading, 66) }
                    placeRow(p)
                }
            }
            .searchCard()
        }
        if !hits.routes.isEmpty {
            sectionLabel("Routes").padding(.top, 20)
            VStack(spacing: 8) {
                ForEach(hits.routes) { r in
                    RouteRow(title: r.title, subtitle: r.fromTo, detail: r.rowLine, photo: r.photos.first, coord: r.end.coord) {
                        remember(); app.push(.routeDetail(r.id))
                    }
                }
            }
        }
        let mapItems = Array(maps.suggestions.prefix(6))
        if !mapItems.isEmpty {
            sectionLabel("On the map").padding(.top, 20)
            VStack(spacing: 0) {
                ForEach(Array(mapItems.enumerated()), id: \.element.id) { i, s in
                    if i > 0 { Divider().overlay(CV.hairline).padding(.leading, 52) }
                    Button { openMap(s) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "mappin.circle.fill").font(.system(size: 22)).foregroundStyle(Hue.rose).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.attributedTitle(base: CV.text, dim: CV.text.opacity(0.7))).font(.system(size: 15)).lineLimit(1)
                                if !s.subtitle.isEmpty { Text(s.subtitle).cvText(12, color: CV.muted).lineLimit(1) }
                            }
                            Spacer(minLength: 0)
                            if resolving == s.id { ProgressView().controlSize(.small) }
                            else { Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.dim) }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 11).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .searchCard()
            Text("Map suggestions from Apple Maps").cvText(11, color: CV.dim).padding(.top, 8)
        }
    }

    private func placeRow(_ p: DiscoverPlace) -> some View {
        Button { remember(); app.push(.placeDetail(p.id)) } label: {
            HStack(spacing: 12) {
                DiscoverImage(photo: p.photos.first, coord: p.coord)
                    .frame(width: 42, height: 42).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).cvText(15, .semibold).lineLimit(1)
                    Text(placeLine(p)).cvText(12, color: CV.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.dim)
            }
            .padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func placeLine(_ p: DiscoverPlace, km: Double? = nil) -> String {
        var parts = [p.category.label, p.region.components(separatedBy: ",")[0]]
        if let k = km ?? store.km(to: p.coord) { parts.append(k < 1 ? "under 1 km" : "\(Int(k.rounded()).formatted()) km") }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: A map place: Convoy places around it

    private func pinnedSection(_ pin: (name: String, coord: Coord)) -> some View {
        let around = store.placesNear(pin.coord)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "mappin.circle.fill").font(.system(size: 26)).foregroundStyle(Hue.rose)
                VStack(alignment: .leading, spacing: 2) {
                    Text(pin.name).cvText(18, .bold).lineLimit(2)
                    Text(around.isEmpty ? "No Convoy places within 60 km" : "\(around.count) Convoy places nearby").cvText(13, color: CV.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 18)
            Button {
                Task { await store.setOrigin(DiscoveryOrigin(name: pin.name, coord: pin.coord)) }
                app.pop()
            } label: {
                Label("Ride from here", systemImage: "location.north.line").cvText(14, .semibold)
                    .frame(maxWidth: .infinity).frame(height: 44).liquidGlass(Capsule())
            }
            .buttonStyle(PressScale()).padding(.top, 14)
            if !around.isEmpty {
                sectionLabel("Around here").padding(.top, 22)
                VStack(spacing: 0) {
                    ForEach(Array(around.enumerated()), id: \.element.place.id) { i, a in
                        if i > 0 { Divider().overlay(CV.hairline).padding(.leading, 66) }
                        Button { app.push(.placeDetail(a.place.id)) } label: {
                            HStack(spacing: 12) {
                                DiscoverImage(photo: a.place.photos.first, coord: a.place.coord)
                                    .frame(width: 42, height: 42).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(a.place.name).cvText(15, .semibold).lineLimit(1)
                                    Text("\(a.place.category.label) · \(a.km < 1 ? "under 1 km" : "\(Int(a.km.rounded())) km") away").cvText(12, color: CV.muted).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.dim)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .searchCard()
            }
        }
    }

    private func openMap(_ s: PlaceSuggester.Suggestion) {
        resolving = s.id
        remember()
        Task {
            let r = await maps.resolve(s)
            resolving = nil
            guard let r else { return }
            focused = false
            // The rider picked one of our own places: open it directly.
            if let mine = store.placesNear(r.coord, limit: 1, withinKm: 1.5).first,
               DiscoverStore.fold(mine.place.name).contains(DiscoverStore.fold(s.title)) || DiscoverStore.fold(s.title).contains(DiscoverStore.fold(mine.place.name)) {
                app.push(.placeDetail(mine.place.id)); return
            }
            withAnimation(.snappy) { pinned = (s.title, r.coord) }
        }
    }

    private func remember() { RecentSearches.add(query); recents = RecentSearches.all }

    private func sectionLabel(_ t: String) -> some View {
        Text(t.uppercased()).cvText(11, .semibold, color: CV.muted, tracking: 1.2).padding(.bottom, 10)
    }

    private var noResults: some View {
        VStack(spacing: 0) {
            DiscoverStateView(symbol: "magnifyingglass", title: "Nothing matches \u{201C}\(query)\u{201D}",
                              message: "Check the spelling, or search a broader area.",
                              primary: ("Search on the map", { app.push(.discoverMap) }))
            if let s = store.suggestion(for: query) {
                HStack(spacing: 4) {
                    Text("Did you mean").cvText(13, color: CV.muted, inter: true)
                    Button("\(s)?") { text = s }.cvText(13, .semibold, color: CV.accent, inter: true).buttonStyle(.plain)
                }
                .padding(.top, -20)
            }
        }
        .padding(.top, 40)
    }
}

private extension View {
    func searchCard(radius: CGFloat = 18) -> some View {
        background(CV.surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(CV.hairline))
    }
}

// MARK: - D06 · Route detail

/// One route. Every line comes from the curated road line, the place catalogue (OpenStreetMap / Wikidata),
/// Wikipedia leads, NASA POWER climate, today's sun times or the services map. Nothing is hand- or AI-written.
struct RouteDetailView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    let id: String
    @State private var pacing: RidePacingProfile = .balanced
    @State private var data: Derived?
    @State private var climate: PlaceInfo.Climate?
    @State private var wiki: [String: PlaceInfo.Wiki] = [:]

    /// A point on the route: a waypoint from the route itself, or a catalogue place within 2 km of the line.
    struct Mark: Identifiable {
        let id: String
        var name: String
        var km: Double?
        var kind: String
        var symbol: String
        var tint: Color
        var place: DiscoverPlace?
        var isEnd = false
    }
    struct Derived {
        var marks: [Mark]
        var sightsCount: Int
        var permitStates: [String]
        var similar: [DiscoverRoute]
    }

    var body: some View {
        if let r = store.route(id) ?? app.savedRoutes.first(where: { $0.id == id }) {
            content(r)
                .onAppear { store.viewed(r.id) }
                .task(id: r.id) {
                    await Task.yield()
                    let d = derive(r)
                    data = d
                    let mid = r.geometry.isEmpty ? r.end.coord : r.geometry[r.geometry.count / 2]
                    climate = await PlaceInfoStore.shared.climate(at: mid)
                    wiki = await PlaceInfoStore.shared.wiki(for: d.marks.compactMap { $0.place?.id })
                }
        } else {
            DiscoverScroll {
                DiscoverHeader(title: "Route").padding(.top, 8)
                if store.phase == .loading { Skeleton().frame(height: 300).padding(.top, 20) }
                else { DiscoverStateView(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "Route not available",
                                         message: "It may have been removed. Your saved routes are still in Saved.") }
            }
        }
    }

    // MARK: Data (once per route, not on every redraw)

    private func derive(_ r: DiscoverRoute) -> Derived {
        let along = store.placesAlong(r)
        let states = Set(along.compactMap(\.state))
        let permitStates = states.filter { RegionRules.permit(state: $0) != nil }.sorted()
        // Road km of a point: nearest vertex, scaled from line length to the route's road distance.
        let line = r.geometry
        var cum: [Double] = [0]
        for (a, b) in zip(line, line.dropFirst()) { cum.append(cum.last! + a.distanceKm(to: b)) }
        let total = cum.last ?? 0
        let scale = (r.estimate.map { $0.distanceM / 1000 } ?? total) / max(total, 0.001)
        func kmAlong(_ c: Coord) -> Double? {
            guard line.count > 1 else { return nil }
            let k = cos(c.lat * .pi / 180)
            let i = line.indices.min { a, b in
                let (xa, ya) = ((line[a].lon - c.lon) * k, line[a].lat - c.lat), (xb, yb) = ((line[b].lon - c.lon) * k, line[b].lat - c.lat)
                return xa * xa + ya * ya < xb * xb + yb * yb
            } ?? 0
            return cum[i] * scale
        }
        let passes = along.filter { $0.category == .mountainPass }
        let sights = DiscoverStore.withoutNameDuplicates(along.filter { $0.category != .mountainPass && $0.hasRealName && (!$0.photos.isEmpty || ($0.fame ?? 0) > 0) })
            .sorted { ($0.fame ?? 0) > ($1.fame ?? 0) }.prefix(10)
        var marks: [Mark] = []
        var endPlace: DiscoverPlace?
        marks.append(Mark(id: "start", name: r.start.name, km: 0, kind: "Start", symbol: "flag.fill", tint: Hue.sage))
        for (i, s) in r.stops.enumerated() {
            marks.append(Mark(id: "stop\(i)", name: s.name, km: s.km ?? kmAlong(s.coord), kind: "Waypoint", symbol: "mappin", tint: Hue.ember))
        }
        for p in Array(passes.prefix(8)) + Array(sights) {
            // Same name as a waypoint nearby (e.g. "Manali" the start and "Manali" the hill station): enrich that waypoint instead.
            if let j = marks.firstIndex(where: { $0.place == nil && $0.name.lowercased().hasPrefix(p.name.lowercased()) }),
               [r.start, r.end].contains(where: { $0.coord.distanceKm(to: p.coord) < 15 && $0.name == marks[j].name }) || r.stops.contains(where: { $0.name == marks[j].name && $0.coord.distanceKm(to: p.coord) < 15 }) {
                marks[j].place = p; marks[j].symbol = p.category.symbol; marks[j].kind += " · " + p.category.label
                continue
            }
            if r.end.name.lowercased().hasPrefix(p.name.lowercased()), r.end.coord.distanceKm(to: p.coord) < 15 { endPlace = p; continue }
            let kind = p.category == .mountainPass ? (p.elevationMetres.map { "Pass · \($0.formatted()) m" } ?? "Mountain pass") : p.category.label
            marks.append(Mark(id: p.id, name: p.name, km: kmAlong(p.coord), kind: kind, symbol: p.category.symbol,
                              tint: ScenicKind.of(p.category)?.tint ?? Hue.periwinkle, place: p))
        }
        let endKm = r.estimate.map { $0.distanceM / 1000 } ?? total
        marks.sort { ($0.km ?? 0) < ($1.km ?? 0) }
        marks.append(Mark(id: "end", name: r.end.name, km: endKm, kind: endPlace.map { "Finish · " + $0.category.label } ?? "Finish",
                          symbol: "flag.checkered", tint: Hue.rose, place: endPlace, isEnd: true))
        return Derived(marks: marks, sightsCount: sights.count + passes.count, permitStates: permitStates, similar: store.similarRoutes(to: r))
    }

    // MARK: Layout

    private func content(_ r: DiscoverRoute) -> some View {
        let f = store.facts(r)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DetailHero(photo: nil, coord: r.end.coord, path: r.geometry, height: 320) { EmptyView() }
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock(r)
                    statStrip(r, f).padding(.top, 20)

                    VStack(alignment: .leading, spacing: 14) {
                        RouteTips(route: r, facts: f, climate: climate, permitStates: data?.permitStates ?? [],
                                  origin: store.origin?.name.components(separatedBy: ",")[0])
                        if !r.summary.isEmpty {
                            PlaceSection(title: "About this ride", symbol: "text.alignleft", tint: Hue.periwinkle) {
                                Text(r.summary).cvText(15, color: CV.text.opacity(0.9), lineHeight: 22).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        if let marks = data?.marks { alongCard(r, marks) }
                        if let c = climate { WhenToGoCard(climate: c, roadSeason: r.season) }
                        else if let season = r.season {
                            PlaceSection(title: "When to go", symbol: "calendar", tint: Hue.sage) {
                                Text(season).cvText(15, .semibold, color: Hue.sage)
                                if let w = SeasonWindow.open(season) { SeasonStrip(window: w) }
                            }
                        }
                        if let e = r.estimate { breakdownCard(e) }
                    }
                    .padding(.top, 22)

                    EssentialsNearby(center: r.end.coord, groups: [.fuel, .food, .stays, .health], title: "Essentials at \(r.end.shortName)")
                        .padding(.top, 28)

                    ReviewsSection(targetId: r.id, targetName: r.title).padding(.top, 28)

                    if let similar = data?.similar, !similar.isEmpty {
                        SectionHeader(title: "You might also like", subtitle: nil).padding(.top, 28).padding(.bottom, 12)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(similar) { s in ConvoyRouteCard(route: s).frame(width: 300) }
                            }
                            .padding(.horizontal, 20)
                        }
                        .padding(.horizontal, -20)
                    }

                    sources(r).padding(.top, 28)
                }
                .padding(.horizontal, 20).padding(.top, 6)
            }
            .padding(.bottom, 120)
        }
        .scrollIndicators(.hidden)
        .background(CV.bg)
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            DetailActionBar(saved: app.isSaved(r), shareText: "\(r.title) — \(r.fromTo) on Convoy", title: "Plan ride",
                            onSave: { app.toggleSaved(r) }) { app.push(.planHandoff(.route(r.id))) }
        }
    }

    private func titleBlock(_ r: DiscoverRoute) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if let reg = ExploreRegion.of(r) {
                    Button { app.push(.hub(.routeRegion(reg))) } label: { PhotoTag(text: reg.title, symbol: reg.symbol) }.buttonStyle(.plain)
                }
                ForEach(r.tags.prefix(2), id: \.self) { PhotoTag(text: $0.capitalized) }
            }
            Text(r.title).cvText(30, .bold, tracking: -0.6).padding(.top, 12).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.dim)
                Text(r.fromTo).cvText(14, color: CV.muted)
            }
            .padding(.top, 6)
        }
    }

    /// Slim numbers row (same style as places): distance · ride time · highest · difficulty.
    private func statStrip(_ r: DiscoverRoute, _ f: RouteFacts) -> some View {
        let start = store.km(to: r.start.coord)
        var cells: [(String, String, Color?)] = []
        if let e = r.estimate { cells.append((e.distanceText, "distance", nil)); cells.append((e.durationText, "ride time", nil)) }
        if let h = f.highestMetres { cells.append(("\(h.formatted()) m", "highest", nil)) }
        else if let k = start { cells.append((k < 5 ? "Near" : "\(Int(k.rounded()).formatted()) km", "to the start", nil)) }
        cells.append((f.difficulty.title, "difficulty", f.difficulty.tint))
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                ForEach(Array(cells.enumerated()), id: \.offset) { i, c in
                    if i > 0 { Rectangle().fill(CV.hairline).frame(width: 1, height: 30) }
                    VStack(spacing: 3) {
                        Text(c.0).cvText(18, .bold, color: c.2 ?? CV.text, tracking: -0.3).lineLimit(1).minimumScaleFactor(0.7)
                        Text(c.1).cvText(11, color: CV.muted).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 14)
            .overlay(alignment: .top) { Rectangle().fill(CV.hairline).frame(height: 1) }
            .overlay(alignment: .bottom) { Rectangle().fill(CV.hairline).frame(height: 1) }
            if let k = start, f.highestMetres != nil {
                Text(k < 5 ? "Starts near you" : "Starts \(Int(k.rounded()).formatted()) km from \(store.originName) · straight line")
                    .cvText(12, color: CV.dim)
            }
        }
    }

    // MARK: Along the route

    private func alongCard(_ r: DiscoverRoute, _ marks: [Mark]) -> some View {
        PlaceSection(title: "Along the route", symbol: "point.bottomleft.forward.to.point.topright.scurvepath.fill", tint: Hue.ember) {
            Text(data.map { $0.sightsCount > 0 ? "\(r.stops.count + 2) waypoints · \($0.sightsCount) sights within 2 km of the road" : "\(r.stops.count + 2) waypoints" } ?? "")
                .cvText(12, color: CV.dim)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(marks.enumerated()), id: \.element.id) { i, m in
                    markRow(m, last: i == marks.count - 1)
                }
            }
            .padding(.top, 4)
            if r.hasGeometry {
                MapThumb(path: r.geometry).frame(height: 170)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            SourceLine(text: "Distances along the road line are approximate · sights from OpenStreetMap / Wikidata, text from Wikipedia", url: nil)
        }
    }

    private func markRow(_ m: Mark, last: Bool) -> some View {
        let w = m.place.flatMap { wiki[$0.id] }
        let row = HStack(alignment: .top, spacing: 12) {
            // Timeline rail
            VStack(spacing: 0) {
                Image(systemName: m.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(m.tint)
                    .frame(width: 28, height: 28).background(m.tint.opacity(0.16), in: Circle())
                if !last { Rectangle().fill(CV.hairline).frame(width: 2).frame(maxHeight: .infinity) }
            }
            .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(m.name).cvText(15, .semibold).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if let k = m.km { Text(k < 1 ? "km 0" : "km \(Int(k.rounded()))").cvText(12, .medium, color: CV.dim).monospacedDigit() }
                }
                Text(m.kind).cvText(12, color: CV.muted)
                if w != nil || m.place?.photos.isEmpty == false {
                    HStack(alignment: .top, spacing: 10) {
                        if let w {
                            Text(Self.firstSentences(w.l, 2)).cvText(13, color: CV.text.opacity(0.78), lineHeight: 18)
                                .lineLimit(4).fixedSize(horizontal: false, vertical: true)
                        }
                        if w != nil { Spacer(minLength: 0) }
                        if let p = m.place, !p.photos.isEmpty {
                            DiscoverImage(photo: p.photos.first, coord: p.coord)
                                .frame(width: 72, height: 72)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.bottom, last ? 0 : 18)
        }
        return Group {
            if let p = m.place {
                Button { app.push(.placeDetail(p.id)) } label: { row.contentShape(Rectangle()) }.buttonStyle(PressScale())
            } else { row }
        }
    }

    static func firstSentences(_ raw: String, _ n: Int) -> String {
        let text = raw.split(whereSeparator: \.isNewline).joined(separator: " ")
        var out = "", count = 0
        for ch in text {
            out.append(ch)
            if ch == "." { count += 1; if count >= n { break } }
        }
        return out.count < 40 ? String(text.prefix(220)) : out
    }

    private func sources(_ r: DiscoverRoute) -> some View {
        var lines = ["Road line and drive time: \(r.estimate?.provenance ?? r.source)",
                     "Places along the road: OpenStreetMap contributors (ODbL), Wikidata (CC0)"]
        if !wiki.isEmpty { lines.append("Place text: Wikipedia (CC BY-SA 4.0)") }
        if climate != nil { lines.append("Climate: NASA POWER long-term monthly averages (route midpoint)") }
        lines.append("Difficulty: Convoy estimate from passes, off-road sections, highest known point and length")
        return VStack(alignment: .leading, spacing: 4) {
            Text("SOURCES").cvText(11, .semibold, color: CV.dim, tracking: 1.2)
            ForEach(lines, id: \.self) { Text($0).cvText(11, color: CV.dim) }
        }
    }

    /// Saddle time from the route's own drive time plus Convoy's planned fuel/rest/meal stops for the chosen pace.
    private func breakdownCard(_ e: RideEstimate) -> some View {
        let st = SegmentAwareRoutingCalibrator.calculatePlannedStops(saddleDurationSeconds: e.durationS, roadDistanceKm: e.distanceM / 1000.0, pacing: pacing)
        let total = Int((e.durationS + st.totalStopsDuration) / 60)
        return PlaceSection(title: "Ride time with stops", symbol: "gauge.with.needle.fill", tint: Hue.sky) {
            HStack(spacing: 8) {
                ForEach(RidePacingProfile.PacingType.allCases, id: \.self) { t in
                    Button { withAnimation(.snappy) { pacing = RidePacingProfile.profile(for: t) } } label: {
                        Text(t.rawValue).cvText(12, .medium, color: pacing.type == t ? CV.text : CV.muted)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(pacing.type == t ? CV.accent.opacity(0.3) : Color.white.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            row("Moving time", e.durationText)
            if st.fuelCount > 0 { row("Fuel stops", "\(st.fuelCount) · \(Int(st.fuelDuration / 60))m") }
            if st.restCount > 0 { row("Rest breaks", "\(st.restCount) · \(Int(st.restDuration / 60))m") }
            if st.mealCount > 0 { row("Meal stop", "\(st.mealCount) · \(Int(st.mealDuration / 60))m") }
            Divider().overlay(CV.hairline)
            row("Total with stops", total >= 60 ? "\(total / 60)h \(total % 60)m" : "\(total)m", bold: true)
            Text("Moving time is a drive time on the road line; stops are Convoy's plan for the pace you pick.").cvText(11, color: CV.dim)
        }
    }

    private func row(_ l: String, _ v: String, bold: Bool = false) -> some View {
        HStack {
            Text(l).cvText(13, bold ? .semibold : .regular, color: bold ? CV.text : CV.muted)
            Spacer()
            Text(v).cvText(13, .semibold)
        }
    }
}

/// Computed tips for a route, same rules as a place: from the road estimate, sun times at the finish,
/// documented season, NASA POWER climate, permits, catalogue altitude and the services map.
private struct RouteTips: View {
    let route: DiscoverRoute
    let facts: RouteFacts
    let climate: PlaceInfo.Climate?
    let permitStates: [String]
    let origin: String?
    @State private var endFuel: NearbyServicesRepository.Result?

    struct Tip { var symbol: String; var tint: Color; var title: String; var detail: String }

    var body: some View {
        let list = tips
        Group {
            if !list.isEmpty {
                PlaceSection(title: "Plan your ride", symbol: "checklist", tint: Hue.sage) {
                    VStack(alignment: .leading, spacing: 16) {
                        ForEach(Array(list.enumerated()), id: \.offset) { _, t in
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: t.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(t.tint)
                                    .frame(width: 30, height: 30).background(t.tint.opacity(0.14), in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.title).cvText(15, .semibold).fixedSize(horizontal: false, vertical: true)
                                    Text(t.detail).cvText(13, color: CV.muted, lineHeight: 18).fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
        .task(id: route.id) {
            guard case .found(let r, _) = await NearbyServicesRepository.shared.lookup(center: route.end.coord, categories: [.fuel], minimum: 1, perCategory: 2) else { return }
            endFuel = r.min { $0.distanceKm < $1.distanceKm }
        }
    }

    private var tips: [Tip] {
        var out: [Tip] = []
        let tf = Date.FormatStyle(date: .omitted, time: .shortened)
        if let e = route.estimate {
            let stops = SegmentAwareRoutingCalibrator.calculatePlannedStops(saddleDurationSeconds: e.durationS, roadDistanceKm: e.distanceM / 1000, pacing: .balanced)
            let ride = e.durationS + stops.totalStopsDuration
            if ride < 10 * 3600, let sun = SunTimes.today(at: route.end.coord) {
                let leave = sun.set.addingTimeInterval(-ride)
                if leave > sun.rise {
                    out.append(.init(symbol: "clock", tint: Hue.ember, title: "Start from \(route.start.shortName) by \(leave.formatted(tf))",
                                     detail: "About \(e.durationText) of riding plus planned stops gets you to \(route.end.shortName) before sunset at \(sun.set.formatted(tf))."))
                } else {
                    out.append(.init(symbol: "sunrise", tint: Hue.ember, title: "Start at first light",
                                     detail: "With stops this is longer than today's daylight at \(route.end.shortName) (sunrise \(sun.rise.formatted(tf)), sunset \(sun.set.formatted(tf)))."))
                }
            } else if facts.days > 1 {
                out.append(.init(symbol: "bed.double", tint: Hue.ember, title: "Plan \(facts.days) riding days",
                                 detail: "About \(e.durationText) of riding in all — around six hours in the saddle a day."))
            }
        }
        if let s = route.season {
            out.append(.init(symbol: facts.openNow ? "checkmark.circle" : "xmark.octagon", tint: facts.openNow ? Hue.sage : Hue.rose,
                             title: facts.openNow ? "Road usually open this month" : "Road usually closed this month",
                             detail: "\(s). Check current road status before you go."))
        }
        if let c = climate {
            let i = Calendar.current.component(.month, from: .now) - 1, m = c.months[i]
            let name = Calendar.current.monthSymbols[i], t = Int(m.temp.rounded()), r = Int(m.rainMM.rounded())
            switch m.rating {
            case .best: out.append(.init(symbol: "sun.max", tint: Hue.sage, title: "\(name) is a great month for this ride", detail: "Mid-route it's usually around \(t)° with \(r) mm of rain all month."))
            case .fair: out.append(.init(symbol: "cloud.sun", tint: Hue.honey, title: "\(name) is okay for this ride", detail: "Mid-route it's usually around \(t)° with \(r) mm of rain\(m.reason.map { " — \($0)" } ?? "")."))
            case .avoid:
                let better = c.ranges(.best).first ?? c.ranges(.fair).first
                out.append(.init(symbol: "exclamationmark.triangle", tint: Hue.rose, title: "\(name) is a hard month for this ride",
                                 detail: (m.reason.map { "Expect \($0) mid-route." } ?? "") + (better.map { " Better: \($0)." } ?? "")))
            }
            if m.rainMM > 90 { out.append(.init(symbol: "cloud.rain", tint: Hue.sky, title: "Pack rain gear", detail: "About \(r) mm of rain falls mid-route in \(name) on average.")) }
            if m.temp < 12 { out.append(.init(symbol: "thermometer.snowflake", tint: Hue.sky, title: "Pack warm layers", detail: "Mid-route averages \(t)° in \(name), colder on the passes and after dark.")) }
        }
        if !permitStates.isEmpty {
            out.append(.init(symbol: "doc.text", tint: Hue.honey, title: "Inner Line Permit needed",
                             detail: "The road enters \(permitStates.joined(separator: " and ")), which requires one for visitors from other states."))
        }
        if let h = facts.highestMetres, h >= 3000 {
            out.append(.init(symbol: "lungs", tint: Hue.rose, title: "Climbs to \(h.formatted()) m",
                             detail: "Thin air up high. Acclimatise before the climb, ride up slowly and stay hydrated."))
        }
        if facts.offRoad {
            out.append(.init(symbol: "road.lanes.curved.right", tint: Hue.ember, title: "Expect off-road sections",
                             detail: "Parts of this road are mapped as unpaved or rough. Allow extra time."))
        }
        if let f = endFuel {
            out.append(.init(symbol: "fuelpump", tint: Hue.honey, title: "Fuel at \(route.end.shortName): \(f.distanceKm < 1 ? "under 1 km" : String(format: "%.0f km", f.distanceKm)) away",
                             detail: f.distanceKm > 15 ? "Fill up before the last stretch." : "Easy to top up when you arrive."))
        }
        return out
    }
}

func heroIcon(_ symbol: String) -> some View {
    Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(CV.text)
        .frame(width: 40, height: 40).liquidGlass(Circle())
}

/// Full-bleed photo (or map) header with back button, actions, and the credit line.
struct DetailHero<Actions: View>: View {
    @Environment(AppState.self) private var app
    var photo: PhotoRef?
    var photos: [PhotoRef] = []
    var coord: Coord?
    var path: [Coord] = []
    var height: CGFloat = 360
    @ViewBuilder var actions: Actions
    @State private var page = 0

    var body: some View {
        let all = photos.isEmpty ? (photo.map { [$0] } ?? []) : photos
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if all.count > 1 {
                    TabView(selection: $page) {
                        ForEach(Array(all.enumerated()), id: \.offset) { i, p in DiscoverImage(photo: p, thumbWidth: 960).tag(i) }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .always))
                } else {
                    DiscoverImage(photo: all.first, coord: coord, path: path, thumbWidth: 960)
                }
            }
            .frame(height: height).frame(maxWidth: .infinity)
            .overlay(LinearGradient(colors: [.black.opacity(0.45), .clear, .clear, CV.bg.opacity(0.7)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
            .overlay(alignment: .top) {
                HStack(spacing: 10) {
                    Button { app.pop() } label: { heroIcon("chevron.left") }.buttonStyle(.plain).accessibilityLabel("Back")
                    Spacer()
                    actions
                }
                .padding(.horizontal, 20).padding(.top, 58)
            }
            .clipped()
            if let activePhoto = all.indices.contains(page) ? all[page] : nil, !activePhoto.credit.isEmpty {
                let licSuffix = activePhoto.license.map { " · \($0)" } ?? ""
                Attribution(text: "Photo: \(activePhoto.credit)\(licSuffix)").padding(.horizontal, 20)
            } else if all.isEmpty && path.isEmpty {
                Attribution(text: "No photo yet — showing its map. We never use stock images for a real place.").padding(.horizontal, 20)
            }
        }
    }
}
