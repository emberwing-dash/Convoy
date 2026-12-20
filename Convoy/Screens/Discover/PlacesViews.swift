// PlacesViews.swift — D07 browse, D08 category results, D09/D15 place detail.
import SwiftUI
import MapKit

private let twoCols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

// MARK: - D07 · Places browse

struct PlacesBrowseView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    @State private var scope = "Near me"
    @State private var pickingOrigin = false

    var body: some View {
        DiscoverScroll(bottomInset: store.trip.isEmpty ? 40 : 110) {
            DiscoverHeader(title: "Places", subtitle: "Destinations worth the ride") {
                RoundIconButton(symbol: "magnifyingglass", dark: false) { app.push(.discoverSearch) }
                RoundIconButton(symbol: "map", dark: false) { app.push(.discoverMap) }
            }
            .padding(.top, 8)
            OriginPill(title: store.origin == nil ? "Choose a start" : "From \(store.originName)") { pickingOrigin = true }.padding(.top, 14)
            ChipBar(items: ["Near me", "Popular", "Famous"], selection: $scope) { $0 }.padding(.top, 16)
            OfflineBanner().padding(.top, 14)

            Text("Browse by type").cvText(19, .semibold, inter: true).padding(.top, 26).padding(.bottom, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(PlaceCategory.browseable) { c in
                        TypeTile(category: c) { app.push(.placeCategory(c)) }.frame(width: 86)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)

            let list = listed
            if store.phase == .loading {
                LazyVGrid(columns: twoCols, spacing: 10) { ForEach(0..<4, id: \.self) { _ in Skeleton().frame(height: 220) } }.padding(.top, 28)
            } else if !list.items.isEmpty {
                SectionHeader(title: list.title, subtitle: list.subtitle).padding(.top, 28).padding(.bottom, 12)
                balancedGrid(list.items)
            }
            if scope != "Famous" && !store.famous.isEmpty {
                SectionHeader(title: "Famous across India", subtitle: "Ranked by real interest · Wikipedia & riders").padding(.top, 28).padding(.bottom, 12)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(store.famous) { p in
                            PlaceCard(place: p, rideLine: store.rideLine(p), width: 168, height: 220,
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

    /// First place as a wide feature card, the rest two-up; a leftover single card goes full
    /// width so the grid never ends with a gap.
    @ViewBuilder private func balancedGrid(_ items: [DiscoverPlace]) -> some View {
        let rest = Array(items.dropFirst())
        let paired = rest.count.isMultiple(of: 2) ? rest : Array(rest.dropLast())
        VStack(spacing: 10) {
            if let first = items.first { card(first, height: 240) }
            LazyVGrid(columns: twoCols, spacing: 10) {
                ForEach(paired) { p in card(p, height: 210) }
            }
            if !rest.count.isMultiple(of: 2), let last = rest.last { card(last, height: 200) }
        }
    }

    private func card(_ p: DiscoverPlace, height: CGFloat) -> some View {
        PlaceCard(place: p, rideLine: store.rideLine(p), width: nil, height: height,
                  saved: app.isSaved(p), onSave: { app.toggleSaved(p) }) { app.push(.placeDetail(p.id)) }
    }

    private var listed: (title: String, subtitle: String, items: [DiscoverPlace]) {
        switch scope {
        case "Popular":
            return ("Popular with riders", "Saved and ridden by Convoy riders",
                    store.places.filter { $0.popularity != nil }.sorted { ($0.popularity ?? 0) > ($1.popularity ?? 0) })
        case "Famous":
            return ("Famous across India", "Ranked by real interest · Wikipedia & riders", store.famous)
        default:
            guard store.origin != nil else { return ("Near you", "Choose a start to sort by ride distance", store.famous) }
            return ("Near \(store.originName)", "Closest first · motorcycle distance", store.placesNear(nearestFirst: true).items)
        }
    }
}

// MARK: - D08 · Category results

struct PlaceCategoryView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    let category: PlaceCategory
    @State private var sort = "Best match"
    @State private var pickingOrigin = false
    @State private var everywhere = false

    var body: some View {
        let near = store.placesNear([category], minimum: 4)
        let items = sorted(everywhere || store.origin == nil ? store.places.filter { $0.category == category } : near.items)
        DiscoverScroll(bottomInset: store.trip.isEmpty ? 40 : 110) {
            DiscoverHeader(title: category.plural,
                           subtitle: store.origin == nil ? "All of India" : "From \(store.originName) · \(sort.lowercased()) first") {
                RoundIconButton(symbol: "map", dark: false) { app.push(.discoverMap) }
            }
            .padding(.top, 8)
            OfflineBanner().padding(.top, 14)
            if near.widened, let r = near.radiusKm, !everywhere, !items.isEmpty {
                InfoNote(text: "Not enough within \(Int(r == 50 ? 25 : r == 100 ? 50 : 100)) km, so we widened to \(Int(r)) km.",
                         action: ("Change", { pickingOrigin = true }), boxed: true).padding(.top, 16)
            }
            if items.isEmpty {
                DiscoverStateView(symbol: category.symbol, title: "No \(category.plural.lowercased()) within \(Int(near.radiusKm ?? 350)) km",
                                  message: "We searched up to \(Int(near.radiusKm ?? 350)) km of \(store.originName) and found nothing we'd send you to. Try all of India, or start from another city.",
                                  primary: ("Search all of India", { everywhere = true }),
                                  secondary: ("Change start", { pickingOrigin = true }))
            } else {
                ChipBar(items: ["Best match", "Nearest", "Famous"], selection: $sort) { $0 }.padding(.top, 16)
                LazyVGrid(columns: twoCols, spacing: 10) {
                    ForEach(items) { p in
                        PlaceCard(place: p, rideLine: store.rideLine(p), width: nil, height: 230,
                                  saved: app.isSaved(p), onSave: { app.toggleSaved(p) }) { app.push(.placeDetail(p.id)) }
                    }
                }
                .padding(.top, 16)
                if let noPhoto = items.first(where: { $0.photos.isEmpty }) {
                    InfoNote(text: "\(noPhoto.name) has no photo yet, so it shows its map. We never use stock images for a real place.", symbol: "map")
                        .padding(.top, 18)
                }
            }
        }
        .originPicker(isPresented: $pickingOrigin)
        .tripBar()
    }

    private func sorted(_ ps: [DiscoverPlace]) -> [DiscoverPlace] {
        switch sort {
        case "Nearest": ps.sorted { (store.estimates[$0.id]?.distanceM ?? .infinity) < (store.estimates[$1.id]?.distanceM ?? .infinity) }
        case "Famous": ps.sorted { ($0.fame ?? 0) > ($1.fame ?? 0) }
        default: ps
        }
    }
}

// MARK: - D09 · Place detail (D15 when added to trip)

