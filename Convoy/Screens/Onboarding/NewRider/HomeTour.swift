// HomeTour.swift
// The one-time spotlight tour on Home: dims the screen, cuts a circle around a real control and
// says what it does. Four steps, Skip any time, tap anywhere for the next one. Replayable from Account.

import SwiftUI
import UIKit

enum HomeTourTarget: Int, CaseIterable, Hashable {
    case record, discover, crew, sos

    var title: String {
        switch self {
        case .record: "Start a ride in one tap"
        case .discover: "Find roads worth riding"
        case .crew: "Ride with your crew"
        case .sos: "SOS, always here"
        }
    }

    var detail: String {
        switch self {
        case .record: "Tap the arrow before you set off. Convoy records your route, distance and pace."
        case .discover: "Scenic routes, fuel, food and places to stop, near you or where you're headed."
        case .crew: "Make a crew, add friends and plan group rides everyone follows live."
        case .sos: "If something goes wrong, SOS sends where you are to the people you choose."
        }
    }
}

/// Where each tour target is on screen (window coordinates).
@MainActor @Observable
final class TourAnchors {
    static let shared = TourAnchors()
    var frames: [HomeTourTarget: CGRect] = [:]

    /// Discover and Crew are system tab bar items, so their frames come from UIKit.
    func refreshTabItems() {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
              let bar = Self.findTabBar(in: window), !bar.isHidden else { return }
        let barFrame = bar.convert(bar.bounds, to: window)
        var items: [CGRect] = []
        Self.collectButtons(in: bar, into: &items, window: window, maxWidth: barFrame.width / 2)
        items.sort { $0.minX < $1.minX }
        var unique: [CGRect] = []
        for r in items where !unique.contains(where: { abs($0.midX - r.midX) < 8 }) { unique.append(r) }
        if unique.count >= 3 {
            frames[.discover] = unique[1]
            frames[.crew] = unique[2]
        } else {
            // Fallback: three equal slots across the bar.
            let w = barFrame.width / 3
            frames[.discover] = CGRect(x: barFrame.minX + w, y: barFrame.minY, width: w, height: barFrame.height)
            frames[.crew] = CGRect(x: barFrame.minX + 2 * w, y: barFrame.minY, width: w, height: barFrame.height)
        }
    }

    private static func findTabBar(in v: UIView) -> UITabBar? {
        if let t = v as? UITabBar { return t }
        for s in v.subviews { if let t = findTabBar(in: s) { return t } }
        return nil
    }

    private static func collectButtons(in v: UIView, into out: inout [CGRect], window: UIWindow, maxWidth: CGFloat) {
        for s in v.subviews where !s.isHidden && s.alpha > 0.01 {
            let name = String(describing: type(of: s))
            if name.contains("TabBarButton") || name.contains("TabButton") {
                let r = s.convert(s.bounds, to: window)
                if r.width > 20, r.width <= maxWidth { out.append(r) }
            } else {
                collectButtons(in: s, into: &out, window: window, maxWidth: maxWidth)
            }
        }
    }
}

extension View {
    /// Marks a real control as a stop on the Home tour.
    func tourAnchor(_ target: HomeTourTarget) -> some View {
        background {
            GeometryReader { g in
                let f = g.frame(in: .global)
                Color.clear
                    .onAppear { TourAnchors.shared.frames[target] = f }
                    .onChange(of: f) { _, new in TourAnchors.shared.frames[target] = new }
            }
        }
    }
}

/// Animatable dimmed layer with a circular hole.
private struct SpotlightShape: Shape {
    var center: CGPoint
    var radius: CGFloat

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat> {
        get { AnimatablePair(AnimatablePair(center.x, center.y), radius) }
        set { center = CGPoint(x: newValue.first.first, y: newValue.first.second); radius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path(rect)
        p.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        return p
    }
}

struct HomeTourOverlay: View {
    @Environment(AppState.self) private var app
    private var session: AccountSession { .shared }
    private var anchors: TourAnchors { .shared }

    @State private var active = false
    @State private var step = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let steps = HomeTourTarget.allCases

    private var eligible: Bool {
        _ = session.tourVersion
        return session.homeTourPending && app.phase == .main && app.tab == .ride && app.path.isEmpty
            && !ActiveRideSession.shared.isActive
    }

    var body: some View {
        GeometryReader { geo in
            if active, step < steps.count {
                let target = steps[step]
                let origin = geo.frame(in: .global).origin
                // A control that isn't on screen gets no cutout; the card still explains it.
                let local = anchors.frames[target]?.offsetBy(dx: -origin.x, dy: -origin.y)
                // Snug circle: wide tab items get a radius based on their height, not their width.
                let radius: CGFloat = local.map(Self.spotRadius) ?? 0
                let center = local.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)

                ZStack(alignment: .topLeading) {
                    SpotlightShape(center: center, radius: radius)
                        .fill(Color.black.opacity(0.74), style: FillStyle(eoFill: true))
                        .contentShape(Rectangle())
                        .onTapGesture(perform: next)
                        .accessibilityHidden(true)

                    Circle()
                        .strokeBorder(Hue.ember, lineWidth: radius > 0 ? 2 : 0)
                        .frame(width: radius * 2, height: radius * 2)
                        .position(center)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                    card(target, width: min(geo.size.width - 40, 380))
                        .position(x: geo.size.width / 2,
                                  y: cardY(center: center, radius: radius, height: geo.size.height))
                }
                .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.86), value: step)
                .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(active)
        .task(id: eligible) {
            guard eligible else { active = false; return }
            // Let Home lay out and the dock buttons animate in before measuring.
            try? await Task.sleep(for: .milliseconds(900))
            guard eligible else { return }
            anchors.refreshTabItems()
            step = 0
            withAnimation(.easeOut(duration: 0.25)) { active = true }
            UIAccessibility.post(notification: .screenChanged, argument: nil)
        }
    }

    /// Snug circle: wide tab items get a radius from their height, not their width.
    private static func spotRadius(_ r: CGRect) -> CGFloat {
        let long = max(r.width, r.height) / 2
        let short = min(r.width, r.height) / 2 + 8
        return min(long, short) + 10
    }

    private func cardY(center: CGPoint, radius: CGFloat, height: CGFloat) -> CGFloat {
        let cardHalf: CGFloat = 105
        if radius == 0 { return height / 2 }
        if center.y > height * 0.5 {
            return max(cardHalf + 60, center.y - radius - 24 - cardHalf)
        }
        return min(height - cardHalf - 40, center.y + radius + 24 + cardHalf)
    }

    private func card(_ target: HomeTourTarget, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(step + 1) of \(steps.count)")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(Hue.ember)
            Text(target.title)
                .font(.title3.weight(.semibold)).foregroundStyle(CV.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(target.detail)
                .font(.subheadline).foregroundStyle(CV.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Skip tour", action: finish)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CV.muted)
                    .frame(minHeight: 44)
                Spacer()
                Button(action: next) {
                    Text(step == steps.count - 1 ? "Done" : "Next")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CV.onAccent)
                        .padding(.horizontal, 22).frame(height: 40)
                        .background(CV.accent, in: Capsule())
                }
                .buttonStyle(CVPressStyle())
            }
            .padding(.top, 4)
        }
        .padding(18)
        .frame(width: width, alignment: .leading)
        .background(CV.elevated, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(CV.stroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func next() {
        if step < steps.count - 1 {
            step += 1
            if steps[step] == .discover || steps[step] == .crew { anchors.refreshTabItems() }
            UISelectionFeedbackGenerator().selectionChanged()
        } else {
            finish()
        }
    }

    private func finish() {
        withAnimation(.easeOut(duration: 0.2)) { active = false }
        session.endHomeTour()
    }
}
