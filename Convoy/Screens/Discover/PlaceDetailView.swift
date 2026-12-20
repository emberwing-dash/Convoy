// PlaceDetailView.swift — one place, every section backed by a named real source (see PlaceInfo.swift).
import SwiftUI
import MapKit

struct PlaceDetailView: View {
    @Environment(AppState.self) private var app
    private var store: DiscoverStore { .shared }
    let id: String
    @State private var pickingOrigin = false
    @State private var info: PlaceInfo?
    @State private var weather: LiveWeather?
    /// Lists that scan the whole catalogue, worked out once per place (not on every redraw).
    @State private var related: Related?
    private struct Related {
        var passing: [(route: DiscoverRoute, km: Double?)]
        var near: [(place: DiscoverPlace, km: Double)]
        var similar: [DiscoverPlace]
    }

    var body: some View {
        if let p = store.place(id) ?? app.savedPlaces.first(where: { $0.id == id }) {
            content(p)
                .onAppear { store.viewed(p.id) }
                .task(id: p.id) {
                    await Task.yield()   // let the push animation start before the catalogue scans
                    let near = store.nearby(p, withinKm: 25).filter { !$0.place.category.isService }
                    related = Related(passing: store.routesPassing(p), near: near,
                                      similar: store.similarPlaces(to: p).filter { s in !near.contains { $0.place.id == s.id } })
                    info = await PlaceInfoStore.shared.info(for: p)
                    weather = await WeatherService.now(at: p.coord)
                }
        } else {
            DiscoverScroll {
                DiscoverHeader(title: "Place").padding(.top, 8)
                if store.phase == .loading { Skeleton().frame(height: 300).padding(.top, 20) }
                else { DiscoverStateView(symbol: "mappin.slash", title: "Place not available",
                                         message: "It may have been removed. Your saved places are still in Saved.") }
            }
        }
    }

    private func content(_ p: DiscoverPlace) -> some View {
        let passing = related?.passing ?? []
        let roadSeason = passing.compactMap(\.route.season).first
        let near = related?.near ?? []
        let similar = related?.similar ?? []
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DetailHero(photos: p.photos, coord: p.coord, height: 400) { EmptyView() }
                VStack(alignment: .leading, spacing: 0) {
                    titleBlock(p)
                    GlanceStrip(place: p, estimate: store.estimates[p.id], straightKm: store.km(to: p.coord),
                                origin: originName, elevation: elevation(p), weather: weather) { pickingOrigin = true }
                        .padding(.top, 20)

                    VStack(alignment: .leading, spacing: 14) {
                        RideTips(place: p, climate: info?.climate, estimate: store.estimates[p.id], origin: originName,
                                 elevation: elevation(p), weather: weather)
                        overview(p)
                        if let c = info?.climate { WhenToGoCard(climate: c, roadSeason: roadSeason) }
                        GettingThereCard(place: p, access: info?.access, ride: store.rideDetail(p))
                        GoodToKnowCard(place: p, elevation: elevation(p))
                        if let h = info?.wiki?.h {
                            PlaceSection(title: "History", symbol: "building.columns.fill", tint: Hue.honey) {
                                ExpandableText(text: h, lines: 6)
                                SourceLine(text: "Wikipedia · CC BY-SA 4.0", url: info?.wiki?.u)
                            }
                        }
                    }
                    .padding(.top, 26)

                    if !passing.isEmpty {
                        SectionHeader(title: "Ride it as part of a route", subtitle: "Routes in Convoy that pass here").padding(.top, 30).padding(.bottom, 12)
                        VStack(spacing: 8) {
                            ForEach(passing, id: \.route.id) { item in
                                RouteRow(title: item.route.title,
                                         subtitle: item.km.map { "Passes here at km \(Int($0))" } ?? item.route.fromTo,
                                         detail: item.route.rowLine, photo: item.route.photos.first, coord: item.route.end.coord) {
                                    app.push(.routeDetail(item.route.id))
                                }
                            }
                        }
                    }

                    EssentialsNearby(center: p.coord).padding(.top, 30)

                    if !near.isEmpty {
                        SectionHeader(title: "Around here", subtitle: "Within 25 km · straight line").padding(.top, 28).padding(.bottom, 10)
                        VStack(spacing: 0) {
                            ForEach(Array(near.prefix(4).enumerated()), id: \.element.place.id) { i, n in
                                if i > 0 { Rectangle().fill(CV.hairline).frame(height: 1).padding(.leading, 78) }
                                nearRow(n.place, n.km < 1 ? "under 1 km" : String(format: "%.0f km", n.km))
                            }
                        }
                        .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
                    }
                    if !similar.isEmpty {
                        rail("You might also like", nil, similar.map { ($0, String(format: "%.0f km from here", $0.coord.distanceKm(to: p.coord))) })
                    }

                    ReviewsSection(targetId: p.id, targetName: p.name).padding(.top, 28)
                    sources(p).padding(.top, 28)
                }
                .padding(.horizontal, 20).padding(.top, 6)
            }
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background(CV.bg)
        .ignoresSafeArea(edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .originPicker(isPresented: $pickingOrigin)
        .safeAreaInset(edge: .bottom) {
            DetailActionBar(saved: app.isSaved(p), shareText: "\(p.name), \(p.region) — on Convoy", title: "Plan a ride here",
                            secondary: (store.inTrip(p) ? "Remove from trip" : "Add to trip", "plus", store.inTrip(p), { withAnimation(.snappy) { store.toggleTrip(p) } }),
                            onSave: { app.toggleSaved(p) }) { app.push(.planHandoff(.place(p.id))) }
        }
    }

    private var originName: String? { store.origin?.name.components(separatedBy: ",")[0] }

    private func nearRow(_ p: DiscoverPlace, _ dist: String) -> some View {
        Button { app.push(.placeDetail(p.id)) } label: {
            HStack(spacing: 12) {
                DiscoverImage(photo: p.photos.first, coord: p.coord)
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).cvText(15, .semibold).lineLimit(1)
                    Text("\(p.category.label) · \(dist)").cvText(12, color: CV.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold)).foregroundStyle(CV.dim)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScale())
    }

    /// OSM's mapped elevation when the catalogue has one (summits and passes are surveyed), else the DEM value.
    private func elevation(_ p: DiscoverPlace) -> Int? { p.elevationMetres ?? info?.elevation }

    // MARK: Title

    private func titleBlock(_ p: DiscoverPlace) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                CategoryPill(category: p.category)
                if let r = ExploreRegion.of(p) {
                    Button { app.push(.hub(.scenicRegion(r))) } label: { PhotoTag(text: r.title, symbol: r.symbol) }.buttonStyle(.plain)
                }
            }
            Text(p.name).cvText(32, .bold, tracking: -0.6).padding(.top, 12).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Image(systemName: "mappin.and.ellipse").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.dim)
                Text(p.region.replacingOccurrences(of: ", ", with: " · ")).cvText(14, color: CV.muted)
            }
            .padding(.top, 6)
            if let s = DiscoverReviewStore.shared.summary(for: p.id) {
                HStack(spacing: 6) {
                    Stars(value: Int(s.average.rounded()), size: 12)
                    Text(String(format: "%.1f · %d review%@", s.average, s.count, s.count == 1 ? "" : "s")).cvText(13, color: CV.muted)
                }
                .padding(.top, 8)
            }
        }
    }

    // MARK: Overview

    @ViewBuilder private func overview(_ p: DiscoverPlace) -> some View {
        if let w = info?.wiki {
            PlaceSection(title: "Overview", symbol: "text.book.closed.fill", tint: Hue.periwinkle) {
                ExpandableText(text: w.l, lines: 6)
                SourceLine(text: "Wikipedia · \(w.t) · CC BY-SA 4.0", url: w.u)
            }
        } else if let d = p.cardDescription {
            PlaceSection(title: "Overview", symbol: "text.book.closed.fill", tint: Hue.periwinkle) {
                Text(d).cvText(15, color: CV.text.opacity(0.9), lineHeight: 22)
                SourceLine(text: p.source == "wikidata" ? "Wikidata" : "OpenStreetMap / Wikidata", url: nil)
            }
        }
    }

    // MARK: Rails & sources

    private func rail(_ title: String, _ subtitle: String?, _ items: [(DiscoverPlace, String)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: title, subtitle: subtitle).padding(.top, 28)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(items, id: \.0.id) { n in
                        PlaceCard(place: n.0, rideLine: n.1, width: 128, height: 164, saved: app.isSaved(n.0), onSave: { app.toggleSaved(n.0) }) { app.push(.placeDetail(n.0.id)) }
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
        }
    }

    private func sources(_ p: DiscoverPlace) -> some View {
        var lines = ["Place: OpenStreetMap contributors (ODbL)" + (p.source == "wikidata" ? ", Wikidata (CC0)" : "")]
        if info?.wiki != nil { lines.append("Text: Wikipedia (CC BY-SA 4.0)") }
        if info?.climate != nil { lines.append("Climate: NASA POWER long-term monthly averages") }
        if p.elevationMetres == nil, info?.elevation != nil { lines.append("Elevation: Copernicus GLO-90 / SRTM 90 m terrain models") }
        if info?.access?.airport != nil { lines.append("Airports: OurAirports") }
        if info?.access?.station != nil || info?.access?.town != nil { lines.append("Stations and towns: GeoNames (CC BY 4.0)") }
        lines.append("Weather now: Apple Weather or Open-Meteo")
        return VStack(alignment: .leading, spacing: 4) {
            Text("SOURCES").cvText(11, .semibold, color: CV.dim, tracking: 1.2)
            ForEach(lines, id: \.self) { Text($0).cvText(11, color: CV.dim) }
        }
    }
}

// MARK: - At a glance

/// One slim row of the numbers riders check first. No card; hairlines above and below.
private struct GlanceStrip: View {
    let place: DiscoverPlace
    let estimate: RideEstimate?
    let straightKm: Double?
    let origin: String?
    let elevation: Int?
    let weather: LiveWeather?
    let changeStart: () -> Void

    struct Stat { var value: String; var label: String; var tap: (() -> Void)? = nil }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(stats.enumerated()), id: \.offset) { i, s in
                if i > 0 { Rectangle().fill(CV.hairline).frame(width: 1, height: 30) }
                cell(s).frame(maxWidth: .infinity)
            }
        }
        .padding(.vertical, 14)
        .overlay(alignment: .top) { Rectangle().fill(CV.hairline).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(CV.hairline).frame(height: 1) }
    }

    @ViewBuilder private func cell(_ s: Stat) -> some View {
        let v = VStack(spacing: 3) {
            Text(s.value).cvText(18, .bold, tracking: -0.3).lineLimit(1).minimumScaleFactor(0.7)
            HStack(spacing: 3) {
                Text(s.label).cvText(11, color: CV.muted).lineLimit(1).minimumScaleFactor(0.8)
                if s.tap != nil { Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(CV.dim) }
            }
        }
        .padding(.horizontal, 4)
        if let t = s.tap { Button(action: t) { v.contentShape(Rectangle()) }.buttonStyle(PressScale()).accessibilityHint("Change start") }
        else { v.accessibilityElement(children: .combine) }
    }

    private var stats: [Stat] {
        var out: [Stat] = []
        let from = "from \(origin ?? "start")"
        if let e = estimate {
            out.append(.init(value: e.distanceText, label: from, tap: changeStart))
            out.append(.init(value: e.durationText, label: "ride time"))
        } else if let km = straightKm {
            out.append(.init(value: km < 1 ? "<1 km" : "\(Int(km.rounded()).formatted()) km", label: from, tap: changeStart))
        } else {
            out.append(.init(value: "Set", label: "your start", tap: changeStart))
        }
        if let e = elevation, e > 0 { out.append(.init(value: "\(e.formatted()) m", label: "altitude")) }
        if let w = weather { out.append(.init(value: "\(Int(w.temperature.rounded()))°", label: w.condition.lowercased())) }
        if out.count < 4, let s = SunTimes.today(at: place.coord) {
            out.append(.init(value: s.set.formatted(date: .omitted, time: .shortened), label: "sunset"))
        }
        return Array(out.prefix(4))
    }
}

/// Practical, computed tips: every line comes from climate averages, today's sun times, the ride estimate,
/// live weather or the services map. Nothing is written by hand or by AI.
private struct RideTips: View {
    let place: DiscoverPlace
    let climate: PlaceInfo.Climate?
    let estimate: RideEstimate?
    let origin: String?
    let elevation: Int?
    let weather: LiveWeather?
    @State private var fuel: NearbyServicesRepository.Result?
    @State private var hospital: NearbyServicesRepository.Result?

    struct Tip { var symbol: String; var tint: Color; var title: String; var detail: String }

    var body: some View {
        Group {
            let list = tips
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
        .task(id: place.id) {
            guard case .found(let r, _) = await NearbyServicesRepository.shared.lookup(center: place.coord, categories: [.fuel, .hospital], minimum: 2, perCategory: 3) else { return }
            fuel = r.filter { $0.place.category == .fuel }.min { $0.distanceKm < $1.distanceKm }
            hospital = r.filter { $0.place.category == .hospital }.min { $0.distanceKm < $1.distanceKm }
        }
    }

    private func km(_ d: Double) -> String { d < 1 ? "under 1 km" : String(format: "%.0f km", d) }

    private var tips: [Tip] {
        var out: [Tip] = []
        let tf = Date.FormatStyle(date: .omitted, time: .shortened)
        // When to leave: arrive with daylight to spare.
        if let e = estimate, e.durationS < 9 * 3600, let sun = SunTimes.today(at: place.coord) {
            let leave = sun.set.addingTimeInterval(-e.durationS - 1800)
            if leave > sun.rise {
                out.append(.init(symbol: "clock", tint: Hue.ember, title: "Start \(origin.map { "from \($0) " } ?? "")by \(leave.formatted(tf)) to beat sunset",
                                 detail: "About \(e.durationText) of riding plus 30 min of stops gets you there before sunset at \(sun.set.formatted(tf))."))
            }
        } else if let e = estimate, e.durationS >= 9 * 3600 {
            out.append(.init(symbol: "bed.double", tint: Hue.ember, title: "Split it over two days",
                             detail: "About \(e.durationText) of riding — more than one day's daylight. Plan a night halt on the way."))
        }
        // This month, from long-term averages.
        if let c = climate {
            let i = Calendar.current.component(.month, from: .now) - 1, m = c.months[i]
            let name = Calendar.current.monthSymbols[i], t = Int(m.temp.rounded()), r = Int(m.rainMM.rounded())
            switch m.rating {
            case .best:  out.append(.init(symbol: "sun.max", tint: Hue.sage, title: "\(name) is a great month here", detail: "Usually around \(t)° with \(r) mm of rain all month."))
            case .fair:  out.append(.init(symbol: "cloud.sun", tint: Hue.honey, title: "\(name) is okay here", detail: "Usually around \(t)° with \(r) mm of rain\(m.reason.map { " — \($0)" } ?? "")."))
            case .avoid:
                let best = c.ranges(.best).first ?? c.ranges(.fair).first
                out.append(.init(symbol: "exclamationmark.triangle", tint: Hue.rose, title: "\(name) is a hard month here",
                                 detail: (m.reason.map { "Expect \($0)." } ?? "") + (best.map { " Better: \($0)." } ?? "")))
            }
            if m.rainMM > 90 { out.append(.init(symbol: "cloud.rain", tint: Hue.sky, title: "Pack rain gear", detail: "About \(r) mm of rain falls here in \(name) on average.")) }
            if m.temp < 12 { out.append(.init(symbol: "thermometer.snowflake", tint: Hue.sky, title: "Pack warm layers", detail: "Average \(name) temperature is \(t)°, colder at dawn and after dark.")) }
        }
        if let w = weather, let p = w.rainChance, p >= 50 {
            let snow = w.temperature <= 1
            out.append(.init(symbol: snow ? "cloud.snow" : "umbrella", tint: Hue.sky, title: snow ? "Snow or rain likely today" : "Rain likely today",
                             detail: "\(p)% chance of \(snow ? "precipitation" : "rain") at \(place.name) today."))
        }
        if let f = fuel {
            let named = f.place.name.lowercased() != f.place.category.label.lowercased() && f.place.name.lowercased() != "fuel station"
            out.append(.init(symbol: "fuelpump", tint: Hue.honey, title: "Nearest fuel is \(km(f.distanceKm)) away",
                             detail: (named ? "\(f.place.name). " : "") + (f.distanceKm > 15 ? "Fill up before you head in." : "Easy to top up nearby.")))
        }
        if let e = elevation, e >= 3000 {
            out.append(.init(symbol: "lungs", tint: Hue.rose, title: "Ride up slowly",
                             detail: "At \(e.formatted()) m the air is thin. Spend a night lower down first and stay hydrated."))
        }
        if let h = hospital, h.distanceKm > 20 || (elevation ?? 0) >= 2500 {
            out.append(.init(symbol: "cross.case", tint: Hue.rose, title: "Nearest hospital is \(km(h.distanceKm)) away", detail: h.place.name))
        }
        if let permit = RegionRules.permit(state: place.state) {
            out.append(.init(symbol: "doc.text", tint: Hue.honey, title: "Carry your \(permit)", detail: "Required in \(place.state ?? "this state") for visitors from other states."))
        }
        return out
    }
}

// MARK: - Sections

/// Section card with a tinted icon, used for every block on the place screen.
struct PlaceSection<Content: View>: View {
    let title: String
    let symbol: String
    var tint: Color = Hue.ember
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 30, height: 30).background(tint.opacity(0.16), in: Circle())
                Text(title).cvText(17, .semibold, tracking: -0.2)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(CV.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(CV.hairline))
    }
}

struct ExpandableText: View {
    let text: String
    var lines = 5
    @State private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).cvText(15, color: CV.text.opacity(0.9), lineHeight: 22)
                .lineLimit(open ? nil : lines)
                .fixedSize(horizontal: false, vertical: true)
            if text.count > lines * 45 {
                Button(open ? "Show less" : "Read more") { withAnimation(.snappy) { open.toggle() } }
                    .cvText(14, .semibold, color: Hue.ember).buttonStyle(.plain)
            }
        }
    }
}

struct SourceLine: View {
    let text: String
    let url: String?
    var body: some View {
        if let u = url.flatMap(URL.init(string:)) {
            Link(destination: u) {
                Label(text, systemImage: "arrow.up.right.square").cvText(11, color: CV.dim).lineLimit(1)
            }
        } else {
            Text(text).cvText(11, color: CV.dim)
        }
    }
}

struct InfoRow: View {
    let symbol: String
    let tint: Color
    let label: String
    let value: String
    var detail: String? = nil
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
                .frame(width: 30, height: 30).background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(label).cvText(12, color: CV.muted)
                Text(value).cvText(15, .semibold).fixedSize(horizontal: false, vertical: true)
                if let detail { Text(detail).cvText(12, color: CV.dim).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: When to go

struct WhenToGoCard: View {
    let climate: PlaceInfo.Climate
    let roadSeason: String?
    @State private var picked: Int? = nil

    var body: some View {
        let months = climate.months
        let best = climate.ranges(.best), fair = climate.ranges(.fair), avoid = climate.ranges(.avoid)
        let maxRain = max(months.map(\.rainMM).max() ?? 1, 60)
        PlaceSection(title: "When to go", symbol: "calendar", tint: Hue.sage) {
            VStack(alignment: .leading, spacing: 6) {
                if !best.isEmpty { verdict("Best", best.joined(separator: ", "), Hue.sage) }
                if !fair.isEmpty { verdict("Okay", fair.joined(separator: ", "), Hue.honey) }
                if !avoid.isEmpty {
                    let text = climate.runs(.avoid).map { run in
                        // The reason of the run's most extreme month (wettest, else hottest/coldest).
                        let ms = run.months.map { months[$0] }
                        let worst = ms.max { a, b in severity(a) < severity(b) }
                        return run.label + (worst?.reason.map { " · \($0)" } ?? "")
                    }
                    verdict("Avoid", text.joined(separator: "\n"), Hue.rose)
                }
                if let r = roadSeason, let w = SeasonWindow.open(r) {
                    verdict("Road", "usually open \(SeasonWindow.months[w.lowerBound])–\(SeasonWindow.months[w.upperBound])", Hue.sky)
                }
            }

            // 12-month chart: average temperature, rain bars, rating strip.
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(months) { m in
                    let on = picked == m.id
                    VStack(spacing: 5) {
                        Text("\(Int(m.temp.rounded()))°").cvText(10, .semibold, color: on ? CV.text : CV.muted)
                        RoundedRectangle(cornerRadius: 3).fill(Hue.sky.opacity(on ? 0.9 : 0.55))
                            .frame(height: max(3, 54 * m.rainMM / maxRain))
                        Capsule().fill(color(m.rating)).frame(height: 5)
                        Text(String(SeasonWindow.months[m.id].prefix(1))).cvText(11, .semibold, color: on ? CV.text : CV.dim)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(on ? Color.white.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(.snappy) { picked = on ? nil : m.id } }
                }
            }
            .frame(height: 110, alignment: .bottom)
            .padding(.top, 4)

            if let i = picked {
                let m = months[i]
                Text("\(SeasonWindow.months[i]): average \(Int(m.temp.rounded()))°, \(Int(m.rainMM)) mm rain")
                    .cvText(13, .medium, color: CV.text.opacity(0.85))
            } else {
                HStack(spacing: 12) {
                    legend(Hue.sky.opacity(0.55), "Rain")
                    legend(Hue.sage, "Best"); legend(Hue.honey, "Okay"); legend(Hue.rose, "Avoid")
                }
            }
            Text("Long-term monthly averages for this area (NASA POWER). Best = under 90 mm of rain and 12–27° on average; okay = under 180 mm and 0–31°. Tap a month for details.")
                .cvText(11, color: CV.dim, lineHeight: 15)
        }
    }

    private func severity(_ m: MonthClimate) -> Double {
        max(m.rainMM / 180, (m.temp - 27) / 4, (12 - m.temp) / 8)
    }

    private func color(_ r: MonthRating) -> Color { r == .best ? Hue.sage : r == .fair ? Hue.honey : Hue.rose }

    private func verdict(_ k: String, _ v: String, _ c: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(k.uppercased()).cvText(10, .heavy, color: c, tracking: 1).frame(width: 46, alignment: .leading)
            Text(v).cvText(15, .semibold, color: k == "Best" ? c : CV.text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 10, height: 6); Text(t).cvText(11, color: CV.muted) }
    }
}

// MARK: Getting there

private struct GettingThereCard: View {
    let place: DiscoverPlace
    let access: PlaceInfo.Access?
    let ride: (title: String, subtitle: String)?

    var body: some View {
        PlaceSection(title: "Getting there", symbol: "point.topleft.down.to.point.bottomright.curvepath.fill", tint: Hue.ember) {
            VStack(alignment: .leading, spacing: 14) {
                if let t = access?.town { InfoRow(symbol: "building.2.fill", tint: Hue.periwinkle, label: "Nearest town", value: t.name, detail: dist(t.km)) }
                if let s = access?.station { InfoRow(symbol: "tram.fill", tint: Hue.lavender, label: "Nearest railway station", value: s.name, detail: dist(s.km)) }
                if let a = access?.airport {
                    InfoRow(symbol: "airplane", tint: Hue.sky, label: "Nearest airport", value: a.name + (a.iata.map { " (\($0))" } ?? ""), detail: dist(a.km))
                }
            }
            MapThumb(center: place.coord).frame(height: 160)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    Text(String(format: "%.4f° N, %.4f° E", place.coord.lat, place.coord.lon)).cvText(11, .semibold, mono: true)
                        .padding(.horizontal, 10).frame(height: 26).background(.black.opacity(0.6), in: Capsule()).padding(10)
                }
                .overlay(alignment: .bottomTrailing) {
                    Button {
                        let item = MKMapItem(placemark: MKPlacemark(coordinate: place.coord.cl)); item.name = place.name; item.openInMaps()
                    } label: {
                        Label("Open in Maps", systemImage: "map.fill").cvText(12, .semibold)
                            .padding(.horizontal, 12).frame(height: 32).liquidGlass(Capsule())
                    }
                    .buttonStyle(.plain).padding(10)
                }
            if access != nil {
                Text("Straight-line distances · stations and towns from GeoNames, airports with scheduled flights from OurAirports")
                    .cvText(11, color: CV.dim, lineHeight: 15)
            }
        }
    }

    private func dist(_ km: Double) -> String { km < 1 ? "Under 1 km away" : "\(Int(km.rounded()).formatted()) km away" }
}

// MARK: Good to know

private struct GoodToKnowCard: View {
    let place: DiscoverPlace
    let elevation: Int?

    var body: some View {
        let rows = self.rows
        if !rows.isEmpty {
            PlaceSection(title: "Good to know", symbol: "info.circle.fill", tint: Hue.sky) {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in r }
                }
            }
        }
    }

    private var rows: [AnyView] {
        var out: [AnyView] = []
        if let permit = RegionRules.permit(state: place.state) {
            out.append(AnyView(InfoRow(symbol: "doc.text.fill", tint: Hue.honey, label: "Permit", value: "\(permit) needed",
                                       detail: "Apply on \(place.state ?? "the state")'s official ILP portal before you ride in.")))
        }
        if let e = elevation, e >= 2500 {
            out.append(AnyView(InfoRow(symbol: "lungs.fill", tint: Hue.rose, label: "Altitude", value: "\(e.formatted()) m above sea level",
                                       detail: e >= 3000 ? "Acute mountain sickness is common above 3,000 m. Climb gradually, rest a day before going higher, and descend if headaches or breathlessness get worse."
                                                         : "Air is noticeably thinner. Take it slow if you have come up quickly.")))
        }
        let f = Dictionary(place.facts.map { ($0.label, $0.value) }, uniquingKeysWith: { a, _ in a })
        if let h = f["Hours"] { out.append(AnyView(InfoRow(symbol: "clock.fill", tint: Hue.sage, label: "Opening hours", value: h, detail: "As mapped on OpenStreetMap; confirm locally"))) }
        if let w = f["Website"], let u = URL(string: w.hasPrefix("http") ? w : "https://\(w)") {
            out.append(AnyView(Link(destination: u) {
                InfoRow(symbol: "globe", tint: Hue.periwinkle, label: "Website", value: u.host() ?? w)
            }.buttonStyle(.plain)))
        }
        if let a = f["Area"] { out.append(AnyView(InfoRow(symbol: "square.dashed", tint: Hue.sage, label: "Area", value: a))) }
        if let n = f["Local name"] { out.append(AnyView(InfoRow(symbol: "character.bubble.fill", tint: Hue.lavender, label: "Local name", value: n))) }
        if let n = f["Also known as"] { out.append(AnyView(InfoRow(symbol: "textformat", tint: Hue.lavender, label: "Also known as", value: n))) }
        if let d = place.district {
            out.append(AnyView(InfoRow(symbol: "map.fill", tint: Hue.periwinkle, label: "District", value: "\(d)\(place.state.map { ", \($0)" } ?? "")")))
        }
        return out
    }
}
