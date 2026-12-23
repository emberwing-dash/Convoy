// FeatureIntroView.swift
// The onboarding tour: four short pages (record, ride together, stay safe, level up). Each page has a
// small picture that animates once when it first appears, then stays still, so the tour stays
// smooth. Ellis, the mascot, shows up on the safety and level pages: he hops once when the page
// opens and then stands still. Skip is always there; Reduce Motion shows every picture finished.
// No permission prompts, no real data: the pictures are illustrations.

import SwiftUI

struct FeatureIntroView: View {
    var onDone: () -> Void

    enum Illo { case record, crew, safety, level }

    struct Page: Identifiable {
        let id: Int
        let eyebrow: String
        let title: String
        let line: String
        let tint: Color
        let illo: Illo
        /// Ellis on this page: his outfit and what he says.
        var ellis: (tier: RiderTier, says: String)? = nil
    }

    static let pages: [Page] = [
        Page(id: 0, eyebrow: "Record", title: "Every ride,\non the record.",
             line: "Tap start and ride. Convoy maps your route, distance and pace.",
             tint: Hue.periwinkle, illo: .record),
        Page(id: 1, eyebrow: "Ride together", title: "Ride out\nas one.",
             line: "Invite your crew and see everyone live on one map.",
             tint: Hue.lavender, illo: .crew),
        Page(id: 2, eyebrow: "Safety", title: "Help is\none tap away.",
             line: "SOS sends your location to your emergency contacts.",
             tint: Hue.rose, illo: .safety,
             ellis: (.track, "Add your contacts once. I'll keep them one tap away.")),
        Page(id: 3, eyebrow: "Level up", title: "Ride more,\nlevel up.",
             line: "Every km earns XP. New outfit every 20 levels.",
             tint: Hue.honey, illo: .level,
             ellis: (.legend, "Let's see how far we go together!")),
    ]

    @State private var index = 0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isLast: Bool { index == Self.pages.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingTopBar(onBack: { index > 0 ? (index -= 1) : dismiss() },
                             progress: (index, Self.pages.count),
                             onSkip: onDone)

            TabView(selection: $index) {
                ForEach(Self.pages) { p in
                    pageView(p, active: p.id == index).tag(p.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            Button {
                if isLast { onDone() }
                else if reduceMotion { index += 1 }
                else { withAnimation(.easeInOut(duration: 0.3)) { index += 1 } }
            } label: {
                Text(isLast ? "Get started" : "Continue")
            }
            .buttonStyle(CVPrimaryButtonStyle())
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
            .sensoryFeedback(.selection, trigger: index)
        }
        // Static background, flattened into one layer.
        .background { TopoBackground(glow: false).drawingGroup() }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
    }

    private func pageView(_ p: Page, active: Bool) -> some View {
        GeometryReader { g in
            let compact = g.size.height < 560
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(p.eyebrow).cvEyebrow(color: p.tint)
                    Text(p.title)
                        .font(.system(size: compact ? 30 : 34, weight: .bold))
                        .tracking(-1)
                        .foregroundStyle(CV.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text(p.line)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(CV.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 24)
                .padding(.top, compact ? 4 : 12)

                Spacer(minLength: 16)

                IlloCard(tint: p.tint) { illustration(p, active: active) }
                    .frame(height: min(p.ellis == nil ? 300 : 230, g.size.height * (p.ellis == nil ? 0.5 : 0.36)))
                    .padding(.horizontal, 20)

                if let e = p.ellis {
                    EllisPeek(tier: e.tier, says: e.says, tint: p.tint, active: active, size: compact ? 92 : 112)
                        .padding(.horizontal, 20)
                        .padding(.top, 10)
                }

                Spacer(minLength: 12)
            }
        }
    }

    @ViewBuilder private func illustration(_ p: Page, active: Bool) -> some View {
        switch p.illo {
        case .record: RecordIllo(tint: p.tint, active: active)
        case .crew: CrewIllo(tint: p.tint, active: active)
        case .safety: SafetyIllo(tint: p.tint, active: active)
        case .level: LevelIllo(tint: p.tint, active: active)
        }
    }
}

/// Ellis with a short line. He hops once when his page opens (and when tapped), then stands
/// still, so he costs nothing to draw the rest of the time.
private struct EllisPeek: View {
    let tier: RiderTier
    let says: String
    let tint: Color
    let active: Bool
    var size: CGFloat = 112
    @State private var cheerAt: Date?

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            SpeechBubble(tail: .trailing, tint: tint) {
                Text(says)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(CV.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, size * 0.5)
            ZStack {
                Ellipse().fill(tint.opacity(0.16))
                    .overlay(Ellipse().strokeBorder(tint.opacity(0.6), lineWidth: 1.2))
                    .frame(width: size * 0.9, height: size * 0.18)
                    .offset(y: size * 0.55)
                MascotBuddy(tier: tier, animated: cheerAt != nil, cheerAt: cheerAt)
                    .frame(width: size, height: size * 1.2)
                    .onTapGesture { cheerAt = .now }
            }
            .accessibilityHidden(true)
        }
        .task(id: active) { if active { cheerAt = .now } }
        .task(id: cheerAt) {
            guard cheerAt != nil else { return }
            try? await Task.sleep(for: .seconds(1.3))
            cheerAt = nil   // back to standing still
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    NavigationStack { FeatureIntroView(onDone: {}) }.preferredColorScheme(.dark)
}
