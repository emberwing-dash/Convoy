// FeatureIllustrations.swift — small pictures for the onboarding tour, one per feature.
// They are drawings of what each feature does, not live data. Each one animates once, for about
// two seconds, the first time its page is shown, then stops (no endless redraws). Reduce Motion
// shows the finished picture straight away.
import SwiftUI

/// A card that holds an illustration. No shadow: a shadow around moving content is re-blurred
/// every frame, which is what made the old tour stutter.
struct IlloCard<Content: View>: View {
    var tint: Color
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(LinearGradient(colors: [Color(hex: 0x23201F), Color(hex: 0x171515)], startPoint: .top, endPoint: .bottom))
            )
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(tint.opacity(0.28), lineWidth: 1))
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

/// Plays `content(progress)` from 0 to 1 once, the first time `active` is true, then stops the
/// timeline. Inactive pages that never played show the start; pages already seen stay finished.
struct PlayOnce<Content: View>: View {
    var active: Bool
    var duration: Double = 2
    @ViewBuilder var content: (Double) -> Content

    @State private var start: Date?
    @State private var finished = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: start == nil || finished || reduceMotion)) { tl in
            content(progress(at: tl.date))
        }
        .drawingGroup()   // one layer: shapes, text and gradients are composited together
        .task(id: active) {
            guard active, start == nil, !reduceMotion else { return }
            start = .now
            try? await Task.sleep(for: .seconds(duration))
            finished = true
        }
    }

    private func progress(at date: Date) -> Double {
        if reduceMotion || finished { return 1 }
        guard let start else { return 0 }
        let t = min(1, max(0, date.timeIntervalSince(start) / duration))
        return 1 - pow(1 - t, 3)   // ease out
    }
}

// MARK: - Record: a route draws itself

struct RecordIllo: View {
    var tint: Color
    var active = true
    var body: some View {
        PlayOnce(active: active, duration: 2.2) { p in
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(p < 1 ? Color(hex: 0xFF5A5A) : Hue.sage).frame(width: 7, height: 7)
                    Text(p < 1 ? "RECORDING" : "RIDE SAVED").cvText(10, .bold, color: CV.muted, tracking: 0.8)
                    Spacer()
                }
                GeometryReader { g in
                    let path = route(in: g.size)
                    ZStack {
                        path.stroke(Color.white.opacity(0.08), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                        path.trimmedPath(from: 0, to: p)
                            .stroke(LinearGradient(colors: [tint, Hue.ember], startPoint: .leading, endPoint: .trailing),
                                    style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                        if let head = path.trimmedPath(from: 0, to: max(0.001, p)).currentPoint {
                            Circle().fill(.white).frame(width: 12, height: 12)
                                .overlay(Circle().stroke(tint, lineWidth: 3))
                                .position(head)
                        }
                        Image(systemName: "flag.checkered").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white.opacity(0.7))
                            .position(x: g.size.width - 14, y: 16)
                    }
                }
                .padding(.vertical, 8)
                HStack {
                    stat(String(format: "%.1f", 42.0 * p), "km")
                    Spacer()
                    stat("\(Int(68 * p))", "min")
                    Spacer()
                    stat("\(Int(36 * p))", "km/h")
                }
            }
            .padding(16)
        }
        .accessibilityHidden(true)
    }

    private func route(in s: CGSize) -> Path {
        Path { p in
            p.move(to: CGPoint(x: 12, y: s.height - 10))
            p.addCurve(to: CGPoint(x: s.width * 0.45, y: s.height * 0.45),
                       control1: CGPoint(x: s.width * 0.25, y: s.height - 10), control2: CGPoint(x: s.width * 0.18, y: s.height * 0.4))
            p.addCurve(to: CGPoint(x: s.width - 14, y: 22),
                       control1: CGPoint(x: s.width * 0.75, y: s.height * 0.5), control2: CGPoint(x: s.width * 0.7, y: 18))
        }
    }

    private func stat(_ v: String, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(v).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(CV.text)
            Text(unit).cvText(11, .semibold, color: CV.muted)
        }
    }
}

// MARK: - Crew: riders gather at the rally point

struct CrewIllo: View {
    var tint: Color
    var active = true
    private let riders: [(String, Color)] = [("A", Hue.ember), ("R", Hue.lavender), ("M", Hue.sage), ("K", Hue.sky)]
    var body: some View {
        PlayOnce(active: active, duration: 2.4) { p in
            GeometryReader { g in
                let road = path(in: g.size)
                ZStack {
                    road.stroke(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    road.stroke(tint.opacity(0.7), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [6, 6]))
                    VStack(spacing: 2) {
                        Image(systemName: "flag.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(Hue.ember)
                        Text("Rally").cvText(9, .bold, color: CV.text)
                    }
                    .padding(6).background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                    .position(x: g.size.width - 40, y: 26)
                    ForEach(riders.indices, id: \.self) { i in
                        // Riders set off one after another and bunch up at the rally point.
                        let u = 0.06 + p * (0.86 - Double(i) * 0.07)
                        if let pt = road.trimmedPath(from: 0, to: max(0.001, u)).currentPoint {
                            Text(riders[i].0)
                                .font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.black)
                                .frame(width: 24, height: 24)
                                .background(riders[i].1, in: Circle())
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                                .position(pt)
                        }
                    }
                }
            }
            .padding(14)
        }
        .accessibilityHidden(true)
    }

    private func path(in s: CGSize) -> Path {
        Path { p in
            p.move(to: CGPoint(x: 18, y: s.height - 18))
            p.addLine(to: CGPoint(x: s.width * 0.36, y: s.height - 18))
            p.addQuadCurve(to: CGPoint(x: s.width * 0.5, y: s.height * 0.5), control: CGPoint(x: s.width * 0.5, y: s.height - 18))
            p.addQuadCurve(to: CGPoint(x: s.width - 40, y: 46), control: CGPoint(x: s.width * 0.5, y: 46))
        }
    }
}

// MARK: - Safety: SOS reaches your contacts

struct SafetyIllo: View {
    var tint: Color
    var active = true
    var body: some View {
        PlayOnce(active: active, duration: 2) { p in
            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(tint.opacity(0.5 * (1 - p)), lineWidth: 2)
                        .frame(width: 70 + CGFloat(p) * 50, height: 70 + CGFloat(p) * 50)
                    Circle().fill(RadialGradient(colors: [Color(hex: 0xFF6B6B), Color(hex: 0xC62F3B)], center: .topLeading, startRadius: 4, endRadius: 70))
                        .frame(width: 70, height: 70)
                    Text("SOS").font(.system(size: 18, weight: .black, design: .rounded)).foregroundStyle(.white)
                }
                .frame(width: 120)
                VStack(alignment: .leading, spacing: 10) {
                    row("phone.fill", "Mum", done: p > 0.3)
                    row("phone.fill", "Riding buddy", done: p > 0.55)
                    row("location.fill", "Location sent", done: p > 0.8)
                }
            }
            .padding(16)
        }
        .accessibilityHidden(true)
    }

    private func row(_ s: String, _ text: String, done: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: s).font(.system(size: 10, weight: .bold)).foregroundStyle(Hue.sage)
                .frame(width: 22, height: 22).background(Hue.sage.opacity(0.15), in: Circle())
            Text(text).cvText(12, .semibold, color: CV.text)
            Spacer(minLength: 0)
            Image(systemName: done ? "checkmark.circle.fill" : "circle.dotted")
                .font(.system(size: 12, weight: .bold)).foregroundStyle(done ? Hue.sage : CV.dim)
        }
    }
}

// MARK: - Level up: Ellis's outfits light up as XP rises

struct LevelIllo: View {
    var tint: Color
    var active = true
    var body: some View {
        PlayOnce(active: active, duration: 2.4) { p in
            let reached = Int(p * 5.999)
            VStack(spacing: 12) {
                HStack(spacing: 2) {
                    ForEach(RiderTier.allCases) { tier in
                        VStack(spacing: 2) {
                            MascotBuddy(tier: tier, animated: false)   // still drawings
                                .frame(width: 48, height: 58)
                                .saturation(tier.rawValue <= reached ? 1 : 0)
                                .opacity(tier.rawValue <= reached ? 1 : 0.4)
                                .scaleEffect(tier.rawValue == reached ? 1.12 : 1)
                            Text("\(tier.startLevel)").cvText(9, .bold, color: tier.rawValue <= reached ? tint : CV.dim)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    GeometryReader { g in
                        Capsule().fill(LinearGradient(colors: [Hue.ember, tint], startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(10, g.size.width * p))
                    }
                }
                .frame(height: 8)
                HStack {
                    Label("+1 XP per km", systemImage: "bolt.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(CV.muted)
                    Spacer()
                    Text("Lv \(max(1, Int(p * 100)))").font(.system(size: 13, weight: .bold, design: .rounded)).monospacedDigit().foregroundStyle(tint)
                }
            }
            .padding(16)
        }
        .accessibilityHidden(true)
    }
}
