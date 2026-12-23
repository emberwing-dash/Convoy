// HomeFirstRun.swift — Home before a rider has any rides: an empty "Up next" slot that mirrors
// the real ride card (same size, same countdown), and the rider's real level at the bottom.
import SwiftUI

// MARK: - Empty next ride

/// Where the next ride's card sits before anything is planned: Ellis riding along a road at
/// dusk. The scene is drawn in code; only Ellis and the bike are artwork. The road's centre
/// line scrolls so it reads as motion (still when Reduce Motion is on).
struct EmptyNextRideCard: View {
    var onPlan: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bob = false

    private let height: CGFloat = 268
    private let radius: CGFloat = 28
    private static let ink = Color(hex: 0x1A120C)

    var body: some View {
        ZStack(alignment: .topLeading) {
            DuskScene()

            // Ellis, wheels on the road.
            Image("ellis_rider")
                .resizable().scaledToFit()
                .frame(width: 214)
                .offset(y: bob ? -1.5 : 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(.trailing, -6).padding(.bottom, 20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Circle().fill(PX.accent).frame(width: 6, height: 6)
                    Text("Nothing planned").cvText(12, .semibold, color: .white.opacity(0.9), inter: true)
                }
                .padding(.horizontal, 11).frame(height: 28)
                .background(Color.black.opacity(0.28), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))

                Text("Plan your\nnext ride")
                    .cvText(30, .bold, color: .white, tracking: -0.8, lineHeight: 33, inter: true)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                    .padding(.top, 14)

                Spacer(minLength: 0)

                Button(action: onPlan) {
                    HStack(spacing: 8) {
                        Text("Plan ride").cvText(16, .semibold, color: Self.ink, inter: true)
                        Image(systemName: "arrow.right").font(.system(size: 14, weight: .bold))
                    }
                    .foregroundStyle(Self.ink)
                    .padding(.horizontal, 22).frame(height: 48)
                    .background(PX.accent, in: Capsule())
                    .shadow(color: PX.accent.opacity(0.35), radius: 12, y: 4)
                }
                .buttonStyle(PressScale())
                .padding(.bottom, 10)
            }
            .padding(20)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .environment(\.colorScheme, .dark)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { bob = true }
        }
    }
}

/// Dusk backdrop: warm sky, a large low sun, two mountain ridges with pines, and a road along
/// the bottom whose centre line scrolls toward the rider.
private struct DuskScene: View {
    @State private var phase: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            let roadTop = h * 0.8
            ZStack(alignment: .topLeading) {
                LinearGradient(colors: [Color(hex: 0x1C1416), Color(hex: 0x3A2420), Color(hex: 0x6B3A24)],
                               startPoint: .top, endPoint: .bottom)
                // Faint stars in the upper sky.
                ForEach(0..<14, id: \.self) { i in
                    Circle().fill(Color.white.opacity(i % 3 == 0 ? 0.5 : 0.25))
                        .frame(width: i % 4 == 0 ? 2 : 1.4, height: i % 4 == 0 ? 2 : 1.4)
                        .position(x: w * (0.08 + CGFloat((i * 37) % 90) / 100), y: h * (0.06 + CGFloat((i * 23) % 30) / 100))
                }
                // Sun with a soft halo, setting behind the ridges.
                Circle().fill(Color(hex: 0xF08A3C).opacity(0.22)).frame(width: w * 0.62).blur(radius: 30)
                    .position(x: w * 0.6, y: h * 0.47)
                Circle()
                    .fill(LinearGradient(colors: [Color(hex: 0xFFC27A), Color(hex: 0xE9783A)], startPoint: .top, endPoint: .bottom))
                    .frame(width: w * 0.36, height: w * 0.36)
                    .position(x: w * 0.6, y: h * 0.47)
                Ridge(points: [0.62, 0.5, 0.58, 0.44, 0.56, 0.42, 0.52, 0.47, 0.55])
                    .fill(Color(hex: 0x4A2C22))
                Ridge(points: [0.74, 0.66, 0.72, 0.62, 0.7, 0.64, 0.6, 0.66, 0.64])
                    .fill(Color(hex: 0x2A1A15))
                Pines().fill(Color(hex: 0x21140F)).frame(width: w * 0.2, height: h * 0.22)
                    .position(x: w * 0.12, y: h * 0.7)
                Pines().fill(Color(hex: 0x21140F)).frame(width: w * 0.16, height: h * 0.18)
                    .position(x: w * 0.94, y: h * 0.72)

                // Road.
                Rectangle().fill(Color(hex: 0x140E0C)).frame(width: w, height: h - roadTop).offset(y: roadTop)
                Rectangle().fill(Color.white.opacity(0.08)).frame(width: w, height: 1).offset(y: roadTop)
                Path { p in p.move(to: CGPoint(x: -40, y: roadTop + (h - roadTop) * 0.55)); p.addLine(to: CGPoint(x: w + 40, y: roadTop + (h - roadTop) * 0.55)) }
                    .stroke(PX.accent.opacity(0.55), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [16, 14], dashPhase: phase))
            }
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { phase = 30 }
        }
        .accessibilityHidden(true)
    }
}

/// A mountain ridge through evenly spaced heights (fractions of the height), filled to the bottom.
private struct Ridge: Shape {
    let points: [CGFloat]
    func path(in r: CGRect) -> Path {
        Path { p in
            let step = r.width / CGFloat(points.count - 1)
            p.move(to: CGPoint(x: 0, y: r.maxY))
            for (i, y) in points.enumerated() { p.addLine(to: CGPoint(x: CGFloat(i) * step, y: r.height * y)) }
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

/// Three pine-tree silhouettes.
private struct Pines: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            for (x, s) in [(0.2, 0.7), (0.5, 1.0), (0.8, 0.8)] as [(CGFloat, CGFloat)] {
                let cx = r.width * x, top = r.height * (1 - s), half = r.width * 0.13 * s
                p.move(to: CGPoint(x: cx, y: top))
                p.addLine(to: CGPoint(x: cx + half, y: r.maxY))
                p.addLine(to: CGPoint(x: cx - half, y: r.maxY))
                p.closeSubpath()
            }
        }
    }
}

// MARK: - Level

/// Ellis and the rider's real level and XP; tap for the level screen.
struct LevelTeaserCard: View {
    @Environment(AppState.self) private var app
    @State private var progress = RiderProgress.shared

    var body: some View {
        let s = progress.summary ?? LevelSummary()
        Button { app.push(.level) } label: {
            HStack(spacing: 14) {
                Image("ellis_mascot").resizable().scaledToFit()
                    .frame(width: 52, height: 52)
                    .background(Circle().fill(RadialGradient(colors: [PX.accent.opacity(0.35), .clear],
                                                             center: .center, startRadius: 2, endRadius: 36)))
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        Text("Level \(s.level)").cvText(16, .bold, color: CV.text, inter: true)
                        Text("· \(s.title)").cvText(14, .medium, color: CV.muted, inter: true).lineLimit(1)
                    }
                    XPBar(fraction: s.fraction, height: 5)
                    Text("\(s.xp.formatted()) XP · \(s.xpToNext.formatted()) to Level \(s.level + 1)")
                        .cvText(12, color: CV.muted, inter: true).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(CV.dim)
            }
            .padding(14)
            .pxCard(radius: 22, tint: PX.accent)
        }
        .buttonStyle(PressScale())
        .task { await progress.load() }
    }
}
