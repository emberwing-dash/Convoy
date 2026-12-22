import Foundation
import CoreLocation

enum ReturnDestinationKind: String, Codable, CaseIterable, Hashable, Sendable {
    case home
    case saved
    case custom

    var displayLabel: String {
        switch self {
        case .home: return "Home"
        case .saved: return "Saved place"
        case .custom: return "Custom destination"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "house.fill"
        case .saved: return "bookmark.fill"
        case .custom: return "mappin.and.ellipse"
        }
    }
}

/// Private per-user saved destination for return-home tracking. Stored locally on device only.
struct SavedReturnDestination: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var name: String
    var address: String
    var latitude: Double
    var longitude: Double
    var kind: ReturnDestinationKind

    init(
        id: UUID = UUID(),
        name: String,
        address: String = "",
        latitude: Double,
        longitude: Double,
        kind: ReturnDestinationKind = .saved
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.latitude = latitude
        self.longitude = longitude
        self.kind = kind
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

enum ReturnShareMessage {
    static let reachedHome = "Reached home safely! 🏠 Today's Convoy ride is complete. Had a great ride with everyone! 🏍️"
}

struct ReturnJourney: Identifiable, Codable, Hashable, Sendable {
    var id: UUID
    var rideId: UUID
    var riderId: UUID
    var destinationName: String
    var destinationLatitude: Double
    var destinationLongitude: Double
    var destinationKind: ReturnDestinationKind
    var locationSharingEnabled: Bool
    var startedAt: Date
    var arrivalSuggestedAt: Date?
    var reachedHomeAt: Date?

    init(
        id: UUID = UUID(),
        rideId: UUID,
        riderId: UUID,
        destinationName: String,
        destinationLatitude: Double,
        destinationLongitude: Double,
        destinationKind: ReturnDestinationKind = .custom,
        locationSharingEnabled: Bool = false,
        startedAt: Date = .now,
        arrivalSuggestedAt: Date? = nil,
        reachedHomeAt: Date? = nil
    ) {
        self.id = id
        self.rideId = rideId
        self.riderId = riderId
        self.destinationName = destinationName
        self.destinationLatitude = destinationLatitude
        self.destinationLongitude = destinationLongitude
        self.destinationKind = destinationKind
        self.locationSharingEnabled = locationSharingEnabled
        self.startedAt = startedAt
        self.arrivalSuggestedAt = arrivalSuggestedAt
        self.reachedHomeAt = reachedHomeAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        rideId = try c.decode(UUID.self, forKey: .rideId)
        riderId = try c.decode(UUID.self, forKey: .riderId)
        destinationName = try c.decode(String.self, forKey: .destinationName)
        destinationLatitude = try c.decode(Double.self, forKey: .destinationLatitude)
        destinationLongitude = try c.decode(Double.self, forKey: .destinationLongitude)
        destinationKind = try c.decodeIfPresent(ReturnDestinationKind.self, forKey: .destinationKind) ?? .custom
        locationSharingEnabled = try c.decodeIfPresent(Bool.self, forKey: .locationSharingEnabled) ?? false
        startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt) ?? .now
        arrivalSuggestedAt = try c.decodeIfPresent(Date.self, forKey: .arrivalSuggestedAt)
        reachedHomeAt = try c.decodeIfPresent(Date.self, forKey: .reachedHomeAt)
    }

    var destination: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: destinationLatitude, longitude: destinationLongitude)
    }

    var isConfirmedReached: Bool { reachedHomeAt != nil }
}
