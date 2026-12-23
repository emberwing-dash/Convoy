// RidePhotoStore.swift — photos taken during a ride, kept on this phone (Application Support), keyed by
// the ride. Saved the moment they're taken (with time and where), so they survive the ride ending,
// the app closing or a crash, and show in the ride summary, the journey cards and the photo pins.
import SwiftUI

struct RidePhoto: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let rideId: UUID
    var takenAt: Date
    var lat: Double?
    var lon: Double?
    /// Added afterwards from the photo library rather than taken on the ride.
    var fromLibrary = false

    var coord: Coord? { if let lat, let lon { Coord(lat: lat, lon: lon) } else { nil } }
    var fileName: String { "\(id.uuidString).jpg" }
}

@MainActor @Observable
final class RidePhotoStore {
    static let shared = RidePhotoStore()

    private(set) var photos: [RidePhoto] = []
    private let dir: URL
    private let indexFile: URL
    @ObservationIgnored private let cache = NSCache<NSString, UIImage>()

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "ride-photos")) {
        dir = directory
        indexFile = directory.appending(path: "index.json")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        photos = (try? Data(contentsOf: indexFile)).flatMap { try? JSONDecoder().decode([RidePhoto].self, from: $0) } ?? []
        // Drop entries whose file is gone.
        photos.removeAll { !FileManager.default.fileExists(atPath: dir.appending(path: $0.fileName).path) }
    }

    /// The ride's photos, oldest first.
    func photos(for rideId: UUID) -> [RidePhoto] {
        photos.filter { $0.rideId == rideId }.sorted { $0.takenAt < $1.takenAt }
    }

    /// Saves a photo for a ride. Large photos are scaled to 2048 px on the long side.
    @discardableResult
    func add(_ data: Data, rideId: UUID, at coord: Coord?, takenAt: Date = .now, fromLibrary: Bool = false) -> RidePhoto? {
        guard let img = UIImage(data: data) else { return nil }
        let jpeg = img.downsized(maxSide: 2048).jpegData(compressionQuality: 0.85) ?? data
        let p = RidePhoto(id: UUID(), rideId: rideId, takenAt: takenAt, lat: coord?.lat, lon: coord?.lon, fromLibrary: fromLibrary)
        do { try jpeg.write(to: dir.appending(path: p.fileName), options: .atomic) } catch { return nil }
        photos.append(p)
        save()
        return p
    }

    func delete(_ p: RidePhoto) {
        try? FileManager.default.removeItem(at: dir.appending(path: p.fileName))
        cache.removeObject(forKey: p.fileName as NSString)
        photos.removeAll { $0.id == p.id }
        save()
    }

    func image(_ p: RidePhoto) -> UIImage? {
        if let hit = cache.object(forKey: p.fileName as NSString) { return hit }
        guard let img = UIImage(contentsOfFile: dir.appending(path: p.fileName).path) else { return nil }
        cache.setObject(img, forKey: p.fileName as NSString)
        return img
    }

    /// Removes every ride photo (used when the phone switches to another account).
    func clearAll() {
        for p in photos { try? FileManager.default.removeItem(at: dir.appending(path: p.fileName)) }
        cache.removeAllObjects()
        photos = []
        save()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(photos) { try? d.write(to: indexFile, options: .atomic) }
    }
}
