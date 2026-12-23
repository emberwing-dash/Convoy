// EllisGuide.swift — Ellis, the Convoy mascot, as the onboarding guide: the little character
// (MascotBuddy) with a speech bubble.
import SwiftUI

/// A speech bubble with a small tail pointing at the speaker.
struct SpeechBubble<Content: View>: View {
    enum Tail { case bottomLeading, bottomTrailing, leading, trailing }
    var tail: Tail = .bottomTrailing
    var tint: Color = .white
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(BubbleShape(tail: tail).fill(Color(hex: 0x24211F)))
            .overlay(BubbleShape(tail: tail).stroke(tint.opacity(0.35), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
    }

    private struct BubbleShape: Shape {
        let tail: Tail
        func path(in r: CGRect) -> Path {
            var p = Path(roundedRect: r, cornerRadius: 18, style: .continuous)
            var t = Path()
            switch tail {
            case .bottomTrailing:
                t.move(to: CGPoint(x: r.maxX - 44, y: r.maxY - 1))
                t.addQuadCurve(to: CGPoint(x: r.maxX - 12, y: r.maxY + 12), control: CGPoint(x: r.maxX - 22, y: r.maxY + 2))
                t.addLine(to: CGPoint(x: r.maxX - 24, y: r.maxY - 1))
            case .bottomLeading:
                t.move(to: CGPoint(x: r.minX + 44, y: r.maxY - 1))
                t.addQuadCurve(to: CGPoint(x: r.minX + 12, y: r.maxY + 12), control: CGPoint(x: r.minX + 22, y: r.maxY + 2))
                t.addLine(to: CGPoint(x: r.minX + 24, y: r.maxY - 1))
            case .trailing:
                t.move(to: CGPoint(x: r.maxX - 1, y: r.midY - 8))
                t.addQuadCurve(to: CGPoint(x: r.maxX + 12, y: r.midY + 10), control: CGPoint(x: r.maxX + 2, y: r.midY + 2))
                t.addLine(to: CGPoint(x: r.maxX - 1, y: r.midY + 8))
            case .leading:
                t.move(to: CGPoint(x: r.minX + 1, y: r.midY - 8))
                t.addQuadCurve(to: CGPoint(x: r.minX - 12, y: r.midY + 10), control: CGPoint(x: r.minX - 2, y: r.midY + 2))
                t.addLine(to: CGPoint(x: r.minX + 1, y: r.midY + 8))
            }
            t.closeSubpath()
            p.addPath(t)
            return p
        }
    }
}

/// Ellis with a speech bubble beside him, used on the sign-in screens. Kept still and the text
/// shown at once, so these screens stay calm and cheap to draw; tap Ellis for a little wave.
struct EllisSays: View {
    let text: String
    var tier: RiderTier = .rookie
    var mascotSize: CGFloat = 96
    @State private var cheerAt: Date?

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            MascotBuddy(tier: tier, animated: cheerAt != nil, cheerAt: cheerAt)
                .frame(width: mascotSize, height: mascotSize * 1.2)
                .onTapGesture { cheerAt = .now }
                .task(id: cheerAt) {
                    guard cheerAt != nil else { return }
                    try? await Task.sleep(for: .seconds(2))
                    cheerAt = nil   // stop the animation again
                }
                .accessibilityHidden(true)
            SpeechBubble(tail: .leading, tint: Hue.ember) {
                Text(text)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(CV.text)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.bottom, mascotSize * 0.45)
        }
    }
}
