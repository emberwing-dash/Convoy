// ScenicSurpriseViews.swift — D10/D11 Scenic, D12/D13 Surprise me.
import SwiftUI

// MARK: - D10 · Scenic landing

struct ScenicView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    @State private var pickingOrigin = false

    var body: some View {
        DiscoverScroll(bottomInset: store.trip.isEmpty ? 40 : 110) {
            HStack {
                CircleBackButton { app.pop() }
                Spacer()
                OriginPill(title: store.origin == nil ? "Choose a start" : "From \(store.originName)") { pickingOrigin = true }
            }
            .padding(.top, 8).padding(.bottom, 18)
            Eyebrow(text: "Scenic", color: CV.accent)
            Text("Ride for the view").cvText(30, .bold, tracking: -0.5, inter: true).padding(.top, 6)
            Text("Collections of real places and roads, picked for what you'll see.").cvText(14, color: CV.muted, inter: true).padding(.top, 4)
            OfflineBanner().padding(.top, 14)

            if let featured = store.collections.first {
                Button { app.push(.scenicCollection(featured.id)) } label: {
                    DiscoverImage(photo: featured.photo).frame(height: 380).frame(maxWidth: .infinity)
                        .overlay(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom))
                        .overlay(alignment: .bottomLeading) {
                            VStack(alignment: .leading, spacing: 4) {
                                Eyebrow(text: "Featured collection", color: CV.text.opacity(0.8))
                                Text(featured.title).cvText(28, .bold, inter: true)
                                Text("\(featured.subtitle) · \(count(featured))").cvText(13, color: CV.text.opacity(0.85), inter: true)
                            }
                            .multilineTextAlignment(.leading).padding(18)
                        }
                        .overlay(alignment: .topTrailing) {
                            Text("Open").cvText(15, .semibold, color: CV.onAccent, inter: true).padding(.horizontal, 18).frame(height: 38)
                                .background(CV.accent, in: Capsule()).padding(16)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(PressScale())
                .padding(.top, 18)
            } else if store.phase == .loading {
                Skeleton().frame(height: 380).padding(.top, 18)
            }

            if store.collections.count > 1 {
                Text("Collections").cvText(19, .semibold, inter: true).padding(.top, 28).padding(.bottom, 12)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(store.collections.dropFirst()) { c in
                        CategoryTile(title: c.title, subtitle: c.subtitle, symbol: c.symbol, photo: c.photo, height: 180) {
                            app.push(.scenicCollection(c.id))
                        }
                    }
                }
            }

            let near = store.placesNear(Set(PlaceCategory.allCases.filter { $0.scenicWeight >= 0.8 }), minimum: 4)
            if store.origin != nil && !near.items.isEmpty {
                SectionHeader(title: "Scenic near you", subtitle: near.radiusKm.map { "Within \(Int($0)) km of \(store.originName)" }) {
                    app.push(.discoverPlaces)
                }
                .padding(.top, 28).padding(.bottom, 12)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(near.items) { p in
                            PlaceCard(place: p, rideLine: store.rideLine(p), width: 160, height: 220,
                                      saved: app.isSaved(p), onSave: { app.toggleSaved(p) }) { app.push(.placeDetail(p.id)) }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, -20)
            }
        }
        .originPicker(isPresented: $pickingOrigin)
        .tripBar()
    }

    private func count(_ c: ScenicCollection) -> String {
        let p = c.placeIds.count, r = c.routeIds.count
        return [p > 0 ? "\(p) \(p == 1 ? "place" : "places")" : nil, r > 0 ? "\(r) \(r == 1 ? "route" : "routes")" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - D11 · Collection

struct ScenicCollectionView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    let id: String
    @State private var scope = "All"

    var body: some View {
        if let c = store.collection(id) {
            content(c)
        } else {
            DiscoverScroll {
                DiscoverHeader(title: "Collection").padding(.top, 8)
                DiscoverStateView(symbol: "mountain.2", title: "Collection not available", message: "Try another collection from Scenic.")
            }
        }
    }

    private func content(_ c: ScenicCollection) -> some View {
        let places = c.placeIds.compactMap(store.place)
        let routes = c.routeIds.compactMap(store.route)
        // Each photo appears once per collection: the cover first, then places, then routes.
        // A repeat (e.g. Kolli Hills the place and Kolli hairpins the road) shows its map instead.
        var seen: Set<PhotoRef.Source> = []
        if let cover = c.photo?.source { seen.insert(cover) }
        var mapPlaces: Set<String> = [], mapRoutes: Set<String> = []
        for p in places { if let src = p.photos.first?.source { if !seen.insert(src).inserted { mapPlaces.insert(p.id) } } }
        for r in routes { if let src = r.photos.first?.source { if !seen.insert(src).inserted { mapRoutes.insert(r.id) } } }
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DetailHero(photo: c.photo, height: 300) {
                    ShareLink(item: "\(c.title) — a Convoy scenic collection") { heroIcon("square.and.arrow.up") }
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        Eyebrow(text: "Scenic collection", color: CV.accent)
                        Text(c.title).cvText(30, .bold, tracking: -0.5, inter: true)
                        Text(store.origin == nil ? c.subtitle : "\(c.subtitle) — from \(store.originName).")
                            .cvText(14, color: CV.text.opacity(0.85), inter: true)
                    }
                    .padding(.horizontal, 20).padding(.bottom, 30)
                }
                VStack(alignment: .leading, spacing: 16) {
                    if !places.isEmpty && !routes.isEmpty {
                        ChipBar(items: ["All", "Places", "Routes"], selection: $scope) { $0 }
                    }
                    if scope != "Routes" {
                        ForEach(places) { p in
                            VStack(alignment: .leading, spacing: 8) {
                                PlaceCard(place: p, rideLine: store.rideLine(p), width: nil, height: 250,
                                          saved: app.isSaved(p), showMap: mapPlaces.contains(p.id),
                                          onSave: { app.toggleSaved(p) }) { app.push(.placeDetail(p.id)) }
                                reason(c.reasons[p.id])
                            }
                        }
                    }
                    if scope != "Places" {
                        ForEach(routes) { r in
                            VStack(alignment: .leading, spacing: 8) {
                                RouteCard(route: r, width: nil, photoHeight: 170, saved: app.isSaved(r), showMap: mapRoutes.contains(r.id),
                                          onSave: { app.toggleSaved(r) }) {
                                    app.push(.routeDetail(r.id))
                                }
                                reason(c.reasons[r.id])
                            }
                        }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 16)
            }
            .padding(.bottom, store.trip.isEmpty ? 40 : 110)
        }
        .scrollIndicators(.hidden)
        .background { TopoBackground(glow: false) }
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .tripBar()
    }

    @ViewBuilder private func reason(_ text: String?) -> some View {
        if let text {
            Label(text, systemImage: "sun.horizon").font(.system(size: 12)).foregroundStyle(CV.muted)
        }
    }
}

// MARK: - D13 · Surprise me · feed

struct SurpriseFeedView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    @State var mode: SurpriseMode
    @State private var seed = UInt64.random(in: 1...UInt64.max)
    @State private var items: [DiscoverItem] = []
    @State private var current: String?
    @State private var toast: (text: String, undo: () -> Void)?
    @State private var pickingOrigin = false

    init(mode: SurpriseMode) { _mode = State(initialValue: mode) }

    var body: some View {
        ZStack(alignment: .top) {
            TopoBackground(glow: false)
            if items.isEmpty {
                VStack {
                    Spacer()
                    DiscoverStateView(symbol: "sparkles", title: store.phase == .loading ? "Finding somewhere new…" : "You've seen everything here",
                                      message: "Pick another mode above, or come back later — skipped places return after 30 days.",
                                      primary: ("Try Anywhere", { mode = .anywhere; reload() }))
                    Spacer()
                }
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(items) { item in
                            page(item).containerRelativeFrame([.horizontal, .vertical]).id(item.id)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: $current)
                .scrollIndicators(.hidden)
                .ignoresSafeArea()
            }
            topBar
        }
        .toolbar(.hidden, for: .navigationBar)
        .task(id: store.phase) { if items.isEmpty { reload() } }
        .onChange(of: current) { _, id in if let id { store.viewed(String(id.dropFirst(2))) } }
    }

    private func reload() {
        withAnimation(.snappy) { items = store.surpriseFeed(mode, seed: seed) }
        current = items.first?.id
    }

    /// Close button, then the modes as glass chips: picking one reloads the feed right here.
    private var topBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                HStack {
                    CircleBackButton(symbol: "xmark") { app.pop() }
                    Spacer()
                }
                modeMenu
            }
            if let toast {
                HStack(spacing: 10) {
                    Image(systemName: "bookmark.fill").foregroundStyle(Hue.honey)
                    Text(toast.text).cvText(14, .semibold, color: CV.text, inter: true)
                    Button("Undo") { toast.undo(); self.toast = nil }.cvText(14, .bold, color: Hue.honey, inter: true)
                }
                .padding(.horizontal, 16).frame(height: 42).liquidGlass(Capsule())
                .frame(maxWidth: .infinity)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.horizontal, 20).padding(.top, 8)
        .animation(.snappy, value: toast?.text)
        .originPicker(isPresented: $pickingOrigin)
    }

    /// One glass capsule showing the current mode; tapping it drops down the list of modes.
    private var modeMenu: some View {
        Menu {
            Picker("Mode", selection: Binding(get: { mode }, set: { pick($0) })) {
                ForEach([SurpriseMode.mixed, .nearMe, .scenic, .weekend, .anywhere]) { m in
                    Label(m.title, systemImage: m.symbol).tag(m)
                }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: mode.symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(Hue.honey)
                Text(mode.title).cvText(15, .semibold, color: CV.text, inter: true)
                    .contentTransition(.opacity)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(CV.text.opacity(0.7))
            }
            .padding(.horizontal, 18).frame(height: 44)
            .liquidGlass(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        .animation(.snappy, value: mode)
    }

    private func pick(_ m: SurpriseMode) {
        if m != .anywhere && store.origin == nil { pickingOrigin = true; return }
        guard m != mode else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        mode = m
        UserDefaults.standard.set(m.rawValue, forKey: "discover.surpriseMode")
        reload()
    }

    @ViewBuilder private func page(_ item: DiscoverItem) -> some View {
        let (photo, coord, kind, symbol, title, subtitle, line, saved): (PhotoRef?, Coord, String, String, String, String, String, Bool) = switch item {
        case .place(let p): (p.photos.first, p.coord, p.category.label, p.category.symbol, p.name, p.region, store.rideLine(p) + fromText, app.isSaved(p))
        case .route(let r): (r.photos.first, r.end.coord, "Route", "point.topleft.down.to.point.bottomright.curvepath.fill", r.title, r.fromTo, r.rowLine, app.isSaved(r))
        }
        ZStack(alignment: .bottom) {
            DiscoverImage(photo: photo, coord: coord, thumbWidth: 960).ignoresSafeArea()
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0), .init(color: .clear, location: 0.22),
                                   .init(color: .clear, location: 0.45), .init(color: .black.opacity(0.92), location: 1)],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(kind, systemImage: symbol)
                            .font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.text)
                            .padding(.horizontal, 10).frame(height: 26).liquidGlass(Capsule(), interactive: false)
                        Text(title).cvText(32, .bold, tracking: -0.6, inter: true).lineLimit(2).minimumScaleFactor(0.8)
                        Text(subtitle).cvText(15, color: CV.text.opacity(0.8), inter: true).lineLimit(1)
                        HStack(spacing: 6) {
                            Image(systemName: "motorcycle").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hue.sky)
                            Text(line).cvText(14, .semibold, color: CV.text, inter: true).lineLimit(1)
                        }
                        if let why = store.reason(for: item) {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles").font(.system(size: 11)).foregroundStyle(Hue.honey)
                                Text(why).cvText(12, color: CV.text.opacity(0.75), inter: true).lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    VStack(spacing: 12) {
                        rail(saved ? "bookmark.fill" : "bookmark", tint: saved ? Hue.honey : CV.text) { save(item) }
                            .accessibilityLabel(saved ? "Saved" : "Save")
                        ShareLink(item: "\(title) — \(subtitle) on Convoy") { railIcon("square.and.arrow.up", tint: CV.text) }
                            .accessibilityLabel("Share")
                        rail("shuffle", tint: CV.text) { seed &+= 1; reload() }.accessibilityLabel("Shuffle")
                    }
                }
                if let credit = photo?.credit, !credit.isEmpty { Attribution(text: credit) }
                HStack(spacing: 10) {
                    Button { skip(item) } label: {
                        Image(systemName: "xmark").font(.system(size: 16, weight: .bold)).foregroundStyle(CV.text)
                            .frame(width: 52, height: 52).liquidGlass(Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Skip — show less like this")
                    Button {
                        switch item { case .place(let p): app.push(.placeDetail(p.id)); case .route(let r): app.push(.routeDetail(r.id)) }
                    } label: {
                        Text("Details").cvText(15, .semibold, color: CV.text, inter: true)
                            .frame(maxWidth: .infinity).frame(height: 52).liquidGlass(Capsule())
                    }
                    .buttonStyle(.plain)
                    Button {
                        switch item { case .place(let p): app.push(.planHandoff(.place(p.id))); case .route(let r): app.push(.planHandoff(.route(r.id))) }
                    } label: {
                        Label("Plan ride", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(CV.onAccent)
                            .frame(maxWidth: .infinity).frame(height: 52)
                            .background(Color.white, in: Capsule())
                    }
                    .buttonStyle(PressScale())
                }
                if item.id == items.first?.id {
                    Label("Swipe up for the next one", systemImage: "chevron.up").font(.system(size: 11, weight: .medium))
                        .foregroundStyle(CV.muted).frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
            .safeAreaPadding(.bottom)
        }
    }

    private var fromText: String {
        guard mode != .anywhere, let o = store.origin else { return "" }
        return " from \(o.name.components(separatedBy: ",")[0])"
    }

    private func rail(_ symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { railIcon(symbol, tint: tint) }.buttonStyle(.plain)
    }

    private func railIcon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint)
            .frame(width: 48, height: 48).liquidGlass(Circle())
    }

    private func save(_ item: DiscoverItem) {
        switch item {
        case .place(let p):
            let wasSaved = app.isSaved(p); app.toggleSaved(p)
            if !wasSaved { showToast { if app.isSaved(p) { app.toggleSaved(p) } } }
        case .route(let r):
            let wasSaved = app.isSaved(r); app.toggleSaved(r)
            if !wasSaved { showToast { if app.isSaved(r) { app.toggleSaved(r) } } }
        }
    }

    private func showToast(undo: @escaping () -> Void) {
        toast = ("Saved", undo)
        Task { try? await Task.sleep(for: .seconds(3)); toast = nil }
    }

    /// Skip = hide for 30 days and move on.
    private func skip(_ item: DiscoverItem) {
        let id: String = switch item { case .place(let p): p.id; case .route(let r): r.id }
        store.skip(id)
        guard let i = items.firstIndex(of: item) else { return }
        withAnimation(.snappy) {
            items.remove(at: i)
            current = items.indices.contains(i) ? items[i].id : items.last?.id
        }
    }
}
