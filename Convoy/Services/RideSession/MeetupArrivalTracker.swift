import Foundation
import CoreLocation

/// Stateless geofence helper. It does not start GPS or request permissions.
enum MeetupArrivalTracker {
    static func isInside(
        location: CLLocation,
        meetup: MeetupLocation,
        maximumHorizontalAccuracy: CLLocationAccuracy = 100
    ) -> Bool {
        guard location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= maximumHorizontalAccuracy else { return false }
        return meetup.distance(from: location.coordinate) <= meetup.arrivalRadiusMeters
    }
}
