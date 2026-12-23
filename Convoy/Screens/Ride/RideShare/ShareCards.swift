// ShareCards.swift — the share cards. Each is laid out on a fixed canvas (CardFormat: 9:16 story or
// 4:5 post) so the exported PNG is pixel-exact. Every number comes from the recorded ride.
import SwiftUI

enum CardInk {
    static let ink = Color(hex: 0x0D0D0F)
    static let tile = Color(hex: 0x1B1B1F)
    static let ember = Color(hex: 0xFF5A1F)
    static let cream = Color(hex: 0xF6F1E7)
}

/// What a card is drawn from — a snapshot, so rendering never waits on anything.
struct ShareCardInput {
    let data: RideCardData
    let stats: [CardStat]
    var background: UIImage?
    var satellite: UIImage?
    var destination: UIImage?
    var destinationCredit: String?
    var destinationName: String?
    var bike: UIImage?
    var photos: [UIImage] = []
    var totalPhotos = 0
    /// Ride photos with where they were taken, for the photo trail.
    var pins: [(Coord, UIImage)] = []
    var trim = true
}

struct ShareCardCanvas: View {
    let kind: ShareCardKind
    let input: ShareCardInput
    let format: CardFormat
    var previewChecker = false

    var body: some View {
        Group {
            switch kind {
            case .route: RouteShareCard(i: input, f: format)
            case .odometer: OdometerCard(i: input, f: format)
            case .bigNumber: BigNumberCard(i: input, f: format)
            case .destination: DestinationCard(i: input, f: format)
            case .journeyMap: PhotoTrailCard(i: input, f: format)
            case .photos: PhotoCollageCard(i: input, f: format)
            case .satellite: legacy(.satellite)
            case .speed: legacy(.gauge)
            case .crew: legacy(.crew)
            case .pass: legacy(.pass)
            case .sticker: legacy(.sticker)
            }
        }
        .frame(width: format.canvas.width, height: format.canvas.height)
        .clipped()
        .environment(\.colorScheme, .dark)
    }

    private func legacy(_ d: CardDesign) -> some View {
        var o = CardOptions()
        o.stats = Array(input.stats.filter { $0 != .top || d == .gauge }.prefix(3))
        o.trimEnds = input.trim
        let place = input.data.place.trimmingCharacters(in: .whitespaces)
        o.title = place.isEmpty ? "" : "Ride to \(place)"
        return RideCardCanvas(design: d, data: input.data, options: o, format: format,
                              satellite: input.satellite, previewChecker: previewChecker)
    }
}

// MARK: - Shared pieces

private extension View {
    func bigNumber(_ size: CGFloat, _ color: Color = .white) -> some View {
        font(.system(size: size, weight: .black).width(.compressed)).monospacedDigit()
            .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.4)
    }
    func capsLabel(_ size: CGFloat, _ color: Color = .white.opacity(0.7), tracking: CGFloat = 1.6) -> some View {
        font(.system(size: size, weight: .semibold).width(.condensed)).tracking(tracking)
            .foregroundStyle(color).lineLimit(1)
    }
}

/// Dark card background, or the rider's photo with a scrim so the white type reads.
private struct CardBackground: View {
    let photo: UIImage?
    let f: CardFormat
    var body: some View {
        if let photo {
            ZStack {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: f.canvas.width, height: f.canvas.height).clipped()
                LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0), .init(color: .black.opacity(0.1), location: 0.35),
                                       .init(color: .black.opacity(0.2), location: 0.6), .init(color: .black.opacity(0.7), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        } else {
            ZStack {
                LinearGradient(colors: [Color(hex: 0x1C1714), CardInk.ink], startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [CardInk.ember.opacity(0.16), .clear], center: UnitPoint(x: 0.5, y: 0.55),
                               startRadius: 0, endRadius: 300)
            }
        }
    }
}

private struct GlowRoute: View {
    let coords: [Coord]
    var color: Color = CardInk.ember
    var width: CGFloat = 4
    var ends = true
    var body: some View {
        ZStack {
            RouteLine(coords: coords).stroke(color.opacity(0.5), style: StrokeStyle(lineWidth: width * 3.2, lineCap: .round, lineJoin: .round))
                .blur(radius: 7)
            RouteLine(coords: coords).stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            if ends { RouteEnds(coords: coords, color: color) }
        }
    }
}

/// "62.4 KM / 1:41 RIDING / 37 AVG KM/H" in a row.
private struct CardStatRow: View {
    let data: RideCardData
    let stats: [CardStat]
    var size: CGFloat = 34
    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(Array(stats.prefix(3).enumerated()), id: \.element) { idx, s in
                if idx > 0 { Rectangle().fill(.white.opacity(0.18)).frame(width: 1, height: size * 0.9).padding(.horizontal, 14) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(data.number(s)).bigNumber(size)
                    Text(s.shortLabel).capsLabel(size * 0.3)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private func headerDate(_ d: RideCardData) -> String { d.dateLine }

private func rideTitle(_ d: RideCardData) -> String {
    let p = d.place.trimmingCharacters(in: .whitespaces)
    return p.isEmpty ? d.title : "Ride to \(p)"
}

// MARK: - Route

private struct RouteShareCard: View {
    let i: ShareCardInput, f: CardFormat
    var body: some View {
        ZStack {
            CardBackground(photo: i.background, f: f)
            VStack(alignment: .leading, spacing: 0) {
                Text(headerDate(i.data)).capsLabel(11, .white.opacity(0.65))
                Text(rideTitle(i.data))
                    .font(.system(size: f.isCompact ? 22 : 26, weight: .heavy)).tracking(-0.6).foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.6).padding(.top, 4)
                Spacer(minLength: 12)
                GlowRoute(coords: i.data.displayPath(trim: i.trim), width: 4.5)
                    .frame(height: f == .story ? 300 : 170)
                Spacer(minLength: 12)
                CardStatRow(data: i.data, stats: i.stats, size: f.isCompact ? 30 : 36)
                ConvoyMark(size: 13).padding(.top, 16)
            }
            .padding(26)
        }
    }
}

// MARK: - Odometer

private struct OdometerCard: View {
    let i: ShareCardInput, f: CardFormat

    private var digits: [Character] { Array(i.data.kmText) }

    var body: some View {
        ZStack {
            CardBackground(photo: i.background, f: f)
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(headerDate(i.data)).capsLabel(11, .white.opacity(0.65))
                    Spacer()
                    ConvoyMark(size: 12)
                }
                Spacer(minLength: 0)
                Text("ODOMETER · KM").capsLabel(12, .white.opacity(0.8), tracking: 3)
                HStack(spacing: 6) {
                    ForEach(Array(digits.enumerated()), id: \.offset) { _, c in
                        if c == "." {
                            Rectangle().fill(CardInk.ember).frame(width: 11, height: 11)
                                .frame(maxHeight: tileH, alignment: .bottom).padding(.bottom, 10)
                        } else {
                            tile(String(c))
                        }
                    }
                }
                .padding(.top, 10)
                HStack(alignment: .top, spacing: 0) {
                    if i.data.movingS >= 60 { small(i.data.timeText, "MOVING") }
                    if i.data.movingS >= 60 && i.data.avgKmh > 0 {
                        Rectangle().fill(.white.opacity(0.2)).frame(width: 1, height: 40).padding(.horizontal, 18)
                        small("\(i.data.avgText) km/h", "MOVING AVG")
                    }
                }
                .padding(.top, 18)
                Spacer(minLength: 0)
                if let bike = i.bike {
                    Image(uiImage: bike).resizable().scaledToFit()
                        .frame(height: f == .story ? 170 : 110)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .shadow(color: .black.opacity(0.6), radius: 14, y: 10)
                }
            }
            .padding(26)
            Brackets().stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 2.5, lineCap: .square))
                .padding(f.isCompact ? 14 : 16)
        }
    }

    private var tileH: CGFloat { f.isCompact ? 70 : 84 }

    private func tile(_ s: String) -> some View {
        Text(s).font(.system(size: f.isCompact ? 56 : 66, weight: .black).width(.compressed)).foregroundStyle(CardInk.cream)
            .frame(width: f.isCompact ? 50 : 58, height: tileH)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(CardInk.tile))
            .overlay(Rectangle().fill(.black.opacity(0.55)).frame(height: 1.5))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(.white.opacity(0.1), lineWidth: 1))
    }

    private func small(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(v).bigNumber(28)
            Text(l).capsLabel(10, .white.opacity(0.7), tracking: 2)
        }
    }
}

/// Viewfinder corners.
private struct Brackets: Shape {
    func path(in r: CGRect) -> Path {
        let l: CGFloat = 26
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY + l)); p.addLine(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.minX, y: r.maxY - l)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX + l, y: r.maxY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - l))
        return p
    }
}

// MARK: - Big number

private struct BigNumberCard: View {
    let i: ShareCardInput, f: CardFormat
    var body: some View {
        ZStack {
            CardBackground(photo: i.background, f: f)
            VStack(alignment: .leading, spacing: 0) {
                Text(headerDate(i.data)).capsLabel(11, .white.opacity(0.65))
                Spacer(minLength: 0)
                HStack(alignment: .top, spacing: 4) {
                    Text(i.data.kmText).bigNumber(f.isCompact ? 150 : 190, CardInk.cream)
                    Text("KM").font(.system(size: 26, weight: .black).width(.compressed)).foregroundStyle(CardInk.ember)
                        .padding(.top, 18)
                }
                .padding(.leading, -4)
                Text(rideTitle(i.data).uppercased()).capsLabel(13, .white.opacity(0.85), tracking: 2).padding(.top, 2)
                Spacer(minLength: 0)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(i.stats.filter { $0 != .distance }.prefix(3)) { s in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(i.data.value(s)).bigNumber(30)
                                Text(s.label.uppercased()).capsLabel(10, .white.opacity(0.65), tracking: 2)
                            }
                        }
                    }
                    Spacer(minLength: 16)
                    if i.data.path.count > 1 {
                        GlowRoute(coords: i.data.displayPath(trim: i.trim), width: 3).frame(width: 130, height: f.isCompact ? 90 : 140)
                    }
                }
                ConvoyMark(size: 13).padding(.top, 18)
            }
            .padding(26)
        }
    }
}

// MARK: - Destination

private struct DestinationCard: View {
    let i: ShareCardInput, f: CardFormat
    var body: some View {
        ZStack {
            if let img = i.destination {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(width: f.canvas.width, height: f.canvas.height).clipped()
            }
            LinearGradient(stops: [.init(color: .black.opacity(0.6), location: 0), .init(color: .clear, location: 0.32),
                                   .init(color: .clear, location: 0.55), .init(color: .black.opacity(0.85), location: 1)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                Text("RIDE TO").capsLabel(12, CardInk.ember, tracking: 3)
                Text(i.data.place.trimmingCharacters(in: .whitespaces).isEmpty ? (i.destinationName ?? i.data.title) : i.data.place)
                    .font(.system(size: f.isCompact ? 34 : 42, weight: .black).width(.condensed)).tracking(-0.5)
                    .foregroundStyle(.white).lineLimit(2).minimumScaleFactor(0.5).padding(.top, 2)
                Text(headerDate(i.data)).capsLabel(11, .white.opacity(0.75)).padding(.top, 6)
                Spacer(minLength: 0)
                if i.data.path.count > 1 {
                    GlowRoute(coords: i.data.displayPath(trim: i.trim), color: .white, width: 3)
                        .frame(height: f == .story ? 150 : 80).padding(.horizontal, 30)
                    Spacer(minLength: 0)
                }
                CardStatRow(data: i.data, stats: i.stats, size: f.isCompact ? 28 : 34)
                HStack {
                    ConvoyMark(size: 13)
                    Spacer()
                    if let c = i.destinationCredit, !c.isEmpty {
                        Text([i.destinationName, "Photo · \(c)"].compactMap { $0 }.joined(separator: " · ")).font(.system(size: 8, weight: .medium)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                    }
                }
                .padding(.top, 14)
            }
            .padding(26)
        }
    }
}

// MARK: - Photo trail (photos pinned where they were taken)

private struct PhotoTrailCard: View {
    let i: ShareCardInput, f: CardFormat

    var body: some View {
        let path = i.data.displayPath(trim: false)
        ZStack {
            CardBackground(photo: nil, f: f)
            VStack(alignment: .leading, spacing: 0) {
                Text(headerDate(i.data)).capsLabel(11, .white.opacity(0.65))
                Text(rideTitle(i.data))
                    .font(.system(size: f.isCompact ? 22 : 26, weight: .heavy)).tracking(-0.6).foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.6).padding(.top, 4)
                GeometryReader { g in
                    let rect = CGRect(origin: .zero, size: g.size)
                    let all = RouteGeometry.points(path + i.pins.map(\.0), in: rect, padding: 0.1)
                    let line = Array(all.prefix(path.count)), pins = Array(all.dropFirst(path.count))
                    ZStack {
                        Polyline(points: line).stroke(CardInk.ember.opacity(0.5), style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round)).blur(radius: 6)
                        Polyline(points: line).stroke(CardInk.ember, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        if let a = line.first { Circle().fill(.white).frame(width: 10, height: 10).position(a) }
                        if let b = line.last { Circle().fill(CardInk.ember).frame(width: 14, height: 14).overlay(Circle().strokeBorder(.white, lineWidth: 2.5)).position(b) }
                        ForEach(Array(pins.enumerated()), id: \.offset) { n, pt in
                            Image(uiImage: i.pins[n].1).resizable().scaledToFill()
                                .frame(width: f.isCompact ? 44 : 56, height: f.isCompact ? 44 : 56)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white, lineWidth: 2.5))
                                .shadow(color: .black.opacity(0.5), radius: 6, y: 3)
                                .rotationEffect(.degrees(n % 2 == 0 ? -5 : 5))
                                .position(x: pt.x, y: pt.y - (f.isCompact ? 26 : 32))
                        }
                    }
                }
                .padding(.vertical, 18)
                Text("\(i.pins.count) \(i.pins.count == 1 ? "STOP" : "STOPS") FOR A PHOTO").capsLabel(11, CardInk.ember, tracking: 2)
                    .padding(.bottom, 8)
                CardStatRow(data: i.data, stats: i.stats, size: f.isCompact ? 28 : 32)
                ConvoyMark(size: 13).padding(.top, 14)
            }
            .padding(26)
        }
    }
}

private struct Polyline: Shape {
    let points: [CGPoint]
    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard let f = points.first else { return p }
        p.move(to: f); points.dropFirst().forEach { p.addLine(to: $0) }
        return p
    }
}

// MARK: - Ride photos collage

private struct PhotoCollageCard: View {
    let i: ShareCardInput, f: CardFormat
    var body: some View {
        ZStack {
            CardInk.ink
            VStack(spacing: 0) {
                collage
                    .frame(height: f.canvas.height * (f == .story ? 0.7 : 0.66))
                    .clipped()
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(rideTitle(i.data)).font(.system(size: 20, weight: .heavy)).tracking(-0.4).foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Spacer(minLength: 8)
                        Text(headerDate(i.data)).capsLabel(10, .white.opacity(0.6))
                    }
                    Spacer(minLength: 8)
                    CardStatRow(data: i.data, stats: i.stats, size: f.isCompact ? 24 : 30)
                    Spacer(minLength: 8)
                    ConvoyMark(size: 12)
                }
                .padding(.horizontal, 22).padding(.vertical, 18)
            }
        }
    }

    @ViewBuilder
    private var collage: some View {
        let p = i.photos
        let gap: CGFloat = 3
        switch p.count {
        case 0: CardInk.tile
        case 1: cell(p[0])
        case 2: VStack(spacing: gap) { cell(p[0]); cell(p[1]) }
        case 3: VStack(spacing: gap) { cell(p[0]); HStack(spacing: gap) { cell(p[1]); cell(p[2]) } }
        default:
            VStack(spacing: gap) {
                HStack(spacing: gap) { cell(p[0]); cell(p[1]) }
                HStack(spacing: gap) {
                    cell(p[2])
                    cell(p[3]).overlay {
                        if i.totalPhotos > 4 {
                            ZStack {
                                Color.black.opacity(0.55)
                                Text("+\(i.totalPhotos - 4)").bigNumber(40)
                            }
                        }
                    }
                }
            }
        }
    }

    private func cell(_ img: UIImage) -> some View {
        Color.clear.overlay(Image(uiImage: img).resizable().scaledToFill()).clipped()
    }
}
