import Foundation
import CoreLocation

/// Arrival detection only suggests that a rider may be home. The rider must confirm it.
enum HomeArrivalTracker {
    static func isNearDestination(
        location: CLLocation,
        journey: ReturnJourney,
        radiusMeters: CLLocationDistance = 150,
        maximumHorizontalAccuracy: CLLocationAccuracy = 100
    ) -> Bool {
        guard !journey.isConfirmedReached,
              location.horizontalAccuracy >= 0,
              location.horizontalAccuracy <= maximumHorizontalAccuracy else { return false }

        let destination = CLLocation(
            latitude: journey.destinationLatitude,
            longitude: journey.destinationLongitude
        )
        return location.distance(from: destination) <= max(30, radiusMeters)
    }
}
