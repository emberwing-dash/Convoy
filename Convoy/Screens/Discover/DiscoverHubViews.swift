// DiscoverHubViews.swift — the dedicated Discover screens: Routes, Scenic Places, Nearby Essentials, and their lists.
// Distances are straight-line from the rider's start (labelled as such); route numbers are the curated road line's.
import SwiftUI
import MapKit

struct DiscoverHubView: View {
    let hub: DiscoverHub
    var body: some View {
        switch hub {
        case .routes: RoutesHubView()
        case .routeShelf(let s): RouteListScreen(eyebrow: "Route collection", title: s.title, subtitle: s.subtitle, symbol: s.symbol, tint: s.tint,
                                                 list: { DiscoverStore.shared.routes(in: s) })
        case .routeRegion(let r): RouteListScreen(eyebrow: r.subtitle, title: "Routes in \(r.title)", subtitle: "Curated rides in this region", symbol: r.symbol, tint: r.tint,
                                                  list: { let all = DiscoverStore.shared.routes.filter { $0.hasGeometry && ExploreRegion.of($0) == r }
                                                          return ([], all.sorted { ($0.estimate?.distanceM ?? 0) < ($1.estimate?.distanceM ?? 0) }) },
                                                  regionMode: true)
        case .scenic: ScenicScreen()
        case .popular: PopularScreen()
        case .weekend: WeekendScreen()
        case .adventure: AdventureScreen()
        case .scenicKind(let k): ScenicListScreen(kind: k, region: nil)
        case .scenicRegion(let r): ScenicListScreen(kind: nil, region: r)
        case .essentials: EssentialsHubView()
        case .essentialGroup(let g): EssentialGroupScreen(group: g)
        }
    }
}

// MARK: - Shared chrome

/// Back button, eyebrow, big title, subtitle and the "From <city>" pill, on the app's contour background.
struct HubHeader: View {
    @Environment(AppState.self) private var app
    let eyebrow: String
    let title: String
    var subtitle: String? = nil
    var symbol: String
    var tint: Color
    var showOrigin = true
    @State private var picking = false
    private var store: DiscoverStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            CircleBackButton { app.pop() }.padding(.bottom, 18)
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(tint)
                Text(eyebrow.uppercased()).cvText(12, .semibold, color: CV.muted, tracking: 1.2)
            }
            Text(title).cvText(30, .bold, tracking: -0.6).padding(.top, 6).fixedSize(horizontal: false, vertical: true)
            if let subtitle { Text(subtitle).cvText(14, color: CV.muted, lineHeight: 19).padding(.top, 4) }
            if showOrigin {
                OriginPill(title: store.origin == nil ? "Choose where you ride from" : "From \(store.originName)") { picking = true }
                    .padding(.top, 14)
            }
        }
        .originPicker(isPresented: $picking)
    }
}

private struct HubScroll<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) { content }
                .padding(.horizontal, 20).padding(.top, 8)
                .padding(.bottom, DiscoverStore.shared.trip.isEmpty ? 60 : 130)
        }
        .scrollIndicators(.hidden)
        .background { TopoBackground(glow: false) }
        .toolbar(.hidden, for: .navigationBar)
        .tripBar()
    }
}

/// Square-ish tile with a coloured icon, a title and a real count line.
struct HubTile: View {
    let title: String
    let detail: String
    let symbol: String
    let tint: Color
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 36, height: 36).background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer(minLength: 0)
                Text(title).cvText(15, .semibold).lineLimit(2).multilineTextAlignment(.leading)
                Text(detail).cvText(12, color: CV.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .leading)
            .padding(14)
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
        }
        .buttonStyle(PressScale())
    }
}

private let twoCols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

// MARK: - Routes hub

struct RoutesHubView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }

    var body: some View {
        let bands = store.routeBands()
        HubScroll {
            HubHeader(eyebrow: "Routes", title: "Roads worth riding", subtitle: "Curated rides with real road lines, nearest to you first.",
                      symbol: "point.topleft.down.to.point.bottomright.curvepath", tint: Hue.periwinkle)
            nearSection(bands)
            collections
            regions
        }
    }

    @ViewBuilder private func nearSection(_ b: (near: [DiscoverRoute], reach: [DiscoverRoute], elsewhere: [DiscoverRoute])) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: store.origin == nil ? "Routes near you" : "Near \(store.originName)",
                          subtitle: store.origin == nil ? nil : "Starting within 150 km")
            if store.origin == nil {
                InfoNote(text: "Choose where you ride from to see routes that start near you.", symbol: "location", boxed: true)
            } else if b.near.isEmpty {
                InfoNote(text: b.reach.isEmpty
                         ? "No curated route starts within 500 km of \(store.originName) yet. We only list roads we've mapped — browse a collection or region below."
                         : "No curated route starts within 150 km of \(store.originName) yet. These are the closest within a day's ride.",
                         symbol: "map", boxed: true)
            }
            ForEach(b.near.prefix(4)) { routeCard($0) }
            if !b.reach.isEmpty {
                Eyebrow(text: b.near.isEmpty ? "Within 500 km" : "Further, within 500 km").padding(.top, 4)
                ForEach(b.reach.prefix(b.near.isEmpty ? 4 : 3)) { routeCard($0) }
            }
        }
    }

    private func routeCard(_ r: DiscoverRoute) -> some View {
        ExploreRouteCard(route: r, fromYou: store.km(to: r.start.coord), saved: app.isSaved(r), onSave: { app.toggleSaved(r) }) {
            app.push(.routeDetail(r.id))
        }
    }

    private var collections: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Collections", subtitle: "Grouped by distance and the kind of road")
            LazyVGrid(columns: twoCols, spacing: 10) {
                ForEach(RouteShelf.allCases) { s in
                    let c = store.routes(in: s)
                    let total = c.near.count + c.elsewhere.count
                    if total > 0 {
                        HubTile(title: s.title, detail: store.origin == nil || c.near.isEmpty ? "\(total) routes" : "\(c.near.count) near you · \(total) total",
                                symbol: s.symbol, tint: s.tint) { app.push(.hub(.routeShelf(s))) }
                    }
                }
            }
        }
    }

    private var regions: some View {
        let counts = Dictionary(grouping: store.routes.filter(\.hasGeometry).compactMap { ExploreRegion.of($0) }, by: { $0 }).mapValues(\.count)
        return VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Browse by region", subtitle: "Explore rides in other parts of India")
            FlowLayout(spacing: 8) {
                ForEach(ExploreRegion.allCases.filter { counts[$0] != nil }) { r in
                    Button { app.push(.hub(.routeRegion(r))) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: r.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(r.tint)
                            Text(r.title).cvText(14, .semibold)
                            Text("\(counts[r] ?? 0)").cvText(12, color: CV.muted, mono: true)
                        }
                        .padding(.horizontal, 14).frame(height: 38)
                        .background(CV.surface, in: Capsule()).overlay(Capsule().strokeBorder(CV.hairline))
                    }
                    .buttonStyle(PressScale())
                }
            }
        }
    }
}

/// A list of routes: "Near you" (start within 500 km) then "Elsewhere in India".
struct RouteListScreen: View {
    @Environment(AppState.self) private var app
    let eyebrow: String, title: String, subtitle: String, symbol: String, tint: Color
    let list: () -> (near: [DiscoverRoute], elsewhere: [DiscoverRoute])
    var regionMode = false
    private var store: DiscoverStore { .shared }

    var body: some View {
        let l = list()
        HubScroll {
            HubHeader(eyebrow: eyebrow, title: title, subtitle: subtitle, symbol: symbol, tint: tint, showOrigin: !regionMode)
            if l.near.isEmpty && l.elsewhere.isEmpty {
                DiscoverStateView(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "No routes here yet",
                                  message: "We only list roads we have mapped end to end.")
            }
            if !l.near.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader(title: "Near \(store.originName)", subtitle: "Starting within 500 km · nearest first")
                    ForEach(l.near) { card($0) }
                }
            }
            if !l.elsewhere.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    if !regionMode {
                        SectionHeader(title: store.origin == nil ? "Across India" : "Elsewhere in India",
                                      subtitle: store.origin == nil ? nil : (l.near.isEmpty ? "None of these start within 500 km of \(store.originName)" : "Further from you"))
                    }
                    ForEach(l.elsewhere) { card($0) }
                }
            }
        }
    }

    private func card(_ r: DiscoverRoute) -> some View {
        ExploreRouteCard(route: r, fromYou: store.km(to: r.start.coord), saved: app.isSaved(r), onSave: { app.toggleSaved(r) }) {
            app.push(.routeDetail(r.id))
        }
    }
}

// MARK: - Scenic hub

struct ScenicHubView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }

    var body: some View {
        let near = store.scenicPlaces(Set(ScenicKind.allCases.flatMap(\.categories)).subtracting([.attraction, .temple]), minimum: 10)
        HubScroll {
            HubHeader(eyebrow: "Scenic places", title: "Views worth the ride", subtitle: "Waterfalls, lakes, passes and more from our nationwide catalogue.",
                      symbol: "mountain.2.fill", tint: Hue.sage)
            if store.origin != nil, !near.items.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader(title: "Closest to you", subtitle: near.radiusKm.map { "Within \(Int($0)) km of \(store.originName)" })
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(near.items.prefix(10)) { p in
                                ScenicCard(place: p, distanceKm: store.km(to: p.coord), saved: app.isSaved(p), onSave: { app.toggleSaved(p) }) {
                                    app.push(.placeDetail(p.id))
                                }
                                .frame(width: 250)
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.horizontal, -20)
                }
            }
            VStack(alignment: .leading, spacing: 14) {
                SectionHeader(title: "By type", subtitle: store.origin == nil ? "Across India" : "Count within 150 km of you")
                LazyVGrid(columns: twoCols, spacing: 10) {
                    ForEach(ScenicKind.allCases) { k in
                        let total = store.places.filter { k.categories.contains($0.category) && !$0.isClosed }.count
                        if total > 0 {
                            HubTile(title: k.title, detail: store.count(k).map { $0 == 0 ? "None within 150 km" : "\($0) near you" } ?? "\(total.formatted()) places",
                                    symbol: k.symbol, tint: k.tint) { app.push(.hub(.scenicKind(k))) }
                        }
                    }
                }
            }
            regionRail
        }
    }

    private var regionRail: some View {
        var best: [ExploreRegion: DiscoverPlace] = [:], count: [ExploreRegion: Int] = [:]
        for p in store.places where !p.category.isService {
            guard let r = ExploreRegion.of(p) else { continue }
            count[r, default: 0] += 1
            if !p.photos.isEmpty, (p.fame ?? 0) > (best[r]?.fame ?? -1) { best[r] = p }
        }
        let regions = ExploreRegion.allCases.filter { (count[$0] ?? 0) > 0 }
        return VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Famous riding regions", subtitle: "Ladakh, Spiti, the Northeast and more")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(regions) { r in
                        Button { app.push(.hub(.scenicRegion(r))) } label: {
                            DiscoverImage(photo: best[r]?.photos.first, coord: best[r]?.coord)
                                .frame(width: 150, height: 190)
                                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom))
                                .overlay(alignment: .bottomLeading) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.title).cvText(17, .bold)
                                        Text("\(count[r] ?? 0) places").cvText(12, color: CV.text.opacity(0.7))
                                    }
                                    .padding(12)
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
                        }
                        .buttonStyle(PressScale())
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
        }
    }
}

/// Places of one scenic type (nearest first) or one region (best known first).
struct ScenicListScreen: View {
    @Environment(AppState.self) private var app
    let kind: ScenicKind?
    let region: ExploreRegion?
    @State private var shown = 20
    @State private var filter: ScenicKind?
    private var store: DiscoverStore { .shared }

    var body: some View {
        let cats = (filter ?? kind).map(\.categories) ?? []
        let list = store.scenicPlaces(cats, region: region)
        let kindsHere: [ScenicKind] = region == nil ? [] : ScenicKind.allCases.filter { k in
            store.places.contains { k.categories.contains($0.category) && ExploreRegion.of($0) == region }
        }
        HubScroll {
            HubHeader(eyebrow: region?.subtitle ?? "Scenic places", title: kind?.title ?? region?.title ?? "Places",
                      subtitle: subtitle(list), symbol: kind?.symbol ?? region?.symbol ?? "mountain.2.fill",
                      tint: kind?.tint ?? region?.tint ?? Hue.sage, showOrigin: region == nil)
            if !kindsHere.isEmpty {
                ChipBar(items: [nil] + kindsHere.map(Optional.some), selection: $filter) { $0?.title ?? "All" }
                    .onChange(of: filter) { shown = 20 }
            }
            if list.items.isEmpty {
                DiscoverStateView(symbol: "mappin.slash", title: "Nothing here yet", message: "Try another type or region.")
            } else {
                LazyVStack(spacing: 16) {
                    ForEach(list.items.prefix(shown)) { p in
                        ScenicCard(place: p, distanceKm: store.km(to: p.coord), showRegion: true, saved: app.isSaved(p), onSave: { app.toggleSaved(p) }) {
                            app.push(.placeDetail(p.id))
                        }
                    }
                    if shown < list.items.count {
                        DiscoverButton(title: "Show more", style: .secondary) { withAnimation(.snappy) { shown += 20 } }
                    }
                }
            }
        }
    }

    private func subtitle(_ l: (items: [DiscoverPlace], radiusKm: Double?)) -> String {
        if region != nil { return "\(l.items.count.formatted()) places · photos and best known first" }
        if let r = l.radiusKm, store.origin != nil { return "\(l.items.count.formatted()) within \(Int(r)) km of \(store.originName) · nearest first" }
        return "\(l.items.count.formatted()) across India · best known first"
    }
}

/// Listing card: photo (or satellite view), category, name, region · distance, one line of description.
struct ScenicCard: View {
    let place: DiscoverPlace
    var distanceKm: Double?
    var showRegion = true
    var saved = false
    var onSave: () -> Void = {}
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                DiscoverImage(photo: place.photos.first, coord: place.coord)
                    .frame(height: 170).frame(maxWidth: .infinity).clipped()
                VStack(alignment: .leading, spacing: 5) {
                    Text(place.name).cvText(18, .bold, tracking: -0.2).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        if showRegion { Text(place.region.components(separatedBy: ", ").joined(separator: " · ")).cvText(13, color: CV.muted).lineLimit(1) }
                        if let d = distanceKm {
                            Text(d < 1 ? "Under 1 km" : "\(Int(d.rounded()).formatted()) km away").cvText(13, .semibold, color: Hue.ember).lineLimit(1)
                                .layoutPriority(1)
                        }
                    }
                    if let line = place.cardDescription {
                        Text(line).cvText(13, color: CV.text.opacity(0.75), lineHeight: 18).lineLimit(2).multilineTextAlignment(.leading).padding(.top, 2)
                    }
                }
                .padding(14)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CV.surface)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(CV.hairline))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressScale())
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                CategoryPill(category: place.category)
                if place.photos.isEmpty { PhotoTag(text: "Satellite", symbol: "globe.asia.australia.fill") }
            }
            .padding(12).allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) { BookmarkButton(saved: saved, action: onSave).padding(6) }
    }
}

extension DiscoverPlace {
    /// A real description line, skipping the catalogue's generic "<Type> in <District>, <State>." placeholders.
    var cardDescription: String? {
        let s = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.hasPrefix("Verified ") else { return nil }
        // Generated placeholders just restate the type and the place's own region ("Lake in West Tripura, Tripura.").
        let generic = s.hasSuffix(" in \(region).") && s.split(separator: " ").count <= region.split(separator: " ").count + 6
        return generic ? nil : s
    }
}

// MARK: - Nearby essentials

struct EssentialsHubView: View {
    @Environment(AppState.self) private var app
    @State private var model = EssentialsModel()
    private var store: DiscoverStore { .shared }

    var body: some View {
        HubScroll {
            HubHeader(eyebrow: "Nearby essentials", title: "Fuel, food & help", symbol: "fuelpump.fill", tint: Hue.ember)
            switch model.state {
            case .noStart:
                InfoNote(text: "Choose where you ride from to see services around you.", symbol: "location", boxed: true)
            case .unavailable:
                DiscoverStateView(symbol: "antenna.radiowaves.left.and.right.slash", title: "Nearby services aren't available right now",
                                  message: "We couldn't reach Convoy's services data. Nothing is shown rather than a guess.",
                                  primary: ("Try again", { Task { await model.load(around: store.origin?.coord, perCategory: 6) } }))
            case .idle, .loading:
                Skeleton(corner: 22).frame(height: 190)
                LazyVGrid(columns: grid, spacing: 10) { ForEach(0..<4, id: \.self) { _ in Skeleton(corner: 18).frame(height: 92) } }
            case .loaded:
                let groups = EssentialGroup.allCases.filter { !model.items($0).isEmpty }
                nearbyMap(groups)
                LazyVGrid(columns: grid, spacing: 10) {
                    ForEach(groups) { g in tile(g) }
                }
                ForEach(groups.prefix(4)) { g in section(g) }
                let missing = EssentialGroup.allCases.filter { model.items($0).isEmpty }
                VStack(alignment: .leading, spacing: 6) {
                    if !missing.isEmpty {
                        Text("None found within \(Int(model.radiusKm)) km: \(missing.map(\.title).joined(separator: ", ")).").cvText(12, color: CV.dim)
                    }
                    Attribution(text: "Service data © OpenStreetMap contributors (ODbL). Distances are straight-line.")
                }
            }
        }
        .task(id: store.origin?.coord) { await model.load(around: store.origin?.coord, perCategory: 6, minimum: 40) }
    }

    private let grid = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    /// The start and the single nearest of each kind, on a small dark map.
    private func nearbyMap(_ groups: [EssentialGroup]) -> some View {
        let nearest = groups.compactMap { g in model.items(g).first.map { (g, $0) } }
        let center = store.origin?.coord ?? nearest.first?.1.place.coord ?? Coord(lat: 0, lon: 0)
        // Frame the nearest services around the start, then keep only pins that don't touch.
        let reach = max(0.6, (nearest.map(\.1.distanceKm).max() ?? 1) * 1.25)
        let span = reach / 111 * 2
        var pins: [(EssentialGroup, NearbyServicesRepository.Result)] = []
        for n in nearest where !pins.contains(where: {
            abs($0.1.place.coord.lat - n.1.place.coord.lat) < span * 0.09 && abs($0.1.place.coord.lon - n.1.place.coord.lon) < span * 0.12
        }) && abs(center.lat - n.1.place.coord.lat) + abs(center.lon - n.1.place.coord.lon) > span * 0.06 { pins.append(n) }
        let region = MKCoordinateRegion(center: center.cl, span: .init(latitudeDelta: span, longitudeDelta: span))
        return Map(initialPosition: .region(region), interactionModes: []) {
            if let o = store.origin {
                Annotation("", coordinate: o.coord.cl) {
                    Circle().fill(Hue.sky).frame(width: 14, height: 14).overlay(Circle().strokeBorder(.white, lineWidth: 3))
                }
            }
            ForEach(pins, id: \.1.place.id) { g, r in
                Annotation("", coordinate: r.place.coord.cl) {
                    Image(systemName: g.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 28, height: 28).background(g.tint, in: Circle())
                        .overlay(Circle().strokeBorder(.white, lineWidth: 2)).shadow(color: .black.opacity(0.4), radius: 3)
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .environment(\.colorScheme, .dark)
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            Text("Within \(Int(model.radiusKm)) km of \(store.originName)").cvText(12, .semibold, color: CV.text, inter: true)
                .padding(.horizontal, 10).frame(height: 26).liquidGlass(Capsule(), interactive: false).padding(10)
        }
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(CV.hairline))
    }

    /// One kind of service: icon, name, and how far the nearest one is.
    private func tile(_ g: EssentialGroup) -> some View {
        let items = model.items(g)
        return Button { app.push(.hub(.essentialGroup(g))) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Image(systemName: g.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(g.tint)
                        .frame(width: 34, height: 34).background(g.tint.opacity(0.16), in: Circle())
                    Spacer()
                    Text("\(items.count)").cvText(12, .semibold, color: CV.dim, inter: true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(g.title).cvText(14, .semibold, color: CV.text, inter: true).lineLimit(1).minimumScaleFactor(0.85)
                    if let d = items.first?.distanceKm {
                        Text("Nearest \(Self.distance(d))").cvText(12, color: CV.muted, inter: true)
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
        }
        .buttonStyle(PressScale())
    }

    private func section(_ g: EssentialGroup) -> some View {
        let items = model.items(g)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Nearest \(g.title.lowercased())").cvText(17, .bold, color: CV.text, inter: true)
                Spacer()
                Button { app.push(.hub(.essentialGroup(g))) } label: {
                    Text("See all").cvText(13, .semibold, color: g.tint, inter: true)
                }
                .buttonStyle(.plain)
            }
            VStack(spacing: 0) {
                ForEach(Array(items.prefix(3).enumerated()), id: \.element.place.id) { i, r in
                    if i > 0 { Divider().overlay(CV.hairline).padding(.leading, 62) }
                    ServiceRow(result: r, tint: g.tint)
                }
            }
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
        }
    }

    static func distance(_ km: Double) -> String { km < 1 ? "\(Int(km * 1000)) m" : String(format: "%.1f km", km) }
}

struct EssentialGroupScreen: View {
    let group: EssentialGroup
    @State private var model = EssentialsModel()
    @State private var sub: PlaceCategory?
    private var store: DiscoverStore { .shared }

    var body: some View {
        HubScroll {
            HubHeader(eyebrow: "Nearby essentials", title: group.title, symbol: group.symbol, tint: group.tint)
            if group.categories.count > 1 {
                ChipBar(items: [nil] + group.categories.map(Optional.some), selection: $sub) { $0?.plural ?? "All" }
            }
            switch model.state {
            case .noStart: InfoNote(text: "Choose where you ride from to see services around you.", symbol: "location", boxed: true)
            case .unavailable:
                DiscoverStateView(symbol: "antenna.radiowaves.left.and.right.slash", title: "Nearby services aren't available right now",
                                  message: "We couldn't reach Convoy's services data. Nothing is shown rather than a guess.")
            case .idle, .loading: VStack(spacing: 10) { ForEach(0..<6, id: \.self) { _ in Skeleton().frame(height: 64) } }
            case .loaded:
                let items = model.items(group).filter { sub == nil || $0.place.category == sub }
                if items.isEmpty {
                    DiscoverStateView(symbol: group.symbol, title: "None found nearby", message: "Nothing of this type within \(Int(model.radiusKm)) km in OpenStreetMap.")
                } else {
                    Text("\(items.count) within \(Int(model.radiusKm)) km of \(store.originName) · nearest first").cvText(12, color: CV.dim)
                    VStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.place.id) { i, r in
                            if i > 0 { Divider().overlay(CV.hairline).padding(.leading, 62) }
                            ServiceRow(result: r, tint: group.tint)
                        }
                    }
                    .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
                    Attribution(text: "© OpenStreetMap contributors (ODbL)")
                }
            }
        }
        .task(id: store.origin?.coord) { await model.load(around: store.origin?.coord, groups: [group], perCategory: 40, minimum: 15) }
    }
}

/// One OSM service: icon, name (or its type when unnamed), type · facts, distance, open in Maps.
struct ServiceRow: View {
    let result: NearbyServicesRepository.Result
    let tint: Color
    var body: some View {
        let p = result.place
        let facts = p.facts.filter { ["Brand", "Hours", "Cuisine", "Diesel", "Type 2 sockets", "CCS sockets"].contains($0.label) }
            .prefix(2).map { $0.label == "Hours" ? $0.value : "\($0.label == "Brand" ? "" : $0.label + ": ")\($0.value)" }
        Button { open(p) } label: {
            HStack(spacing: 12) {
                Image(systemName: p.category.symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 36, height: 36).background(tint.opacity(0.16), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name.isEmpty ? p.category.label : p.name).cvText(15, .semibold).lineLimit(1)
                    Text(([p.category.label] + facts).joined(separator: " · ")).cvText(12, color: CV.muted).lineLimit(1)
                }
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    Image(systemName: "location.north.fill").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(45))
                    Text(EssentialsHubView.distance(result.distanceKm)).cvText(12, .semibold, color: CV.text, mono: true)
                }
                .foregroundStyle(tint)
                .padding(.horizontal, 9).frame(height: 26)
                .background(tint.opacity(0.14), in: Capsule())
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens in Maps")
    }

    private func open(_ p: DiscoverPlace) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: p.coord.cl))
        item.name = p.name.isEmpty ? p.category.label : p.name
        item.openInMaps()
    }
}
