// GarageScreen.swift — the Garage: a showroom for your bike, then everything about it.
//
// Top: the bike on a lit floor in its own paint colour, its number plate and odometer, an
// instrument-cluster strip of its key figures, and three health tiles (papers, service, spend).
// Below: Overview · Papers · Service · Costs · Accessories. Gear has its own tab.
import SwiftUI
import UIKit

enum GarageTopTab: String, CaseIterable { case bike = "Bike", gear = "Gear" }

enum GarageSection: String, CaseIterable {
    case overview = "Overview", papers = "Papers", service = "Service", costs = "Costs", parts = "Accessories"
}

enum GarageSheet: Identifiable {
    case addBike, addGear, editBike, service, expense, accessory
    case paper(DocType, BikeDocument?)
    var id: String {
        switch self {
        case .paper(let t, let d): "paper-\(t.rawValue)-\(d?.id.uuidString ?? "new")"
        default: "\(self)"
        }
    }
}

struct GarageView: View {
    @Environment(AppState.self) private var app
    @State private var store = GarageStore.shared

    @State private var topTab: GarageTopTab = .bike
    @State private var section: GarageSection = .overview
    @State private var selectedBikeIndex = 0
    @State private var tint: BikeTint = .fallback
    @State private var scrollY: CGFloat = 0
    @State private var sheet: GarageSheet?
    @State private var confirmRemove = false
    @State private var showReportImage = false
    @State private var showSpecs = false
    @State private var showAbout = false
    @Namespace private var tabNS

    private static let requiredPapers: [DocType] = [.insurance, .puc, .rc, .licence]

    private var bike: GarageBike? {
        guard !store.bikes.isEmpty else { return nil }
        return store.bikes[min(max(0, selectedBikeIndex), store.bikes.count - 1)]
    }
    private var activeTint: BikeTint { topTab == .bike && bike != nil ? tint : .fallback }
    private var accent: Color { activeTint.color }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    GeometryReader { g in
                        Color.clear.onChange(of: g.frame(in: .named("garageScroll")).minY) { _, y in scrollY = y }
                    }
                    .frame(height: 0)

                    header.padding(.horizontal, 20).padding(.top, 8)
                    topToggle.padding(.horizontal, 20).padding(.top, 16)

                    if topTab == .bike {
                        if let b = bike {
                            if store.bikes.count > 1 { bikeSwitcher.padding(.top, 16) }
                            hero(b).padding(.horizontal, 20).padding(.top, 16)
                            plateRow(b).padding(.horizontal, 20).padding(.top, 4)
                            cluster(b).padding(.horizontal, 20).padding(.top, 16)
                            tabBar.padding(.top, 26)
                            VStack(alignment: .leading, spacing: 14) {
                                switch section {
                                case .overview: overview(b)
                                case .papers: papers(b)
                                case .service: service(b)
                                case .costs: costs(b)
                                case .parts: parts(b)
                                }
                            }
                            .padding(.horizontal, 20).padding(.top, 18)
                            .id(section)
                            .transition(.opacity)
                        } else {
                            emptyShowroom.padding(.horizontal, 20).padding(.top, 18)
                        }
                    } else {
                        gearTab.padding(.horizontal, 20).padding(.top, 22)
                    }
                }
                .padding(.bottom, 70)
            }
            .coordinateSpace(name: "garageScroll")
            .scrollIndicators(.hidden)

            Color.clear.frame(height: 0)
                .background(Rectangle().fill(.ultraThinMaterial).environment(\.colorScheme, .dark)
                    .overlay(alignment: .bottom) { Rectangle().fill(CV.separator).frame(height: 0.5) }
                    .ignoresSafeArea(edges: .top))
                .opacity(scrollY < -16 ? 1 : 0)
                .animation(.easeOut(duration: 0.2), value: scrollY < -16)
                .allowsHitTesting(false)
        }
        .background(alignment: .top) { backdrop }
        .animation(.easeInOut(duration: 0.6), value: activeTint)
        .task(id: bike.map { "\($0.id)|\($0.color ?? "")" }) {
            guard let b = bike else { return }
            let t = await BikePaint.tint(for: b)
            withAnimation(.easeInOut(duration: 0.6)) { tint = t }
        }
        .navigationBarBackButtonHidden().toolbar(.hidden, for: .navigationBar)
        .background(SwipeBackEnabler())
        .sheet(item: $sheet) { s in sheetView(s) }
        .alert("Wrong photo?", isPresented: $showReportImage) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Thanks. We'll check the photo for \(bike?.displayName ?? "this bike").")
        }
        .confirmationDialog("Remove \(bike?.displayName ?? "this bike")?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove from garage", role: .destructive) { removeCurrentBike() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its papers, service history and expenses on this phone are removed too.")
        }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetView(_ s: GarageSheet) -> some View {
        switch s {
        case .addBike:
            AddBikeFlowView { b in store.addBike(b); selectedBikeIndex = 0 }
        case .addGear:
            QuickGearAddSheet { g in store.addGear(g) }
        case .editBike:
            if let b = bike {
                EditBikeDetailsSheet(bike: b) { store.updateBike($0) } onDelete: { removeCurrentBike() }
            }
        case .paper(let type, let existing):
            if let b = bike {
                UploadDocSheet(bikeId: type.isRiderPaper ? GarageStore.riderPapersID : b.id, docType: type, existing: existing) {
                    store.saveDoc($0)
                }
            }
        case .service:
            if let b = bike {
                AddServiceSheet(bike: b) { entry, cost in
                    store.addService(entry)
                    if let cost { store.addCost(cost) }
                    if let km = entry.odometerKM, km > (b.odometer ?? 0) { var u = b; u.odometer = km; store.updateBike(u) }
                }
            }
        case .expense:
            if let b = bike { AddExpenseSheet(bikeId: b.id) { store.addCost($0) } }
        case .accessory:
            if let b = bike {
                AddAccessorySheet(bikeId: b.id) { a in
                    store.addAccessory(a)
                    if let c = a.cost { store.addCost(CostEntry(bikeId: b.id, category: "Accessories", amount: c, date: .now, notes: a.name)) }
                }
            }
        }
    }

    private func removeCurrentBike() {
        guard let b = bike else { return }
        withAnimation(.snappy(duration: 0.25)) {
            store.removeBike(id: b.id)
            store.documents.removeAll { $0.bikeId == b.id }
            store.services.removeAll { $0.bikeId == b.id }
            store.costs.removeAll { $0.bikeId == b.id }
            store.accessories.removeAll { $0.bikeId == b.id }
            store.save()
            if selectedBikeIndex >= store.bikes.count { selectedBikeIndex = max(0, store.bikes.count - 1) }
        }
    }

    // MARK: Backdrop

    private var backdrop: some View {
        ZStack(alignment: .top) {
            TopoBackground(glow: false)
            ZStack {
                LinearGradient(colors: [activeTint.deep, activeTint.deep.opacity(0.45), .clear], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [accent.opacity(0.26), .clear], center: UnitPoint(x: 0.5, y: 0.42), startRadius: 0, endRadius: 270)
            }
            .frame(height: 680)
            .offset(y: min(0, scrollY) * 0.5)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            if !app.path.isEmpty { CircleBackButton { app.pop() } }
            Text("Garage").cvText(30, .bold, tracking: -0.6, inter: true)
            Spacer()
            Menu {
                Button { sheet = .addBike } label: { Label("Add a motorcycle", systemImage: "motorcycle") }
                Button { sheet = .addGear } label: { Label("Add riding gear", systemImage: GK.icon(for: .helmet)) }
                if bike != nil {
                    Divider()
                    Button { sheet = .service } label: { Label("Log a service", systemImage: "wrench.and.screwdriver.fill") }
                    Button { sheet = .expense } label: { Label("Add an expense", systemImage: "indianrupeesign.circle.fill") }
                }
            } label: {
                Image(systemName: "plus").font(.system(size: 17, weight: .bold)).foregroundStyle(CV.text)
                    .frame(width: 42, height: 42).liquidGlass(Circle())
            }
            .accessibilityLabel("Add")
        }
    }

    private var topToggle: some View {
        HStack(spacing: 4) {
            pill(.bike, icon: "motorcycle")
            pill(.gear, icon: GK.icon(for: .helmet))
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .environment(\.colorScheme, .dark)
    }

    private func pill(_ tab: GarageTopTab, icon: String) -> some View {
        let on = topTab == tab
        return Button { withAnimation(.snappy(duration: 0.25)) { topTab = tab } } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 14, weight: .bold))
                Text(tab.rawValue).cvText(15, .semibold, color: on ? activeTint.onColor : CV.text.opacity(0.7), inter: true)
            }
            .foregroundStyle(on ? activeTint.onColor : CV.text.opacity(0.7))
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(on ? accent : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var bikeSwitcher: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(store.bikes.enumerated()), id: \.element.id) { i, b in
                    let on = i == selectedBikeIndex
                    Button { withAnimation(.snappy(duration: 0.25)) { selectedBikeIndex = i; section = .overview } } label: {
                        HStack(spacing: 8) {
                            SmallBikeThumb(make: b.make, model: b.model, year: b.year, imageURL: b.imageURL).frame(width: 40, height: 26)
                            Text(b.nickname ?? b.model).cvText(13, on ? .bold : .medium, color: on ? CV.text : CV.text.opacity(0.65), inter: true)
                                .lineLimit(1)
                        }
                        .padding(.leading, 8).padding(.trailing, 14).frame(height: 42)
                        .background(on ? accent.opacity(0.22) : Color.white.opacity(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? accent.opacity(0.7) : Color.white.opacity(0.08), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
    }

    // MARK: Hero

    private func hero(_ b: GarageBike) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(b.make.uppercased()).cvText(12, .heavy, color: accent, tracking: 2, inter: true)
                if let n = b.nickname {
                    Text("·").cvText(12, .bold, color: CV.muted, inter: true)
                    Text("“\(n)”").cvText(13, .semibold, color: CV.text.opacity(0.8), inter: true).lineLimit(1)
                }
            }
            Text(b.model).cvText(34, .bold, tracking: -1, inter: true)
                .lineLimit(2).minimumScaleFactor(0.6).padding(.top, 2)

            ZStack(alignment: .bottom) {
                Ellipse()
                    .fill(RadialGradient(colors: [accent.opacity(0.45), .clear], center: .center, startRadius: 0, endRadius: 160))
                    .frame(width: 330, height: 62).offset(y: 6)
                Ellipse().fill(Color.black.opacity(0.6)).frame(width: 240, height: 18).blur(radius: 10).offset(y: -6)
                BikeImageView(make: b.make, model: b.model, year: b.year, height: 210, imageURL: b.imageURL)
                    .shadow(color: .black.opacity(0.35), radius: 16, y: 10)
                    .padding(.bottom, 4)
            }
            .frame(maxWidth: .infinity).frame(height: 236)
            .contextMenu {
                Button { showReportImage = true } label: { Label("Report wrong photo", systemImage: "exclamationmark.bubble") }
            }
        }
    }

    /// Number plate + odometer, the two things a rider reads off their own bike.
    private func plateRow(_ b: GarageBike) -> some View {
        HStack(spacing: 10) {
            Button { sheet = .editBike } label: {
                if let r = b.regNumber, !r.isEmpty {
                    PlateView(text: r, compact: true)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .bold))
                        Text("Number plate").cvText(13, .semibold, inter: true)
                    }
                    .foregroundStyle(CV.text.opacity(0.75))
                    .padding(.horizontal, 12).frame(height: 30)
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                }
            }
            .buttonStyle(PressScale())
            Spacer()
            Button { sheet = .editBike } label: {
                HStack(spacing: 6) {
                    Image(systemName: "gauge.open.with.lines.needle.33percent").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(accent)
                    if let o = b.odometer {
                        Text(o.formatted()).cvText(14, .bold, mono: true)
                        Text("km").cvText(12, .medium, color: CV.muted, inter: true)
                    } else {
                        Text("Add odometer").cvText(13, .semibold, color: CV.text.opacity(0.75), inter: true)
                    }
                }
                .padding(.horizontal, 12).frame(height: 30)
                .background(Color.white.opacity(0.07), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
            }
            .buttonStyle(PressScale())
        }
    }

    // MARK: Instrument cluster

    @ViewBuilder private func cluster(_ b: GarageBike) -> some View {
        let figures: [(String, String, String, String)] = [
            b.powerBHP.map { (GK.num($0), "bhp", "Power", "bolt.fill") },
            b.torqueNM.map { (GK.num($0), "Nm", "Torque", "arrow.trianglehead.clockwise.rotate.90") },
            b.engineCC.map { ("\($0)", "cc", "Engine", "engine.combustion.fill") },
            b.weightKG.map { ("\($0)", "kg", "Weight", "scalemass.fill") },
            b.topSpeedKMH.map { ("\($0)", "km/h", "Top speed", "speedometer") },
        ].compactMap { $0 }
        if figures.isEmpty {
            Button { sheet = .editBike } label: {
                HStack(spacing: 14) {
                    GKIcon(symbol: "slider.horizontal.3", hue: GK.blue, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Add your bike's specs").cvText(16, .bold, inter: true)
                        Text("Tank size and mileage unlock fuel range on rides.").cvText(12, color: CV.muted, inter: true)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(CV.muted)
                }
                .padding(16).gkCard()
            }
            .buttonStyle(PressScale())
        } else {
            HStack(spacing: 8) {
                ForEach(Array(figures.prefix(4).enumerated()), id: \.offset) { _, f in
                    VStack(alignment: .leading, spacing: 8) {
                        Image(systemName: GK.sym(f.3, "gauge.with.dots.needle.33percent"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accent == .white ? GK.orange : accent)
                            .frame(height: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(alignment: .firstTextBaseline, spacing: 2) {
                                Text(f.0).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                                    .foregroundStyle(CV.text).lineLimit(1).minimumScaleFactor(0.7)
                                Text(f.1).font(.system(size: 11, weight: .medium)).foregroundStyle(CV.muted)
                            }
                            Text(f.2).font(.system(size: 12)).foregroundStyle(CV.muted).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(CV.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(GK.hairline, lineWidth: 1))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Section tabs (underline)

    private var tabBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 22) {
                    ForEach(GarageSection.allCases, id: \.self) { s in
                        let on = section == s
                        Button { withAnimation(.snappy(duration: 0.28)) { section = s } } label: {
                            VStack(spacing: 8) {
                                Text(s.rawValue).cvText(15, on ? .bold : .medium, color: on ? CV.text : CV.muted, inter: true)
                                ZStack {
                                    Capsule().fill(Color.clear).frame(height: 3)
                                    if on { Capsule().fill(accent).frame(height: 3).matchedGeometryEffect(id: "tab", in: tabNS) }
                                }
                            }
                            .fixedSize()
                        }
                        .buttonStyle(.plain).id(s)
                    }
                }
                .padding(.horizontal, 24)
            }
            .overlay(alignment: .bottom) { Rectangle().fill(GK.hairline).frame(height: 1) }
            .onChange(of: section) { _, s in withAnimation { proxy.scrollTo(s, anchor: .center) } }
        }
    }

    // MARK: ■ Overview
    //
    // Short grouped lists, most useful first: what needs attention, then your bike's own details,
    // then paint. The long spec sheet and history text stay folded until asked for.

    @ViewBuilder private func overview(_ b: GarageBike) -> some View {
        let dd = store.docs(for: b.id)
        let have = Self.requiredPapers.compactMap { t in dd.first { $0.type == t } }
        let expired = have.filter(\.isExpired).count
        let soon = have.filter { !$0.isExpired && !$0.noExpiry && $0.isExpiringSoon }.count
        let next = nextService(b)
        let yearSpend = store.costs(for: b.id).filter { Calendar.current.isDate($0.date, equalTo: .now, toGranularity: .year) }
            .reduce(0) { $0 + $1.amount }

        group("At a glance") {
            if let tank = b.tankL, let kmpl = b.mileageKMPL {
                listRow("fuelpump.fill", GK.range, "Full-tank range", value: "\(Int((tank * kmpl).rounded())) km",
                        detail: "\(GK.num(tank)) L × \(GK.num(kmpl)) km/l") { sheet = .editBike }
            } else {
                listRow("fuelpump.fill", GK.range, "Full-tank range", value: nil, detail: "Add tank size and mileage") { sheet = .editBike }
            }
            divider
            listRow("checkmark.seal.fill", GK.papers, "Papers",
                    value: expired > 0 ? "\(expired) expired" : soon > 0 ? "\(soon) expiring" : have.isEmpty ? nil : "\(have.count) of \(Self.requiredPapers.count)",
                    valueColor: expired > 0 ? CV.danger : soon > 0 ? CV.warning : CV.text,
                    detail: have.isEmpty ? "Insurance, PUC, RC, licence" : nil) { go(.papers) }
            divider
            listRow("wrench.and.screwdriver.fill", GK.service, "Next service", value: next?.text,
                    valueColor: next?.due == true ? CV.warning : CV.text,
                    detail: next == nil ? "Log your first service" : nil) { go(.service) }
            divider
            listRow("indianrupeesign", GK.costs, "Spent this year", value: GK.rupees(yearSpend), detail: nil) { go(.costs) }
        }

        group("Your bike") {
            Button { sheet = .editBike } label: {
                HStack(spacing: 12) {
                    GKIcon(symbol: "number", hue: GK.indigo)
                    Text("Registration").cvText(15, inter: true)
                    Spacer()
                    if let r = b.regNumber, !r.isEmpty { PlateView(text: r, compact: true) } else { addLabel }
                }
                .frame(minHeight: 56).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            divider
            listRow("gauge.open.with.lines.needle.33percent", GK.blue, "Odometer",
                    value: b.odometer.map { "\($0.formatted()) km" }, detail: nil) { sheet = .editBike }
            divider
            listRow("tag.fill", GK.pink, "Nickname", value: b.nickname, detail: nil) { sheet = .editBike }
            divider
            listRow("calendar", GK.gray, "Model year", value: "\(b.year)", detail: nil, chevron: false) {}
        }

        paintCard(b)

        let specs: [(String, String, String?)] = [
            b.engineCC.map { ("Engine", "\($0)", "cc") },
            b.powerBHP.map { ("Power", GK.num($0), "bhp") },
            b.torqueNM.map { ("Torque", GK.num($0), "Nm") },
            b.weightKG.map { ("Kerb weight", "\($0)", "kg") },
            b.tankL.map { ("Fuel tank", GK.num($0), "L") },
            b.mileageKMPL.map { ("Mileage", GK.num($0), "km/l") },
            b.topSpeedKMH.map { ("Top speed", "\($0)", "km/h") },
            b.fuelType.map { ("Fuel", $0, nil) },
            b.category.map { ("Type", $0, nil) },
        ].compactMap { $0 }
        let about = [b.lineage.map { "Replaces the \($0)." }, b.aboutGeneration].compactMap { $0 }

        if !specs.isEmpty || !about.isEmpty {
            group(nil) {
                if !specs.isEmpty {
                    disclosure("list.bullet.rectangle.fill", GK.gray, "All specifications", count: specs.count, open: $showSpecs)
                    if showSpecs {
                        VStack(spacing: 0) {
                            ForEach(Array(specs.enumerated()), id: \.offset) { i, s in
                                if i > 0 { Rectangle().fill(GK.hairline).frame(height: 1) }
                                GKSpecRow(label: s.0, value: s.1, unit: s.2)
                            }
                        }
                        .padding(.leading, 44).padding(.bottom, 6)
                        .transition(.opacity)
                    }
                }
                if !specs.isEmpty && !about.isEmpty { divider }
                if !about.isEmpty {
                    disclosure("book.fill", GK.brown, "About this model", count: nil, open: $showAbout)
                    if showAbout {
                        Text(about.joined(separator: "\n\n")).cvText(14, color: CV.text.opacity(0.8), lineHeight: 21, inter: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 44).padding(.bottom, 14)
                            .transition(.opacity)
                    }
                }
            }
        }

        HStack(spacing: 10) {
            Button { sheet = .editBike } label: {
                Label("Edit details", systemImage: "pencil")
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(CV.onAccent)
                    .frame(maxWidth: .infinity).frame(height: 48).background(CV.accent, in: Capsule())
            }
            .buttonStyle(PressScale())
            Button { confirmRemove = true } label: {
                Image(systemName: "trash").font(.system(size: 15, weight: .semibold)).foregroundStyle(CV.danger)
                    .frame(width: 48, height: 48).background(CV.danger.opacity(0.12), in: Circle())
            }
            .buttonStyle(PressScale()).accessibilityLabel("Remove from garage")
        }
        .padding(.top, 4)
    }

    // MARK: List building blocks

    private func go(_ s: GarageSection) { withAnimation(.snappy(duration: 0.28)) { section = s } }

    private var divider: some View { Rectangle().fill(GK.hairline).frame(height: 1).padding(.leading, 44) }

    private func group<C: View>(_ title: String?, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { GKSectionHeader(title: title) }
            VStack(spacing: 0) { content() }
                .padding(.horizontal, 14).gkCard(radius: 20)
        }
    }

    private func listRow(_ icon: String, _ hue: Color, _ title: String, value: String?, valueColor: Color = CV.text,
                         detail: String?, chevron: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                GKIcon(symbol: icon, hue: hue)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).cvText(15, inter: true)
                    if let detail { Text(detail).cvText(12, color: CV.muted, inter: true).lineLimit(1) }
                }
                Spacer(minLength: 8)
                if let value { Text(value).cvText(15, .semibold, color: valueColor, inter: true).lineLimit(1) }
                else if chevron { addLabel }
                if chevron && value != nil {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.muted.opacity(0.6))
                }
            }
            .frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(.plain).allowsHitTesting(chevron)
    }

    private func disclosure(_ icon: String, _ hue: Color, _ title: String, count: Int?, open: Binding<Bool>) -> some View {
        Button { withAnimation(.snappy(duration: 0.28)) { open.wrappedValue.toggle() } } label: {
            HStack(spacing: 12) {
                GKIcon(symbol: icon, hue: hue)
                Text(title).cvText(15, inter: true)
                Spacer()
                if let count { Text("\(count)").cvText(14, color: CV.muted, inter: true) }
                Image(systemName: "chevron.down").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.muted)
                    .rotationEffect(.degrees(open.wrappedValue ? 180 : 0))
            }
            .frame(minHeight: 56).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var addLabel: some View {
        HStack(spacing: 3) {
            Text("Add").cvText(15, .semibold, color: GK.blue, inter: true)
            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(GK.blue)
        }
    }

    private func nextService(_ b: GarageBike) -> (text: String, due: Bool)? {
        guard let s = store.services(for: b.id).max(by: { $0.date < $1.date }) else { return nil }
        if let km = s.nextDueKM, let odo = b.odometer { return km > odo ? ("in \((km - odo).formatted()) km", false) : ("Due now", true) }
        if let d = s.nextDueDate { return d < .now ? ("Due now", true) : (d.formatted(.dateTime.day().month(.abbreviated)), false) }
        return ("Last \(s.date.formatted(.dateTime.day().month(.abbreviated)))", false)
    }

    private func paintCard(_ b: GarageBike) -> some View {
        let named = b.availableColors.filter { BikePaint.color(named: $0) != nil }
        let options = named.isEmpty ? ["Red", "Blue", "Black", "White", "Silver", "Green", "Yellow", "Orange"] : named
        return VStack(alignment: .leading, spacing: 8) {
            GKSectionHeader(title: "Paint")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
                    paintOption("Photo", nil, b.color == nil) { var u = b; u.color = nil; store.updateBike(u) }
                    ForEach(options, id: \.self) { name in
                        paintOption(name, BikePaint.color(named: name).map { Color(uiColor: $0) }, b.color == name) {
                            var u = b; u.color = name; store.updateBike(u)
                        }
                    }
                }
                .padding(.vertical, 14)
            }
            .contentMargins(.horizontal, 14, for: .scrollContent)
            .gkCard(radius: 20)
        }
    }

    private func paintOption(_ label: String, _ swatch: Color?, _ selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if let c = swatch { Circle().fill(c) } else {
                        Circle().fill(Color.white.opacity(0.08))
                        Image(systemName: "photo").font(.system(size: 14, weight: .semibold)).foregroundStyle(CV.text)
                    }
                    if selected {
                        Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.6), radius: 1.5)
                    }
                }
                .frame(width: 36, height: 36).padding(3)
                .overlay(Circle().strokeBorder(selected ? CV.text : Color.white.opacity(0.1), lineWidth: selected ? 2 : 1))
                Text(label).cvText(11, .medium, color: selected ? CV.text : CV.muted, inter: true)
                    .lineLimit(1).frame(width: 56)
            }
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("\(label) paint\(selected ? ", selected" : "")")
    }

    // MARK: ■ Papers

    private func paperStatus(_ d: BikeDocument) -> (text: String, hue: Color) {
        if d.noExpiry { return ("No expiry", CV.success) }
        guard let left = d.daysUntilExpiry else { return ("Added", CV.success) }
        if left < 0 { return ("Expired", CV.danger) }
        if left <= 30 { return ("\(left)d left", CV.warning) }
        return ("Valid", CV.success)
    }

    @ViewBuilder private func papers(_ b: GarageBike) -> some View {
        let dd = store.docs(for: b.id)
        let have = Self.requiredPapers.compactMap { t in dd.first { $0.type == t } }
        let expired = have.filter(\.isExpired).count
        let total = Self.requiredPapers.count

        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(have.count) of \(total) added").cvText(17, .bold, inter: true)
                Spacer()
                if expired > 0 { GKPill(text: "\(expired) expired", hue: CV.danger) }
                else if have.count == total { GKPill(text: "All valid", hue: CV.success) }
            }
            HStack(spacing: 4) {
                ForEach(Self.requiredPapers, id: \.self) { t in
                    let d = dd.first { $0.type == t }
                    Capsule().fill(d.map { paperStatus($0).hue } ?? Color.white.opacity(0.1)).frame(height: 4)
                }
            }
            Text(expired > 0 ? "Renew expired papers before your next ride." : "Keep them handy for roadside checks.")
                .cvText(13, color: CV.muted, inter: true)
        }
        .padding(16).gkCard(radius: 20)

        group(nil) {
            ForEach(Array(Self.requiredPapers.enumerated()), id: \.element) { i, t in
                if i > 0 { divider }
                paperRow(t, dd.first { $0.type == t })
            }
        }

        Label("Stored only on this phone", systemImage: "lock.fill")
            .font(.system(size: 12, weight: .medium)).foregroundStyle(CV.muted).padding(.horizontal, 4)
    }

    private func paperRow(_ t: DocType, _ d: BikeDocument?) -> some View {
        let detail: String = {
            guard let d else { return t.isRiderPaper ? "Shared by all your bikes" : "Not added" }
            let exp = d.noExpiry ? nil : d.expiryDate.map { "\(d.isExpired ? "Expired" : "Until") \(GK.date($0))" }
            return [d.number, exp].compactMap { $0 }.joined(separator: " · ").nilIfEmpty ?? d.provider ?? "Added"
        }()
        return Button { sheet = .paper(t, d) } label: {
            HStack(spacing: 12) {
                GKIcon(symbol: t.icon, hue: GK.color(for: t))
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.short).cvText(15, .medium, inter: true)
                    Text(detail).cvText(12, color: d == nil ? CV.muted : CV.text.opacity(0.65), inter: true).lineLimit(1)
                }
                Spacer(minLength: 8)
                if let d {
                    let st = paperStatus(d)
                    GKPill(text: st.text, hue: st.hue)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.muted.opacity(0.6))
                } else {
                    addLabel
                }
            }
            .frame(minHeight: 62).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let d {
                if let n = d.number { Button { UIPasteboard.general.string = n } label: { Label("Copy number", systemImage: "doc.on.doc") } }
                Button(role: .destructive) { store.removeDoc(id: d.id) } label: { Label("Remove", systemImage: "trash") }
            }
        }
    }

    // MARK: ■ Service

    @ViewBuilder private func service(_ b: GarageBike) -> some View {
        let items = store.services(for: b.id).sorted { $0.date > $1.date }
        if let last = items.first, last.nextDueKM != nil || last.nextDueDate != nil {
            let kmLeft = last.nextDueKM.flatMap { km in b.odometer.map { km - $0 } }
            let due = (kmLeft.map { $0 <= 0 } ?? false) || (last.nextDueDate.map { $0 < .now } ?? false)
            HStack(spacing: 16) {
                GKIcon(symbol: "calendar.badge.clock", hue: due ? CV.warning : GK.service, size: 40)
                VStack(alignment: .leading, spacing: 4) {
                    Text("NEXT SERVICE").cvText(11, .bold, color: CV.muted, tracking: 1.4, inter: true)
                    if let kmLeft {
                        Text(kmLeft > 0 ? "in \(kmLeft.formatted()) km" : "Due now").cvText(22, .bold, inter: true)
                    } else if let d = last.nextDueDate {
                        Text(d < .now ? "Due now" : "by \(GK.date(d))").cvText(22, .bold, inter: true)
                    }
                    Text([last.nextDueKM.map { "at \($0.formatted()) km" }, last.nextDueDate.map { "by \(GK.date($0))" }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .cvText(12, color: CV.muted, inter: true)
                }
                Spacer(minLength: 0)
            }
            .padding(18).gkCard()
        }

        GKSectionHeader(title: "History", action: ("Log service", { sheet = .service }))
        if items.isEmpty {
            emptyState("wrench.and.screwdriver.fill", GK.service, "No services logged yet",
                       "Oil changes, chain care and repairs, with the next due date so you never miss one.",
                       "Log a service") { sheet = .service }
        } else {
            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, s in
                    HStack(alignment: .top, spacing: 14) {
                        VStack(spacing: 0) {
                            Circle().fill(i == 0 ? GK.service : Color.white.opacity(0.25)).frame(width: 11, height: 11)
                                .overlay(Circle().strokeBorder(CV.bg, lineWidth: 2))
                                .padding(.top, 20)
                            if i < items.count - 1 { Rectangle().fill(Color.white.opacity(0.12)).frame(width: 2) }
                        }
                        .frame(width: 12)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(s.title).cvText(15, .bold, inter: true)
                                Spacer()
                                if let c = s.cost { Text(GK.rupees(c)).cvText(14, .semibold, mono: true) }
                            }
                            HStack(spacing: 10) {
                                Label(GK.date(s.date), systemImage: "calendar")
                                if let km = s.odometerKM { Label("\(km.formatted()) km", systemImage: "gauge.open.with.lines.needle.33percent") }
                            }
                            .labelStyle(.titleAndIcon).font(.system(size: 12)).foregroundStyle(CV.muted)
                            if let n = s.notes, !n.isEmpty { Text(n).cvText(13, color: CV.text.opacity(0.75), inter: true) }
                        }
                        .padding(14).gkCard(radius: 18)
                        .padding(.bottom, 10)
                        .contextMenu {
                            Button(role: .destructive) { store.removeService(id: s.id) } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                }
            }
        }
    }

    // MARK: ■ Costs

    @ViewBuilder private func costs(_ b: GarageBike) -> some View {
        let items = store.costs(for: b.id).sorted { $0.date > $1.date }
        let total = items.reduce(0) { $0 + $1.amount }
        let cal = Calendar.current
        let month = items.filter { cal.isDate($0.date, equalTo: .now, toGranularity: .month) }.reduce(0) { $0 + $1.amount }
        let year = items.filter { cal.isDate($0.date, equalTo: .now, toGranularity: .year) }.reduce(0) { $0 + $1.amount }
        let byCat = Dictionary(grouping: items, by: \.category).mapValues { $0.reduce(0) { $0 + $1.amount } }.sorted { $0.value > $1.value }

        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("TOTAL SPENT").cvText(11, .bold, color: CV.muted, tracking: 1.4, inter: true)
                Text(GK.rupees(total)).cvText(38, .bold, mono: true).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            }
            HStack(spacing: 0) {
                miniStat("This month", GK.rupees(month))
                Rectangle().fill(GK.hairline).frame(width: 1, height: 30)
                miniStat("This year", GK.rupees(year))
                if let odo = b.odometer, odo > 0, total > 0 {
                    Rectangle().fill(GK.hairline).frame(width: 1, height: 30)
                    miniStat("Per km", "₹" + String(format: "%.2f", total / Double(odo)))
                }
            }
            if !byCat.isEmpty {
                GeometryReader { g in
                    HStack(spacing: 3) {
                        ForEach(byCat, id: \.key) { e in
                            Capsule().fill(GK.hue(forCost: e.key)).frame(width: max(6, g.size.width * e.value / max(total, 1) - 3))
                        }
                    }
                }
                .frame(height: 8)
                FlowLayout(spacing: 12) {
                    ForEach(byCat, id: \.key) { e in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 2).fill(GK.hue(forCost: e.key)).frame(width: 8, height: 8)
                            Text(e.key).cvText(12, color: CV.muted, inter: true)
                            Text("\(Int((e.value / max(total, 1) * 100).rounded()))%").cvText(12, .semibold, inter: true)
                        }
                    }
                }
            }
        }
        .padding(18).frame(maxWidth: .infinity, alignment: .leading).gkCard()

        GKSectionHeader(title: "Expenses", action: ("Add", { sheet = .expense }))
        if items.isEmpty {
            emptyState("indianrupeesign.circle.fill", GK.costs, "No expenses yet",
                       "Fuel, servicing, parts and insurance add up here, so you know what your bike really costs.",
                       "Add an expense") { sheet = .expense }
        } else {
            let months = Dictionary(grouping: items) { cal.date(from: cal.dateComponents([.year, .month], from: $0.date)) ?? $0.date }
                .sorted { $0.key > $1.key }
            ForEach(months, id: \.key) { m in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(m.key.formatted(.dateTime.month(.wide).year())).cvText(13, .semibold, color: CV.text.opacity(0.8), inter: true)
                        Spacer()
                        Text(GK.rupees(m.value.reduce(0) { $0 + $1.amount })).cvText(12, .semibold, color: CV.muted, mono: true)
                    }
                    .padding(.horizontal, 4)
                    VStack(spacing: 0) {
                        ForEach(Array(m.value.enumerated()), id: \.element.id) { i, c in
                            if i > 0 { Rectangle().fill(GK.hairline).frame(height: 1).padding(.leading, 50) }
                            HStack(spacing: 12) {
                                GKIcon(symbol: GK.icon(forCost: c.category), hue: GK.hue(forCost: c.category), size: 32)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.notes?.isEmpty == false ? c.notes! : c.category).cvText(15, .semibold, inter: true).lineLimit(1)
                                    Text("\(c.category) · \(c.date.formatted(.dateTime.day().month(.abbreviated)))").cvText(12, color: CV.muted, inter: true)
                                }
                                Spacer()
                                Text(GK.rupees(c.amount)).cvText(15, .semibold, mono: true)
                            }
                            .frame(minHeight: 60).contentShape(Rectangle())
                            .contextMenu {
                                Button(role: .destructive) { store.removeCost(id: c.id) } label: { Label("Delete", systemImage: "trash") }
                            }
                        }
                    }
                    .padding(.horizontal, 14).gkCard(radius: 18)
                }
            }
        }
    }

    private func miniStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).cvText(15, .bold, mono: true).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).cvText(11, color: CV.muted, inter: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 2)
    }

    // MARK: ■ Accessories

    @ViewBuilder private func parts(_ b: GarageBike) -> some View {
        let items = store.accessories(for: b.id)
        GKSectionHeader(title: "Fitted to this bike", action: ("Add", { sheet = .accessory }))
        if items.isEmpty {
            emptyState("puzzlepiece.extension.fill", GK.parts, "Nothing fitted yet",
                       "Phone mounts, lights, crash guards, exhausts. Keep track of what's on your bike.",
                       "Add accessory") { sheet = .accessory }
        } else {
            let spent = items.compactMap(\.cost).reduce(0, +)
            if spent > 0 {
                HStack {
                    Text("\(items.count) accessor\(items.count == 1 ? "y" : "ies")").cvText(13, color: CV.muted, inter: true)
                    Spacer()
                    Text(GK.rupees(spent)).cvText(13, .semibold, mono: true)
                }
                .padding(.horizontal, 4)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(items) { a in
                    VStack(alignment: .leading, spacing: 12) {
                        GKIcon(symbol: "puzzlepiece.extension.fill", hue: GK.parts, size: 34)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(a.name).cvText(15, .bold, inter: true).lineLimit(2)
                            Text(a.brand ?? GK.date(a.addedDate)).cvText(12, color: CV.muted, inter: true).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if let c = a.cost { Text(GK.rupees(c)).cvText(14, .semibold, mono: true) }
                    }
                    .padding(14).frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading).gkCard(radius: 18)
                    .contextMenu {
                        Button(role: .destructive) { store.removeAccessory(id: a.id) } label: { Label("Remove", systemImage: "trash") }
                    }
                }
            }
        }
    }

    // MARK: ■ Gear

    private var gearTab: some View {
        let value = store.gearItems.compactMap { g in g.cost.map { $0 * Double(g.quantity) } }.reduce(0, +)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .lastTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Riding gear").cvText(26, .bold, tracking: -0.5, inter: true)
                    Text(store.gearItems.isEmpty ? "What keeps you safe on every ride"
                         : "\(store.gearItems.count) item\(store.gearItems.count == 1 ? "" : "s")\(value > 0 ? " · \(GK.rupees(value))" : "")")
                        .cvText(13, color: CV.muted, inter: true)
                }
                Spacer()
                Button { sheet = .addGear } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                        Text("Add").cvText(14, .semibold, color: CV.onAccent, inter: true)
                    }
                    .foregroundStyle(CV.onAccent).padding(.horizontal, 14).frame(height: 36)
                    .background(Color.white, in: Capsule())
                }
                .buttonStyle(PressScale())
            }
            if store.gearItems.isEmpty {
                emptyState(GK.icon(for: .helmet), GK.gear, "No gear yet",
                           "Helmets, jackets, gloves and boots, with warranty reminders and what you paid.",
                           "Add your first gear") { sheet = .addGear }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                    ForEach(store.gearItems) { gearCard($0) }
                }
            }
        }
    }

    private func gearCard(_ g: GearItem) -> some View {
        let hue = GK.hue(for: g.type)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                GKIcon(symbol: GK.icon(for: g.type), hue: hue, size: 40)
                Spacer()
                GKPill(text: g.condition.rawValue, hue: g.condition == .poor || g.condition == .fair ? CV.warning : CV.text.opacity(0.75))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(g.name).cvText(15, .bold, inter: true).lineLimit(2)
                Text([g.brand, g.size.map { "Size \($0)" }, g.quantity > 1 ? "×\(g.quantity)" : nil].compactMap { $0 }.joined(separator: " · ")
                     .nilIfEmpty ?? g.type.rawValue)
                    .cvText(12, color: CV.muted, inter: true).lineLimit(1)
            }
            Spacer(minLength: 0)
            if g.hasWarranty, let exp = g.warrantyExpiry {
                let days = Calendar.current.dateComponents([.day], from: .now, to: exp).day ?? 0
                let total = max(1.0, exp.timeIntervalSince(g.purchaseDate))
                let p = min(1, max(0, exp.timeIntervalSinceNow / total))
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(Color.white.opacity(0.08)).frame(height: 4)
                        .overlay(alignment: .leading) {
                            GeometryReader { gg in Capsule().fill(days < 0 ? CV.muted : CV.success).frame(width: max(4, gg.size.width * p)) }
                        }
                    Text(days < 0 ? "Warranty ended" : days > 365 ? "Warranty · \(days / 365)y \(days % 365 / 30)m left" : "Warranty · \(days)d left")
                        .cvText(11, .semibold, color: days < 0 ? CV.muted : CV.success, inter: true)
                }
            } else if let c = g.cost {
                Text(GK.rupees(c)).cvText(13, .semibold, color: CV.text.opacity(0.85), mono: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 186, alignment: .topLeading)
        .gkCard(radius: 20)
        .contextMenu {
            Button(role: .destructive) { store.removeGear(id: g.id) } label: { Label("Remove", systemImage: "trash") }
        }
    }

    // MARK: Empty states

    private func emptyState(_ icon: String, _ hue: Color, _ title: String, _ sub: String, _ cta: String, _ action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            GKIcon(symbol: icon, hue: hue, size: 48)
            Text(title).cvText(17, .bold, inter: true)
            Text(sub).cvText(13, color: CV.muted, lineHeight: 18, inter: true).multilineTextAlignment(.center).padding(.horizontal, 12)
            Button(action: action) {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                    Text(cta).cvText(14, .semibold, color: CV.onAccent, inter: true)
                }
                .foregroundStyle(CV.onAccent).padding(.horizontal, 20).frame(height: 42)
                .background(Color.white, in: Capsule())
            }
            .buttonStyle(PressScale()).padding(.top, 4)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 28).padding(.horizontal, 12)
        .gkCard()
    }

    private var emptyShowroom: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
                Image(systemName: "motorcycle").font(.system(size: 110, weight: .thin))
                    .foregroundStyle(Color.white.opacity(0.25))
                    .padding(.bottom, 18)
            }
            .frame(height: 200)
            Text("Your garage is empty").cvText(24, .bold, tracking: -0.4, inter: true).padding(.top, 6)
            Text("Add your bike to keep its specs, papers, service history and costs in one place.")
                .cvText(14, color: CV.muted, lineHeight: 20, inter: true)
                .multilineTextAlignment(.center).padding(.horizontal, 24).padding(.top, 6)
            Button { sheet = .addBike } label: {
                HStack(spacing: 8) {
                    Image(systemName: "plus").font(.system(size: 15, weight: .bold))
                    Text("Add your motorcycle").cvText(16, .semibold, color: CV.onAccent, inter: true)
                }
                .foregroundStyle(CV.onAccent).padding(.horizontal, 28).frame(height: 54)
                .background(CV.accent, in: Capsule())
            }
            .buttonStyle(PressScale()).padding(.top, 22)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 24)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
