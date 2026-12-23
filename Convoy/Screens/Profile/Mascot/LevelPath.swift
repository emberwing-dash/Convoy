// LevelPath.swift — the level screen's mascot area: the milestone arc (a new outfit every
// 20 levels) and the mascot on its glowing pad.
import SwiftUI

/// Milestones on a dashed arc: reached ones lit, the current one ringed, the rest locked.
/// Tapping one previews that look on the rider below.
struct MilestonePath: View {
    let level: Int
    @Binding var selected: RiderTier?

    private var current: RiderTier { RiderTier.forLevel(level) }
    private let tiers = RiderTier.allCases

    var body: some View {
        GeometryReader { g in
            let pts = points(in: g.size)
            ZStack {
                // Dashed road through the milestones, lit up to the current one.
                curve(pts, upTo: tiers.count - 1)
                    .stroke(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
                curve(pts, upTo: current.rawValue)
                    .stroke(PX.accent.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [5, 5]))
                ForEach(tiers) { t in
                    node(t).position(pts[t.rawValue])
                }
            }
        }
        .frame(height: 112)
    }

    private func points(in size: CGSize) -> [CGPoint] {
        tiers.indices.map { i in
            let u = Double(i) / Double(tiers.count - 1)
            let x = 30 + (size.width - 60) * u
            let y = 70 - sin(u * .pi) * 40 + (u - 0.5) * 8
            return CGPoint(x: x, y: y)
        }
    }

    private func curve(_ pts: [CGPoint], upTo last: Int) -> Path {
        Path { p in
            p.move(to: CGPoint(x: pts[0].x - 30, y: pts[0].y + 14))
            p.addLine(to: pts[0])
            guard last > 0 else { return }
            for i in 1...last {
                let a = pts[i - 1], b = pts[i]
                p.addQuadCurve(to: b, control: CGPoint(x: (a.x + b.x) / 2, y: min(a.y, b.y) - 6))
            }
            if last == tiers.count - 1 { p.addLine(to: CGPoint(x: pts[last].x + 30, y: pts[last].y + 14)) }
        }
    }

    private func node(_ t: RiderTier) -> some View {
        let reached = t <= current
        let isCurrent = t == current
        let isSelected = (selected ?? current) == t
        let size: CGFloat = isCurrent ? 62 : 50
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            selected = t == current ? nil : t
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(Color(hex: 0x1C1A1C))
                    MascotBuddy(tier: t, animated: false)
                        .padding(.top, size * 0.08)
                        .padding(.horizontal, size * 0.1)
                        .clipShape(Circle())
                        .saturation(reached ? 1 : 0)
                        .opacity(reached ? 1 : 0.7)
                    Circle().strokeBorder(isCurrent ? PX.accent : Color.white.opacity(isSelected ? 0.6 : 0.14),
                                          lineWidth: isCurrent ? 2.5 : 1.2)
                }
                .frame(width: size, height: size)
                .shadow(color: isCurrent ? PX.accent.opacity(0.55) : .clear, radius: 12)
                .scaleEffect(isSelected && !isCurrent ? 1.08 : 1)
                HStack(spacing: 3) {
                    Text("Lv \(t.startLevel)").cvText(11, .semibold, color: isCurrent ? PX.accent : CV.muted, inter: true)
                    if !reached { Image(systemName: "lock.fill").font(.system(size: 8, weight: .bold)).foregroundStyle(CV.dim) }
                }
            }
        }
        .buttonStyle(PressScale())
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: isSelected)
        .accessibilityLabel("\(t.name) rider, level \(t.startLevel), \(isCurrent ? "current" : reached ? "reached" : "locked")")
    }
}

/// The mascot on a glowing pad, with its outfit underneath. Tap it to make it cheer.
struct RiderHero: View {
    let level: Int
    let xp: Int
    var preview: RiderTier?

    @State private var cheerAt: Date?
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var current: RiderTier { RiderTier.forLevel(level) }
    private var shown: RiderTier { preview ?? current }

    var body: some View {
        VStack(spacing: 10) {
            ZStack {
                // Warm glow behind the rider
                Ellipse()
                    .fill(RadialGradient(colors: [PX.accent.opacity(0.32), PX.deep.opacity(0.1), .clear],
                                         center: .center, startRadius: 4, endRadius: 170))
                    .frame(width: 300, height: 240)
                    .blur(radius: 16)
                // Pad
                ZStack {
                    Ellipse().fill(PX.accent.opacity(0.12)).frame(width: 200, height: 38)
                    Ellipse().strokeBorder(PX.accent.opacity(0.65), lineWidth: 1.5).frame(width: 200, height: 38)
                    Ellipse().strokeBorder(Color.white.opacity(0.2), style: StrokeStyle(lineWidth: 1, dash: [3, 7], dashPhase: spin ? -200 : 0))
                        .frame(width: 240, height: 50)
                }
                .offset(y: 104)
                MascotBuddy(tier: shown, cheerAt: cheerAt)
                    .frame(width: 200, height: 240)
                    .id(shown)
                    .transition(.asymmetric(insertion: .scale(scale: 0.85).combined(with: .opacity),
                                            removal: .opacity))
                    .saturation(shown > current ? 0.25 : 1)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        cheerAt = .now
                    }
            }
            .frame(height: 260)

            caption
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.8), value: shown)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 30).repeatForever(autoreverses: false)) { spin = true }
        }
    }

    @ViewBuilder private var caption: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("\(shown.name) rider").cvText(15, .bold, color: CV.text, inter: true)
                Text("·").cvText(15, color: CV.dim, inter: true)
                Text(shown.gearName).cvText(15, .medium, color: CV.muted, inter: true)
            }
            if shown > current {
                Label("Unlocks at Level \(shown.startLevel)", systemImage: "lock.fill")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(PX.accent)
            } else if shown < current {
                Text("Reached at Level \(shown.startLevel)").cvText(12, .semibold, color: CV.muted, inter: true)
            } else if let next = current.next, let left = current.levelsToNext(from: level) {
                VStack(spacing: 6) {
                    XPBar(fraction: current.progress(xp: xp), height: 5).frame(width: 180)
                    Text("\(next.gearName) unlocks at Level \(next.startLevel) · \(left) to go")
                        .cvText(12, .medium, color: CV.muted, inter: true)
                }
            } else {
                Text("Top tier reached. Ride on, legend.").cvText(12, .semibold, color: PX.accent, inter: true)
            }
        }
        .animation(nil, value: shown)
    }
}
