// DiscoverCollectionViews.swift — Popular routes & places, Scenic, Weekend trips and Adventure routes.
// Each screen: photo hero, "Near you" + region chips, the rider's start (changeable), then ranked cards, 20 at a time.
import SwiftUI

// MARK: - Shared chrome

/// Full-bleed photo hero with back button, eyebrow, title and a live subtitle.
struct CollectionHero: View {
    @Environment(AppState.self) private var app
    let asset: String
    let eyebrow: String
    let symbol: String
    let tint: Color
    let title: String
    let subtitle: String
    var body: some View {
        LandingArt(assets: [asset], fallback: .routes)
            .frame(maxWidth: .infinity).frame(height: 330)
            .overlay(LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0), .init(color: .clear, location: 0.3),
                                            .init(color: .black.opacity(0.55), location: 0.62), .init(color: CV.bg, location: 1)],
                                    startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 7) {
                        Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(tint)
                            .frame(width: 24, height: 24).background(tint.opacity(0.22), in: Circle())
                        Text(eyebrow.uppercased()).cvText(12, .bold, color: .white.opacity(0.85), tracking: 2)
                    }
                    Text(title).cvText(32, .bold, tracking: -0.7).fixedSize(horizontal: false, vertical: true)
                    Text(subtitle).cvText(14, color: .white.opacity(0.78), inter: true).contentTransition(.numericText())
                }
                .padding(.horizontal, 20).padding(.bottom, 14)
            }
            .overlay(alignment: .topLeading) {
                CircleBackButton { app.pop() }.padding(.leading, 20).padding(.top, 58)
            }
            .clipped()
    }
}

/// Screen scaffold: hero, sticky-feeling controls, content; contour background below the hero.
struct CollectionScaffold<Controls: View, Content: View>: View {
    let hero: CollectionHero
    @ViewBuilder var controls: Controls
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 16) { controls; content }
                    .padding(.horizontal, 20).padding(.top, 4)
            }
            .padding(.bottom, 140)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .background { TopoBackground(glow: false).ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// "Near you" plus every riding region, each with its own coloured icon.
struct ScopeChips: View {
    @Binding var selection: CollectionScope
    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(CollectionScope.all, id: \.self) { s in
                        let on = s == selection
                        Button { withAnimation(.snappy) { selection = s } } label: {
                            HStack(spacing: 6) {
                                Image(systemName: s.symbol).font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(on ? .white : s.tint)
                                Text(s.title).cvText(13, .semibold, color: on ? .white : CV.text, inter: true)
                            }
                            .padding(.horizontal, 14).frame(height: 36)
                            .liquidGlass(Capsule(), tint: on ? s.tint.opacity(0.85) : nil)
                        }
                        .buttonStyle(.plain).id(s)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
            .onChange(of: selection) { _, s in withAnimation { proxy.scrollTo(s, anchor: .center) } }
        }
    }
}

/// Big two-way switch (Routes | Places).
struct SegmentSwitch: View {
    let options: [(title: String, symbol: String)]
    @Binding var selection: Int
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { i in
                let on = i == selection
                Button { withAnimation(.snappy) { selection = i } } label: {
                    HStack(spacing: 7) {
                        Image(systemName: options[i].symbol).font(.system(size: 13, weight: .bold))
                        Text(options[i].title).cvText(15, .semibold, color: on ? .white : CV.muted, inter: true)
                    }
                    .foregroundStyle(on ? .white : CV.muted)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background { if on { Capsule().fill(LinearGradient(colors: [Hue.ember, Hue.ember.opacity(0.8)], startPoint: .top, endPoint: .bottom)).matchedGeometryEffect(id: "seg", in: ns) } }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(CV.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(CV.hairline))
    }
}

/// "20 of 284 ROUTES · NEAR CHENNAI" with the start picker beside it.
struct CountLine: View {
    let shown: Int, total: Int, noun: String, detail: String
    @State private var picking = false
    private var store: DiscoverStore { .shared }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            OriginPill(title: store.origin == nil ? "Choose where you ride from" : "From \(store.originName)") { picking = true }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("\(shown) of \(total)").font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(CV.text)
                Text("\(noun) · \(detail)".uppercased()).cvText(11, .semibold, color: CV.dim, tracking: 1).lineLimit(2)
            }
        }
        .originPicker(isPresented: $picking)
    }
}

/// Honest empty state for a scope with nothing in it.
struct CollectionEmpty: View {
    let text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "binoculars.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(Hue.periwinkle)
                .frame(width: 52, height: 52).background(Hue.periwinkle.opacity(0.15), in: Circle())
            Text(text).cvText(14, color: CV.muted, inter: true).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
    }
}

struct NoteLine: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle.fill").font(.system(size: 13)).foregroundStyle(Hue.sky)
            Text(text).cvText(12, color: CV.muted, inter: true).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Hue.sky.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct ShowMoreButton: View {
    let remaining: Int
    var action: () -> Void
    var body: some View {
        if remaining > 0 {
            Button(action: { withAnimation(.snappy) { action() } }) {
                HStack(spacing: 6) {
                    Text("Show \(min(20, remaining)) more").cvText(14, .semibold, inter: true)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(CV.text).frame(maxWidth: .infinity).frame(height: 48)
                .background(CV.surface, in: Capsule()).overlay(Capsule().strokeBorder(CV.hairline))
            }
            .buttonStyle(PressScale())
        }
    }
}

// MARK: - Small pieces

struct RankBadge: View {
    let rank: Int
    var body: some View {
        Text("#\(rank)").font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundStyle(.white)
            .padding(.horizontal, 9).frame(height: 26)
            .background(LinearGradient(colors: [Hue.ember, Hue.ember.opacity(0.75)], startPoint: .top, endPoint: .bottom),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct DifficultyPill: View {
    let d: RouteDifficulty
    var body: some View {
        Text(d.title.uppercased()).cvText(11, .heavy, color: .white, tracking: 1)
            .padding(.horizontal, 9).frame(height: 24).background(d.tint, in: Capsule())
            .accessibilityLabel("Difficulty \(d.title), Convoy estimate")
    }
}

struct DifficultyBars: View {
    let d: RouteDifficulty
    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(0..<4, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 2).fill(i <= d.rawValue ? d.tint : CV.hairline).frame(width: 5, height: 16)
                }
            }
            Text(d.title).cvText(14, .bold, color: d.tint, inter: true)
        }
    }
}

struct SaveHeart: View {
    let on: Bool
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: on ? "heart.fill" : "heart").font(.system(size: 16, weight: .semibold))
                .foregroundStyle(on ? Hue.rose : .white)
                .frame(width: 40, height: 40).background(.black.opacity(0.45), in: Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(on ? "Saved" : "Save")
    }
}

/// Little icon+text facts under a card ("Permit needed", "Max 4,135 m", "Open Jun–Sep").
struct FactChip: View {
    let symbol: String, text: String, tint: Color
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
            Text(text).cvText(13, .medium, inter: true).lineLimit(1)
        }
    }
}

extension DiscoverRoute {
    /// "Open Jun–Oct" from "Usually open Jun–Oct".
    var seasonShort: String? { season.map { $0.replacingOccurrences(of: "Usually open", with: "Open") } }
}

private struct RouteFactsRow: View {
    let r: DiscoverRoute, f: RouteFacts
    var body: some View {
        let items: [(String, String, Color)] = [
            f.permit ? ("doc.text.fill", "Permit needed", Hue.honey) : nil,
            f.offRoad ? ("road.lanes.curved.right", "Off-road sections", Hue.ember) : nil,
            f.highestMetres.map { ("mountain.2.fill", "Max \($0.formatted()) m", Hue.sky) },
            r.seasonShort.map { ("calendar", $0, f.openNow ? Hue.sage : Hue.rose) },
        ].compactMap { $0 }
        if !items.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) { ForEach(items, id: \.1) { FactChip(symbol: $0.0, text: $0.1, tint: $0.2) } }
            }
            .padding(.horizontal, 16).frame(height: 46)
        }
    }
}

// MARK: - Cards

/// One route card for every route list (Popular, Weekend, Adventure…): map with the road line,
/// a few tags, title, where it is and a slim numbers row. Same layout everywhere; only the tags differ.
struct ConvoyRouteCard: View {
    enum Style { case popular, weekend, adventure }
    @Environment(AppState.self) private var app
    let route: DiscoverRoute
    var rank: Int? = nil
    var style: Style = .popular
    private var store: DiscoverStore { .shared }

    var body: some View {
        let f = store.facts(route)
        Button { app.push(.routeDetail(route.id)) } label: {
            VStack(alignment: .leading, spacing: 0) {
                MapThumb(center: route.end.coord, path: route.geometry, pin: false)
                    .frame(height: 188).frame(maxWidth: .infinity).clipped()
                    .overlay(alignment: .topLeading) { tags(f).padding(12) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(route.title).cvText(19, .bold, tracking: -0.3).lineLimit(2).multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(subtitle(f)).cvText(13, color: CV.muted).lineLimit(1)
                }
                .padding(.horizontal, 16).padding(.top, 14)
                HStack(spacing: 0) {
                    cell(route.estimate?.distanceText ?? "–", "distance")
                    sep
                    if style == .weekend { cell(f.days == 1 ? "1 day" : "\(f.days) days", "trip") }
                    else { cell(route.estimate?.durationText ?? "–", "ride time") }
                    sep
                    cell(f.highestMetres.map { "\($0.formatted()) m" } ?? "–", "highest")
                    sep
                    VStack(spacing: 3) {
                        Text(f.difficulty.title).cvText(15, .semibold, color: f.difficulty.tint).lineLimit(1).minimumScaleFactor(0.75)
                        Text("difficulty").cvText(11, color: CV.muted).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 12)
                .overlay(alignment: .top) { Rectangle().fill(CV.hairline).frame(height: 1) }
                .padding(.top, 14)
            }
            .background(CV.surface)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(CV.hairline))
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressScale())
        .overlay(alignment: .topTrailing) { SaveHeart(on: app.isSaved(route)) { app.toggleSaved(route) }.padding(12) }
        .accessibilityElement(children: .combine)
    }

    private func subtitle(_ f: RouteFacts) -> String {
        var parts: [String] = []
        if let r = route.region { parts.append(r) }
        if let km = store.km(to: route.start.coord) { parts.append(km < 5 ? "starts near you" : "starts \(Int(km.rounded()).formatted()) km away") }
        if let s = route.seasonShort { parts.append(s) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func tags(_ f: RouteFacts) -> some View {
        HStack(spacing: 6) {
            if let rank { RankBadge(rank: rank) }
            if f.permit { tag("Permit", "doc.text.fill", Hue.honey) }
            if f.offRoad { tag("Off-road", "road.lanes.curved.right", Hue.ember) }
            if f.highPass { tag("High pass", "mountain.2.fill", Hue.sky) }
        }
    }

    private func tag(_ t: String, _ symbol: String, _ c: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold)).foregroundStyle(c)
            Text(t).cvText(11, .semibold, color: .white)
        }
        .padding(.horizontal, 9).frame(height: 24)
        .background(.black.opacity(0.55), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
    }

    private var sep: some View { Rectangle().fill(CV.hairline).frame(width: 1, height: 28) }
    private func cell(_ v: String, _ l: String) -> some View {
        VStack(spacing: 3) {
            Text(v).cvText(15, .semibold).lineLimit(1).minimumScaleFactor(0.75)
            Text(l).cvText(11, color: CV.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Popular route card (ranked).
struct RankedRouteCard: View {
    let route: DiscoverRoute
    var rank: Int? = nil
    var body: some View { ConvoyRouteCard(route: route, rank: rank, style: .popular) }
}

/// Large photo card for a place (photo, or satellite view when none exists).
struct FeaturePlaceCard: View {
    @Environment(AppState.self) private var app
    let place: DiscoverPlace
    var rank: Int? = nil
    var height: CGFloat = 250
    private var store: DiscoverStore { .shared }
    var body: some View {
        let km = store.km(to: place.coord)
        Button { app.push(.placeDetail(place.id)) } label: {
            VStack(spacing: 0) {
                DiscoverImage(photo: place.photos.first, coord: place.coord, thumbWidth: 960)
                    .frame(height: height).frame(maxWidth: .infinity).clipped()
                    .overlay(LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom))
                    .overlay(alignment: .topLeading) { if let rank { RankBadge(rank: rank).padding(14) } }
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(place.name).cvText(24, .bold, tracking: -0.3).lineLimit(2).multilineTextAlignment(.leading)
                            Text([place.district, place.state].compactMap { $0 }.joined(separator: " · ")).cvText(14, color: .white.opacity(0.85), inter: true)
                        }
                        .padding(16)
                    }
                HStack(spacing: 14) {
                    FactChip(symbol: place.category.symbol, text: place.category.label, tint: ScenicKind.of(place.category)?.tint ?? Hue.periwinkle)
                    if let km { FactChip(symbol: "location.fill", text: km < 1 ? "Under 1 km" : "\(Int(km.rounded())) km away", tint: Hue.sky) }
                    if let m = place.elevationMetres, m > 500 { FactChip(symbol: "mountain.2.fill", text: "\(m.formatted()) m", tint: Hue.sage) }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).frame(height: 46)
            }
            .background(CV.surface)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(CV.hairline))
        }
        .buttonStyle(PressScale())
        .overlay(alignment: .topTrailing) { SaveHeart(on: app.isSaved(place)) { app.toggleSaved(place) }.padding(14) }
    }
}

/// Two-column photo tile (Scenic grid).
struct PlaceTile: View {
    @Environment(AppState.self) private var app
    let place: DiscoverPlace
    private var store: DiscoverStore { .shared }
    var body: some View {
        let kind = ScenicKind.of(place.category)
        Button { app.push(.placeDetail(place.id)) } label: {
            DiscoverImage(photo: place.photos.first, coord: place.coord)
                .frame(height: 210).frame(maxWidth: .infinity).clipped()
                .overlay(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom))
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 4) {
                        Image(systemName: place.category.symbol).font(.system(size: 9, weight: .bold))
                        Text(place.category.label.uppercased()).cvText(10, .heavy, color: .white, tracking: 0.8).lineLimit(1)
                    }
                    .foregroundStyle(.white).padding(.horizontal, 8).frame(height: 22)
                    .background((kind?.tint ?? Hue.periwinkle).opacity(0.9), in: Capsule()).padding(10).padding(.trailing, 36)
                }
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name).cvText(16, .bold).lineLimit(2).multilineTextAlignment(.leading)
                        Text([place.state, store.km(to: place.coord).map { "\(Int($0.rounded())) km" }].compactMap { $0 }.joined(separator: " · "))
                            .cvText(12, color: .white.opacity(0.8), inter: true).lineLimit(1)
                    }
                    .padding(12)
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
        }
        .buttonStyle(PressScale())
        .overlay(alignment: .topTrailing) {
            Button { app.toggleSaved(place) } label: {
                Image(systemName: app.isSaved(place) ? "heart.fill" : "heart").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(app.isSaved(place) ? Hue.rose : .white).frame(width: 32, height: 32).background(.black.opacity(0.45), in: Circle())
            }
            .buttonStyle(.plain).padding(8)
        }
    }
}

/// Weekend route card: same layout, trip length in days.
struct WeekendRouteCard: View {
    let route: DiscoverRoute
    var body: some View { ConvoyRouteCard(route: route, style: .weekend) }
}

/// Adventure route card: same layout; permit / off-road / high-pass tags carry the adventure facts.
struct AdventureRouteCard: View {
    let route: DiscoverRoute
    var body: some View { ConvoyRouteCard(route: route, style: .adventure) }
}

// MARK: - Popular routes & places

struct PopularScreen: View {
    @State private var tab = 0
    @State private var scope = CollectionScope.near
    @State private var limit = 20
    private var store: DiscoverStore { .shared }
    var body: some View {
        let routes = store.popularRoutes(scope), places = store.popularPlaces(scope)
        let total = tab == 0 ? routes.items.count : places.items.count
        let near = scope == .near && store.origin != nil
        CollectionScaffold(hero: CollectionHero(asset: "dm_forest", eyebrow: near ? "Popular near you" : scope == .near ? "Popular across India" : "Popular in \(scope.title)",
                                                symbol: "star.fill", tint: Hue.honey,
                                                title: tab == 0 ? (near ? "Most famous rides within reach" : "Most famous rides") : (near ? "Most famous places within reach" : "Most famous places"),
                                                subtitle: "\(total) \(tab == 0 ? "routes" : "places") · \(near ? "within 500 km of \(store.originName)" : scope == .near ? "across India" : "in \(scope.title)") · ranked by fame")) {
            SegmentSwitch(options: [("Routes", "point.topleft.down.to.point.bottomright.curvepath"), ("Places", "mappin.and.ellipse")], selection: $tab)
            ScopeChips(selection: $scope)
            CountLine(shown: min(limit, total), total: total, noun: tab == 0 ? "routes" : "places",
                      detail: tab == 0 ? "ranked by the fame of their stops" : "ranked by fame")
        } content: {
            if let n = (tab == 0 ? routes.note : places.note) { NoteLine(text: n) }
            if total == 0 { CollectionEmpty(text: "No curated \(tab == 0 ? "routes" : "places") here yet. Try another region.") }
            LazyVStack(spacing: 16) {
                if tab == 0 {
                    ForEach(Array(routes.items.prefix(limit).enumerated()), id: \.element.id) { i, r in RankedRouteCard(route: r, rank: i + 1) }
                } else {
                    ForEach(Array(places.items.prefix(limit).enumerated()), id: \.element.id) { i, p in FeaturePlaceCard(place: p, rank: i + 1) }
                }
            }
            ShowMoreButton(remaining: total - limit) { limit += 20 }
        }
        .onChange(of: tab) { limit = 20 }
        .onChange(of: scope) { limit = 20 }
    }
}

// MARK: - Scenic

struct ScenicScreen: View {
    @State private var scope = CollectionScope.near
    @State private var kind: ScenicKind? = nil
    @State private var limit = 20
    private var store: DiscoverStore { .shared }
    var body: some View {
        let cats = kind.map(\.categories) ?? Set(ScenicKind.allCases.flatMap(\.categories))
        let list = store.scenicPlaces(cats, region: scope.region, minimum: 20)
        let items = scope.region == nil ? list.items : list.items.sorted { ($0.fame ?? 0) > ($1.fame ?? 0) }
        let near = scope == .near && store.origin != nil
        CollectionScaffold(hero: CollectionHero(asset: "dm_munnar", eyebrow: "Scenic", symbol: "camera.macro", tint: Hue.sage,
                                                title: near ? "Beautiful places near you" : scope == .near ? "Beautiful places" : "Scenic \(scope.title)",
                                                subtitle: "\(items.count) places · \(near ? list.radiusKm.map { "within \(Int($0)) km" } ?? "" : scope == .near ? "across India" : "in \(scope.title)") · \(near ? "nearest first" : "best known first")")) {
            ScopeChips(selection: $scope)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    kindChip(nil, "All", "sparkles", Hue.ember)
                    ForEach(ScenicKind.allCases) { k in kindChip(k, k.title, k.symbol, k.tint) }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
            CountLine(shown: min(limit, items.count), total: items.count, noun: "places", detail: near ? "sorted by distance" : "sorted by fame")
        } content: {
            if items.isEmpty { CollectionEmpty(text: "No \(kind?.title.lowercased() ?? "scenic places") here yet.") }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                ForEach(items.prefix(limit)) { PlaceTile(place: $0) }
            }
            ShowMoreButton(remaining: items.count - limit) { limit += 20 }
        }
        .onChange(of: scope) { limit = 20 }
        .onChange(of: kind) { limit = 20 }
    }
    private func kindChip(_ k: ScenicKind?, _ t: String, _ s: String, _ c: Color) -> some View {
        let on = kind == k
        return Button { withAnimation(.snappy) { kind = k } } label: {
            HStack(spacing: 5) {
                Image(systemName: s).font(.system(size: 11, weight: .bold)).foregroundStyle(on ? .white : c)
                Text(t).cvText(12, .semibold, color: on ? .white : CV.muted, inter: true)
            }
            .padding(.horizontal, 12).frame(height: 30)
            .background(on ? c.opacity(0.85) : c.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Weekend trips

struct WeekendScreen: View {
    @State private var tab = 0
    @State private var scope = CollectionScope.near
    @State private var limit = 20
    private var store: DiscoverStore { .shared }
    var body: some View {
        let places = store.weekendPlaces(scope), routes = store.weekendRoutes(scope)
        let total = tab == 0 ? places.items.count : routes.items.count
        let near = scope == .near && store.origin != nil
        CollectionScaffold(hero: CollectionHero(asset: "dm_sonamarg", eyebrow: near ? "Weekend near you" : "Weekend trips", symbol: "tent.fill", tint: Hue.teal,
                                                title: near ? "Worth a weekend away" : scope == .near ? "Weekend trips" : "Weekends in \(scope.title)",
                                                subtitle: "\(total) \(tab == 0 ? "getaways" : "two-day rides") · \(near ? (tab == 0 ? "80–400 km from \(store.originName)" : "starting near \(store.originName)") : scope == .near ? "across India" : "in \(scope.title)")")) {
            SegmentSwitch(options: [("Places", "mappin.and.ellipse"), ("Routes", "point.topleft.down.to.point.bottomright.curvepath")], selection: $tab)
            ScopeChips(selection: $scope)
            CountLine(shown: min(limit, total), total: total, noun: tab == 0 ? "getaways" : "rides",
                      detail: tab == 0 ? (near ? "a proper ride away · photos first" : "photos first") : (near ? "nearest start first" : "ranked by fame"))
        } content: {
            if let n = (tab == 0 ? places.note : routes.note) { NoteLine(text: n) }
            if total == 0 { CollectionEmpty(text: "Nothing curated for a weekend here yet. Try another region.") }
            LazyVStack(spacing: 16) {
                if tab == 0 { ForEach(places.items.prefix(limit)) { FeaturePlaceCard(place: $0, height: 220) } }
                else { ForEach(routes.items.prefix(limit)) { WeekendRouteCard(route: $0) } }
            }
            ShowMoreButton(remaining: total - limit) { limit += 20 }
        }
        .onChange(of: tab) { limit = 20 }
        .onChange(of: scope) { limit = 20 }
    }
}

// MARK: - Adventure routes

struct AdventureScreen: View {
    @State private var filter = AdventureFilter()
    @State private var limit = 20
    @State private var showAll = false
    @State private var openMenu: Menu? = nil
    enum Menu { case difficulty, region }
    private var store: DiscoverStore { .shared }
    var body: some View {
        let items = store.adventureRoutes(filter)
        CollectionScaffold(hero: CollectionHero(asset: "dm_key", eyebrow: "Adventure routes", symbol: "flame.fill", tint: Hue.ember,
                                                title: "Routes built for committing",
                                                subtitle: "\(items.count) routes · passes, off-road and permit country · \(store.origin == nil ? "hardest first" : "nearest first")")) {
            quickFilters
            if openMenu == .difficulty {
                optionRow(["Any"] + RouteDifficulty.allCases.map(\.title), selected: filter.difficulty.map { $0.title } ?? "Any") { t in
                    filter.difficulty = RouteDifficulty.allCases.first { $0.title == t }
                }
            }
            if openMenu == .region {
                optionRow(["Any"] + ExploreRegion.allCases.map(\.title), selected: filter.region?.title ?? "Any") { t in
                    filter.region = ExploreRegion.allCases.first { $0.title == t }
                }
            }
            HStack {
                CountLine(shown: min(limit, items.count), total: items.count, noun: "routes", detail: store.origin == nil ? "hardest first" : "sorted by distance")
                Spacer()
                if filter.activeCount > 0 {
                    Button("Clear") { withAnimation(.snappy) { filter = AdventureFilter(); openMenu = nil } }
                        .font(.system(size: 13, weight: .bold)).foregroundStyle(CV.accent)
                }
            }
            Text("Difficulty is a Convoy estimate from each route's passes, off-road sections, highest known point and length.")
                .cvText(11, color: CV.dim, inter: true)
        } content: {
            if items.isEmpty { CollectionEmpty(text: "No routes match these filters. Try clearing one.") }
            LazyVStack(spacing: 16) { ForEach(items.prefix(limit)) { AdventureRouteCard(route: $0) } }
            ShowMoreButton(remaining: items.count - limit) { limit += 20 }
        }
        .onChange(of: filter) { limit = 20 }
        .sheet(isPresented: $showAll) { AdventureFilterSheet(filter: $filter).presentationDetents([.large]).presentationDragIndicator(.visible) }
    }

    private var quickFilters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                toggle("Off-road", "road.lanes.curved.right", Hue.ember, filter.surface == .offRoad) { filter.surface = filter.surface == .offRoad ? .any : .offRoad }
                toggle("Open now", "calendar", Hue.sage, filter.openNow) { filter.openNow.toggle() }
                toggle("Permit", "doc.text.fill", Hue.honey, filter.permitOnly) { filter.permitOnly.toggle() }
                toggle("2000 m+", "mountain.2.fill", Hue.sky, [.high, .extreme].contains(filter.altitude)) {
                    filter.altitude = [.high, .extreme].contains(filter.altitude) ? .any : .high
                }
                menu("Difficulty", filter.difficulty?.title, .difficulty, Hue.lavender, "gauge.with.dots.needle.67percent")
                menu("Region", filter.region?.title, .region, Hue.periwinkle, "map.fill")
                Button { showAll = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "slider.horizontal.3").font(.system(size: 12, weight: .bold))
                        Text(filter.activeCount > 0 ? "More · \(filter.activeCount)" : "More").cvText(13, .semibold, inter: true)
                    }
                    .foregroundStyle(CV.text).padding(.horizontal, 14).frame(height: 36)
                    .liquidGlass(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
    }

    private func toggle(_ t: String, _ s: String, _ c: Color, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy) { act() } } label: {
            HStack(spacing: 6) {
                Image(systemName: s).font(.system(size: 11, weight: .bold)).foregroundStyle(on ? .white : c)
                Text(t).cvText(13, .semibold, color: on ? .white : CV.text, inter: true)
            }
            .padding(.horizontal, 14).frame(height: 36)
            .liquidGlass(Capsule(), tint: on ? c : nil)
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func menu(_ t: String, _ value: String?, _ m: Menu, _ c: Color, _ s: String) -> some View {
        let open = openMenu == m
        return Button { withAnimation(.snappy) { openMenu = open ? nil : m } } label: {
            HStack(spacing: 6) {
                Image(systemName: s).font(.system(size: 11, weight: .bold)).foregroundStyle(value != nil ? .white : c)
                Text(value ?? t).cvText(13, .semibold, color: value != nil ? .white : CV.text, inter: true)
                Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(value != nil ? .white : CV.muted)
            }
            .padding(.horizontal, 14).frame(height: 36)
            .liquidGlass(Capsule(), tint: value != nil ? c : nil)
            .overlay(Capsule().strokeBorder(value != nil ? .clear : (open ? c : .clear)))
        }
        .buttonStyle(.plain)
    }

    private func optionRow(_ options: [String], selected: String, pick: @escaping (String) -> Void) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(options, id: \.self) { o in Chip(title: o, selected: o == selected) { withAnimation(.snappy) { pick(o) } } }
            }
            .padding(.horizontal, 20)
        }
        .padding(.horizontal, -20)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Every Adventure filter on one sheet. Applied on "Show routes"; Reset clears them.
struct AdventureFilterSheet: View {
    @Binding var filter: AdventureFilter
    @Environment(\.dismiss) private var dismiss
    @State private var draft = AdventureFilter()
    private var store: DiscoverStore { .shared }
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Text("Filter adventure routes").cvText(22, .bold).padding(.top, 24)
                    group("Surface", "road.lanes.curved.right", Hue.ember, AdventureFilter.Surface.allCases.map(\.rawValue), draft.surface.rawValue) {
                        draft.surface = .init(rawValue: $0) ?? .any
                    }
                    group("Difficulty", "gauge.with.dots.needle.67percent", Hue.lavender, ["Any"] + RouteDifficulty.allCases.map(\.title), draft.difficulty?.title ?? "Any") { t in
                        draft.difficulty = RouteDifficulty.allCases.first { $0.title == t }
                    }
                    group("Highest point", "mountain.2.fill", Hue.sky, AdventureFilter.Altitude.allCases.map(\.rawValue), draft.altitude.rawValue) {
                        draft.altitude = .init(rawValue: $0) ?? .any
                    }
                    group("Ride time", "clock.fill", Hue.teal, AdventureFilter.Duration.allCases.map(\.rawValue), draft.duration.rawValue) {
                        draft.duration = .init(rawValue: $0) ?? .any
                    }
                    group("Permits", "doc.text.fill", Hue.honey, ["Any", "Required"], draft.permitOnly ? "Required" : "Any") { draft.permitOnly = $0 == "Required" }
                    group("Season", "calendar", Hue.sage, ["Any", "Open this month"], draft.openNow ? "Open this month" : "Any") { draft.openNow = $0 != "Any" }
                    group("Region", "map.fill", Hue.periwinkle, ["Any"] + ExploreRegion.allCases.map(\.title), draft.region?.title ?? "Any") { t in
                        draft.region = ExploreRegion.allCases.first { $0.title == t }
                    }
                    Text("Fuel gaps and water crossings aren't filterable yet: Convoy doesn't have reliable data for them.")
                        .cvText(12, color: CV.dim, inter: true)
                }
                .padding(.horizontal, 20).padding(.bottom, 20)
            }
            HStack {
                Button("Reset") { withAnimation { draft = AdventureFilter() } }
                    .font(.system(size: 15, weight: .bold)).foregroundStyle(CV.muted).padding(.leading, 8)
                Spacer()
                DiscoverButton(title: "Show \(store.adventureRoutes(draft).count) routes") { filter = draft; dismiss() }.frame(width: 210)
            }
            .padding(20)
            .background(CV.bg.opacity(0.96))
            .overlay(alignment: .top) { Rectangle().fill(CV.hairline).frame(height: 1) }
        }
        .background(CV.bg)
        .onAppear { draft = filter }
    }

    private func group(_ title: String, _ s: String, _ c: Color, _ options: [String], _ selected: String, pick: @escaping (String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Image(systemName: s).font(.system(size: 12, weight: .bold)).foregroundStyle(c)
                    .frame(width: 26, height: 26).background(c.opacity(0.16), in: Circle())
                Text(title.uppercased()).cvText(12, .bold, color: CV.muted, tracking: 1.2)
            }
            FlowLayout(spacing: 8) {
                ForEach(options, id: \.self) { o in Chip(title: o, selected: o == selected) { withAnimation(.snappy) { pick(o) } } }
            }
        }
    }
}
