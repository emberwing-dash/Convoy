// DetailSections.swift — building blocks shared by the place and route detail screens.
import SwiftUI

/// Sticky bottom bar: save, share, and the main action (as in the reference's "Plan Ride" bar).
struct DetailActionBar: View {
    let saved: Bool
    let shareText: String
    let title: String
    var secondary: (title: String, symbol: String, on: Bool, action: () -> Void)? = nil
    let onSave: () -> Void
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onSave) { barIcon(saved ? "bookmark.fill" : "bookmark") }
                .buttonStyle(.plain).accessibilityLabel(saved ? "Remove from saved" : "Save")
                .sensoryFeedback(.selection, trigger: saved)
            ShareLink(item: shareText) { barIcon("square.and.arrow.up") }.accessibilityLabel("Share")
            if let s = secondary {
                Button(action: s.action) { barIcon(s.on ? "checkmark" : s.symbol, on: s.on) }
                    .buttonStyle(.plain).accessibilityLabel(s.title)
                    .sensoryFeedback(.success, trigger: s.on)
            }
            PlanRideButton(title: title, action: action)
        }
        .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 8)
        .background(CV.bg.opacity(0.96).overlay(alignment: .top) { Rectangle().fill(CV.hairline).frame(height: 1) }.ignoresSafeArea())
    }

    private func barIcon(_ s: String, on: Bool = false) -> some View {
        Image(systemName: s).font(.system(size: 16, weight: .semibold)).foregroundStyle(on ? Hue.sage : CV.text)
            .frame(width: 52, height: 52)
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(CV.hairline))
    }
}

/// Titled card section ("◉ When to go").
struct DetailCard<Content: View>: View {
    let title: String
    let symbol: String
    var tint: Color = Hue.ember
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).foregroundStyle(tint)
                Text(title).cvText(16, .semibold)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
    }
}

/// One at-a-glance tile: icon, value, label. Tappable only when it has an action.
struct GlanceTile: View {
    let symbol: String
    let tint: Color
    let value: String
    let label: String
    var action: (() -> Void)? = nil
    var body: some View {
        Button { action?() } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                    .frame(width: 32, height: 32).background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text(value).cvText(17, .bold).lineLimit(1).minimumScaleFactor(0.7)
                Text(label).cvText(12, color: CV.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
        }
        .buttonStyle(.plain)
        .allowsHitTesting(action != nil)
    }
}

/// Twelve month dots with the open window highlighted (only drawn when the season note names months).
struct SeasonStrip: View {
    let window: ClosedRange<Int>
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                ForEach(0..<12, id: \.self) { m in
                    VStack(spacing: 6) {
                        Circle().fill(window.contains(m) ? Hue.sage : CV.hairline).frame(width: 10, height: 10)
                        Text(String(SeasonWindow.months[m].prefix(1))).cvText(11, .semibold, color: window.contains(m) ? CV.text : CV.dim)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 14) {
                Label("Usually open", systemImage: "circle.fill").cvText(11, color: CV.muted).foregroundStyle(Hue.sage)
                Label("Often closed by snow", systemImage: "circle.fill").cvText(11, color: CV.muted).foregroundStyle(CV.hairline)
            }
            .labelStyle(DotLabel())
        }
    }
    private struct DotLabel: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 5) { configuration.icon.font(.system(size: 7)); configuration.title }
        }
    }
}

/// Nearest fuel / food / health / repair around a point, from the OSM services backend. Renders nothing while
/// loading; one quiet line when the backend can't be reached; only groups that actually have a result.
struct EssentialsNearby: View {
    let center: Coord
    var groups: [EssentialGroup] = EssentialGroup.primary
    var title = "Rider essentials nearby"
    @State private var model = EssentialsModel()

    var body: some View {
        Group {
            switch model.state {
            case .loaded where !model.results.isEmpty:
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: title, subtitle: "Nearest of each within \(Int(model.radiusKm)) km · straight line · OpenStreetMap")
                    VStack(spacing: 0) {
                        let rows = groups.compactMap { g in model.items(g).first.map { (g, $0) } }
                        ForEach(Array(rows.enumerated()), id: \.element.1.place.id) { i, row in
                            if i > 0 { Divider().overlay(CV.hairline).padding(.leading, 62) }
                            ServiceRow(result: row.1, tint: row.0.tint)
                        }
                    }
                    .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.hairline))
                }
            case .unavailable:
                InfoNote(text: "Nearby fuel, food and hospitals will show here once Convoy's services data is reachable.", symbol: "fuelpump", boxed: true)
            default:
                EmptyView()
            }
        }
        .task(id: center) { await model.load(around: center, groups: groups, perCategory: 2, minimum: groups.count) }
    }
}
