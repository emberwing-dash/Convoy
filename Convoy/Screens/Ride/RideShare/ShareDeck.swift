// ShareDeck.swift — which share cards a ride gets. Every card shows only what was actually recorded:
// a ride with no GPS track gets no route cards, no top speed means no speed card, a solo ride gets no
// crew card, no photos means no photo cards — and a ride under 100 m gets no cards at all.
import SwiftUI

enum ShareCardKind: String, CaseIterable, Identifiable, Hashable {
    case route, odometer, bigNumber, destination, journeyMap, photos, satellite, speed, crew, pass, sticker
    var id: String { rawValue }

    var title: String {
        switch self {
        case .route: "Route"
        case .odometer: "Odometer"
        case .bigNumber: "Big number"
        case .destination: "Destination"
        case .journeyMap: "Photo trail"
        case .photos: "Ride photos"
        case .satellite: "Satellite"
        case .speed: "Top speed"
        case .crew: "Crew"
        case .pass: "Ride pass"
        case .sticker: "Sticker"
        }
    }

    /// Cards that sit on top of a background photo when the rider adds one.
    var takesBackgroundPhoto: Bool { [.route, .odometer, .bigNumber].contains(self) }
}

/// What a ride actually recorded, and the cards that follow from it.
struct ShareDeck {
    let data: RideCardData
    var photoCount = 0
    var pinnedPhotoCount = 0
    var hasDestinationPhoto = false

    /// Rides under 100 m don't make cards (they don't count for points either).
    var hasDistance: Bool { data.distanceKm >= 0.1 }
    /// A track long enough to draw as a line.
    var hasTrack: Bool {
        data.path.count > 1 && (PackGeometry.cumulativeLengths(data.path).last ?? 0) >= 300
    }
    var hasTime: Bool { data.movingS >= 60 }
    var hasSpeed: Bool { data.maxKmh >= 5 }
    var hasRoutePlaces: Bool {
        let a = data.startName.trimmingCharacters(in: .whitespaces), b = data.endName.trimmingCharacters(in: .whitespaces)
        return !a.isEmpty && !b.isEmpty && a.lowercased() != b.lowercased()
    }

    var kinds: [ShareCardKind] {
        guard hasDistance else { return [] }
        var k: [ShareCardKind] = []
        if hasTrack { k.append(.route) }
        k.append(.odometer)
        k.append(.bigNumber)
        if hasDestinationPhoto { k.append(.destination) }
        if hasTrack && pinnedPhotoCount > 0 { k.append(.journeyMap) }
        if photoCount > 0 { k.append(.photos) }
        if hasTrack { k.append(.satellite) }
        if hasSpeed && hasTime { k.append(.speed) }
        if data.riderCount >= 2 { k.append(.crew) }
        if hasRoutePlaces { k.append(.pass) }
        k.append(.sticker)
        return k
    }

    /// Stats that were recorded, in the order cards show them.
    var stats: [CardStat] {
        var s: [CardStat] = [.distance]
        if hasTime { s.append(.time) }
        if data.avgKmh > 0 && hasTime { s.append(.avg) }
        if hasSpeed { s.append(.top) }
        return s
    }
}

/// Images the cards need, loaded once before rendering (an exported card can't wait for a download).
@MainActor @Observable
final class ShareAssets {
    var satellite: UIImage?
    var destination: UIImage?
    var destinationCredit: String?
    var destinationName: String?
    var bike: UIImage?
    var bikeName: String?
    var ridePhotos: [RidePhoto] = []

    func photoImages(limit: Int = 4) -> [UIImage] {
        ridePhotos.prefix(limit).compactMap { RidePhotoStore.shared.image($0) }
    }

    func load(data: RideCardData, rideId: UUID?, satelliteSize: CGSize) async {
        if let rideId { ridePhotos = RidePhotoStore.shared.photos(for: rideId) }
        async let sat: Void = loadSatellite(data: data, size: satelliteSize)
        async let dest: Void = loadDestination(data: data)
        async let bk: Void = loadBike()
        _ = await (sat, dest, bk)
    }

    private let loader = SatelliteLoader()

    private func loadSatellite(data: RideCardData, size: CGSize) async {
        guard data.path.count > 1 else { return }
        await loader.load(path: data.displayPath(trim: true), size: size)
        satellite = loader.image
    }

    /// A real photo of where the ride ended, from Discover: the photographed place nearest the finish
    /// (within 3 km). No match, no destination card — never a stand-in picture.
    private func loadDestination(data: RideCardData) async {
        guard let end = data.endCoord ?? data.path.last else { return }
        await DiscoverStore.shared.loadIfNeeded()
        let near = DiscoverStore.shared.places
            .filter { !$0.photos.isEmpty && !$0.category.isService && $0.coord.distanceKm(to: end) <= 3 }
            .min { $0.coord.distanceKm(to: end) < $1.coord.distanceKm(to: end) }
        guard let place = near, let ref = place.photos.first else { return }
        let img: UIImage?
        switch ref.source {
        case .asset(let name): img = UIImage(named: name)
        case .remote(let url):
            img = await (try? ImageCache.session.data(from: url)).flatMap { UIImage(data: $0.0) }
        }
        guard let img else { return }
        destination = img.downsized(maxSide: 1600)
        destinationCredit = ref.credit
        destinationName = place.name
    }

    /// The rider's bike from the Garage (cut-out photo), for the odometer card.
    private func loadBike() async {
        guard let b = GarageStore.shared.bikes.first else { return }
        bikeName = b.nickname?.isEmpty == false ? b.nickname : b.displayName
        // Only a cut-out (transparent background) sits well on a card; a photo with a white box doesn't.
        if let img = await BikePaint.image(make: b.make, model: b.model, imageURL: b.imageURL), Self.isCutout(img) {
            bike = img.downsized(maxSide: 900)
        }
    }

    /// True when the image's corners are transparent.
    static func isCutout(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage, cg.alphaInfo != .none, cg.alphaInfo != .noneSkipLast, cg.alphaInfo != .noneSkipFirst else { return false }
        let w = 16, h = 16
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        let corners = [0, w - 1, (h - 1) * w, h * w - 1]
        return corners.allSatisfy { px[$0 * 4 + 3] < 20 }
    }
}
