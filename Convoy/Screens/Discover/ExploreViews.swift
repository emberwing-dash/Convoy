// ExploreViews.swift — Discover lists: Places | Routes, "Near you" + riding regions.
// Every number shown is real: straight-line distance from the rider's start, Apple Maps road distance and drive
// time for routes, counts from the catalogue. Places without a photo show satellite imagery of the spot.
import SwiftUI

enum ExploreScope: Hashable {
    case scenic, places, routes
    case region(ExploreRegion)

    var eyebrow: String {
        switch self {
        case .scenic: "Scenic"
        case .places: "Places"
        case .routes: "Routes"
        case .region(let r): r.subtitle
        }
    }
    var title: String {
        switch self {
        case .scenic: "Views, lakes and wild places"
        case .places: "Destinations worth the ride"
        case .routes: "Roads built for riding"
        case .region(let r): r.title
        }
    }
    var symbol: String {
        switch self {
        case .scenic: "mountain.2.fill"
        case .places: "mappin.and.ellipse"
        case .routes: "point.topleft.down.to.point.bottomright.curvepath"
        case .region(let r): r.symbol
        }
    }
}

enum ExploreChip: Hashable { case nearYou, region(ExploreRegion) }

struct ExploreView: View {
    let scope: ExploreScope
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    @State private var tab: Tab = .places
    @State private var chip: ExploreChip = .nearYou
    @State private var shown = 20
    @State private var pickingOrigin = false
    enum Tab: String, CaseIterable { case places = "Places", routes = "Routes" }

    init(scope: ExploreScope) {
        self.scope = scope
        _tab = State(initialValue: scope == .routes ? .routes : .places)
        if case .region(let r) = scope { _chip = State(initialValue: .region(r)) }
    }

    var body: some View {
        let places = placeList, routes = routeList
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero(places: places.items, routes: routes.items)
                VStack(alignment: .leading, spacing: 16) {
                    tabs
                    chips
                    countLine(tab == .places ? places.items.count : routes.items.count, note: tab == .places ? places.note : routes.note)
                    if chip == .nearYou && store.origin == nil {
                        setStartCard
                    } else if tab == .places {
                        placeColumn(places.items)
                    } else {
                        routeColumn(routes.items)
                    }
                }
                .padding(.horizontal, 20).padding(.top, 18)
            }
            .padding(.bottom, store.trip.isEmpty ? 60 : 130)
        }
        .scrollIndicators(.hidden)
        .background(CV.bg)
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .originPicker(isPresented: $pickingOrigin)
        .tripBar()
        .onChange(of: chip) { shown = 20 }
        .onChange(of: tab) { shown = 20 }
    }

    // MARK: Data

    private var placePool: [DiscoverPlace] {
        store.places.filter { p in
            guard !p.isClosed, !p.category.isService else { return false }
            switch scope {
            case .scenic: return p.category.scenicWeight >= 0.6
            default: return true
            }
        }
    }

    private func km(_ c: Coord) -> Double? { store.origin.map { c.distanceKm(to: $0.coord) } }

    private var placeList: (items: [DiscoverPlace], note: String) {
        switch chip {
        case .nearYou:
            guard store.origin != nil else { return ([], "") }
            let pool = placePool.map { ($0, km($0.coord) ?? .infinity) }
            for r in [100.0, 250, 500, 1000, 3000] {
                let near = pool.filter { $0.1 <= r }
                if near.count >= 20 || r == 3000 {
                    // Photos first within each 10 km band, so the list opens on real pictures.
                    let items = near.sorted { a, b in
                        let (ba, bb) = (Int(a.1 / 10), Int(b.1 / 10))
                        return ba != bb ? ba < bb : (!a.0.photos.isEmpty && b.0.photos.isEmpty) || (a.0.photos.isEmpty == b.0.photos.isEmpty && a.1 < b.1)
                    }.map(\.0)
                    return (items, "within \(Int(r)) km · nearest first")
                }
            }
            return ([], "")
        case .region(let r):
            let items = placePool.filter { ExploreRegion.of($0) == r }
                .sorted { a, b in
                    let (fa, fb) = (a.fame ?? 0, b.fame ?? 0)
                    if (a.photos.isEmpty) != (b.photos.isEmpty) { return !a.photos.isEmpty }
                    return fa != fb ? fa > fb : a.name < b.name
                }
            return (items, "in \(r.title) · best known first")
        }
    }

    private var routeList: (items: [DiscoverRoute], note: String) {
        let pool = store.routes.filter(\.hasGeometry)
        switch chip {
        case .nearYou:
            guard let o = store.origin else { return ([], "") }
            let items = pool.sorted { $0.start.coord.distanceKm(to: o.coord) < $1.start.coord.distanceKm(to: o.coord) }
            return (items, "starting nearest to \(store.originName)")
        case .region(let r):
            let items = pool.filter { ExploreRegion.of($0) == r }.sorted { ($0.estimate?.distanceM ?? 0) > ($1.estimate?.distanceM ?? 0) }
            return (items, "in \(r.title)")
        }
    }

    // MARK: Header

    private func hero(places: [DiscoverPlace], routes: [DiscoverRoute]) -> some View {
        let photo = places.lazy.compactMap(\.photos.first).first
        return ZStack(alignment: .bottomLeading) {
            Group {
                if tab == .routes, let r = routes.first {
                    MapThumb(center: r.end.coord, path: r.geometry, pin: true)
                } else if let photo {
                    DiscoverImage(photo: photo, coord: places.first?.coord)
                } else {
                    LinearGradient(colors: [CV.surface, CV.bg], startPoint: .top, endPoint: .bottom)
                }
            }
            .frame(height: 300).frame(maxWidth: .infinity).clipped()
            .overlay(LinearGradient(colors: [.black.opacity(0.35), .clear, CV.bg], startPoint: .top, endPoint: .bottom))

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: scope.symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(Hue.ember)
                    Text(scope.eyebrow.uppercased()).cvText(12, .semibold, color: CV.text.opacity(0.85), tracking: 1.4)
                }
                Text(scope.title).cvText(32, .bold, tracking: -0.6).lineLimit(2).minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 20).padding(.bottom, 8)
        }
        .overlay(alignment: .topLeading) {
            Button { app.pop() } label: { heroIcon("chevron.left") }
                .buttonStyle(.plain).padding(.leading, 16).padding(.top, 58)
                .accessibilityLabel("Back")
        }
    }

    private var tabs: some View {
        HStack(spacing: 4) {
            ForEach(Tab.allCases, id: \.self) { t in
                Button { withAnimation(.snappy) { tab = t } } label: {
                    Label(t.rawValue, systemImage: t == .places ? "mappin.and.ellipse" : "point.topleft.down.to.point.bottomright.curvepath")
                        .cvText(15, .semibold, color: tab == t ? CV.onAccent : CV.muted)
                        .frame(maxWidth: .infinity).frame(height: 42)
                        .background(tab == t ? Hue.ember : .clear, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(CV.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(CV.hairline))
        .sensoryFeedback(.selection, trigger: tab)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chipView(.nearYou, title: "Near you", symbol: "location.fill", tint: Hue.ember)
                ForEach(ExploreRegion.allCases) { r in chipView(.region(r), title: r.title, symbol: r.symbol, tint: r.tint) }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
    }

    private func chipView(_ c: ExploreChip, title: String, symbol: String, tint: Color) -> some View {
        let on = chip == c
        return Button { withAnimation(.snappy) { chip = c } } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(on ? CV.onAccent : tint)
                Text(title).cvText(14, .semibold, color: on ? CV.onAccent : CV.text)
            }
            .padding(.horizontal, 14).frame(height: 36)
            .background(on ? CV.accent : CV.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(on ? .clear : CV.hairline))
        }
        .buttonStyle(.plain)
    }

    private func countLine(_ total: Int, note: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if total > 0 {
                Text("\(min(shown, total)) of \(total)").cvText(14, .bold, mono: true)
                Text("\(tab == .places ? "places" : "routes") · \(note)".uppercased()).cvText(11, .semibold, color: CV.muted, tracking: 0.8)
                    .lineLimit(2)
            }
            Spacer()
            if case .region = chip {
                Button("Near you") { withAnimation(.snappy) { chip = .nearYou } }.cvText(12, .semibold, color: Hue.ember).buttonStyle(.plain)
            } else if store.origin != nil {
                Button { pickingOrigin = true } label: { Label("From \(store.originName)", systemImage: "location.fill") }
                    .cvText(12, .semibold, color: Hue.ember).buttonStyle(.plain).lineLimit(1)
            }
        }
    }

    private var setStartCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            IconBadge(symbol: "location.fill", color: Hue.ember, size: 44)
            Text("Where do you ride from?").cvText(20, .bold)
            Text("Set a start to see places and routes nearest to you, with real distances. Or pick a region above.")
                .cvText(14, color: CV.muted, lineHeight: 20)
            DiscoverButton(title: "Set my start", symbol: "location", style: .primary) { pickingOrigin = true }.padding(.top, 4)
        }
        .padding(18)
        .background(CV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    // MARK: Lists

    @ViewBuilder private func placeColumn(_ items: [DiscoverPlace]) -> some View {
        if items.isEmpty {
            DiscoverStateView(symbol: "mappin.slash", title: "Nothing here yet", message: "Try another region or widen your start.")
        } else {
            LazyVStack(spacing: 14) {
                ForEach(items.prefix(shown)) { p in
                    ExplorePlaceCard(place: p, distance: distanceText(p), saved: app.isSaved(p), onSave: { app.toggleSaved(p) }) {
                        app.push(.placeDetail(p.id))
                    }
                }
                moreButton(total: items.count)
            }
        }
    }

    @ViewBuilder private func routeColumn(_ items: [DiscoverRoute]) -> some View {
        if items.isEmpty {
            DiscoverStateView(symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "No routes here yet",
                              message: "We're adding famous rides region by region. Try Near you or another region.")
        } else {
            LazyVStack(spacing: 14) {
                ForEach(items.prefix(shown)) { r in
                    ExploreRouteCard(route: r, fromYou: store.origin.map { r.start.coord.distanceKm(to: $0.coord) },
                                     saved: app.isSaved(r), onSave: { app.toggleSaved(r) }) { app.push(.routeDetail(r.id)) }
                }
                moreButton(total: items.count)
            }
        }
    }

    @ViewBuilder private func moreButton(total: Int) -> some View {
        if shown < total {
            DiscoverButton(title: "Show \(min(20, total - shown)) more", style: .secondary) { withAnimation(.snappy) { shown += 20 } }
                .padding(.top, 4)
        }
    }

    private func distanceText(_ p: DiscoverPlace) -> String {
        if let e = store.estimates[p.id] { return e.cardText }
        guard let d = km(p.coord) else { return "" }
        return d < 1 ? "Under 1 km away" : "\(Int(d.rounded())) km away"
    }
}

// MARK: - Cards

/// Full-width place card: real photo (or satellite view of the spot), category, name, region, distance.
struct ExplorePlaceCard: View {
    let place: DiscoverPlace
    var distance = ""
    var height: CGFloat = 230
    var saved = false
    var onSave: () -> Void = {}
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            DiscoverImage(photo: place.photos.first, coord: place.coord)
                .frame(height: height).frame(maxWidth: .infinity)
                .overlay(LinearGradient(colors: [.clear, .clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(place.name).cvText(22, .bold, tracking: -0.3).lineLimit(2).multilineTextAlignment(.leading)
                        HStack(spacing: 6) {
                            Text(place.region.components(separatedBy: ", ").joined(separator: " · ")).cvText(13, color: CV.text.opacity(0.75)).lineLimit(1)
                            if !distance.isEmpty {
                                Text("·").cvText(13, color: CV.text.opacity(0.5))
                                Text(distance).cvText(13, .semibold, color: CV.text).lineLimit(1)
                            }
                        }
                    }
                    .padding(16)
                }
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(CV.hairline))
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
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
        .accessibilityElement(children: .combine)
    }
}

/// Coloured category pill ("◉ Waterfall").
struct CategoryPill: View {
    let category: PlaceCategory
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: category.symbol).font(.system(size: 10, weight: .bold))
            Text(category.label.uppercased()).cvText(11, .bold, tracking: 0.8)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 10).frame(height: 24)
        .background(Hue.of(category.symbol).opacity(0.9), in: Capsule())
    }
}

/// Full-width route card: satellite map with the road line, title, region, and Apple Maps numbers.
struct ExploreRouteCard: View {
    let route: DiscoverRoute
    var fromYou: Double? = nil
    var saved = false
    var onSave: () -> Void = {}
    var action: () -> Void

    /// Same card as every other route list (ConvoyRouteCard), so Scenic, regions and "you might also like" match.
    var body: some View { ConvoyRouteCard(route: route) }
}

/// DISTANCE · TIME · STOPS — Apple Maps road numbers, stops from the route itself.
struct RouteNumbers: View {
    let route: DiscoverRoute
    var body: some View {
        HStack(spacing: 0) {
            if let e = route.estimate {
                cell("Distance", e.distanceText, "road.lanes", Hue.periwinkle)
                divider
                cell("Drive time", e.durationText, "clock.fill", Hue.honey)
                divider
            }
            cell("Stops", "\(route.stops.count + 2)", "mappin.and.ellipse", Hue.ember)
        }
        .padding(.vertical, 12)
        .background(CV.elevated.opacity(0.6), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    private var divider: some View { Rectangle().fill(CV.hairline).frame(width: 1, height: 34) }
    private func cell(_ label: String, _ value: String, _ symbol: String, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
            Text(value).cvText(16, .bold).lineLimit(1).minimumScaleFactor(0.8)
            Text(label.uppercased()).cvText(10, .semibold, color: CV.muted, tracking: 0.8)
        }
        .frame(maxWidth: .infinity)
    }
}
