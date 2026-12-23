import Foundation
import CoreLocation

struct MeetupLocation: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var latitude: Double
    var longitude: Double
    /// Radius used to suggest arrival, in metres.
    var arrivalRadiusMeters: Double
    /// Rider must remain inside the radius for this long before arrival is suggested.
    var arrivalDwellSeconds: TimeInterval

    init(
        id: UUID = UUID(),
        name: String,
        latitude: Double,
        longitude: Double,
        arrivalRadiusMeters: Double = 120,
        arrivalDwellSeconds: TimeInterval = 12
    ) {
        self.id = id
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.arrivalRadiusMeters = max(20, arrivalRadiusMeters)
        self.arrivalDwellSeconds = max(0, arrivalDwellSeconds)
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    func distance(from coordinate: CLLocationCoordinate2D) -> CLLocationDistance {
        CLLocation(latitude: latitude, longitude: longitude)
            .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
    }

    /// Reuses an existing ride's meeting point (`meetupLocation` override or `plan.from` + `plan.startCoord`).
    static func from(ride: Ride) -> MeetupLocation? {
        if let explicit = ride.meetupLocation { return explicit }
        guard let start = ride.plan.startCoord,
              start.lat != 0 || start.lon != 0 else { return nil }
        let trimmed = ride.plan.from.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "Meeting Point" : (trimmed.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? trimmed)
        return MeetupLocation(
            id: ride.id,
            name: name.isEmpty ? "Meeting Point" : name,
            latitude: start.lat,
            longitude: start.lon
        )
    }
}
