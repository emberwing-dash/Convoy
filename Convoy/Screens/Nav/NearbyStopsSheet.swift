// NearbyStopsSheet.swift — services around the ride, and the card that shows what a stop does to the route
// before anything changes.
import SwiftUI

struct NearbyStopsSheet: View {
    @Bindable var model: NearbyStopsModel
    let destination: Coord?
    let onSelect: (NearbyStop) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var open: String?
    @State private var retry = 0

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("Nearby").font(.title2.bold()).foregroundStyle(CV.text)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.subheadline.bold()).foregroundStyle(CV.text)
                        .frame(width: 44, height: 44).background(.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Close")
            }
            .padding(.horizontal, 16)
            chips
            Picker("Where", selection: $model.scope) { ForEach(NearbyStopsModel.Scope.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).padding(.horizontal, 16)
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(CV.muted)
                    TextField("Filter by name", text: $model.query).textFieldStyle(.plain).autocorrectionDisabled().submitLabel(.done)
                    if !model.query.isEmpty {
                        Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(CV.muted) }
                            .buttonStyle(.plain).accessibilityLabel("Clear")
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                if model.scope == .alongRoute {
                    Menu {
                        Picker("Longest detour", selection: $model.maxDetourKm) {
                            ForEach([1.0, 3, 5, 10], id: \.self) { Text("Up to \(Int($0)) km detour").tag($0) }
                        }
                    } label: {
                        Label("\(Int(model.maxDetourKm)) km", systemImage: "arrow.triangle.branch").font(.subheadline.weight(.semibold))
                            .foregroundStyle(CV.text).padding(.horizontal, 12).frame(minHeight: 44)
                            .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .accessibilityLabel("Longest detour, \(Int(model.maxDetourKm)) kilometres")
                }
            }
            .padding(.horizontal, 16)
            ScrollView { content.padding(.horizontal, 16).padding(.bottom, 32) }
                .scrollIndicators(.hidden).scrollDismissesKeyboard(.immediately)
        }
        .padding(.top, 22)
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationBackground(RideHUD.sheet)
        .presentationCornerRadius(30)
        .task(id: "\(model.searchKey)#\(retry)") { open = nil; await model.load(destination: destination) }
    }

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(NearbyCategory.allCases) { c in
                        let on = c == model.category
                        Button { model.category = c } label: {
                            Label(c.title, systemImage: c.symbol).font(.subheadline.weight(.semibold))
                                .foregroundStyle(on ? CV.onAccent : CV.text)
                                .padding(.horizontal, 14).frame(minHeight: 44)
                                .background(on ? Hue.ember : .white.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain).id(c).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(model.category, anchor: .center) }
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView("Looking around…").tint(Hue.ember).foregroundStyle(CV.muted).padding(.top, 40).frame(maxWidth: .infinity)
        case .offline:
            message("wifi.slash", "Couldn't load places", "Check your connection. Your route keeps working.", retry: true)
        case .noLocation:
            message("location.slash", "Waiting for GPS", "Places near you need your position. Try \"On the way\" or try again in the open.", retry: true)
        case .noRoute:
            message("point.topleft.down.to.point.bottomright.curvepath", "No route to search along", "Try \"Near me\" instead.", retry: false)
        case .loaded where model.results.isEmpty:
            if !model.query.isEmpty, !model.all.isEmpty {
                message("magnifyingglass", "Nothing called \"\(model.query)\"", "\(model.all.count) other places are listed without this filter.", retry: false)
            } else {
                message(model.category.symbol, "No \(model.category.title.lowercased()) found",
                        model.scope == .alongRoute ? "Allow a longer detour or search near you. Not every place is on the map."
                                                   : "Convoy knows of none here. Not every place is on the map.", retry: false)
            }
        case .loaded:
            LazyVStack(spacing: 8) { ForEach(model.results) { row($0) } }
        }
    }

    private func message(_ symbol: String, _ title: String, _ text: String, retry canRetry: Bool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title).foregroundStyle(CV.muted)
            Text(title).font(.headline).foregroundStyle(CV.text)
            Text(text).font(.subheadline).foregroundStyle(CV.muted)
            if canRetry { Button("Try again") { retry += 1 }.buttonStyle(.borderedProminent).tint(Hue.ember).foregroundStyle(CV.onAccent) }
        }
        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 32)
    }

    private func distance(_ s: NearbyStop) -> String {
        if let ahead = s.aheadMeters, let off = s.offRouteMeters {
            let where_ = ahead < 300 ? "Right here" : "\(RiderDistance.text(metres: RiderDistance.round(ahead))) ahead"
            return off < 80 ? "\(where_) · on your route" : "\(where_) · \(RiderDistance.text(metres: RiderDistance.round(off))) off the route"
        }
        let d = RiderDistance.text(metres: RiderDistance.round(s.meters))
        return model.scope == .destination ? "\(d) from the destination" : "\(d) away in a straight line"
    }

    private func row(_ s: NearbyStop) -> some View {
        let isOpen = open == s.id
        return VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.snappy(duration: 0.25)) { open = isOpen ? nil : s.id } } label: {
                HStack(spacing: 12) {
                    Image(systemName: s.category.symbol).font(.body.weight(.semibold)).foregroundStyle(Hue.ember)
                        .frame(width: 44, height: 44).background(Hue.ember.opacity(0.15), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.name).font(.body.weight(.semibold)).foregroundStyle(CV.text).lineLimit(isOpen ? nil : 1)
                        Text(distance(s)).font(.subheadline).foregroundStyle(CV.muted)
                        if let d = s.detail, d != s.name { Text(d).font(.footnote).foregroundStyle(CV.muted).lineLimit(1) }
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.down").font(.footnote.bold()).foregroundStyle(CV.muted).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            if isOpen {
                if let a = s.address { Label(a, systemImage: "mappin").font(.subheadline).foregroundStyle(CV.text) }
                if let h = s.hours {
                    Label("Listed hours: \(h). Check before you go.", systemImage: "clock").font(.subheadline).foregroundStyle(CV.text)
                } else {
                    Label("Opening hours aren't known.", systemImage: "clock").font(.subheadline).foregroundStyle(CV.muted)
                }
                HStack(spacing: 10) {
                    Button { onSelect(s) } label: {
                        Label("See the detour", systemImage: "arrow.triangle.turn.up.right.diamond.fill").font(.subheadline.bold())
                            .foregroundStyle(CV.onAccent).frame(maxWidth: .infinity, minHeight: 46).background(Hue.ember, in: Capsule())
                    }
                    if let p = s.phone, let url = URL(string: "tel://" + p.split(whereSeparator: { ";,/".contains($0) })[0].filter { $0.isNumber || $0 == "+" }) {
                        Button { UIApplication.shared.open(url) } label: {
                            Label("Call", systemImage: "phone.fill").font(.subheadline.bold()).foregroundStyle(CV.text)
                                .padding(.horizontal, 18).frame(minHeight: 46).background(.white.opacity(0.12), in: Capsule())
                        }
                        .accessibilityLabel("Call \(s.name), \(p)")
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - Detour card

enum DetourState {
    case working(ViaStop, StopKind)
    case ready(DetourPreview, StopKind)
    case failed(ViaStop, StopKind)

    var stop: ViaStop {
        switch self { case .working(let s, _), .failed(let s, _): s; case .ready(let p, _): p.stop }
    }
    var kind: StopKind {
        switch self { case .working(_, let k), .ready(_, let k), .failed(_, let k): k }
    }
}

/// "Add this stop?" with what it costs. The route on the bike doesn't change until Add is tapped.
struct DetourCard: View {
    let state: DetourState
    let isGroup: Bool
    let onConfirm: (_ tellGroup: Bool) -> Void
    let onRetry: () -> Void
    let onCancel: () -> Void
    @State private var tellGroup = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.stop.name).font(.title3.bold()).foregroundStyle(CV.text).lineLimit(2)
                switch state {
                case .working:
                    HStack(spacing: 8) { ProgressView().tint(Hue.ember); Text("Working out the detour…").foregroundStyle(CV.muted) }.font(.subheadline)
                case .failed:
                    Text("No detour could be calculated. Your route hasn't changed.").font(.subheadline).foregroundStyle(Hue.honey)
                case .ready(let p, _):
                    Text(cost(p)).font(.headline).foregroundStyle(Hue.ember)
                    Text(kept(p)).font(.subheadline).foregroundStyle(CV.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if isGroup, case .ready = state {
                Toggle("Show this stop to the group", isOn: $tellGroup).font(.subheadline).foregroundStyle(CV.text).tint(Hue.ember)
            }
            HStack(spacing: 10) {
                Button(action: onCancel) {
                    Text("Keep my route").font(.headline).foregroundStyle(CV.text).frame(maxWidth: .infinity, minHeight: 52)
                        .background(.white.opacity(0.1), in: Capsule())
                }
                switch state {
                case .working: EmptyView()
                case .failed:
                    Button(action: onRetry) {
                        Text("Try again").font(.headline).foregroundStyle(CV.onAccent).frame(maxWidth: .infinity, minHeight: 52).background(Hue.ember, in: Capsule())
                    }
                case .ready:
                    Button { onConfirm(isGroup && tellGroup) } label: {
                        Text("Add stop").font(.headline).foregroundStyle(CV.onAccent).frame(maxWidth: .infinity, minHeight: 52).background(Hue.ember, in: Capsule())
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .rideGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private func cost(_ p: DetourPreview) -> String {
        let km = p.addedMeters < 100 ? "No extra distance" : "+\(RiderDistance.text(metres: RiderDistance.round(p.addedMeters)))"
        guard let s = p.addedSeconds else { return km }
        let m = Int((s / 60).rounded())
        return m < 1 ? km : "\(km) · +\(m) min"
    }
    private func kept(_ p: DetourPreview) -> String {
        let back = p.startsAtRider ? "Leaves from where you are, then rejoins your route." : "Follows your route first, then turns off and comes back."
        return p.keptStops == 0 ? back : back + (p.keptStops == 1 ? " Your other stop stays." : " Your other \(p.keptStops) stops stay.")
    }
}
