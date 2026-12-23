// ActiveRideSession.swift — the one owner of a ride while it is happening.
//
// From "Start ride" until the ride ends, this session keeps running whatever screen is open (Home,
// chat, crews, notifications) and while the phone is locked (iOS background location):
//   • ride GPS (LocationService ride mode),
//   • the live link to the other riders (RideLiveLocationManager),
//   • pack monitoring and alerts (RallyCoordinator),
//   • shared stops, ride events and the feed of what happened,
//   • the completion watcher (stops everything when the organiser ends the ride).
// RideNavView only *shows* the session; opening or closing the map never starts or stops GPS.
//
// Sharing this rider's location is their own choice, asked once per ride (SharingConsent) and off until they
// say yes. What the server says about the ride (GroupNavigationAPI) always wins over what this phone remembers.
//
// The session ends only when: the organiser ends the ride for everyone, this rider leaves, the server
// says the ride is complete, or the user signs out.
import SwiftUI
import CoreLocation
import Network
import Supabase

@MainActor @Observable
final class ActiveRideSession {
    static let shared = ActiveRideSession()
    private init() {}

    /// Read by the notification presenter (off the main actor) to decide whether to show banners.
    nonisolated(unsafe) static var navVisibleFlag = false

    enum Phase: Hashable { case idle, active, ending }

    private(set) var phase: Phase = .idle
    private(set) var rideId: UUID?
    private(set) var isOrganiser = false
    private(set) var startedAt: Date?
    /// False for a ride that exists only on this phone (never synced): there is nobody to share with.
    private(set) var sharesLive = true
    /// True while the ride map is on screen.
    var isNavVisible = false { didSet { Self.navVisibleFlag = isNavVisible } }

    /// Stops riders added during this ride (shared with the group).
    private(set) var sharedStops: [SharedStop] = []
    /// Everyone heard from on the live channel during this ride (id → name). Saved with the ride log.
    private(set) var riddenWith: [UUID: String] = [:]
    /// What happened during the ride (newest first).
    private(set) var feed: [RideFeedItem] = []
    /// The card currently shown on the map.
    var currentCard: RideFeedItem?
    private(set) var unseenCount = 0
    /// Set when ending failed, shown to the organiser.
    var endError: String?
    /// Whether this phone already told the group it arrived.
    private var announcedArrival = false
    /// Non-nil when the official ride just ended and this rider may optionally track their return home.
    private(set) var returnHomeRideId: UUID?
    /// True when the rider opted into return-home tracking for `returnHomeRideId`.
    private(set) var isReturnHomeTracking = false
    /// Whether this phone is currently coordinating the meetup phase (no RallyCoordinator!).
    private(set) var isMeetupActive = false
    /// True once GPS suggests the rider is near their return destination (suggestion only, never safe).
    private(set) var returnArrivalSuggested = false

    // MARK: Group state (see "Live link and consent" below)

    /// The server's latest answer about this ride: riders, who shares, which channel. nil on older servers.
    private(set) var liveSession: LiveSession?
    /// True while this rider lets the group see where they are.
    private(set) var sharesLocation = false
    /// The rider's answer to the consent question for this ride (nil = not asked yet).
    private(set) var sharingAnswer: Bool?
    enum AccessLost: Hashable { case removed, cancelled }
    /// Set when this account was removed or the ride was cancelled while riding. Navigation keeps working.
    private(set) var accessLost: AccessLost?
    /// The same account opened this ride on another phone, which now does the sharing.
    private(set) var sharingElsewhere = false
    @ObservationIgnored private var needsEnter = false
    @ObservationIgnored private var pendingSharing: Bool?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var lastRefresh = Date.distantPast

    var isActive: Bool { phase == .active }
    var lifecyclePhase: RideLifecyclePhase? { RideLifecycleManager.shared.phase }

    @ObservationIgnored private weak var app: AppState?
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var meetupDelayTask: Task<Void, Never>?
    @ObservationIgnored private var cardTask: Task<Void, Never>?
    @ObservationIgnored private var pathMonitor: NWPathMonitor?
    @ObservationIgnored private var lastTrackingWarning: Date = .distantPast
    @ObservationIgnored private var membersRefreshAt: Date = .distantPast
    @ObservationIgnored private var destination: CLLocation?
    @ObservationIgnored private var returnSuggestionNotified = false
    private(set) var networkAvailable = true

    private var live: RideLiveLocationManager { .shared }
    private var location: LocationService { .shared }
    private var lifecycle: RideLifecycleManager { .shared }
    private var meetupManager: MeetupManager { .shared }
    private var returnManager: ReturnJourneyManager { .shared }

    // MARK: Phase A — Meetup (no RallyCoordinator)

    /// Begins or resumes meetup coordination for a ride without starting separation monitoring.
    func beginMeetup(rideId: UUID, app: AppState) async {
        guard phase != .active || self.rideId != rideId else { return }
        guard let ride = app.rides.first(where: { $0.id == rideId }),
              let meetup = ride.resolvedMeetupLocation else { return }
        // The server decides the phase: a ride that already started (or ended) never re-enters meetup.
        if let server = await Self.serverPhase(rideId: rideId), server != .meetup {
            lifecycle.adoptServerPhase(server, rideId: rideId)
            return
        }

        self.app = app
        self.rideId = rideId
        isMeetupActive = true
        isOrganiser = Self.isOrganiser(ride, me: app.backendUserId)

        // Ensure separation monitoring is never running during meetup.
        RallyCoordinator.shared.stop()

        lifecycle.beginMeetup(rideId: rideId)
        let participantIDs = ride.acceptedRiders.map(\.id)
        meetupManager.configure(rideId: rideId, meetup: meetup, participantIDs: participantIDs, preserveExisting: true)

        // Reuse the single location service (never creates duplicate CLLocationManager).
        location.beginRideTracking()
        location.onRideLocation = { [weak self] loc in self?.handle(loc) }

        // Reuse the single Realtime channel for meetup status & presence.
        live.allowedSenders = Set(participantIDs)
        live.onUnknownSender = { [weak self] _ in self?.refreshMembers() }
        live.onEvent = { [weak self] e in self?.receive(e) }
        live.onRiderAppeared = { [weak self] _ in self?.broadcastMyMeetupStatus() }

        if let me = await app.resolvedUserId() {
            // Statuses always travel on the channel; the live position only if the rider chose to share it.
            await openLiveLink(rideId: rideId, app: app, share: meetupManager.locationSharingEnabled)
            if meetupManager.statuses[me] == nil {
                meetupManager.setStatus(.approaching, for: me)
            }
            let sharing = meetupManager.locationSharingEnabled
            Task { try? await SupabaseManager.shared.upsertParticipantRideStatus(rideId: rideId, status: meetupManager.status(for: me), locationSharingEnabled: sharing) }
            if isOrganiser {
                Task { try? await SupabaseManager.shared.transitionRideLifecycle(rideId: rideId, phase: .meetup, meetup: meetup) }
            }
            // Load any durable participant statuses already persisted on the backend.
            await syncMeetupStatusesFromServer(rideId: rideId)
        }

        startMeetupDelayMonitor(ride: ride)
    }

    /// Explicit participant action: marks the signed-in rider as ready to start the official ride.
    /// Arrival alone never marks a rider ready.
    func markSelfReady() {
        guard let rideId, let me = app?.backendUserId else { return }
        guard meetupManager.markReady(riderId: me) else { return }
        broadcastMyMeetupStatus()
        let sharing = meetupManager.locationSharingEnabled
        Task { try? await SupabaseManager.shared.upsertParticipantRideStatus(rideId: rideId, status: .ready, locationSharingEnabled: sharing) }
    }

    /// Explicit participant action: manually marks the signed-in rider as arrived at the meeting point.
    func markSelfArrivedAtMeetup() {
        guard let rideId, let me = app?.backendUserId else { return }
        let current = meetupManager.status(for: me)
        guard current == .approaching || current == .unknown else { return }
        meetupManager.setStatus(.arrived, for: me)
        broadcastMyMeetupStatus(eventKind: .meetupArrived)
        let sharing = meetupManager.locationSharingEnabled
        Task { try? await SupabaseManager.shared.upsertParticipantRideStatus(rideId: rideId, status: .arrived, locationSharingEnabled: sharing) }
    }

    /// The rider's explicit choice to show (or stop showing) their live position before the ride starts.
    /// Turning it off stops position broadcasts at once; statuses keep flowing.
    func setMeetupLocationSharing(_ enabled: Bool) async {
        meetupManager.setLocationSharing(enabled)
        sharesLocation = enabled
        live.setLocationBroadcastEnabled(enabled)
        guard let app, let rideId, isMeetupActive, let me = app.backendUserId else { return }
        if enabled, !live.isSharing || sharingElsewhere { await openLiveLink(rideId: rideId, app: app, share: true) }
        let status = meetupManager.status(for: me)
        Task { try? await SupabaseManager.shared.upsertParticipantRideStatus(rideId: rideId, status: status, locationSharingEnabled: enabled) }
    }

    /// Explicit participant action: marks the signed-in rider as not attending.
    func markSelfNotAttending() {
        guard let rideId, let me = app?.backendUserId else { return }
        meetupManager.markNotAttending(riderId: me)
        meetupManager.setLocationSharing(false)
        live.setLocationBroadcastEnabled(false)
        broadcastMyMeetupStatus()
        Task { try? await SupabaseManager.shared.upsertParticipantRideStatus(rideId: rideId, status: .notAttending, locationSharingEnabled: false) }
        if isMeetupActive && phase == .idle {
            Task { await stopMeetupLocal() }
        }
    }

    /// Organiser/admin starts the official group ride without requiring every invited rider to arrive.
    @discardableResult
    func startOfficialRide(rideId: UUID, app: AppState) async -> Bool {
        guard let ride = app.rides.first(where: { $0.id == rideId }) else { return false }
        guard app.isRideAdmin(ride) || Self.isOrganiser(ride, me: app.backendUserId) else {
            endError = "Only the organiser can start the official group ride."
            return false
        }
        meetupDelayTask?.cancel(); meetupDelayTask = nil
        isMeetupActive = false
        lifecycle.ensureActive(rideId: rideId)
        Task { try? await SupabaseManager.shared.transitionRideLifecycle(rideId: rideId, phase: .active, meetup: ride.resolvedMeetupLocation) }
        await start(rideId: rideId, app: app)
        return true
    }

    func stopMeetupLocal() async {
        meetupDelayTask?.cancel(); meetupDelayTask = nil
        isMeetupActive = false
        if phase == .idle && !isReturnHomeTracking {
            location.endRideTracking()
            await live.stopSharing()
            rideId = nil
        }
    }

    private func startMeetupDelayMonitor(ride: Ride) {
        meetupDelayTask?.cancel()
        meetupDelayTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, !Task.isCancelled, self.isMeetupActive, self.phase == .idle else { return }
                await self.refreshSession()
                guard self.isMeetupActive, self.isOrganiser else { continue }
                let delayed = self.meetupManager.consumeDelayedRiderIDs(expectedDeparture: ride.departs)
                guard !delayed.isEmpty else { continue }
                let names = delayed.map { id in
                    ride.riders.first(where: { $0.id == id })?.name ?? "A rider"
                }
                let meetupName = self.meetupManager.meetup?.name ?? "the meeting point"
                await NotificationService.shared.post(
                    .meetupDelayed(names: names, meetupName: meetupName),
                    id: "meetup_delayed_\(ride.id.uuidString)"
                )
            }
        }
    }

    private func broadcastMyMeetupStatus(eventKind: RideWireEvent.Kind = .meetupStatus) {
        guard let app, let me = app.backendUserId, isMeetupActive || phase == .active else { return }
        let status = meetupManager.status(for: me)
        Task {
            await live.sendEvent(RideWireEvent(
                kind: eventKind,
                senderId: me,
                senderName: app.displayName,
                participantStatus: status
            ))
        }
    }

    private func syncMeetupStatusesFromServer(rideId: UUID) async {
        guard let rows = try? await SupabaseManager.shared.fetchParticipantRideStatuses(rideId: rideId) else { return }
        for row in rows {
            guard let st = ParticipantRideStatus(rawValue: row.status) else { continue }
            if st.isReturnStatus {
                returnManager.recordRemoteStatus(st, rideId: rideId, riderId: row.user_id)
            } else {
                meetupManager.setStatus(st, for: row.user_id)
            }
        }
    }

    // MARK: Phase B — Active Group Ride (Start)

    /// Starts (or resumes) the session for a ride. Safe to call again for the same ride.
    func start(rideId: UUID, app: AppState) async {
        if phase == .active, self.rideId == rideId { return }
        if phase == .active { await stopLocal() }
        guard let ride = app.rides.first(where: { $0.id == rideId }) else { return }

        meetupDelayTask?.cancel(); meetupDelayTask = nil
        isMeetupActive = false
        isReturnHomeTracking = false
        returnArrivalSuggested = false
        returnSuggestionNotified = false

        self.app = app
        self.rideId = rideId
        phase = .active
        liveSession = nil
        accessLost = nil
        sharingElsewhere = false
        sharingAnswer = SharingConsent.answer(for: rideId)
        sharesLocation = sharingAnswer == true
        PendingLeaves.cancel(rideId)          // coming back to a ride left earlier
        startedAt = startedAt ?? Date()
        lifecycle.ensureActive(rideId: rideId, at: startedAt!)
        isOrganiser = Self.isOrganiser(ride, me: app.backendUserId)
        // The phone's ride cache doesn't keep the organiser id, so ask the server who organises the ride
        // and whether it exists there at all. Only a ride the server doesn't know is "not shared".
        switch await Self.serverOrganiser(of: rideId) {
        case .found(let organiserId):
            sharesLive = true
            if let idx = app.rides.firstIndex(where: { $0.id == rideId }) { app.rides[idx].organiserId = organiserId }
            isOrganiser = organiserId == app.backendUserId
        case .notOnServer:
            sharesLive = false
        case .unknown:
            sharesLive = true   // offline: try to share; the live link reconnects when the network is back
        }
        destination = ride.plan.endCoord.map { CLLocation(latitude: $0.lat, longitude: $0.lon) }
        announcedArrival = false
        sharedStops = []
        riddenWith = [:]
        feed = []
        unseenCount = 0
        endError = nil

        // 1. GPS that survives locked phones and other screens.
        location.beginRideTracking()
        location.onRideLocation = { [weak self] loc in self?.handle(loc) }

        // 2. Recording (distance / time for stats).
        if !RideRecorder.shared.isRecording {
            let start = ride.plan.from.components(separatedBy: ",").first ?? ride.plan.from
            RideRecorder.shared.begin(rideId: ride.id, title: ride.title, startName: start,
                                      riderCount: ride.acceptedRiders.count, isHost: isOrganiser)
        }

        // 3. Pack monitoring — ONLY in `.active`.
        if lifecycle.isActiveRide {
            RallyCoordinator.shared.start(app: app, rideId: rideId)
        }

        // 4. Live link.
        live.setLocationBroadcastEnabled(sharesLocation)
        live.allowedSenders = Set(ride.acceptedRiders.map(\.id))
        live.onUnknownSender = { [weak self] _ in self?.refreshMembers() }
        live.onEvent = { [weak self] e in self?.receive(e) }
        live.onRiderAppeared = { [weak self] uid in
            if let name = RideLiveLocationManager.shared.otherRidersLocations[uid]?.name { self?.riddenWith[uid] = name }
            self?.resendMyStops()
        }
        if sharesLive, let me = await app.resolvedUserId() {
            // The organiser opening the ride starts it for everyone (retried by the watcher until it worked).
            await announceStartIfNeeded()
            await openLiveLink(rideId: rideId, app: app, share: sharesLocation)
            guard phase == .active, self.rideId == rideId else { return }
            meetupManager.setStatus(.riding, for: me)
            if live.session == nil, accessLost == nil {
                let sharing = sharesLocation
                Task { try? await SupabaseManager.shared.upsertParticipantRideStatus(rideId: rideId, status: .riding, locationSharingEnabled: sharing) }
            }
            if let loc = location.currentLocation {
                live.sendLocationUpdate(loc: loc, heading: location.currentHeading, userId: me, displayName: app.displayName)
            }
        }

        startWatcher()
        startHeartbeat()
        startNetworkMonitor()
        Task { await Self.loadSeparationTuning() }
    }

    /// Offers the last fix again every 4 s in case iOS delivers no new one (standing still);
    /// LiveLocationRules decides whether it is due and still true enough to send.
    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                guard let self, !Task.isCancelled, self.phase == .active,
                      let app = self.app, let me = app.backendUserId,
                      let loc = self.location.currentLocation,
                      Date().timeIntervalSince(loc.timestamp) < 120 else { continue }
                self.live.sendLocationUpdate(loc: loc, heading: self.location.currentHeading,
                                             userId: me, displayName: app.displayName)
            }
        }
    }

    // MARK: End

    /// Organiser: closes the ride on the server, tells everyone, then finishes locally.
    func endForEveryone() async {
        guard let app, let rideId, phase == .active else { return }
        guard isOrganiser else { endError = "Only the organiser can end the ride for everyone."; return }
        phase = .ending
        endError = nil
        do {
            try await GroupNavigationAPI.end(rideId: rideId)
        } catch {
            phase = .active
            endError = "Couldn't end the ride — check your connection and try again."
            return
        }
        // Stop pack monitoring immediately when the official group ride ends.
        RallyCoordinator.shared.stop()
        lifecycle.beginReturnHome()
        returnHomeRideId = rideId
        if let me = app.backendUserId {
            await live.sendEvent(RideWireEvent(kind: .rideEnded, senderId: me, senderName: app.displayName))
        }
        await app.completeRide(id: rideId, isGroupClosure: false)
    }

    /// Rider: stops their own ride (the group carries on).
    func leave() async {
        guard let app, let rideId, phase == .active else { return }
        phase = .ending
        RallyCoordinator.shared.stop()
        lifecycle.beginReturnHome()
        returnHomeRideId = rideId
        if let me = app.backendUserId {
            await live.sendEvent(RideWireEvent(kind: .riderLeft, senderId: me, senderName: app.displayName))
        }
        SharingConsent.forget(rideId)
        PendingLeaves.add(rideId)
        Task { await PendingLeaves.flush() }
        await app.completeRide(id: rideId, isGroupClosure: false)
    }

    /// Stops GPS, sharing and monitoring on this phone only. Called by AppState when a ride ends.
    func stopLocal() async {
        watcher?.cancel(); watcher = nil
        heartbeat?.cancel(); heartbeat = nil
        meetupDelayTask?.cancel(); meetupDelayTask = nil
        cardTask?.cancel(); cardTask = nil
        pathMonitor?.cancel(); pathMonitor = nil
        if let rideId { RideRoute.clear(rideId) }
        refreshTask?.cancel(); refreshTask = nil
        liveSession = nil; accessLost = nil; sharingElsewhere = false
        sharesLocation = false; sharingAnswer = nil; needsEnter = false; pendingSharing = nil
        RallyCoordinator.shared.stop()
        isMeetupActive = false
        if !isReturnHomeTracking {
            location.endRideTracking()
            await live.stopSharing()
            rideId = nil
        }
        phase = .idle
        startedAt = nil
        currentCard = nil
        sharedStops = []
        unseenCount = 0
        isOrganiser = false
    }

    // MARK: Phase C — Return Home (optional, independent, never activates RallyCoordinator)

    /// Prepares optional return-home tracking after the official ride ends.
    func prepareReturnHome(rideId: UUID) {
        returnHomeRideId = rideId
        if lifecycle.snapshot?.rideId == rideId, lifecycle.phase == .active {
            lifecycle.beginReturnHome()
        }
    }

    /// Starts optional return-home tracking for the signed-in rider only.
    /// Private destination coordinates stay on this device and are never broadcast or stored in shared tables.
    func startReturnHome(
        rideId: UUID,
        destinationName: String,
        coordinate: CLLocationCoordinate2D,
        kind: ReturnDestinationKind,
        locationSharingEnabled: Bool,
        app: AppState
    ) async {
        guard let me = await app.resolvedUserId() else { return }
        self.app = app
        self.returnHomeRideId = rideId
        self.rideId = rideId
        isReturnHomeTracking = true
        returnArrivalSuggested = false
        returnSuggestionNotified = false

        // Guarantee separation monitoring is stopped during return-home travel.
        RallyCoordinator.shared.stop()
        if lifecycle.snapshot?.rideId != rideId || lifecycle.phase == .active {
            lifecycle.ensureActive(rideId: rideId)
        }
        if lifecycle.phase == .active {
            lifecycle.beginReturnHome()
        }

        let journey = ReturnJourney(
            rideId: rideId,
            riderId: me,
            destinationName: destinationName,
            destinationLatitude: coordinate.latitude,
            destinationLongitude: coordinate.longitude,
            destinationKind: kind,
            locationSharingEnabled: locationSharingEnabled
        )
        returnManager.start(journey)
        returnManager.recordRemoteStatus(.returning, rideId: rideId, riderId: me)

        // Single location service, routing updates exclusively to HomeArrivalTracker / ReturnJourneyManager.
        location.beginRideTracking()
        location.onRideLocation = { [weak self] loc in self?.handle(loc) }

        // Reuse the single Realtime channel; suppress position broadcasts when sharing is disabled.
        live.onEvent = { [weak self] e in self?.receive(e) }
        sharesLocation = locationSharingEnabled
        live.setLocationBroadcastEnabled(locationSharingEnabled)
        if locationSharingEnabled {
            await openLiveLink(rideId: rideId, app: app, share: true)
            await live.sendEvent(RideWireEvent(
                kind: .returnHomeStarted,
                senderId: me,
                senderName: app.displayName,
                participantStatus: .returning
            ))
        }
        Task {
            try? await SupabaseManager.shared.upsertParticipantRideStatus(
                rideId: rideId,
                status: .returning,
                locationSharingEnabled: locationSharingEnabled
            )
        }
    }

    /// Toggles return-home location sharing immediately. Disabling stops position broadcasts at once.
    func setReturnLocationSharing(_ enabled: Bool) async {
        guard let app, let me = app.backendUserId, let rideId = returnHomeRideId else { return }
        returnManager.setLocationSharing(enabled, riderId: me)
        sharesLocation = enabled
        live.setLocationBroadcastEnabled(enabled)
        if enabled, !live.isSharing { await openLiveLink(rideId: rideId, app: app, share: true) }
        Task {
            try? await SupabaseManager.shared.upsertParticipantRideStatus(
                rideId: rideId,
                status: .returning,
                locationSharingEnabled: enabled
            )
        }
    }

    /// Explicit rider confirmation: "I've reached home". GPS proximity never calls this automatically.
    @discardableResult
    func confirmReachedHome() async -> ReturnJourney? {
        guard let me = app?.backendUserId ?? returnManager.journeys.keys.first else { return nil }
        guard let completedJourney = returnManager.confirmReachedHome(riderId: me) else { return nil }
        let targetRideId = completedJourney.rideId
        returnArrivalSuggested = false
        isReturnHomeTracking = false

        if live.isSharing, let app, let uid = app.backendUserId {
            await live.sendEvent(RideWireEvent(
                kind: .returnHomeReached,
                senderId: uid,
                senderName: app.displayName,
                participantStatus: .reachedHome
            ))
        }
        Task {
            try? await SupabaseManager.shared.upsertParticipantRideStatus(
                rideId: targetRideId,
                status: .reachedHome,
                locationSharingEnabled: false
            )
        }
        if phase == .idle {
            location.endRideTracking()
            await live.stopSharing()
            rideId = nil
        }
        // Completes this phone's lifecycle only. The ride stays in return-home on the server so
        // other riders can still finish their own journeys (the organiser's arrival ends nothing for them).
        lifecycle.complete()
        return completedJourney
    }

    /// Closes return-home tracking without waiting for anyone else. Cleans up all resources.
    func dismissReturnHome() async {
        let targetRideId = returnHomeRideId
        isReturnHomeTracking = false
        returnArrivalSuggested = false
        returnSuggestionNotified = false
        returnHomeRideId = nil
        if let targetRideId {
            returnManager.clear(rideId: targetRideId)
        }
        if phase == .idle {
            location.endRideTracking()
            await live.stopSharing()
            rideId = nil
        }
        lifecycle.complete()
    }

    /// Restores meetup / return-home state on app relaunch without triggering duplicate sessions.
    /// Restarts GPS and the live channel the way they were running before the app was closed.
    func restoreLifecycleStateIfNeeded(app: AppState) async {
        self.app = app
        if let me = app.backendUserId,
           let journey = returnManager.journey(for: me),
           !journey.isConfirmedReached {
            returnHomeRideId = journey.rideId
            rideId = journey.rideId
            isReturnHomeTracking = true
            returnArrivalSuggested = returnManager.arrivalSuggestions.contains(me)
            RallyCoordinator.shared.stop()
            location.beginRideTracking()
            location.onRideLocation = { [weak self] loc in self?.handle(loc) }
            live.onEvent = { [weak self] e in self?.receive(e) }
            sharesLocation = journey.locationSharingEnabled
            live.setLocationBroadcastEnabled(journey.locationSharingEnabled)
            if journey.locationSharingEnabled, !live.isSharing {
                await openLiveLink(rideId: journey.rideId, app: app, share: true)
            }
        } else if let snap = lifecycle.snapshot, snap.phase == .returnHome {
            returnHomeRideId = snap.rideId
            RallyCoordinator.shared.stop()
        } else if let snap = lifecycle.snapshot, snap.phase == .meetup {
            guard let ride = app.rides.first(where: { $0.id == snap.rideId }),
                  !app.isFinished(ride), ride.departs > Date().addingTimeInterval(-Self.meetupResumeWindow) else {
                // The ride is gone, finished or long past: nothing to resume.
                lifecycle.clear()
                meetupManager.reset()
                return
            }
            RallyCoordinator.shared.stop()
            // Same path as opening the Meetup sheet: GPS, channel, statuses and the delay monitor.
            await beginMeetup(rideId: snap.rideId, app: app)
        }
    }

    /// How long after departure an unfinished meetup is still resumed on relaunch.
    static let meetupResumeWindow: TimeInterval = 6 * 3600

    /// The ride's lifecycle phase as the server has it, or nil if it can't be read right now.
    static func serverPhase(rideId: UUID) async -> RideLifecyclePhase? {
        guard let remote = try? await SupabaseManager.shared.fetchRideLifecycle(rideId: rideId) else { return nil }
        return remote.snapshot.phase
    }

    /// Full cleanup for sign-out.
    func resetAllLifecycleState() async {
        await stopLocal()
        isReturnHomeTracking = false
        isMeetupActive = false
        returnHomeRideId = nil
        returnArrivalSuggested = false
        returnSuggestionNotified = false
        location.endRideTracking()
        await live.stopSharing()
        rideId = nil
        meetupManager.reset()
        returnManager.reset(keepSavedDestinations: false)
        lifecycle.clear()
        SharingConsent.forgetAll()
        PendingLeaves.clear()
    }

    // MARK: Live link and consent

    /// Everyone on the ride, this rider included.
    var groupSize: Int {
        liveSession?.riders.count ?? app?.rides.first { $0.id == rideId }?.acceptedRiders.count ?? 1
    }
    /// The map must ask before anything is shared: a group ride and no answer yet.
    var needsSharingAnswer: Bool {
        phase == .active && sharesLive && accessLost == nil && sharingAnswer == nil && groupSize > 1
    }

    /// The rider's choice for this ride, from the consent screen or the Riders sheet. Off takes effect on
    /// this phone at once; the server is told now, or as soon as there is a connection.
    func setLocationSharing(_ on: Bool) async {
        guard let app, let rideId, phase == .active, accessLost == nil else { return }
        SharingConsent.record(on, for: rideId)
        sharingAnswer = on
        sharesLocation = on
        if on, sharingElsewhere || needsEnter {
            await openLiveLink(rideId: rideId, app: app, share: true)
        } else {
            live.setLocationBroadcastEnabled(on)
            pendingSharing = on
            await syncSharing()
        }
        if on, let me = app.backendUserId, let loc = location.currentLocation {
            live.sendLocationUpdate(loc: loc, heading: location.currentHeading, userId: me, displayName: app.displayName)
        }
    }

    private func syncSharing() async {
        guard let want = pendingSharing, let rideId else { return }
        if live.session != nil {
            guard await GroupNavigationAPI.setSharing(rideId: rideId, share: want) else { return }   // stays pending
        } else {
            try? await SupabaseManager.shared.upsertParticipantRideStatus(rideId: rideId, status: .riding, locationSharingEnabled: want)
        }
        if pendingSharing == want { pendingSharing = nil }
    }

    /// Registers this phone for the ride and joins its live channel.
    private func openLiveLink(rideId: UUID, app: AppState, share: Bool) async {
        guard let me = await app.resolvedUserId() else { needsEnter = true; return }
        sharesLocation = share
        live.onHint = { [weak self] event in
            if event == "sos_changed" { Task { await SOSAlertStore.shared.refresh() } } else { self?.scheduleRefresh() }
        }
        let result = await GroupNavigationAPI.enter(rideId: rideId, share: share, publicKey: live.signer.publicKey)
        guard self.rideId == rideId else { return }
        switch result {
        case .session(let s):
            needsEnter = false; sharingElsewhere = false
            await live.startSharing(rideId: rideId, userId: me, displayName: app.displayName, isPrivate: true,
                                    broadcastLocation: sharesLocation, session: s)
            // Changed their mind while the request was under way.
            if sharesLocation != share { pendingSharing = sharesLocation; await syncSharing() }
            await apply(s)
        case .unsupported:
            needsEnter = false
            let isPrivate = await Self.privateChannelsEnabled()
            await live.startSharing(rideId: rideId, userId: me, displayName: app.displayName, isPrivate: isPrivate,
                                    broadcastLocation: sharesLocation)
        case .refused:
            needsEnter = false
            if case .session(let s) = await GroupNavigationAPI.session(rideId: rideId), self.rideId == rideId { await apply(s) }
        case .failed:
            needsEnter = true     // the watcher and the network monitor try again
        }
    }

    /// Asks the server again soon. Many hints become one request, and phones spread out so a change on a big
    /// ride doesn't make every phone ask in the same instant.
    private func scheduleRefresh() {
        guard refreshTask == nil else { return }
        let wait = max(Double.random(in: 0.3...2.0), 3 - Date().timeIntervalSince(lastRefresh))
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, !Task.isCancelled else { return }
            self.refreshTask = nil
            await self.refreshSession()
        }
    }

    func refreshSession() async {
        guard let app, let rideId, phase == .active || isMeetupActive || isReturnHomeTracking, accessLost == nil else { return }
        lastRefresh = Date()
        if needsEnter { await openLiveLink(rideId: rideId, app: app, share: sharesLocation); return }
        await syncSharing()
        switch await GroupNavigationAPI.session(rideId: rideId) {
        case .session(let s): if self.rideId == rideId { await apply(s) }
        case .unsupported: await checkServerCompletion()
        case .refused, .failed: break      // no answer: change nothing
        }
    }

    /// The one place where the server's answer changes this ride (not private so tests can feed it answers).
    func apply(_ s: LiveSession) async {
        guard let rideId, accessLost == nil else { return }
        guard s.isMember else { await loseAccess(s.membership == "gone" ? .cancelled : .removed); return }
        liveSession = s
        live.adopt(s)
        if let organiser = s.organiserId {
            isOrganiser = organiser == app?.backendUserId
            if let i = app?.rides.firstIndex(where: { $0.id == rideId }), app?.rides[i].organiserId != organiser {
                app?.rides[i].organiserId = organiser
            }
        }
        if s.isCompleted, phase == .active { await finishBecauseCompleted(announcedBy: nil); return }
        if isMeetupActive, phase == .idle, s.started {
            // The organiser started while this rider was on the meetup screen: hand over to the ride.
            lifecycle.adoptServerPhase(.active, rideId: rideId)
            await stopMeetupLocal()
            await app?.ridesChangedOnServer()
            return
        }
        guard let mine = s.riders.first(where: { $0.userId == app?.backendUserId }) else { return }
        if let key = mine.key {
            let elsewhere = key != live.signer.publicKey
            if elsewhere, !sharingElsewhere {
                live.setLocationBroadcastEnabled(false)
                push(RideFeedItem(symbol: "iphone.gen3.slash", hue: Hue.honey, title: "Riding from another phone",
                                  detail: "This phone stopped sharing your location.", tone: .warning), level: .important, notify: nil)
            }
            sharingElsewhere = elsewhere
        } else if phase == .active {
            needsEnter = true            // back on the ride after being removed: register again
            scheduleRefresh()
        }
        if !sharingElsewhere, mine.sharing != sharesLocation, pendingSharing == nil { pendingSharing = sharesLocation; await syncSharing() }
    }

    /// Removed, or the ride was cancelled. Sharing and group features stop now; directions stay on, because
    /// pulling the map away from someone who is riding would be worse.
    private func loseAccess(_ why: AccessLost) async {
        accessLost = why
        sharesLocation = false; sharesLive = false; pendingSharing = nil; needsEnter = false
        liveSession = nil
        if let rideId { SharingConsent.forget(rideId) }
        RallyCoordinator.shared.stop()
        await live.accessEnded()
        if phase == .active {
            push(RideFeedItem(symbol: "person.crop.circle.badge.xmark", hue: Hue.honey,
                              title: why == .cancelled ? "This ride was cancelled" : "You're no longer on this ride",
                              detail: "Nobody can see your location. Directions stay on.", tone: .warning),
                 level: .important, notify: .trackingProblem(message: "You're no longer sharing your location with this ride."))
        } else if isMeetupActive {
            await stopMeetupLocal()
        }
        await app?.ridesChangedOnServer()
    }

    /// Organiser: starts the ride on the server for everyone, once. Offline starts are retried.
    private func announceStartIfNeeded() async {
        guard isOrganiser, sharesLive, let rideId, !StorageService.shared.wasRideStartAnnounced(id: rideId) else { return }
        do {
            try await GroupNavigationAPI.start(rideId: rideId)
            StorageService.shared.markRideStartAnnounced(id: rideId)
        } catch {
            if GroupNavigationAPI.isRefusal(error) { StorageService.shared.markRideStartAnnounced(id: rideId) }
        }
    }

    // MARK: Location

    private func handle(_ loc: CLLocation) {
        guard let app, let me = app.backendUserId else { return }

        // Phase C: Return Home — GPS proximity only suggests arrival; never declares rider safe.
        if isReturnHomeTracking, let journey = returnManager.journey(for: me), !journey.isConfirmedReached {
            if journey.locationSharingEnabled {
                live.sendLocationUpdate(loc: loc, heading: location.currentHeading, userId: me, displayName: app.displayName)
            }
            let near = returnManager.updateLocation(riderId: me, location: loc)
            returnArrivalSuggested = near
            if near, !returnSuggestionNotified {
                returnSuggestionNotified = true
                Task {
                    await NotificationService.shared.post(
                        .returnHomeSuggestion(destinationName: journey.destinationName),
                        id: "return_home_suggestion_\(journey.rideId.uuidString)"
                    )
                }
            }
            return
        }

        // Phase A: Meetup — GPS accuracy + dwell period marks `.arrived` (never `.ready`).
        if isMeetupActive, phase == .idle {
            if meetupManager.locationSharingEnabled {
                live.sendLocationUpdate(loc: loc, heading: location.currentHeading, userId: me, displayName: app.displayName)
            }
            if meetupManager.updateLocation(riderId: me, location: loc, now: Date()) {
                broadcastMyMeetupStatus(eventKind: .meetupArrived)
                if let rideId {
                    let sharing = meetupManager.locationSharingEnabled
                    Task { try? await SupabaseManager.shared.upsertParticipantRideStatus(rideId: rideId, status: .arrived, locationSharingEnabled: sharing) }
                }
            }
            return
        }

        // Phase B: Active group ride
        guard phase == .active else { return }
        live.sendLocationUpdate(loc: loc, heading: location.currentHeading, userId: me, displayName: app.displayName)
        if !announcedArrival, let destination, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 80,
           loc.distance(from: destination) < 60 {
            announcedArrival = true
            Task { await live.sendEvent(RideWireEvent(kind: .riderArrived, senderId: me, senderName: app.displayName)) }
            push(RideFeedItem(symbol: "flag.checkered", hue: Hue.sage, title: "You've arrived",
                              detail: sharesLocation ? "The group can see you made it." : "", tone: .good), level: .important, notify: nil)
        }
    }

    /// Who rode (this rider first) and the stops — saved with the ride log when the ride ends.
    func rideRecord(me: UUID?, myName: String) -> (participants: [RideParticipant], stops: [RideStop]) {
        var people: [RideParticipant] = []
        if let me { people.append(RideParticipant(id: me, name: myName)) }
        people += riddenWith.filter { $0.key != me }.map { RideParticipant(id: $0.key, name: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let stops = sharedStops.sorted { $0.addedAt < $1.addedAt }
            .map { RideStop(name: $0.name, kind: $0.kind, lat: $0.lat, lon: $0.lon, addedByName: $0.addedByName) }
        return (people, stops)
    }

    // MARK: Stops

    func addStop(_ place: StopPlace, kind: StopKind) {
        guard let app, let me = app.backendUserId else { return }
        let stop = SharedStop(name: place.name, address: place.address, lat: place.coordinate.latitude,
                              lon: place.coordinate.longitude, kind: kind.rawValue, addedBy: me, addedByName: app.displayName)
        sharedStops.removeAll { $0.addedBy == me }   // one stop per rider at a time
        sharedStops.append(stop)
        Task { await live.sendEvent(RideWireEvent(kind: .stopAdded, senderId: me, senderName: app.displayName, stop: stop)) }
    }

    func removeStop(_ id: UUID) {
        guard let app, let me = app.backendUserId, let stop = sharedStops.first(where: { $0.id == id }) else { return }
        sharedStops.removeAll { $0.id == id }
        guard stop.addedBy == me else { return }
        Task { await live.sendEvent(RideWireEvent(kind: .stopRemoved, senderId: me, senderName: app.displayName, stop: stop)) }
    }

    private func resendMyStops() {
        guard let app, let me = app.backendUserId else { return }
        let mine = sharedStops.filter { $0.addedBy == me }
        guard !mine.isEmpty else { return }
        Task { await live.sendEvent(RideWireEvent(kind: .stopsSync, senderId: me, senderName: app.displayName, stops: mine)) }
    }

    // MARK: Events from others

    private func receive(_ e: RideWireEvent) {
        // Lifecycle status events are processed during meetup / active / return-home.
        switch e.kind {
        case .meetupArrived:
            meetupManager.setStatus(.arrived, for: e.senderId, at: Date(timeIntervalSince1970: e.at))
            if isOrganiser, meetupManager.consumeArrivalNotification(for: e.senderId) {
                let meetupName = meetupManager.meetup?.name ?? "the meeting point"
                Task {
                    await NotificationService.shared.post(
                        .meetupArrived(name: e.senderName, meetupName: meetupName),
                        id: "meetup_arrived_\(e.senderId.uuidString)"
                    )
                }
            }
            return
        case .meetupStatus:
            if let st = e.participantStatus {
                meetupManager.setStatus(st, for: e.senderId, at: Date(timeIntervalSince1970: e.at))
                if st == .arrived, isOrganiser, meetupManager.consumeArrivalNotification(for: e.senderId) {
                    let meetupName = meetupManager.meetup?.name ?? "the meeting point"
                    Task {
                        await NotificationService.shared.post(
                            .meetupArrived(name: e.senderName, meetupName: meetupName),
                            id: "meetup_arrived_\(e.senderId.uuidString)"
                        )
                    }
                }
            }
            return
        case .returnHomeStarted:
            if let targetRideId = returnHomeRideId ?? rideId {
                returnManager.recordRemoteStatus(.returning, rideId: targetRideId, riderId: e.senderId, at: Date(timeIntervalSince1970: e.at))
            }
            return
        case .returnHomeStatus:
            if let st = e.participantStatus, let targetRideId = returnHomeRideId ?? rideId {
                returnManager.recordRemoteStatus(st, rideId: targetRideId, riderId: e.senderId, at: Date(timeIntervalSince1970: e.at))
            }
            return
        case .returnHomeReached:
            if let targetRideId = returnHomeRideId ?? rideId {
                // The push from the server (ride_reached_home) is the notification; posting a local one
                // too would show it twice to riders still on the channel.
                returnManager.recordRemoteStatus(.reachedHome, rideId: targetRideId, riderId: e.senderId, at: Date(timeIntervalSince1970: e.at))
            }
            return
        case .unknown:
            return
        default:
            break
        }

        guard phase == .active else { return }
        switch e.kind {
        case .stopAdded:
            guard let stop = e.stop else { return }
            sharedStops.removeAll { $0.addedBy == e.senderId }
            sharedStops.append(stop)
            push(RideFeedItem(symbol: stop.stopKind.symbol, hue: Self.hue(for: stop.stopKind),
                              title: "\(e.senderName) added a \(stop.kind.lowercased()) stop",
                              detail: stop.name, action: .showStop(stop.id)), level: .important,
                 notify: .stopAdded(by: e.senderName, stop: stop.name, kind: stop.kind))
        case .stopRemoved:
            if let id = e.stop?.id { sharedStops.removeAll { $0.id == id } }
        case .stopsSync:
            for stop in e.stops ?? [] where !sharedStops.contains(where: { $0.id == stop.id }) {
                sharedStops.removeAll { $0.addedBy == stop.addedBy }
                sharedStops.append(stop)
            }
        case .riderArrived:
            push(RideFeedItem(symbol: "flag.checkered", hue: Hue.sage, title: "\(e.senderName) has arrived",
                              detail: "They reached the destination.", tone: .good, action: .showRider(e.senderId)),
                 level: .info, notify: nil)
        case .riderLeft:
            push(RideFeedItem(symbol: "figure.walk.departure", hue: CV.dim, title: "\(e.senderName) left the ride",
                              detail: "They stopped sharing their location."), level: .info, notify: nil)
        case .rideEnded:
            // Only the organiser's word ends the ride; confirm with the server before stopping.
            Task { await confirmServerCompletion(announcedBy: e.senderName) }
        case .meetupStatus, .meetupArrived, .returnHomeStarted, .returnHomeStatus, .returnHomeReached, .sharingStopped, .unknown:
            break
        }
    }

    private func refreshMembers() {
        if live.session != nil { scheduleRefresh(); return }
        guard let rideId, Date().timeIntervalSince(membersRefreshAt) > 20 else { return }
        membersRefreshAt = Date()
        Task {
            guard let rows = try? await SupabaseManager.shared.fetchRideMembers(rideId: rideId) else { return }
            live.allowedSenders = Set(rows.filter { ($0.status ?? "accepted") == "accepted" }.map(\.user_id))
        }
    }

    // MARK: Feed / cards

    /// Every ride event goes through here and is told in exactly one way (RideAlertPrefs.delivery).
    private func push(_ item: RideFeedItem, level: RideAlertPrefs.Level, notify kind: ConvoyNotificationKind?) {
        feed.insert(item, at: 0)
        if feed.count > 30 { feed.removeLast(feed.count - 30) }
        if !isNavVisible { unseenCount += 1 }
        let mapVisible = isNavVisible && UIApplication.shared.applicationState == .active
        switch RideAlertPrefs.current.delivery(level, mapVisible: mapVisible) {
        case .feedOnly: break
        case .notification:
            if let kind { Task { await NotificationService.shared.post(kind, id: "\(kind.kind)_\(item.id.uuidString)") } }
        case .card(let haptic):
            if haptic { UINotificationFeedbackGenerator().notificationOccurred(item.tone == .warning ? .warning : .success) }
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { currentCard = item }
            cardTask?.cancel()
            cardTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(7))
                guard !Task.isCancelled, self?.currentCard?.id == item.id else { return }
                withAnimation(.easeOut(duration: 0.25)) { self?.currentCard = nil }
            }
        }
    }

    /// Something the rider asked for didn't work.
    func warn(_ title: String, _ detail: String) {
        push(RideFeedItem(symbol: "exclamationmark.triangle", hue: Hue.honey, title: title, detail: detail, tone: .warning), level: .important, notify: nil)
    }

    /// Small group news (level 1).
    func note(symbol: String, hue: Color, title: String, detail: String = "") {
        push(RideFeedItem(symbol: symbol, hue: hue, title: title, detail: detail, tone: .good, action: .openRiders), level: .info, notify: nil)
    }

    func dismissCard() {
        cardTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { currentCard = nil }
    }

    func markFeedSeen() { unseenCount = 0 }

    // MARK: Tracking status (shown honestly to the rider)

    enum TrackingStatus: Hashable {
        case live, searching, weakSignal, paused, denied, approximate, noNetwork, reconnecting
        /// GPS is fine but this ride isn't shared (it only exists on this phone).
        case gpsOnly
        /// The server refused this account on the ride's live channel.
        case notAllowed
        /// The rider chose not to share (or hasn't answered yet).
        case notSharing
        /// The same account is riding from another phone.
        case otherPhone

        var label: String {
            switch self {
            case .live: return "Sharing live"
            case .searching: return "Finding GPS…"
            case .weakSignal: return "Weak GPS"
            case .paused: return "Location paused by iOS"
            case .denied: return "Location is off"
            case .approximate: return "Precise location off"
            case .noNetwork: return "No internet — not sharing"
            case .reconnecting: return "Reconnecting…"
            case .notAllowed: return "Not sharing — not on this ride"
            case .gpsOnly: return "GPS active · not shared"
            case .notSharing: return "You're not sharing"
            case .otherPhone: return "Shared from another phone"
            }
        }
        var hue: Color {
            switch self {
            case .live, .gpsOnly: return Hue.sage
            case .notSharing: return CV.muted
            case .searching, .weakSignal, .reconnecting, .otherPhone: return Hue.honey
            case .paused, .denied, .approximate, .noNetwork, .notAllowed: return CV.danger
            }
        }
        var symbol: String {
            switch self {
            case .live: return "dot.radiowaves.left.and.right"
            case .searching: return "location.magnifyingglass"
            case .weakSignal: return "location.slash"
            case .paused: return "pause.circle.fill"
            case .denied: return "location.slash.fill"
            case .approximate: return "scope"
            case .noNetwork: return "wifi.slash"
            case .reconnecting: return "arrow.triangle.2.circlepath"
            case .notAllowed: return "lock.slash.fill"
            case .gpsOnly: return "location.fill"
            case .notSharing: return "eye.slash.fill"
            case .otherPhone: return "iphone.gen3"
            }
        }
        var isProblem: Bool { ![.live, .gpsOnly, .notSharing].contains(self) }
    }

    var trackingStatus: TrackingStatus {
        switch location.locationQuality {
        case .denied, .notDetermined: return .denied
        case .reduced: return .approximate
        default: break
        }
        if accessLost != nil { return .notAllowed }
        if !sharesLive || groupSize <= 1 { return location.hasLiveFix ? .gpsOnly : .searching }
        if sharingElsewhere { return .otherPhone }
        if !sharesLocation { return .notSharing }
        if location.isPausedBySystem { return .paused }
        if !networkAvailable { return .noNetwork }
        // iOS may send few fixes while standing still: only call GPS lost after 30 s without one.
        guard let fix = location.currentLocation, fix.horizontalAccuracy >= 0,
              Date().timeIntervalSince(fix.timestamp) < 30 else { return .searching }
        if fix.horizontalAccuracy > LocationService.inaccurateThreshold { return .weakSignal }
        switch live.connection {
        case .live: return .live
        case .idle, .connecting, .reconnecting: return .reconnecting
        case .offline: return .noNetwork
        case .denied: return .notAllowed
        }
    }

    // MARK: Watchers

    /// Every 30 s: checks the ride wasn't completed while we were offline, and warns (rarely) when
    /// location can't be shared.
    private func startWatcher() {
        watcher?.cancel()
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard let self, !Task.isCancelled, self.phase == .active else { return }
                await self.announceStartIfNeeded()
                await self.refreshSession()
                await SOSAlertStore.shared.refresh(ifOlderThan: 55)
                self.warnIfNotSharing()
            }
        }
    }

    private func warnIfNotSharing() {
        guard sharesLocation else { return }
        let status = trackingStatus
        guard [.denied, .paused, .approximate, .notAllowed].contains(status),
              Date().timeIntervalSince(lastTrackingWarning) > 600 else { return }
        lastTrackingWarning = Date()
        Task { await NotificationService.shared.post(.trackingProblem(message: "\(status.label). Your crew can't see where you are."),
                                                     id: "ride_tracking_problem") }
    }

    /// Called when the app comes back to the foreground or the network returns.
    func resync() async {
        await PendingLeaves.flush()
        if phase == .active {
            await refreshSession()
            guard phase == .active else { return }
            await live.resync()
            if let app, let me = app.backendUserId, let loc = location.currentLocation {
                live.sendLocationUpdate(loc: loc, heading: location.currentHeading, userId: me, displayName: app.displayName)
            }
        } else if isMeetupActive, let rideId {
            await refreshSession()
            await live.resync()
            await syncMeetupStatusesFromServer(rideId: rideId)
        } else if isReturnHomeTracking, let me = app?.backendUserId,
                  let journey = returnManager.journey(for: me), journey.locationSharingEnabled {
            await live.resync()
        }
    }

    private func checkServerCompletion() async {
        guard let rideId, phase == .active else { return }
        if await Self.isCompletedOnServer(rideId) { await finishBecauseCompleted(announcedBy: nil) }
    }

    private func confirmServerCompletion(announcedBy name: String) async {
        guard let rideId else { return }
        // The broadcast arrives right after the server update; allow a moment for replication.
        for _ in 0..<3 {
            if await Self.isCompletedOnServer(rideId) { await finishBecauseCompleted(announcedBy: name); return }
            try? await Task.sleep(for: .seconds(2))
        }
    }

    private func finishBecauseCompleted(announcedBy name: String?) async {
        guard phase == .active, let app, let rideId else { return }
        let title = app.rides.first { $0.id == rideId }?.title ?? "The ride"
        phase = .ending
        RallyCoordinator.shared.stop()
        lifecycle.beginReturnHome()
        returnHomeRideId = rideId
        await NotificationService.shared.post(.rideEnded(by: name ?? "The organiser", title: title), id: "ride_session_ended")
        await app.completeRide(id: rideId, isGroupClosure: false)
    }

    private func startNetworkMonitor() {
        pathMonitor?.cancel()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let ok = path.status == .satisfied
            Task { @MainActor in
                guard let self else { return }
                let wasOffline = !self.networkAvailable
                self.networkAvailable = ok
                if ok && wasOffline { await self.resync() }
            }
        }
        monitor.start(queue: DispatchQueue(label: "convoy.ride.network"))
        pathMonitor = monitor
    }

    // MARK: Helpers

    /// Organiser is decided by account id only (a ride created on this phone and not yet synced has
    /// no organiser id and organiser "you").
    static func isOrganiser(_ ride: Ride, me: UUID?) -> Bool {
        if let oid = ride.organiserId { return oid == me }
        return ride.organiser == "you"
    }

    static func hue(for kind: StopKind) -> Color {
        switch kind {
        case .fuel: return Hue.ember
        case .food: return Hue.honey
        case .rest: return Hue.sky
        case .viewpoint: return Hue.sage
        case .mechanic: return Hue.periwinkle
        }
    }

    private static func loadSeparationTuning() async {
        nonisolated struct Row: Decodable, Sendable { let value: [String: Double] }
        if let rows: [Row] = try? await SupabaseManager.shared.client.from("app_config")
            .select("value").eq("key", value: "separation").limit(1).execute().value {
            RallyCoordinator.remoteTuning = rows.first?.value ?? [:]
        }
    }

    enum ServerOrganiser { case found(UUID), notOnServer, unknown }

    static func serverOrganiser(of rideId: UUID) async -> ServerOrganiser {
        struct Row: Decodable { let organiser_id: UUID? }
        // Without a restored sign-in the ride row is hidden by RLS — that is "unknown", not "local only".
        guard (try? await SupabaseManager.shared.client.auth.session) != nil else { return .unknown }
        do {
            let rows: [Row] = try await SupabaseManager.shared.client.from("rides")
                .select("organiser_id").eq("id", value: rideId).limit(1).execute().value
            guard let row = rows.first else { return .notOnServer }
            return row.organiser_id.map { .found($0) } ?? .unknown
        } catch {
            return .unknown
        }
    }

    private static func isCompletedOnServer(_ rideId: UUID) async -> Bool {
        struct Row: Decodable { let is_completed: Bool? }
        let rows: [Row]? = try? await SupabaseManager.shared.client.from("rides")
            .select("is_completed").eq("id", value: rideId).limit(1).execute().value
        return rows?.first?.is_completed == true
    }

    /// Remote switch (no app release): `app_config.live_location = {"private": true}` once the
    /// Realtime authorization migration is deployed. Cached for offline starts.
    private static func privateChannelsEnabled() async -> Bool {
        struct Value: Decodable { let `private`: Bool? }
        struct Row: Decodable { let value: Value }
        let key = "live_location.private"
        if let rows: [Row] = try? await SupabaseManager.shared.client.from("app_config")
            .select("value").eq("key", value: "live_location").limit(1).execute().value {
            let on = rows.first?.value.private ?? false
            UserDefaults.standard.set(on, forKey: key)
            return on
        }
        return UserDefaults.standard.bool(forKey: key)
    }
}

/// Rides this rider left while the phone may have been offline: the server is told as soon as it answers.
/// (Their location stopped going out the moment they left; this only updates what the others see.)
nonisolated enum PendingLeaves {
    private static let key = "ride.pendingLeaves"
    static var all: [UUID] { (UserDefaults.standard.stringArray(forKey: key) ?? []).compactMap(UUID.init(uuidString:)) }
    static func add(_ id: UUID) { save(all.filter { $0 != id } + [id]) }
    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
    private static func save(_ ids: [UUID]) { UserDefaults.standard.set(ids.suffix(20).map(\.uuidString), forKey: key) }
    static func cancel(_ id: UUID) { save(all.filter { $0 != id }) }
    static func flush() async {
        for id in all where await GroupNavigationAPI.leaveNavigation(rideId: id) { cancel(id) }
    }
}
