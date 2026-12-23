// StorageService.swift
import SwiftUI
import SwiftData
import CoreLocation

// MARK: - User Profile

@Model
final class UserProfileEntity {
    @Attribute(.unique) var id: String = "currentUser"
    var hasCompletedOnboarding: Bool = false
    var displayName: String = ""
    var handle: String = ""
    @Attribute(.externalStorage) var avatarImageData: Data? = nil
    var createdAt: Date = Date()

    init(id: String = "currentUser",
         hasCompletedOnboarding: Bool = false,
         displayName: String = "",
         handle: String = "",
         avatarImageData: Data? = nil,
         createdAt: Date = Date()) {
        self.id = id
        self.hasCompletedOnboarding = hasCompletedOnboarding
        self.displayName = displayName
        self.handle = handle
        self.avatarImageData = avatarImageData
        self.createdAt = createdAt
    }
}

// MARK: - Ride

@Model
final class PersistedRideEntity {
    @Attribute(.unique) var id: UUID = UUID()
    var title: String = ""
    var place: String = ""
    var subtitle: String = ""
    var tag: String = "Group ride"
    var departs: Date = Date()
    var distance: String = ""
    var duration: String = ""
    var displayDate: String = ""
    var displayTime: String = ""
    var organiser: String = "you"
    var isCompleted: Bool = false
    var isActive: Bool = false
    var code: String = ""

    var fromLocation: String = ""
    var toLocation: String = ""
    var stopsJSON: String = "[]"
    var styleRaw: String = "Fastest"
    var routeSet: Bool = false
    var startLat: Double = 0
    var startLon: Double = 0
    var endLat: Double = 0
    var endLon: Double = 0

    var routeCoordsJSON: String = "[]"
    var routeKm: Double = 0
    var routeMinutes: Int = 0
    var ridersJSON: String = "[]"

    var createdAt: Date = Date()
    var completedAt: Date?

    init(id: UUID = UUID(), title: String, place: String, subtitle: String,
         tag: String, departs: Date, distance: String, duration: String,
         displayDate: String, displayTime: String, organiser: String,
         isCompleted: Bool, code: String,
         fromLocation: String, toLocation: String, stopsJSON: String,
         styleRaw: String, routeSet: Bool,
         startLat: Double, startLon: Double, endLat: Double, endLon: Double) {
        self.id = id
        self.title = title
        self.place = place
        self.subtitle = subtitle
        self.tag = tag
        self.departs = departs
        self.distance = distance
        self.duration = duration
        self.displayDate = displayDate
        self.displayTime = displayTime
        self.organiser = organiser
        self.isCompleted = isCompleted
        self.code = code
        self.fromLocation = fromLocation
        self.toLocation = toLocation
        self.stopsJSON = stopsJSON
        self.styleRaw = styleRaw
        self.routeSet = routeSet
        self.startLat = startLat
        self.startLon = startLon
        self.endLat = endLat
        self.endLon = endLon
    }
}

// MARK: - Crew

@Model
final class CrewEntity {
    @Attribute(.unique) var id: UUID = UUID()
    var name: String = ""
    var detail: String = ""
    var accentHex: UInt32 = 0xFF3B30
    @Attribute(.externalStorage) var avatarData: Data? = nil
    var membersJSON: String = "[]"
    var since: Date = Date()
    var code: String = ""
    var createdAt: Date = Date()

    init(id: UUID = UUID(), name: String, detail: String, accentHex: UInt32,
         avatarData: Data?, membersJSON: String, since: Date, code: String) {
        self.id = id
        self.name = name
        self.detail = detail
        self.accentHex = accentHex
        self.avatarData = avatarData
        self.membersJSON = membersJSON
        self.since = since
        self.code = code
    }
}

// MARK: - Saved Route

@Model
final class SavedRouteEntity {
    @Attribute(.unique) var id: String = ""
    var title: String = ""
    var tag: String = ""
    var from: String = ""
    var to: String = ""
    var km: Int = 0
    var time: String = ""
    var style: String = ""
    var blurb: String = ""
    var startPlace: String = ""
    var finishPlace: String = ""
    var stops: Int = 0
    var startLat: Double = 0
    var startLon: Double = 0
    var endLat: Double = 0
    var endLon: Double = 0
    var categoriesRaw: String = ""
    var createdAt: Date = Date()
    var coordsJSON: String = "[]"
    /// Full Discover payload (route or place JSON). Empty for rows saved before Discover v2.
    var payloadJSON: String = ""

    init(id: String, title: String, tag: String, from: String, to: String,
         km: Int, time: String, style: String, blurb: String,
         startPlace: String, finishPlace: String, stops: Int,
         startLat: Double, startLon: Double, endLat: Double, endLon: Double,
         categoriesRaw: String) {
        self.id = id
        self.title = title
        self.tag = tag
        self.from = from
        self.to = to
        self.km = km
        self.time = time
        self.style = style
        self.blurb = blurb
        self.startPlace = startPlace
        self.finishPlace = finishPlace
        self.stops = stops
        self.startLat = startLat
        self.startLon = startLon
        self.endLat = endLat
        self.endLon = endLon
        self.categoriesRaw = categoriesRaw
    }
}

// MARK: - Fill-up

@Model
final class FillUpEntity {
    @Attribute(.unique) var id: UUID = UUID()
    var odo: Int = 0
    var litres: Double = 0
    var price: Double = 0
    var filledAt: Date = Date()

    init(id: UUID = UUID(), odo: Int, litres: Double, price: Double, filledAt: Date = Date()) {
        self.id = id
        self.odo = odo
        self.litres = litres
        self.price = price
        self.filledAt = filledAt
    }
}

// MARK: - Service

@MainActor
final class StorageService {
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.environment["XCTestBundlePath"] != nil
            || ProcessInfo.processInfo.environment["XCInjectBundleInto"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    static let shared = StorageService(inMemory: isRunningTests)
    var container: ModelContainer?

    /// True if the store is operating in an in-memory session (either requested or as fallback).
    private(set) var isEphemeral: Bool = false
    /// True if the store fell back to an in-memory session because persistent storage failed to open.
    private(set) var isEphemeralFallback: Bool = false
    /// Captured error if persistent store initialization failed.
    private(set) var initializationError: Error?

    static let schema = Schema([
        UserProfileEntity.self,
        PersistedRideEntity.self,
        CrewEntity.self,
        SavedRouteEntity.self,
        FillUpEntity.self,
    ])

    init(inMemory: Bool = false) {
        let schema = Self.schema
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            self.container = try ModelContainer(for: schema, configurations: config)
            self.isEphemeral = inMemory
        } catch {
            print("🚨 [StorageService] Persistent ModelContainer initialization failed: \(error). Preserving existing database files on disk without deletion.")
            self.initializationError = error
            if !inMemory {
                self.isEphemeral = true
                self.isEphemeralFallback = true
                let fallbackConfig = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
                self.container = try? ModelContainer(for: schema, configurations: fallbackConfig)
            }
        }
    }

    init(container: ModelContainer) {
        self.container = container
        self.isEphemeral = false
        self.isEphemeralFallback = false
        self.initializationError = nil
    }

    private func warnIfEphemeralFallback(action: String) {
        if isEphemeralFallback {
            print("⚠️ [StorageService] Warning: '\(action)' occurred in an ephemeral fallback session. Changes will NOT persist across app relaunch because the persistent store failed to open.")
        }
    }

    var context: ModelContext? { container?.mainContext }

    // MARK: - User
    func loadUserProfile() -> UserProfileEntity? {
        guard let context else { return nil }
        return (try? context.fetch(FetchDescriptor<UserProfileEntity>()))?.first
    }

    func saveOnboardingCompleted(name: String, handle: String, imageData: Data? = nil) {
        guard let context else { return }
        if let existing = loadUserProfile() {
            existing.hasCompletedOnboarding = true
            existing.displayName = name
            existing.handle = handle
            if let imageData { existing.avatarImageData = imageData }
        } else {
            context.insert(UserProfileEntity(hasCompletedOnboarding: true,
                                             displayName: name, handle: handle,
                                             avatarImageData: imageData))
        }
        try? context.save()
    }

    /// Sign-out: wipes the local profile so onboarding runs fresh on next launch.
    func clearUserProfile() {
        guard let context else { return }
        let d = FetchDescriptor<UserProfileEntity>()
        if let all = try? context.fetch(d) {
            for p in all { context.delete(p) }
            try? context.save()
        }
    }

    /// Account switch / sign-out: removes everything that belongs to one rider (rides, crews,
    /// saved routes and places, fill-ups and cached social lists). The profile row is handled separately.
    func clearAccountData() {
        if let context {
            try? context.delete(model: PersistedRideEntity.self)
            try? context.delete(model: CrewEntity.self)
            try? context.delete(model: SavedRouteEntity.self)
            try? context.delete(model: FillUpEntity.self)
            try? context.save()
        }
        for key in ["cached_notifications", "cached_ride_join_requests", "cached_friends", "ride.startAnnounced", "activeRideID"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    // MARK: - Rides
    func loadActiveRides() -> [PersistedRideEntity] {
        guard let context else { return [] }
        let d = FetchDescriptor<PersistedRideEntity>(
            predicate: #Predicate { !$0.isCompleted },
            sortBy: [SortDescriptor(\.departs, order: .forward)])
        return (try? context.fetch(d)) ?? []
    }

    func loadCompletedRides() -> [PersistedRideEntity] {
        guard let context else { return [] }
        let d = FetchDescriptor<PersistedRideEntity>(
            predicate: #Predicate { $0.isCompleted },
            sortBy: [SortDescriptor(\.completedAt, order: .reverse)])
        return (try? context.fetch(d)) ?? []
    }

    func saveRide(_ ride: Ride) {
        guard let context else { return }
        // A server refresh must not undo "finished on this phone" (solo rides aren't closed on the server).
        let rideId = ride.id
        let existing = try? context.fetch(FetchDescriptor<PersistedRideEntity>(predicate: #Predicate { $0.id == rideId })).first
        let keepCompleted = existing?.isCompleted ?? false
        let keepCompletedAt = existing?.completedAt
        let keepActive = existing?.isActive ?? false
        let stopsData = (try? JSONEncoder().encode(ride.plan.stops)) ?? Data("[]".utf8)
        let stopsJSON = String(data: stopsData, encoding: .utf8) ?? "[]"

        let selected = ride.plan.selected
        let coordsPairs = (selected?.coords ?? []).map { [$0.lat, $0.lon] }
        let coordsData = (try? JSONSerialization.data(withJSONObject: coordsPairs)) ?? Data("[]".utf8)
        let coordsJSON = String(data: coordsData, encoding: .utf8) ?? "[]"

        let entity = PersistedRideEntity(
            id: ride.id,
            title: ride.title, place: ride.place, subtitle: ride.subtitle,
            tag: ride.tag, departs: ride.departs,
            distance: ride.distance, duration: ride.duration,
            displayDate: ride.displayDate, displayTime: ride.displayTime,
            organiser: ride.organiser, isCompleted: ride.isCompleted || keepCompleted, code: ride.code,
            fromLocation: ride.plan.from, toLocation: ride.plan.to,
            stopsJSON: stopsJSON, styleRaw: ride.plan.style.rawValue,
            routeSet: ride.plan.routeSet,
            startLat: ride.plan.startCoord?.lat ?? 0, startLon: ride.plan.startCoord?.lon ?? 0,
            endLat: ride.plan.endCoord?.lat ?? 0, endLon: ride.plan.endCoord?.lon ?? 0
        )
        entity.routeCoordsJSON = coordsJSON
        entity.routeKm = selected?.km ?? 0
        entity.routeMinutes = selected?.minutes ?? 0

        let ridersData = (try? JSONEncoder().encode(ride.riders)) ?? Data("[]".utf8)
        entity.ridersJSON = String(data: ridersData, encoding: .utf8) ?? "[]"
        entity.completedAt = keepCompletedAt ?? (ride.isCompleted ? Date() : nil)
        entity.isActive = keepActive && !entity.isCompleted

        context.insert(entity)
        try? context.save()
    }

    /// Whether this phone already told the riders that the organiser started this ride.
    func wasRideStartAnnounced(id: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: "ride.startAnnounced") ?? []).contains(id.uuidString)
    }

    func markRideStartAnnounced(id: UUID) {
        var ids = UserDefaults.standard.stringArray(forKey: "ride.startAnnounced") ?? []
        guard !ids.contains(id.uuidString) else { return }
        ids.append(id.uuidString)
        UserDefaults.standard.set(Array(ids.suffix(50)), forKey: "ride.startAnnounced")
    }

    func markRideActive(id: UUID) {
        guard let context else { return }
        let d = FetchDescriptor<PersistedRideEntity>()
        if let all = try? context.fetch(d) {
            for r in all {
                if r.id == id {
                    r.isActive = true
                    r.tag = "Ongoing"
                } else if r.isActive {
                    r.isActive = false
                }
            }
            try? context.save()
        }
    }

    func markRideCompleted(id: UUID) {
        guard let context else { return }
        let d = FetchDescriptor<PersistedRideEntity>()
        if let all = try? context.fetch(d) {
            for r in all where r.id == id {
                r.isCompleted = true
                r.isActive = false
                r.completedAt = Date()
            }
            try? context.save()
        }
    }

    // MARK: - Crews
    func loadCrews() -> [CrewEntity] {
        guard let context else { return [] }
        let d = FetchDescriptor<CrewEntity>(sortBy: [SortDescriptor(\.createdAt, order: .forward)])
        return (try? context.fetch(d)) ?? []
    }

    func saveCrew(_ crew: CrewGroup) {
        guard let context else { return }
        let memberPayload = crew.members.map { ["id": $0.id.uuidString, "name": $0.name, "detail": $0.detail] }
        let data = (try? JSONSerialization.data(withJSONObject: memberPayload)) ?? Data("[]".utf8)
        let membersJSON = String(data: data, encoding: .utf8) ?? "[]"
        let entity = CrewEntity(
            id: crew.id, name: crew.name, detail: crew.detail,
            accentHex: crew.accentHex, avatarData: crew.avatarData,
            membersJSON: membersJSON, since: crew.since, code: crew.code
        )
        context.insert(entity)
        try? context.save()
    }

    func syncCrews(_ crews: [CrewGroup]) {
        guard let context else { return }
        let d = FetchDescriptor<CrewEntity>()
        if let existing = try? context.fetch(d) {
            for e in existing { context.delete(e) }
        }
        for crew in crews {
            let memberPayload = crew.members.map { ["id": $0.id.uuidString, "name": $0.name, "detail": $0.detail] }
            let data = (try? JSONSerialization.data(withJSONObject: memberPayload)) ?? Data("[]".utf8)
            let membersJSON = String(data: data, encoding: .utf8) ?? "[]"
            let entity = CrewEntity(
                id: crew.id, name: crew.name, detail: crew.detail,
                accentHex: crew.accentHex, avatarData: crew.avatarData,
                membersJSON: membersJSON, since: crew.since, code: crew.code
            )
            context.insert(entity)
        }
        try? context.save()
    }

    func updateCrewAvatar(id: UUID, avatarData: Data?) {
        guard let context else { return }
        let d = FetchDescriptor<CrewEntity>()
        if let all = try? context.fetch(d) {
            for c in all where c.id == id { c.avatarData = avatarData }
            try? context.save()
        }
    }

    func deleteCrew(id: UUID) {
        guard let context else { return }
        let d = FetchDescriptor<CrewEntity>()
        if let all = try? context.fetch(d) {
            for c in all where c.id == id { context.delete(c) }
            try? context.save()
        }
    }

    // MARK: - Notifications Cache
    func loadCachedNotifications() -> [AppNotification] {
        guard let data = UserDefaults.standard.data(forKey: "cached_notifications") else { return [] }
        return (try? JSONDecoder().decode([AppNotification].self, from: data)) ?? []
    }

    func saveNotifications(_ notifs: [AppNotification]) {
        if let data = try? JSONEncoder().encode(notifs) {
            UserDefaults.standard.set(data, forKey: "cached_notifications")
        }
    }

    // MARK: - Ride Join Requests Cache
    func loadCachedRideJoinRequests() -> [RideJoinRequest] {
        guard let data = UserDefaults.standard.data(forKey: "cached_ride_join_requests") else { return [] }
        return (try? JSONDecoder().decode([RideJoinRequest].self, from: data)) ?? []
    }

    func saveRideJoinRequests(_ reqs: [RideJoinRequest]) {
        if let data = try? JSONEncoder().encode(reqs) {
            UserDefaults.standard.set(data, forKey: "cached_ride_join_requests")
        }
    }

    // MARK: - Saved routes
    func loadSavedRoutes() -> [SavedRouteEntity] {
        guard let context else { return [] }
        let d = FetchDescriptor<SavedRouteEntity>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return (try? context.fetch(d)) ?? []
    }

    func saveSavedRoute(_ route: DiscoverRoute) {
        saveSavedItem(id: route.id, title: route.title, start: route.start, end: route.end,
                      payload: DiscoverJSON.encode(route), category: route.scenery.first?.rawValue)
    }

    func saveSavedPlace(_ place: DiscoverPlace) {
        let stop = RouteStop(name: place.name, category: place.category, coord: place.coord)
        saveSavedItem(id: place.savedId, title: place.name, start: stop, end: stop,
                      payload: DiscoverJSON.encode(place), category: place.category.rawValue)
    }

    private func saveSavedItem(id: String, title: String, start: RouteStop, end: RouteStop, payload: String, category: String? = nil) {
        guard let context else { return }
        warnIfEphemeralFallback(action: "saveSavedItem(\(id))")
        removeSavedRoute(id: id)
        let entity = SavedRouteEntity(
            id: id, title: title, tag: "", from: start.name, to: end.name, km: 0, time: "",
            style: "", blurb: "", startPlace: start.name, finishPlace: end.name, stops: 0,
            startLat: start.coord.lat, startLon: start.coord.lon, endLat: end.coord.lat, endLon: end.coord.lon,
            categoriesRaw: category ?? ""
        )
        entity.payloadJSON = payload
        context.insert(entity)
        try? context.save()
    }

    func removeSavedRoute(id: String) {
        guard let context else { return }
        warnIfEphemeralFallback(action: "removeSavedRoute(\(id))")
        let d = FetchDescriptor<SavedRouteEntity>()
        if let all = try? context.fetch(d) {
            for r in all where r.id == id { context.delete(r) }
            try? context.save()
        }
    }
    
    func removeRide(id: UUID) {
        guard let context else { return }
        let d = FetchDescriptor<PersistedRideEntity>(predicate: #Predicate { $0.id == id })
        if let all = try? context.fetch(d) {
            for r in all { context.delete(r) }
            try? context.save()
        }
    }

    // MARK: - Fill-ups
    func loadFillUps() -> [FillUpEntity] {
        guard let context else { return [] }
        let d = FetchDescriptor<FillUpEntity>(
            sortBy: [SortDescriptor(\.filledAt, order: .forward)]
        )
        return (try? context.fetch(d)) ?? []
    }

    func saveFillUp(odo: Int, litres: Double, price: Double) {
        guard let context else { return }
        context.insert(FillUpEntity(odo: odo, litres: litres, price: price))
        try? context.save()
    }
    
    func saveFriends(_ friends: [ProfileRow]) {
        if let data = try? JSONEncoder().encode(friends) {
            UserDefaults.standard.set(data, forKey: "cached_friends")
        }
    }
    func loadCachedFriends() -> [ProfileRow] {
        guard let data = UserDefaults.standard.data(forKey: "cached_friends") else { return [] }
        return (try? JSONDecoder().decode([ProfileRow].self, from: data)) ?? []
    }
}

extension DiscoverRoute {
    /// Rows saved before Discover v2. Their stored km/time weren't road estimates, so they're dropped.
    init(legacy e: SavedRouteEntity) {
        let pairs = (try? JSONSerialization.jsonObject(with: Data(e.coordsJSON.utf8))) as? [[Double]] ?? []
        self.init(id: e.id, title: e.title, summary: e.blurb,
                  start: RouteStop(name: e.startPlace.isEmpty ? e.from : e.startPlace, coord: Coord(lat: e.startLat, lon: e.startLon)),
                  end: RouteStop(name: e.finishPlace.isEmpty ? e.to : e.finishPlace, coord: Coord(lat: e.endLat, lon: e.endLon)),
                  geometry: pairs.compactMap { $0.count == 2 ? Coord(lat: $0[0], lon: $0[1]) : nil },
                  source: "legacy")
    }
}

extension DiscoverPlace {
    /// Fallback decoder if a saved place row has empty or corrupt payloadJSON.
    init?(legacy e: SavedRouteEntity) {
        guard e.id.hasPrefix(Self.savedPrefix) else { return nil }
        let rawId = String(e.id.dropFirst(Self.savedPrefix.count))
        let name = e.title.isEmpty ? (e.startPlace.isEmpty ? e.from : e.startPlace) : e.title
        guard !name.isEmpty || !rawId.isEmpty else { return nil }
        let cat = PlaceCategory(rawValue: e.categoriesRaw) ?? .viewpoint
        self.init(
            id: rawId.isEmpty ? e.id : rawId,
            name: name.isEmpty ? "Saved Place" : name,
            region: e.from,
            category: cat,
            coord: Coord(lat: e.startLat, lon: e.startLon),
            summary: e.blurb,
            source: "legacy"
        )
    }
}
