import SwiftUI

private let panel = CV.surface
private let amber = CV.warning

// ───────────────────────────────────────────────
// MARK: - GarageNav (kept for DocumentView etc.)
// ───────────────────────────────────────────────

struct GarageNav<T: View>: View {
    @Environment(AppState.self) private var app
    let title: String
    @ViewBuilder var trailing: T
    var body: some View {
        ZStack {
            Text(title).cvText(17, .semibold, inter: true)
            HStack { CircleBackButton { app.pop() }; Spacer(); trailing }.padding(.horizontal, 20)
        }.padding(.top, 4).frame(maxHeight: .infinity, alignment: .top)
    }
}

// FlowLayout is defined in RoutesViews.swift — reused here for colour chips.

// ───────────────────────────────────────────────
// MARK: - Add Bike Flow  (matches ref: Select → Confirm)
// ───────────────────────────────────────────────

struct AddBikeFlowView: View {
    @Environment(\.dismiss) private var dismiss
    var onAdd: (GarageBike) -> Void

    @State private var search = ""
    @State private var picked: CatalogBike?
    @State private var nickname = ""
    @State private var dataset = BikeDatasetStore.shared
    private let modelCols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    /// Every model in the team dataset that matches the search (pictures only, no specs).
    private var datasetHits: [Bike] {
        let q = search.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        let curatedImages = Set(filtered.compactMap { $0.imageURL.map(BikeDataset.migrate) })
        return dataset.search(q).filter { !curatedImages.contains($0.url.absoluteString) }
    }

    static func short(_ v: Double) -> String { v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v) }

    /// A dataset bike as a catalog entry; reuses the full-spec entry when it's the same bike.
    private func catalogEntry(for bike: Bike) -> CatalogBike {
        if let known = popularBikesCatalog.first(where: { $0.imageURL.map(BikeDataset.migrate) == bike.url.absoluteString }) {
            return known
        }
        let s = BikeSpecs.lookup(path: bike.path)
        return CatalogBike(make: bike.category, model: bike.model, category: "Motorcycle", engineCC: s?.cc ?? 0,
                           powerBHP: s?.bhp, torqueNM: s?.nm, weightKG: s?.kg, tankL: s?.tankL, mileageKMPL: s?.kmpl,
                           topSpeedKMH: s?.topKmh, fuelType: "Petrol", aboutGeneration: nil, lineage: nil,
                           availableColors: [], imageURL: bike.url.absoluteString, year: bike.year)
    }

    private var filtered: [CatalogBike] {
        guard !search.isEmpty else { return popularBikesCatalog }
        // "Hero MotoCorp" tapped → search "Hero MotoCorp" but make is "Hero"
        // "Harley-Davidson" → make may be "Harley Davidson"
        let s = search
            .replacingOccurrences(of: "Hero MotoCorp", with: "Hero", options: .caseInsensitive)
            .replacingOccurrences(of: "Harley-Davidson", with: "Harley", options: .caseInsensitive)
        return popularBikesCatalog.filter {
            $0.make.localizedCaseInsensitiveContains(s) ||
            $0.model.localizedCaseInsensitiveContains(s) ||
            "\($0.engineCC)".contains(s)
        }
    }

    var body: some View {
        ZStack {
            CV.bg.ignoresSafeArea()
            if let b = picked { confirmView(b) } else { selectView }
        }
        .task { await dataset.loadIfNeeded() }
    }

    private var selectView: some View {
        VStack(spacing: 0) {
            // Compact Header — no xmark, just Cancel aligned left
            HStack {
                Button("Cancel") { dismiss() }
                    .cvText(15, .semibold, color: CV.accentLight, inter: true)
                Spacer()
                Text("Select Your Bike")
                    .cvText(17, .bold, color: CV.text, inter: true)
                Spacer()
                Color.clear.frame(width: 50, height: 1)
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 6)

            // Search bar immediately below header — no extra top gap
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(CV.muted)
                TextField("Try \"Duke 390\", \"Royal Enfield\", \"150cc\"", text: $search).foregroundStyle(CV.text)
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(CV.muted)
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    let brands = ["Honda", "KTM", "Hero MotoCorp",
                                  "Bajaj", "Triumph", "Ducati",
                                  "TVS", "BMW", "Kawasaki",
                                  "Royal Enfield", "Yamaha", "Harley-Davidson"]
                    if search.isEmpty {
                        Text("POPULAR BRANDS").cvText(11, .bold, color: CV.text.opacity(0.5), tracking: 0.8, inter: true)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                            ForEach(brands, id: \.self) { b in
                                Button {
                                    if search == b { search = "" } else { search = b }
                                } label: {
                                    VStack(spacing: 6) {
                                        brandLogoView(b)
                                        Text(b).cvText(12, .semibold, color: CV.text, inter: true).lineLimit(1).minimumScaleFactor(0.8)
                                    }
                                    .frame(maxWidth: .infinity).frame(height: 84)
                                    .background(search == b ? CV.accentSoft : CV.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(search == b ? CV.accent : Color.white.opacity(0.08), lineWidth: 1))
                                }.buttonStyle(.plain)
                            }
                        }
                    } else {
                        // While searching, brands shrink to one row so results stay on screen.
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                // The picked brand leads the row so it's always visible.
                                ForEach(brands.filter { $0 == search } + brands.filter { $0 != search }, id: \.self) { b in
                                    Button { search = (search == b ? "" : b) } label: {
                                        HStack(spacing: 6) {
                                            brandLogoView(b).scaleEffect(0.6).frame(width: 26, height: 26)
                                            Text(b).cvText(13, .semibold, color: search == b ? CV.onAccent : CV.text, inter: true)
                                        }
                                        .padding(.leading, 6).padding(.trailing, 12).frame(height: 38)
                                        .background(search == b ? CV.accent : CV.surface, in: Capsule())
                                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                                    }.buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.horizontal, -20).contentMargins(.horizontal, 20, for: .scrollContent)
                    }

                    if !filtered.isEmpty {
                        Text(search.isEmpty ? "POPULAR IN INDIA" : "WITH FULL SPECS")
                            .cvText(11, .bold, color: CV.text.opacity(0.5), tracking: 0.8, inter: true)
                    }
                    ForEach(filtered) { b in
                        Button { withAnimation { picked = b } } label: {
                            HStack(spacing: 14) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(CV.bg2).frame(width: 58, height: 48)
                                    SmallBikeThumb(make: b.make, model: b.model, year: b.year, imageURL: b.imageURL)
                                        .frame(width: 54, height: 38)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(b.make).cvText(12, color: CV.muted, inter: true)
                                    Text(b.model).cvText(16, .bold, color: CV.text, inter: true)
                                    Text(b.categoryAndCC).cvText(12, color: CV.muted, inter: true)
                                }; Spacer()
                            }
                            .padding(14).background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
                        }.buttonStyle(.plain)
                    }

                    datasetSection
                }.padding(.horizontal, 20).padding(.bottom, 30)
            }.scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.immediately)
        }
        .padding(.top, 12)
        .frame(maxHeight: .infinity, alignment: .top)
    }


    // MARK: All models (team dataset)

    @ViewBuilder
    private var datasetSection: some View {
        let q = search.trimmingCharacters(in: .whitespaces)
        if q.count >= 2 {
            let hits = datasetHits
            if dataset.loading && dataset.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().tint(CV.accent)
                    Text("Loading 10,000+ models…").cvText(13, color: CV.muted, inter: true)
                }.frame(maxWidth: .infinity).padding(.vertical, 18)
            } else if dataset.failed && dataset.isEmpty {
                VStack(spacing: 8) {
                    Text("Couldn't load the full model list").cvText(14, .semibold, color: CV.text, inter: true)
                    Text("Showing bikes with full specs only. Check your connection.")
                        .cvText(12, color: CV.muted, inter: true).multilineTextAlignment(.center)
                    Button("Try again") { Task { await dataset.loadIfNeeded() } }
                        .cvText(13, .bold, color: CV.accentLight, inter: true)
                }.frame(maxWidth: .infinity).padding(16)
                .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else if !hits.isEmpty {
                HStack {
                    Text("ALL MODELS").cvText(11, .bold, color: CV.text.opacity(0.5), tracking: 0.8, inter: true)
                    Spacer()
                    Text(hits.count >= 60 ? "Top 60 · refine your search" : "\(hits.count) found")
                        .cvText(11, color: CV.muted, inter: true)
                }.padding(.top, 4)
                LazyVGrid(columns: modelCols, spacing: 10) {
                    ForEach(hits) { bike in
                        Button { withAnimation { picked = catalogEntry(for: bike) } } label: { modelCard(bike) }
                            .buttonStyle(.plain)
                    }
                }
            } else if filtered.isEmpty && !dataset.loading {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 22)).foregroundStyle(CV.muted)
                    Text("No bikes match \"\(q)\"").cvText(14, .semibold, color: CV.text, inter: true)
                    Text("Try the brand and model, like \"Bajaj Pulsar\".").cvText(12, color: CV.muted, inter: true)
                }.frame(maxWidth: .infinity).padding(.vertical, 28)
            }
        }
    }

    private func modelCard(_ bike: Bike) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(CV.bg2)
                CachedImage(url: bike.url) {
                    Image(systemName: "motorcycle").font(.system(size: 24)).foregroundStyle(CV.muted)
                }
                .padding(8)
            }
            .frame(height: 96)
            VStack(alignment: .leading, spacing: 2) {
                Text(bike.category).cvText(11, color: CV.muted, inter: true).lineLimit(1)
                Text(bike.model).cvText(14, .bold, color: CV.text, inter: true)
                    .lineLimit(2).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
            }.padding(.horizontal, 4)
        }
        .padding(8)
        .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.06), lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(bike.name)
    }

    @ViewBuilder
    private func brandLogoView(_ brand: String) -> some View {
        ZStack {
            Circle()
                .fill(Color.white.opacity(0.06))
                .frame(width: 44, height: 44)
            if let localAsset = BikeLibrary.localLogoAsset(for: brand) {
                Image(localAsset)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 32, height: 32)
            } else if let remoteURL = BikeDataset.logoURL(for: brand) {
                CachedImage(url: remoteURL) {
                    Image(systemName: "motorcycle")
                        .font(.system(size: 20))
                        .foregroundStyle(CV.accent)
                }
                .frame(width: 32, height: 32)
            } else {
                Image(systemName: "motorcycle")
                    .font(.system(size: 20))
                    .foregroundStyle(CV.accent)
            }
        }
    }

    private func chip(_ t: String) -> some View {
        Text(t).cvText(13, .semibold, color: CV.text, inter: true)
            .padding(.horizontal, 14).frame(height: 36)
            .background(CV.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }

    private func confirmView(_ b: CatalogBike) -> some View {
        VStack(spacing: 0) {
            HStack {
                Button("Cancel") { dismiss() }.cvText(15, .semibold, color: CV.muted, inter: true)
                Spacer(); Text("Confirm Bike").cvText(17, .bold, color: CV.text, inter: true); Spacer()
                Color.clear.frame(width: 50, height: 1)
            }.padding(.horizontal, 20).padding(.top, 16)

            VStack(spacing: 24) {
                VStack(spacing: 16) {
                    // Show real motorcycle image from API
                    BikeImageView(make: b.make, model: b.model, year: b.year, height: 140, imageURL: b.imageURL)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 16)

                    VStack(spacing: 6) {
                        Text("\(b.make) \(b.model)").cvText(22, .bold, color: CV.text, inter: true).multilineTextAlignment(.center)
                        HStack(spacing: 6) {
                            Image(systemName: "motorcycle")
                            Text(b.engineCC > 0 ? "\(b.category) · \(b.engineCC)cc" : (b.year.map { "Model year \($0)" } ?? b.category))
                        }.cvText(14, color: CV.muted, inter: true)
                        let specs = [b.powerBHP.map { "\(Self.short($0)) bhp" }, b.torqueNM.map { "\(Self.short($0)) Nm" },
                                     b.weightKG.map { "\($0) kg" }, b.tankL.map { "\(Self.short($0)) L tank" }].compactMap { $0 }
                        if !specs.isEmpty {
                            Text(specs.joined(separator: "  ·  ")).cvText(13, .semibold, color: CV.text.opacity(0.85), inter: true)
                                .padding(.top, 2)
                        }
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 32)
                .background(CV.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))

                if b.tankL == nil || b.mileageKMPL == nil {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "info.circle.fill").foregroundStyle(CV.accentLight)
                        Text(b.tankL == nil && b.powerBHP == nil
                             ? "We don't have full specs for this model yet. Add tank size and mileage later in Edit details to get fuel range on rides."
                             : "Add your bike's mileage later in Edit details to get fuel range on rides.")
                            .cvText(12, color: CV.muted, inter: true).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(12)
                    .background(CV.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("Nickname (optional)").cvText(14, .bold, color: CV.text, inter: true)
                    TextField("e.g., My Daily Rider", text: $nickname)
                        .padding(.horizontal, 16).frame(height: 52)
                        .background(CV.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(CV.text)
                }

                Button {
                    let g = GarageBike(make: b.make, model: b.model, year: b.year ?? Calendar.current.component(.year, from: .now),
                                       nickname: nickname.isEmpty ? nil : nickname,
                                       category: b.category, engineCC: b.engineCC > 0 ? b.engineCC : nil,
                                       fuelType: b.fuelType, powerBHP: b.powerBHP,
                                       torqueNM: b.torqueNM, weightKG: b.weightKG,
                                       tankL: b.tankL, mileageKMPL: b.mileageKMPL,
                                       topSpeedKMH: b.topSpeedKMH,
                                       aboutGeneration: b.aboutGeneration,
                                       lineage: b.lineage, availableColors: b.availableColors,
                                       imageURL: b.imageURL)
                    onAdd(g); dismiss()
                } label: {
                    HStack(spacing: 8) { Image(systemName: "plus.circle.fill"); Text("Add to Garage") }
                        .cvText(16, .bold, color: CV.onAccent, inter: true)
                        .foregroundStyle(CV.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 56)
                        .background(CV.accent, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                }.buttonStyle(.plain)

                Button { withAnimation { picked = nil } } label: {
                    HStack(spacing: 6) { Image(systemName: "chevron.left"); Text("Choose a different bike") }
                        .cvText(15, .semibold, color: CV.accentLight, inter: true)
                }.buttonStyle(.plain)

                Spacer()
            }.padding(.horizontal, 20).padding(.top, 24)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

// ───────────────────────────────────────────────
// MARK: - DocumentView  (kept for .document(name) route)
// ───────────────────────────────────────────────

struct DocumentView: View {
    @Environment(AppState.self) private var app
    let name: String
    @State private var reminder = true

    var body: some View {
        ZStack(alignment: .top) {
            ContourBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 12) {
                            Text("IL").cvText(18, .bold, color: CV.ink, inter: true)
                                .frame(width: 44, height: 44)
                                .background(Color(hex: 0xF5EDDE), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("ICICI Lombard").cvText(18, .bold, inter: true)
                                Text("Comprehensive · Two-wheeler").cvText(12, color: CV.text.opacity(0.55), inter: true)
                            }; Spacer()
                            Text("● Active").cvText(12, .semibold, color: CV.green, inter: true)
                                .padding(.horizontal, 10).frame(height: 25).background(CV.green.opacity(0.18), in: Capsule())
                        }
                        Text("POLICY NUMBER").cvText(11, .semibold, color: CV.text.opacity(0.5), tracking: 0.5, inter: true).padding(.top, 22)
                        HStack {
                            Text("3005 / 2918 / 4471 / 00").cvText(17, .bold, inter: true); Spacer()
                            Text("Copy").cvText(13, .semibold, color: CV.text.opacity(0.6), inter: true)
                        }.padding(.top, 4)
                        HStack {
                            Text("15 Mar 2026").cvText(12, color: CV.text.opacity(0.55), inter: true); Spacer()
                            Text("14 Mar 2027").cvText(12, color: CV.text.opacity(0.55), inter: true)
                        }.padding(.top, 18)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.15))
                                Capsule().fill(CV.text).frame(width: g.size.width * 0.59)
                                Circle().fill(CV.text).frame(width: 12, height: 12).offset(x: g.size.width * 0.59 - 6)
                            }
                        }.frame(height: 12).padding(.top, 6)
                        HStack { Text("151 days left").cvText(14, .semibold, inter: true); Spacer()
                            Text("Renews 14 Mar 2027").cvText(12, color: CV.text.opacity(0.55), inter: true) }.padding(.top, 8)
                    }
                    .padding(18)
                    .background(LinearGradient(colors: [CV.accent.opacity(0.18), panel], startPoint: .topTrailing, endPoint: .bottomLeading),
                                in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                    .padding(.top, 62)

                    Text("WHAT'S COVERED").cvText(12, .semibold, color: CV.text.opacity(0.5), tracking: 0.5, inter: true).padding(.top, 20).padding(.leading, 4)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) { covChip("Own damage"); covChip("Third party") }
                        HStack(spacing: 8) { covChip("Zero depreciation"); covChip("Roadside assist") }
                    }.padding(.top, 8)

                    HStack(spacing: 12) {
                        IconBadge(symbol: "bell.fill", color: Hue.honey, size: 40)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Renewal reminder").cvText(15, .semibold, inter: true)
                            Text("30 days before · 12 Feb 2027").cvText(12, color: CV.text.opacity(0.55), inter: true)
                        }; Spacer()
                        Toggle("", isOn: $reminder).labelsHidden().tint(CV.green)
                    }
                    .padding(.horizontal, 16).frame(height: 68)
                    .background(panel, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
                    .padding(.top, 14)
                }.padding(.horizontal, 20).padding(.bottom, 110)
            }.scrollIndicators(.hidden)
            GarageNav(title: name) { Color.clear.frame(width: 44) }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 10) {
                ShareLink(item: "\(name) · Classic 350 · KA 01 RK 3500") {
                    Text("Share").cvText(15, .semibold, inter: true).frame(width: 120, height: 52)
                        .background(panel, in: Capsule()).overlay(Capsule().strokeBorder(Color.white.opacity(0.15), lineWidth: 1))
                }
                PrimaryButton(title: "View PDF").frame(height: 52)
            }.padding(.horizontal, 20).padding(.bottom, 8)
        }
        .navigationBarBackButtonHidden().toolbar(.hidden, for: .navigationBar).background(SwipeBackEnabler())
    }

    private func covChip(_ t: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(CV.green)
            Text(t).cvText(14, .medium, inter: true)
        }
        .padding(.horizontal, 14).frame(height: 34)
        .background(Color.white.opacity(0.05), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    }
}
