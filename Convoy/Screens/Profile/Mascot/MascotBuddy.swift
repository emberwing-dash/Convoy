// MascotBuddy.swift — Convoy's mascot as a little standing character: the cream helmet with the
// black smiley visor and ear cups, a small body in riding gear, stubby boots and a scarf.
// Every 20 levels (RiderTier) the outfit upgrades. It idles, blinks and waves, and hops with a
// burst of stars when tapped.
//
// Drawn in a 200 × 240 design space (feet on y = 230) and scaled to fit.
import SwiftUI

struct MascotBuddy: View {
    let tier: RiderTier
    var animated = true
    /// Set to now to make the mascot hop and cheer.
    var cheerAt: Date? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let live = animated && !reduceMotion
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !live)) { tl in
            Canvas { ctx, size in
                let t = live ? tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000) : 0
                let s = min(size.width / 200, size.height / 240)
                ctx.translateBy(x: (size.width - 200 * s) / 2, y: (size.height - 240 * s) / 2)
                ctx.scaleBy(x: s, y: s)
                var cheer: Double? = nil
                if let c = cheerAt {
                    let p = tl.date.timeIntervalSince(c) / 1.1
                    if p >= 0 && p < 1 { cheer = p }
                }
                BuddyPainter(tier: tier, t: t, live: live, cheer: cheer).paint(&ctx)
            }
        }
        .aspectRatio(200 / 240, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("The Convoy mascot in the \(tier.gearName)")
    }
}

// MARK: - Outfits

private struct BuddyLook {
    var helmet = Color(hex: 0xF6EDDD)
    var stripes: [Color] = []
    var peak: Color? = nil
    var goggles: Color? = nil          // lens colour
    var crown = false
    var suit = Color(hex: 0x33333B)
    var zip: Color? = nil
    var cuffs: Color? = nil
    var gloves = Color(hex: 0x17171B)
    var boots = Color(hex: 0x17171B)
    var bootTrim: Color? = nil
    var scarf = Color(hex: 0xF08A3C)
    var scarfLength: CGFloat = 26
    var cape: (Color, Color)? = nil
    var chest: Chest = .none
    var pockets: Color? = nil
    var lapels: Color? = nil
    var kneePads: Color? = nil

    enum Chest { case none, star(Color), number(Int, Color), medal }

    static let orange = Color(hex: 0xF08A3C)

    static func of(_ t: RiderTier) -> BuddyLook {
        var l = BuddyLook()
        switch t {
        case .rookie:
            break
        case .street:
            l.stripes = [orange]
            l.zip = orange; l.cuffs = orange
            l.gloves = orange
            l.chest = .star(orange)
            l.scarfLength = 34
        case .trail:
            l.stripes = [Color(hex: 0xE5533D)]
            l.peak = Color(hex: 0xE5533D)
            l.goggles = Color(hex: 0x8FD3FF)
            l.suit = Color(hex: 0x5C6B3A)
            l.zip = Color(hex: 0xF2C14E)
            l.pockets = Color(hex: 0x4A5730)
            l.gloves = Color(hex: 0xC9A27A)
            l.boots = Color(hex: 0x6B4A2E)
            l.scarfLength = 36
        case .cafe:
            l.stripes = [Color(hex: 0x3A2A22), Color(hex: 0x3A2A22)]
            l.goggles = Color(hex: 0xF2C14E)
            l.suit = Color(hex: 0x6A402A)
            l.lapels = Color(hex: 0x4E2E1E)
            l.zip = Color(hex: 0xD9DDE3)
            l.gloves = Color(hex: 0x3A2A22)
            l.chest = .star(Color(hex: 0xF2C14E))
            l.scarfLength = 48
        case .track:
            l.helmet = Color(hex: 0xE23B3B)
            l.stripes = [.white, .white]
            l.suit = Color(hex: 0xE23B3B)
            l.cuffs = .white
            l.zip = .white
            l.gloves = .white
            l.boots = .white; l.bootTrim = Color(hex: 0xE23B3B)
            l.kneePads = .white
            l.chest = .number(80, .white)
            l.scarfLength = 40
        case .legend:
            l.helmet = Color(hex: 0xEDC15A)
            l.stripes = [Color(hex: 0x2A2118)]
            l.goggles = Color(hex: 0xFFD45E)
            l.crown = true
            l.suit = Color(hex: 0x1F1A17)
            l.zip = Color(hex: 0xEDC15A); l.cuffs = Color(hex: 0xEDC15A)
            l.gloves = Color(hex: 0xEDC15A)
            l.boots = Color(hex: 0x1F1A17); l.bootTrim = Color(hex: 0xEDC15A)
            l.scarf = Color(hex: 0xEDC15A)
            l.scarfLength = 44
            l.cape = (Color(hex: 0xC0392B), Color(hex: 0xEDC15A))
            l.chest = .medal
        }
        return l
    }
}

// MARK: - Painter

private struct BuddyPainter {
    let tier: RiderTier
    let t: Double
    let live: Bool
    let cheer: Double?

    private var look: BuddyLook { .of(tier) }
    private let ink = Color(hex: 0x141416)

    func paint(_ ctx: inout GraphicsContext) {
        let hop = cheer.map { CGFloat(sin(.pi * $0)) * 34 } ?? 0
        let bob = live ? CGFloat(sin(t * 2.4)) * 2.5 : 0
        let lift = hop + max(0, bob)

        // Shadow shrinks as the mascot leaves the ground.
        let sw = 92 - lift * 1.1
        ctx.fill(ellipse(CGPoint(x: 100, y: 231), w: sw, h: 10), with: .color(.black.opacity(0.45 - Double(lift) * 0.006)))

        var g = ctx
        g.translateBy(x: 0, y: -hop - bob)
        // Gentle squash and stretch around the feet.
        let squash = live ? CGFloat(sin(t * 4.8)) * 0.012 : 0
        g.translateBy(x: 100, y: 230)
        g.scaleBy(x: 1 - squash, y: 1 + squash + (cheer != nil ? CGFloat(sin(.pi * cheer!)) * 0.05 : 0))
        g.translateBy(x: -100, y: -230)

        cape(&g)
        scarfTail(&g)
        legs(&g)
        body(&g)
        scarfWrap(&g)
        arm(&g, left: true)
        head(&g)
        arm(&g, left: false)

        if let c = cheer { burst(&ctx, c, lift: hop) }
        if tier == .legend { sparkles(&ctx) }
    }

    // MARK: Parts

    private func cape(_ ctx: inout GraphicsContext) {
        guard let (outer, trim) = look.cape else { return }
        let w = live ? CGFloat(sin(t * 3)) * 6 : 0
        var p = Path()
        p.move(to: CGPoint(x: 72, y: 146))
        p.addLine(to: CGPoint(x: 128, y: 146))
        p.addCurve(to: CGPoint(x: 152 + w, y: 222), control1: CGPoint(x: 146, y: 170), control2: CGPoint(x: 150, y: 200))
        p.addQuadCurve(to: CGPoint(x: 48 - w, y: 222), control: CGPoint(x: 100, y: 232 + w))
        p.addCurve(to: CGPoint(x: 72, y: 146), control1: CGPoint(x: 50, y: 200), control2: CGPoint(x: 54, y: 170))
        ctx.fill(p, with: .color(outer))
        ctx.stroke(p, with: .color(trim), lineWidth: 3)
    }

    private func scarfTail(_ ctx: inout GraphicsContext) {
        let start = CGPoint(x: 74, y: 142)
        for k in 0..<2 {
            var s = Path()
            s.move(to: start)
            for i in 1...8 {
                let u = Double(i) / 8
                let wave = live ? sin(t * 7 - u * 4 + Double(k)) * u * 5 : u * 3
                s.addLine(to: CGPoint(x: start.x - CGFloat(u) * look.scarfLength,
                                      y: start.y + CGFloat(u) * 6 + CGFloat(k) * 7 + CGFloat(wave)))
            }
            ctx.stroke(s, with: .color(look.scarf.opacity(k == 0 ? 1 : 0.85)),
                       style: StrokeStyle(lineWidth: k == 0 ? 11 : 8, lineCap: .round, lineJoin: .round))
        }
    }

    private func legs(_ ctx: inout GraphicsContext) {
        for x in [CGFloat(80), 104] {
            ctx.fill(Path(roundedRect: CGRect(x: x, y: 194, width: 16, height: 26), cornerRadius: 6), with: .color(look.suit))
            if let k = look.kneePads {
                ctx.fill(Path(roundedRect: CGRect(x: x + 1, y: 200, width: 14, height: 9), cornerRadius: 4), with: .color(k))
            }
            let boot = CGRect(x: x - 5, y: 214, width: 26, height: 16)
            ctx.fill(Path(roundedRect: boot, cornerRadius: 8), with: .color(look.boots))
            ctx.stroke(Path(roundedRect: boot, cornerRadius: 8), with: .color(.white.opacity(0.14)), lineWidth: 1.2)
            if let trim = look.bootTrim {
                ctx.fill(Path(CGRect(x: boot.minX + 3, y: boot.minY + 3, width: boot.width - 6, height: 3)), with: .color(trim))
            }
            ctx.fill(Path(roundedRect: CGRect(x: boot.minX + 4, y: boot.maxY - 4, width: boot.width - 8, height: 3), cornerRadius: 1.5),
                     with: .color(.white.opacity(0.18)))
        }
    }

    private func body(_ ctx: inout GraphicsContext) {
        let r = CGRect(x: 66, y: 134, width: 68, height: 72)
        let shape = Path(roundedRect: r, cornerRadius: 30)
        ctx.fill(shape, with: .color(look.suit))
        ctx.stroke(shape, with: .color(.white.opacity(0.16)), lineWidth: 1.5)
        ctx.drawLayer { l in
            l.clip(to: shape)
            // Soft light from the top left.
            l.fill(ellipse(CGPoint(x: 82, y: 150), w: 40, h: 50), with: .color(.white.opacity(0.07)))
            if tier == .track {
                l.fill(Path(CGRect(x: 66, y: 134, width: 12, height: 72)), with: .color(.white))
                l.fill(Path(CGRect(x: 122, y: 134, width: 12, height: 72)), with: .color(.white))
            }
            if let lap = look.lapels {
                var v = Path()
                v.move(to: CGPoint(x: 86, y: 138)); v.addLine(to: CGPoint(x: 100, y: 168)); v.addLine(to: CGPoint(x: 114, y: 138)); v.closeSubpath()
                l.fill(v, with: .color(Color(hex: 0xF6EDDD)))
                for side in [CGFloat(-1), 1] {
                    var lp = Path()
                    lp.move(to: CGPoint(x: 100 + side * 14, y: 136))
                    lp.addLine(to: CGPoint(x: 100 + side * 2, y: 170))
                    lp.addLine(to: CGPoint(x: 100 + side * 22, y: 160))
                    lp.closeSubpath()
                    l.fill(lp, with: .color(lap))
                }
            }
            if let p = look.pockets {
                for x in [CGFloat(74), 106] {
                    l.fill(Path(roundedRect: CGRect(x: x, y: 170, width: 20, height: 16), cornerRadius: 4), with: .color(p))
                    l.fill(Path(CGRect(x: x, y: 170, width: 20, height: 4)), with: .color(p.opacity(0.6)))
                }
            }
        }
        if let z = look.zip {
            var zp = Path()
            zp.move(to: CGPoint(x: 100, y: look.lapels != nil ? 168 : 146)); zp.addLine(to: CGPoint(x: 100, y: 200))
            ctx.stroke(zp, with: .color(z), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
        }
        switch look.chest {
        case .none: break
        case .star(let c):
            ctx.fill(star(CGPoint(x: 118, y: 160), r: 7), with: .color(c))
        case .number(let n, let c):
            ctx.fill(ellipse(CGPoint(x: 100, y: 176), w: 30, h: 24), with: .color(c))
            ctx.draw(Text("\(n)").font(.system(size: 15, weight: .black, design: .rounded)).italic().foregroundStyle(look.suit),
                     at: CGPoint(x: 100, y: 176))
        case .medal:
            var ribbon = Path()
            ribbon.move(to: CGPoint(x: 112, y: 146)); ribbon.addLine(to: CGPoint(x: 118, y: 164)); ribbon.addLine(to: CGPoint(x: 124, y: 146))
            ctx.stroke(ribbon, with: .color(Color(hex: 0xC0392B)), style: StrokeStyle(lineWidth: 4, lineJoin: .round))
            ctx.fill(ellipse(CGPoint(x: 118, y: 170), w: 16, h: 16), with: .color(Color(hex: 0xFFD45E)))
            ctx.fill(star(CGPoint(x: 118, y: 170), r: 5), with: .color(Color(hex: 0xC98E1F)))
        }
    }

    private func scarfWrap(_ ctx: inout GraphicsContext) {
        ctx.fill(Path(roundedRect: CGRect(x: 66, y: 132, width: 68, height: 18), cornerRadius: 9), with: .color(look.scarf))
        ctx.fill(Path(roundedRect: CGRect(x: 72, y: 135, width: 30, height: 4), cornerRadius: 2), with: .color(.white.opacity(0.25)))
    }

    private func arm(_ ctx: inout GraphicsContext, left: Bool) {
        let shoulder = CGPoint(x: left ? 70 : 130, y: 154)
        var angle = left ? 22.0 : -22.0
        if !left {
            // Waves now and then, and always while cheering.
            let w = t.truncatingRemainder(dividingBy: 6.5)
            if cheer != nil || (live && w < 1.6) {
                angle = -145 + sin(t * 13) * 20
            } else if live {
                angle += sin(t * 2.4) * 3
            }
        } else if let c = cheer {
            angle = 22 + sin(.pi * c) * 60
        } else if live {
            angle -= sin(t * 2.4) * 3
        }
        var a = ctx
        a.translateBy(x: shoulder.x, y: shoulder.y)
        a.rotate(by: .degrees(angle))
        let sleeve = Path(roundedRect: CGRect(x: -8, y: -4, width: 16, height: 38), cornerRadius: 8)
        a.fill(sleeve, with: .color(look.suit))
        a.stroke(sleeve, with: .color(.white.opacity(0.14)), lineWidth: 1.2)
        if let c = look.cuffs {
            a.fill(Path(CGRect(x: -8, y: 26, width: 16, height: 4)), with: .color(c))
        }
        a.fill(ellipse(CGPoint(x: 0, y: 38), w: 20, h: 20), with: .color(look.gloves))
        a.fill(ellipse(CGPoint(x: -3, y: 34), w: 6, h: 5), with: .color(.white.opacity(0.25)))
    }

    private func head(_ ctx: inout GraphicsContext) {
        var h = ctx
        let tilt = live ? sin(t * 1.3) * 3 : 0
        h.translateBy(x: 100, y: 128)
        h.rotate(by: .degrees(tilt))
        h.translateBy(x: -100, y: -128)

        let c = CGPoint(x: 100, y: 82)
        let R: CGFloat = 56
        // Ear cups behind the shell edge.
        for x in [c.x - R + 4, c.x + R - 4] {
            let e = CGPoint(x: x, y: c.y + 10)
            h.fill(ellipse(e, w: 28, h: 30), with: .color(look.helmet))
            h.stroke(ellipse(e, w: 28, h: 30), with: .color(Color(hex: 0x8C8278)), lineWidth: 3)
            h.fill(ellipse(e, w: 12, h: 13), with: .color(Color(hex: 0x5A524C)))
        }
        let shell = ellipse(c, w: R * 2, h: R * 2 - 4)
        h.fill(shell, with: .color(look.helmet))
        h.drawLayer { l in
            l.clip(to: shell)
            // Shade at the bottom of the shell.
            l.fill(ellipse(CGPoint(x: c.x, y: c.y + R + 6), w: R * 2.2, h: 40), with: .color(.black.opacity(0.10)))
            let n = look.stripes.count
            for (i, sc) in look.stripes.enumerated() {
                let x = n == 1 ? c.x : c.x + (i == 0 ? -12 : 12)
                l.fill(Path(roundedRect: CGRect(x: x - 6, y: c.y - R - 4, width: 12, height: 50), cornerRadius: 3), with: .color(sc))
            }
        }
        // Shine
        var shine = Path()
        shine.addArc(center: c, radius: R - 9, startAngle: .degrees(200), endAngle: .degrees(235), clockwise: false)
        h.stroke(shine, with: .color(.white.opacity(0.75)), style: StrokeStyle(lineWidth: 5, lineCap: .round))

        if let peak = look.peak {
            var p = Path()
            p.move(to: CGPoint(x: 52, y: 52))
            p.addQuadCurve(to: CGPoint(x: 148, y: 52), control: CGPoint(x: 100, y: 20))
            p.addQuadCurve(to: CGPoint(x: 52, y: 52), control: CGPoint(x: 100, y: 40))
            h.fill(p, with: .color(peak))
        }

        // Visor with the happy face.
        let visor = CGRect(x: 56, y: 66, width: 88, height: 52)
        h.fill(Path(roundedRect: visor, cornerRadius: 26), with: .color(ink))
        var vs = Path()
        vs.addArc(center: CGPoint(x: 100, y: 96), radius: 34, startAngle: .degrees(215), endAngle: .degrees(250), clockwise: false)
        h.stroke(vs, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 3, lineCap: .round))

        let blink = live && (t.truncatingRemainder(dividingBy: 3.7) < 0.13)
        let happy = cheer != nil
        for x in [CGFloat(83), 117] {
            if blink {
                var line = Path(); line.move(to: CGPoint(x: x - 8, y: 96)); line.addLine(to: CGPoint(x: x + 8, y: 96))
                h.stroke(line, with: .color(.white), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            } else {
                var e = Path()
                e.addArc(center: CGPoint(x: x, y: happy ? 98 : 100), radius: happy ? 10 : 9, startAngle: .degrees(200), endAngle: .degrees(340), clockwise: false)
                h.stroke(e, with: .color(.white), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            }
        }
        // Blush on the visor.
        for x in [CGFloat(70), 130] {
            h.fill(ellipse(CGPoint(x: x, y: 108), w: 12, h: 6), with: .color(Color(hex: 0xFF8A8A).opacity(0.45)))
        }

        if let lens = look.goggles {
            var strap = Path()
            strap.addArc(center: CGPoint(x: 100, y: 96), radius: 56, startAngle: .degrees(205), endAngle: .degrees(335), clockwise: false)
            h.stroke(strap, with: .color(Color(hex: 0x3A2E2A)), lineWidth: 5)
            for x in [CGFloat(84), 116] {
                let g = CGPoint(x: x, y: 50)
                h.fill(ellipse(g, w: 26, h: 22), with: .color(Color(hex: 0x3A2E2A)))
                h.fill(ellipse(g, w: 18, h: 15), with: .color(lens))
                h.fill(ellipse(CGPoint(x: g.x - 3, y: g.y - 3), w: 5, h: 4), with: .color(.white.opacity(0.9)))
            }
        }
        if look.crown {
            var cr = Path()
            let b = CGPoint(x: 100, y: 30)
            cr.move(to: CGPoint(x: b.x - 18, y: b.y))
            cr.addLine(to: CGPoint(x: b.x - 22, y: b.y - 20)); cr.addLine(to: CGPoint(x: b.x - 9, y: b.y - 9))
            cr.addLine(to: CGPoint(x: b.x, y: b.y - 25)); cr.addLine(to: CGPoint(x: b.x + 9, y: b.y - 9))
            cr.addLine(to: CGPoint(x: b.x + 22, y: b.y - 20)); cr.addLine(to: CGPoint(x: b.x + 18, y: b.y))
            cr.closeSubpath()
            h.fill(cr, with: .color(Color(hex: 0xFFD45E)))
            h.stroke(cr, with: .color(Color(hex: 0xC98E1F)), style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            h.fill(ellipse(CGPoint(x: b.x, y: b.y - 7), w: 7, h: 7), with: .color(Color(hex: 0xE5533D)))
        }
    }

    // MARK: Effects

    private func burst(_ ctx: inout GraphicsContext, _ p: Double, lift: CGFloat) {
        let colors = [PX.accent, Color(hex: 0xFFD45E), Color(hex: 0xFF8A8A), .white]
        for k in 0..<8 {
            let a = Double(k) / 8 * 2 * .pi - .pi / 2
            let d = 40 + CGFloat(p) * 60
            let c = CGPoint(x: 100 + CGFloat(cos(a)) * d, y: 90 - lift + CGFloat(sin(a)) * d * 0.8)
            ctx.fill(star(c, r: 6 * CGFloat(1 - p) + 2), with: .color(colors[k % 4].opacity(1 - p)))
        }
    }

    private func sparkles(_ ctx: inout GraphicsContext) {
        for k in 0..<6 {
            let a = Double(k) / 6 * 2 * .pi + t * 0.6
            let c = CGPoint(x: 100 + CGFloat(cos(a)) * 92, y: 120 + CGFloat(sin(a)) * 96)
            let tw = 0.5 + 0.5 * sin(t * 4 + Double(k) * 1.7)
            ctx.fill(sparkle(c, r: 3 + CGFloat(tw) * 4), with: .color(Color(hex: 0xFFE7A3).opacity(0.3 + 0.6 * tw)))
        }
    }

    // MARK: Helpers

    private func ellipse(_ c: CGPoint, w: CGFloat, h: CGFloat) -> Path { Path(ellipseIn: CGRect(x: c.x - w / 2, y: c.y - h / 2, width: w, height: h)) }
    private func star(_ c: CGPoint, r: CGFloat) -> Path {
        var p = Path()
        for i in 0..<10 {
            let a = Double(i) / 10 * 2 * .pi - .pi / 2
            let rr = i % 2 == 0 ? r : r * 0.45
            let pt = CGPoint(x: c.x + CGFloat(cos(a)) * rr, y: c.y + CGFloat(sin(a)) * rr)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }
    private func sparkle(_ c: CGPoint, r: CGFloat) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: c.x, y: c.y - r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: c)
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: c)
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: c)
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: c)
        return p
    }
}
