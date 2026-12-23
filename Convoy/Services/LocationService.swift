// LocationService.swift
import SwiftUI
import CoreLocation
import MapKit

struct PlaceSearchResult: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let subtitle: String
    let coordinate: CLLocationCoordinate2D

    func hash(into hasher: inout Hasher) {
        hasher.combine(title); hasher.combine(subtitle)
        hasher.combine(coordinate.latitude); hasher.combine(coordinate.longitude)
    }
    static func == (l: PlaceSearchResult, r: PlaceSearchResult) -> Bool {
        l.title == r.title && l.subtitle == r.subtitle &&
        abs(l.coordinate.latitude - r.coordinate.latitude) < 1e-4 &&
        abs(l.coordinate.longitude - r.coordinate.longitude) < 1e-4
    }
}

/// Single, authoritative location service for the whole app.
/// - Owns CoreLocation permissions (one prompt, ever).
/// - Tracks progress along the active route and flags off-route.
/// - Provides distance-remaining, distance-to-next-turn, and progress fraction.
@MainActor @Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    static let shared = LocationService()

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()

    // Live state
    var currentLocation: CLLocation?
    var currentHeading: CLHeading?
    var authorizationStatus: CLAuthorizationStatus = .notDetermined
    var locationError: String?
    var isTracking = false

    // MARK: Ride mode (owned by ActiveRideSession)
    /// True while a ride session owns GPS: background updates on, screens can't stop or downgrade it.
    private(set) var rideMode = false
    /// iOS paused updates (should not happen in ride mode, but reported honestly if it does).
    private(set) var isPausedBySystem = false
    /// Called on the main actor with every new fix while a ride session is active.
    @ObservationIgnored var onRideLocation: ((CLLocation) -> Void)?
    /// Keeps When-In-Use location running in the background (iOS 17+) and shows the blue indicator.
    @ObservationIgnored private var backgroundSession: CLBackgroundActivitySession?

    // Route progress
    private(set) var routePolyline: [CLLocationCoordinate2D] = []
    private(set) var routeProgressIndex: Int = 0
    private(set) var remainingDistance: Double = 0     // metres
    private(set) var distanceToDestination: Double = 0 // metres (straight-line fallback)
    private(set) var distanceFromRoute: Double = .infinity
    private(set) var isOffRoute: Bool = false
    private(set) var progressFraction: Double = 0       // 0…1
    /// Accurate fixes in a row that were far from the road. One stray fix is never "off route".
    @ObservationIgnored private var offRouteStreak = 0

    /// Off the road line by more than this (metres), with an accurate fix, counts as off route.
    nonisolated static let offRouteMetres: Double = 45
    /// Fixes less accurate than this (metres) neither start nor end "off route".
    nonisolated static let offRouteMaxAccuracy: Double = 50
    /// Accurate off-road fixes in a row needed before the rider is off route.
    nonisolated static let offRouteFixesNeeded = 2

    var isAuthorized: Bool {
        authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
    }

    // MARK: - Honest location status (Phase 0: classification only; does not change tracking)

    enum LocationQuality: Equatable {
        case denied          // permission denied or restricted
        case notDetermined   // permission not yet requested
        case searching       // authorised but no usable fix yet
        case reduced         // precise location off (approximate only)
        case stale           // last fix too old to treat as live
        case inaccurate      // fix present but horizontal accuracy poor
        case live            // fresh, precise fix
    }

    static let staleFixThreshold: TimeInterval = 10
    static let inaccurateThreshold: CLLocationDistance = 65

    var locationQuality: LocationQuality {
        switch authorizationStatus {
        case .denied, .restricted: return .denied
        case .notDetermined: return .notDetermined
        default: break
        }
        if manager.accuracyAuthorization == .reducedAccuracy { return .reduced }
        guard let loc = currentLocation else { return .searching }
        if loc.horizontalAccuracy < 0 { return .searching }
        if Date().timeIntervalSince(loc.timestamp) > Self.staleFixThreshold { return .stale }
        if loc.horizontalAccuracy > Self.inaccurateThreshold { return .inaccurate }
        return .live
    }

    var hasLiveFix: Bool { locationQuality == .live }

    var liveCoordinate: CLLocationCoordinate2D? {
        hasLiveFix ? currentLocation?.coordinate : nil
    }

    var locationStatusText: String {
        switch locationQuality {
        case .denied: return "Location permission is off"
        case .notDetermined: return "Location permission needed"
        case .searching: return "Acquiring GPS\u{2026}"
        case .reduced: return "Precise location is off"
        case .stale: return "GPS signal lost \u{2014} last position may be outdated"
        case .inaccurate: return "GPS accuracy is low"
        case .live: return "Location active"
        }
    }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 4
        authorizationStatus = manager.authorizationStatus
    }

    // MARK: - Permission & Tracking
    func requestPermission() {
        if authorizationStatus == .notDetermined && !ProcessInfo.processInfo.arguments.contains("-pushRoute") {
            manager.requestWhenInUseAuthorization()
        }
    }

    /// A position for "current location" asks: the latest fix if it's recent, otherwise turns GPS on
    /// and waits up to `timeout` seconds for one. nil when permission is off or no fix arrives.
    func freshFix(maxAge: TimeInterval = 120, timeout: TimeInterval = 8) async -> CLLocation? {
        if let l = currentLocation, -l.timestamp.timeIntervalSinceNow < maxAge { return l }
        if authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        if authorizationStatus == .denied || authorizationStatus == .restricted { return nil }
        manager.startUpdatingLocation()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let l = currentLocation, -l.timestamp.timeIntervalSinceNow < maxAge { return l }
            if authorizationStatus == .denied || authorizationStatus == .restricted { return nil }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return currentLocation ?? manager.location
    }

    func startTracking() {
        guard !rideMode else { return }   // a ride owns GPS: never downgrade it from another screen
        requestPermission()
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.startUpdatingLocation()
        manager.startUpdatingHeading()
        isTracking = true
    }

    func startNavigationTracking() {
        guard !rideMode else { return }
        requestPermission()
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 2
        manager.startUpdatingLocation()
        manager.startUpdatingHeading()
        isTracking = true
    }

    func stopTracking() {
        guard !rideMode else { return }   // only the ride session may stop ride GPS
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
        isTracking = false
    }

    /// Ride GPS: navigation accuracy, keeps running when the phone is locked or another app is open
    /// (UIBackgroundModes `location` + `allowsBackgroundLocationUpdates` + a background activity
    /// session). iOS can still stop it if the user turns location off or force-quits the app.
    func beginRideTracking() {
        requestPermission()
        rideMode = true
        isPausedBySystem = false
        manager.activityType = .automotiveNavigation
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        // Every fix (~1 per second), also while standing still: a rider stopped at a light must keep
        // sending heartbeats or the group would see them go offline. Sending is throttled elsewhere.
        manager.distanceFilter = kCLDistanceFilterNone
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        if backgroundSession == nil { backgroundSession = CLBackgroundActivitySession() }
        manager.startUpdatingLocation()
        manager.startUpdatingHeading()
        isTracking = true
    }

    /// Ends ride GPS and turns background updates off again.
    func endRideTracking() {
        guard rideMode else { return }
        rideMode = false
        onRideLocation = nil
        backgroundSession?.invalidate()
        backgroundSession = nil
        manager.allowsBackgroundLocationUpdates = false
        manager.showsBackgroundLocationIndicator = false
        manager.pausesLocationUpdatesAutomatically = true
        manager.activityType = .other
        manager.stopUpdatingLocation()
        manager.stopUpdatingHeading()
        isTracking = false
        isPausedBySystem = false
    }

    /// Whether precise location is available (needed for useful pack alerts).
    var hasPreciseLocation: Bool { manager.accuracyAuthorization == .fullAccuracy }

    // MARK: - Route progress
    func setRoute(_ coords: [CLLocationCoordinate2D]) {
        routePolyline = coords
        routeProgressIndex = 0
        isOffRoute = false
        offRouteStreak = 0
        distanceFromRoute = .infinity
        recomputeRemaining(from: 0)
        if let dest = coords.last {
            let loc = CLLocation(latitude: dest.latitude, longitude: dest.longitude)
            distanceToDestination = currentLocation?.distance(from: loc) ?? 0
        }
    }

    func clearRoute() {
        routePolyline = []
        routeProgressIndex = 0
        remainingDistance = 0
        progressFraction = 0
        isOffRoute = false
        offRouteStreak = 0
    }

    private func recomputeRemaining(from start: Int) {
        guard routePolyline.count > 1 else { remainingDistance = 0; progressFraction = 0; return }
        var total = 0.0
        for i in start..<(routePolyline.count - 1) {
            let a = CLLocation(latitude: routePolyline[i].latitude, longitude: routePolyline[i].longitude)
            let b = CLLocation(latitude: routePolyline[i + 1].latitude, longitude: routePolyline[i + 1].longitude)
            total += a.distance(from: b)
        }
        remainingDistance = total
        if let loc = currentLocation {
            let next = CLLocation(latitude: routePolyline[start].latitude, longitude: routePolyline[start].longitude)
            remainingDistance += loc.distance(from: next)
        }
        progressFraction = (start > 0 && !routePolyline.isEmpty)
            ? Double(start) / Double(max(1, routePolyline.count - 1)) : 0
    }

    /// Shortest distance (metres) from `point` to the road line, searched in a window around
    /// `index`, and the index of the route point that starts the closest segment.
    nonisolated static func distanceToRoute(_ point: CLLocationCoordinate2D,
                                            polyline: [CLLocationCoordinate2D],
                                            around index: Int) -> (distance: Double, index: Int) {
        guard polyline.count > 1 else { return (.infinity, 0) }
        let lower = max(0, index - 5)
        let upper = min(polyline.count - 2, index + 60)
        guard lower <= upper else { return (.infinity, index) }
        // Flat metres around the rider: exact enough over a few hundred metres.
        let mPerLat = 111_320.0
        let mPerLon = 111_320.0 * cos(point.latitude * .pi / 180)
        func xy(_ c: CLLocationCoordinate2D) -> (Double, Double) {
            ((c.longitude - point.longitude) * mPerLon, (c.latitude - point.latitude) * mPerLat)
        }
        var best = Double.infinity, bestIndex = index
        for i in lower...upper {
            let (ax, ay) = xy(polyline[i]), (bx, by) = xy(polyline[i + 1])
            let dx = bx - ax, dy = by - ay
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, -(ax * dx + ay * dy) / len2)) : 0
            let px = ax + t * dx, py = ay + t * dy
            let d = (px * px + py * py).squareRoot()
            if d < best { best = d; bestIndex = t > 0.5 ? i + 1 : i }
        }
        return (best, bestIndex)
    }

    private func updateRouteProgress(location: CLLocation) {
        guard routePolyline.count > 1 else { return }

        // Search window around the last position: cheap, and avoids snapping to the wrong leg of an
        // out-and-back road. Planned routes keep only ~240 points, so points can be hundreds of metres
        // apart on a straight road: measure to the road *between* the points, not to the points.
        let (minDist, closest) = Self.distanceToRoute(location.coordinate, polyline: routePolyline,
                                                      around: routeProgressIndex)
        distanceFromRoute = minDist

        // Only accurate fixes decide; two in a row far from the road before rerouting.
        if location.horizontalAccuracy >= 0, location.horizontalAccuracy <= Self.offRouteMaxAccuracy {
            offRouteStreak = minDist > Self.offRouteMetres ? offRouteStreak + 1 : 0
            isOffRoute = offRouteStreak >= Self.offRouteFixesNeeded
        }

        if !isOffRoute, closest > routeProgressIndex {
            routeProgressIndex = closest
            recomputeRemaining(from: closest)
        }

        if let dest = routePolyline.last {
            distanceToDestination = location.distance(
                from: CLLocation(latitude: dest.latitude, longitude: dest.longitude))
        }
    }

    // MARK: - Reverse geocode & search
    func reverseGeocode(coordinate: CLLocationCoordinate2D) async -> String {
        let loc = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        if let p = try? await geocoder.reverseGeocodeLocation(loc).first {
            return [p.name, p.subLocality, p.locality]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
        }
        return String(format: "%.4f, %.4f", coordinate.latitude, coordinate.longitude)
    }

    func searchPlaces(query: String, region: MKCoordinateRegion? = nil) async -> [PlaceSearchResult] {
        let clean = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return [] }

        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = clean
        if let region { req.region = region }
        else if let loc = currentLocation {
            req.region = MKCoordinateRegion(
                center: loc.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.5, longitudeDelta: 0.5))
        }
        req.resultTypes = [.address, .pointOfInterest]

        guard let res = try? await MKLocalSearch(request: req).start() else { return [] }
        return res.mapItems.map { item in
            let title = item.name ?? clean
            var parts: [String] = []
            if let t = item.placemark.thoroughfare { parts.append(t) }
            if let s = item.placemark.subLocality { parts.append(s) }
            if let c = item.placemark.locality { parts.append(c) }
            if let st = item.placemark.administrativeArea { parts.append(st) }
            let sub = parts.isEmpty ? (item.placemark.title ?? "") : parts.joined(separator: ", ")
            return PlaceSearchResult(title: title, subtitle: sub, coordinate: item.placemark.coordinate)
        }
    }

    // MARK: - CLLocationManagerDelegate
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.authorizationStatus = manager.authorizationStatus
            if self.isAuthorized {
                self.locationError = nil
                self.manager.startUpdatingLocation()
            } else if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
                self.locationError = "Location access is off. Enable it in Settings → Convoy → Location."
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        Task { @MainActor in
            self.currentLocation = latest
            self.locationError = nil
            self.isPausedBySystem = false
            self.updateRouteProgress(location: latest)
            self.onRideLocation?(latest)
            // Every fix counts towards the distance actually ridden, not only the newest one.
            for fix in locations { RideRecorder.shared.ingest(fix) }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        Task { @MainActor in self.currentHeading = newHeading }
    }

    nonisolated func locationManagerDidPauseLocationUpdates(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.isPausedBySystem = true
            // In ride mode we never want iOS to pause: ask again right away.
            if self.rideMode { self.manager.startUpdatingLocation() }
        }
    }

    nonisolated func locationManagerDidResumeLocationUpdates(_ manager: CLLocationManager) {
        Task { @MainActor in self.isPausedBySystem = false }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in
            print("CLLocationManager error: \(error.localizedDescription)")
            self.locationError = error.localizedDescription
        }
    }
}
