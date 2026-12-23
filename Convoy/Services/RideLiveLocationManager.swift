// RideLiveLocationManager.swift — the live link between the phones on one ride.
//
// One Supabase Realtime channel per ride. With the group-navigation backend it is the private channel
// `ride_live_<ride>_<session number>`: the server gives this phone the name, and changes the number when a rider
// is removed or leaves, so they can't keep listening. Older servers use `ride_location_<ride>`.
//   • "location"   broadcast — a position (LiveLocationRules decides when: ~2 s moving, 9 s standing still).
//   • "ride_event" broadcast — stops added/removed, rider arrived/left, ride ended.
//   • "session_changed" / "sos_changed" — sent by the database: "ask the server again". Only ever a hint.
//
// Every location and event is signed (LiveMessageSigning) and checked against the key the server lists for
// that rider, so one member can't pose as another. A position carries how old its GPS fix was when sent, so
// an old spot is never shown as live. Positions are never written to a table.
//
// This type only moves data. The ride lifecycle (when to start/stop) belongs to ActiveRideSession.
import Foundation
import CoreLocation
import MapKit
import Supabase

nonisolated public struct RiderLiveLocation: Identifiable, Codable, Sendable, Hashable {
    public var id: UUID { userId }
    public let userId: UUID
    public let name: String
    public let latitude: Double
    public let longitude: Double
    /// Compass heading of the phone (kept for older app versions; not used for pack maths).
    public let heading: Double
    public let speedKmh: Int
    /// Sender's clock when the fix was sent (seconds since 1970).
    public let timestamp: TimeInterval
    /// GPS course over ground in degrees — the direction of travel. nil when unknown/standing still.
    public var course: Double? = nil
    /// Horizontal accuracy of the fix in metres. nil from older app versions.
    public var accuracy: Double? = nil
    /// How old the GPS fix was when it was sent, in seconds (same clock, so no skew). nil from older versions.
    public var fixAge: Double? = nil

    public var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    public init(userId: UUID, name: String, latitude: Double, longitude: Double, heading: Double, speedKmh: Int,
                timestamp: TimeInterval, course: Double? = nil, accuracy: Double? = nil, fixAge: Double? = nil) {
        self.userId = userId
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.heading = heading
        self.speedKmh = speedKmh
        self.timestamp = timestamp
        self.course = course
        self.accuracy = accuracy
        self.fixAge = fixAge
    }
}

/// How current a rider's position is, judged by when *this* phone last heard from them.
nonisolated enum LiveFreshness: Hashable, Sendable {
    case live, delayed, offline

    /// Phones send at least every 9 s (standing still), so 20 s without news means a real gap.
    static let liveWindow: TimeInterval = 20
    static let offlineAfter: TimeInterval = 45

    static func of(age: TimeInterval) -> LiveFreshness {
        age < liveWindow ? .live : age < offlineAfter ? .delayed : .offline
    }
}

/// Identity tracked in Presence (no position — positions travel as broadcasts).
private struct PresenceIdentity: Codable, Sendable {
    let userId: UUID
    let name: String
}

@MainActor @Observable
final class RideLiveLocationManager {
    static let shared = RideLiveLocationManager()

    enum Connection: Hashable {
        case idle, connecting, live, reconnecting, offline
        /// The server refused this account on the ride's private channel (not an accepted member, or
        /// the private-channel policies aren't deployed). Not retried in a loop.
        case denied
    }

    /// Latest position from every other rider (including stale ones — see `freshness(of:)`).
    private(set) var otherRidersLocations: [UUID: RiderLiveLocation] = [:]
    /// When each rider's shown position was last true (arrival time minus the age of the GPS fix).
    private(set) var lastHeard: [UUID: Date] = [:]
    private(set) var connection: Connection = .idle
    private(set) var currentRideId: UUID?
    private(set) var isSharing = false
    /// Ticks every few seconds while sharing so freshness labels update without new messages.
    private(set) var clock = Date()

    /// Riders allowed to send on this ride (accepted members). Empty = not known yet → accept.
    @ObservationIgnored var allowedSenders: Set<UUID> = []
    /// A sender that isn't in `allowedSenders` — the session refreshes the member list.
    @ObservationIgnored var onUnknownSender: ((UUID) -> Void)?
    /// Ride events from other riders.
    @ObservationIgnored var onEvent: ((RideWireEvent) -> Void)?
    /// First position from a rider in this session (used to re-send shared stops to late joiners).
    @ObservationIgnored var onRiderAppeared: ((UUID) -> Void)?

    /// The database says something about the ride changed ("session_changed", "sos_changed").
    @ObservationIgnored var onHint: ((String) -> Void)?

    /// This launch's signing key. Its public half is registered when entering navigation.
    @ObservationIgnored let signer = LiveSigner()
    /// The server's current channel and rider keys. nil on servers without group navigation.
    @ObservationIgnored private(set) var session: LiveSession?
    @ObservationIgnored private var keys: [UUID: String] = [:]
    @ObservationIgnored private var joinedTopic: String?
    /// Smallest (arrival − sent) per rider: the clock difference. Anything above it is a real delay.
    @ObservationIgnored private var clockOffset: [UUID: TimeInterval] = [:]
    @ObservationIgnored private var lastGoodFix: CLLocation?
    @ObservationIgnored private var jumps = 0

    @ObservationIgnored private var channel: RealtimeChannelV2?
    @ObservationIgnored private var tasks: [Task<Void, Never>] = []
    @ObservationIgnored private var userId: UUID?
    @ObservationIgnored private var displayName = ""
    @ObservationIgnored private var isPrivate = false
    /// When false (e.g. rider opted out of sharing during return-home), position broadcasts are suppressed
    /// while durable status events on the same ride channel can still be received/sent.
    private(set) var isLocationBroadcastAllowed = true
    @ObservationIgnored private var lastSent: (loc: CLLocation, at: Date)?
    @ObservationIgnored private var reconnectAttempt = 0
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    /// Counts connection attempts, so one that was overtaken (or stopped) while waiting gives up.
    @ObservationIgnored private var connectGeneration = 0
    /// Joined at least once for this ride: any later join means messages may have been missed in between.
    @ObservationIgnored private var hasJoined = false
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    /// Ride events waiting for the server to confirm them (re-sent after a reconnect).
    @ObservationIgnored private var outbox: [RideWireEvent] = []
    /// Ride events already handled (a re-sent event is shown once).
    @ObservationIgnored private var seenEvents: Set<UUID> = []
    @ObservationIgnored private var systemSubscription: RealtimeSubscription?
    /// Set when the server reported an authorization error on the current join.
    @ObservationIgnored private var serverRefusedJoin = false

    #if DEBUG
    /// Tests make their own; the app always uses `shared` (one channel per ride).
    init() {}
    #else
    private init() {}
    #endif

    // MARK: Riders (for the UI)

    /// Every other rider heard from in this session, sorted by name.
    var otherRiders: [RiderLiveLocation] {
        otherRidersLocations.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Riders to draw on the map: anyone not offline.
    var visibleRiders: [RiderLiveLocation] {
        otherRiders.filter { freshness(of: $0.userId) != .offline }
    }

    func freshness(of id: UUID) -> LiveFreshness {
        guard let t = lastHeard[id] else { return .offline }
        return LiveFreshness.of(age: clock.timeIntervalSince(t))
    }

    func secondsSinceHeard(_ id: UUID) -> TimeInterval? {
        lastHeard[id].map { clock.timeIntervalSince($0) }
    }

    // MARK: Lifecycle

    func startSharing(rideId: UUID, userId: UUID, displayName: String, isPrivate: Bool = false, broadcastLocation: Bool = true,
                      session: LiveSession? = nil) async {
        self.isLocationBroadcastAllowed = broadcastLocation
        if currentRideId == rideId, let session { adopt(session) }
        if currentRideId == rideId, isSharing, channel != nil { return }
        if currentRideId != nil { await stopSharing() }
        currentRideId = rideId
        self.userId = userId
        self.displayName = displayName
        self.isPrivate = isPrivate || session != nil
        self.isLocationBroadcastAllowed = broadcastLocation
        isSharing = true
        if let session { adopt(session) }
        reconnectAttempt = 0
        startClock()
        await connect()
    }

    /// Takes the server's latest word on this ride: who may send, with which key, on which channel.
    func adopt(_ s: LiveSession) {
        guard s.isMember else { return }
        session = s
        keys = s.riders.reduce(into: [:]) { $0[$1.userId] = $1.key }
        allowedSenders = Set(s.riders.map(\.userId))
        // Gone from the ride, or no longer sharing: off the map now.
        let sharing = Set(s.riders.filter(\.sharing).map(\.userId))
        for id in otherRidersLocations.keys where !sharing.contains(id) { forgetPosition(of: id) }
        if isSharing, let joinedTopic, joinedTopic != s.topic {
            reconnectAttempt = 0
            reconnectTask?.cancel(); reconnectTask = nil
            Task { await reconnect(immediately: true) }
        }
    }

    /// This account lost access: leave the channel, forget everyone's position, stop trying.
    func accessEnded() async {
        reconnectTask?.cancel(); reconnectTask = nil
        tasks.forEach { $0.cancel() }; tasks = []
        systemSubscription = nil
        connectGeneration += 1
        let ending = channel
        channel = nil
        if let ending { await SupabaseManager.shared.client.removeChannel(ending) }
        joinedTopic = nil; session = nil; keys = [:]
        allowedSenders = []; outbox = []
        otherRidersLocations.removeAll(); lastHeard.removeAll()
        isLocationBroadcastAllowed = false
        connection = .denied
    }

    /// Toggles position broadcasting on the existing channel without creating duplicate subscriptions.
    func setLocationBroadcastEnabled(_ enabled: Bool) {
        let wasSending = isLocationBroadcastAllowed && lastSent != nil
        isLocationBroadcastAllowed = enabled
        if !enabled {
            lastSent = nil
            // Others would keep seeing me at my last spot for up to 45 s; tell them I've stopped.
            if wasSending, isSharing, let me = userId {
                let e = RideWireEvent(kind: .sharingStopped, senderId: me, senderName: displayName)
                Task { await self.sendEvent(e) }
            }
        }
    }

    func stopSharing() async {
        isSharing = false
        hasJoined = false
        connectGeneration += 1
        reconnectTask?.cancel(); reconnectTask = nil
        clockTask?.cancel(); clockTask = nil
        tasks.forEach { $0.cancel() }; tasks = []
        systemSubscription = nil
        let ending = channel
        channel = nil     // first, so closing it isn't mistaken for a lost connection
        if let ending {
            if session == nil { await ending.untrack() }
            await SupabaseManager.shared.client.removeChannel(ending)
        }
        session = nil; keys = [:]; joinedTopic = nil; clockOffset = [:]; lastGoodFix = nil; jumps = 0
        currentRideId = nil
        otherRidersLocations.removeAll()
        lastHeard.removeAll()
        allowedSenders = []
        lastSent = nil
        isLocationBroadcastAllowed = true
        outbox = []
        seenEvents = []
        connection = .idle
    }

    /// Re-joins if the channel isn't live (after a network change or returning to the app).
    func resync() async {
        guard isSharing, connection != .denied else { return }
        // Joining already: the library retries by itself, and starting over would only make it slower.
        if let ch = channel, ch.status == .subscribed || ch.status == .subscribing { return }
        await reconnect(immediately: true)
    }

    /// Topic shared by all riders of a ride. Must match the Realtime policy
    /// (`public.can_access_ride_topic`): "ride_location_" + the ride id in lower case.
    nonisolated static func topic(for rideId: UUID) -> String { "ride_location_\(rideId.uuidString.lowercased())" }

    private func connect() async {
        guard let rideId = currentRideId, let userId else { return }
        connectGeneration += 1
        let generation = connectGeneration
        connection = reconnectAttempt == 0 ? .connecting : .reconnecting
        serverRefusedJoin = false
        let client = SupabaseManager.shared.client
        let secure = session
        let topic = secure?.topic ?? Self.topic(for: rideId)
        joinedTopic = topic

        // Only accepted members may be on a ride's channel. Checked first so a removed rider gets a
        // clear "not on this ride" instead of a retry loop (the server enforces it again on private joins).
        // With a server session the membership answer came with it.
        if secure == nil, await Self.isAcceptedMember(rideId: rideId, userId: userId) == false {
            connection = .denied
            return
        }

        if isPrivate {
            // Private channels are authorized with the rider's access token. Make sure it's current
            // (it may have expired while the phone was locked) and handed to Realtime before joining.
            _ = try? await client.auth.session            // refreshes an expired session
            await client.realtimeV2.setAuth()                 // pushes the current token to Realtime
        }

        // Never reuse a leftover channel object for this topic: it could carry the old public/private
        // setting. The SDK returns an existing channel for the same topic, so remove it first.
        if let leftover = client.realtimeV2.channels["realtime:\(topic)"] {
            await client.removeChannel(leftover)
        }

        guard isSharing, generation == connectGeneration else { return }
        let privateChannel = isPrivate
        let ch = client.channel(topic) { config in
            config.broadcast.receiveOwnBroadcasts = false
            // The server confirms every broadcast, so a failed send is known and can be retried.
            config.broadcast.acknowledgeBroadcasts = true
            config.isPrivate = privateChannel
        }
        channel = ch
        // The server explains a refused join in a system message ("Unauthorized…").
        systemSubscription = ch.onSystem { [weak self] message in
            let text = "\(message.payload)".lowercased()
            guard text.contains("unauthorized") || text.contains("not authorized") || text.contains("permission") else { return }
            Task { @MainActor in self?.serverRefusedJoin = true }
        }

        let locations = ch.broadcastStream(event: "location")
        let events = ch.broadcastStream(event: "ride_event")
        let hints = ["session_changed", "sos_changed"].map { ($0, ch.broadcastStream(event: $0)) }
        // Presence costs a message to everybody for every join; the server session already lists who is here.
        let presence = secure == nil ? ch.presenceChange() : nil
        let status = ch.statusChange

        tasks.forEach { $0.cancel() }
        tasks = [
            Task { [weak self] in
                for await json in locations {
                    guard let self, !Task.isCancelled else { return }
                    if let loc = self.open(RiderLiveLocation.self, json, event: "location", sender: \.userId) { self.receive(loc, me: userId) }
                }
            },
            Task { [weak self] in
                for await json in events {
                    guard let self, !Task.isCancelled else { return }
                    if let e = self.open(RideWireEvent.self, json, event: "ride_event", sender: \.senderId),
                       e.kind != .unknown,
                       e.senderId != userId,
                       self.accepts(e.senderId),
                       self.seenEvents.insert(e.id).inserted {
                        // Hearing an event says nothing about where the rider is: positions keep their own age.
                        if e.kind == .sharingStopped || e.kind == .riderLeft { self.forgetPosition(of: e.senderId) }
                        self.onEvent?(e)
                    }
                }
            },
            Task { [weak self] in
                guard let presence else { return }
                for await action in presence {
                    guard let self, !Task.isCancelled else { return }
                    // Older app versions track their full position in Presence: use it as a position.
                    if let joined = try? action.decodeJoins(as: RiderLiveLocation.self) {
                        for loc in joined where loc.userId != userId { self.receive(loc, me: userId) }
                    }
                    if let left = try? action.decodeLeaves(as: PresenceIdentity.self) {
                        for p in left where p.userId != userId {
                            // Gone from the channel: age them so they show as delayed, then offline.
                            if let t = self.lastHeard[p.userId] {
                                self.lastHeard[p.userId] = min(t, Date().addingTimeInterval(-LiveFreshness.liveWindow))
                            }
                        }
                    }
                }
            },
            Task { [weak self] in
                // A new channel first reports its starting state, "unsubscribed". That, and closing a channel
                // we replaced, are not lost connections: reacting to them dropped the new, healthy channel
                // two seconds later, over and over. A join that fails is handled where it is awaited below.
                var wasSubscribed = false
                for await s in status {
                    guard let self, !Task.isCancelled, self.channel === ch else { return }
                    switch s {
                    case .subscribed:
                        wasSubscribed = true
                        self.connection = .live
                        self.reconnectAttempt = 0
                        // Nothing sent while we were away is delivered later, so ask what changed.
                        if self.hasJoined { self.onHint?("sos_changed"); self.onHint?("session_changed") }
                        self.hasJoined = true
                        await self.flushOutbox()
                    case .unsubscribed:
                        if wasSubscribed, self.isSharing { await self.reconnect(immediately: false) }
                    default: break
                    }
                }
            },
        ] + hints.map { name, stream in
            Task { [weak self] in
                for await _ in stream {
                    guard let self, !Task.isCancelled else { return }
                    self.onHint?(name)
                }
            }
        }

        do {
            try await ch.subscribeWithError()
            guard channel === ch else { return }
            connection = .live
            if secure == nil { try? await ch.track(PresenceIdentity(userId: userId, name: displayName)) }
            lastSent = nil   // send a fresh fix right away on the next update
            await flushOutbox()
        } catch {
            guard channel === ch else { return }     // replaced or stopped meanwhile
            print("⚠️ [RideLive] subscribe failed: \(error.localizedDescription)")
            if serverRefusedJoin, secure != nil {
                // Removed, or the session number moved on while joining: the server's answer decides.
                onHint?("session_changed")
            } else if serverRefusedJoin {
                // Authorization refused: retrying won't help. Stay off the channel and say so.
                connection = .denied
                if let old = channel { await client.removeChannel(old) }
                channel = nil
                return
            }
            await reconnect(immediately: false)
        }
    }

    /// Whether this account is an accepted member of the ride (nil when it couldn't be checked, e.g.
    /// offline — then the join itself decides).
    private static func isAcceptedMember(rideId: UUID, userId: UUID) async -> Bool? {
        struct Row: Decodable { let status: String? }
        let client = SupabaseManager.shared.client
        // Only trust the answer when the request runs as this rider. At app launch the saved sign-in
        // may not be restored yet; an anonymous read would hide the row and wrongly say "not a member".
        guard let session = try? await client.auth.session, session.user.id == userId else { return nil }
        do {
            let rows: [Row] = try await client.from("ride_members")
                .select("status").eq("ride_id", value: rideId).eq("user_id", value: userId)
                .limit(1).execute().value
            return rows.first.map { ($0.status ?? "accepted") == "accepted" } ?? false
        } catch {
            return nil
        }
    }

    private func reconnect(immediately: Bool) async {
        guard isSharing, reconnectTask == nil, connection != .denied else { return }
        connection = .reconnecting
        reconnectAttempt += 1
        let delay = immediately ? 0.5 : min(30, pow(2, Double(min(reconnectAttempt, 5))))
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, self.isSharing else { return }
            // The library rejoins by itself when the network returns; don't tear that down again.
            let wanted = self.session?.topic ?? self.currentRideId.map(Self.topic(for:))
            if let ch = self.channel, self.joinedTopic == wanted, ch.status == .subscribed || ch.status == .subscribing {
                self.reconnectTask = nil
                if ch.status == .subscribed { self.connection = .live }
                return
            }
            let old = self.channel
            self.channel = nil
            if let old { await SupabaseManager.shared.client.removeChannel(old) }
            guard !Task.isCancelled, self.isSharing else { return }
            self.reconnectTask = nil
            await self.connect()
        }
    }

    /// Its own task: `connect()` replaces the listener tasks and must not stop the clock.
    private func startClock() {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard let self, self.isSharing else { return }
                self.clock = Date()
                if self.connection == .live, let ch = self.channel, ch.status != .subscribed {
                    self.connection = .reconnecting
                }
                await self.flushOutbox()   // retry anything the server hasn't confirmed
            }
        }
    }

    // MARK: Receiving

    /// Only accepted riders of this ride are shown. With no roster yet nobody is trusted (an empty list
    /// used to let any sender through); the session refreshes the roster when it hears someone new.
    func accepts(_ sender: UUID) -> Bool {
        if allowedSenders.contains(sender) { return true }
        onUnknownSender?(sender)
        return false
    }

    /// A rider who stopped sharing disappears from the map at once.
    func forgetPosition(of rider: UUID) {
        otherRidersLocations.removeValue(forKey: rider)
        clockOffset.removeValue(forKey: rider)
        lastHeard.removeValue(forKey: rider)
    }

    func receive(_ loc: RiderLiveLocation, me: UUID) {
        guard loc.userId != me, accepts(loc.userId) else { return }
        let isNew = otherRidersLocations[loc.userId] == nil
        // Drop out-of-order messages (older than what we already have from this rider).
        // The same message twice (or replayed by someone) changes nothing either.
        if let existing = otherRidersLocations[loc.userId], existing.timestamp >= loc.timestamp { return }
        guard LiveLocationRules.isBelievable(loc) else { return }
        // The rider told the server they stopped sharing: a late message doesn't bring them back.
        if let member = session?.riders.first(where: { $0.userId == loc.userId }), !member.sharing {
            onUnknownSender?(loc.userId)
            return
        }
        let now = Date()
        let offset = now.timeIntervalSince1970 - loc.timestamp
        let best = min(clockOffset[loc.userId] ?? offset, offset)
        clockOffset[loc.userId] = best
        otherRidersLocations[loc.userId] = loc
        lastHeard[loc.userId] = now.addingTimeInterval(-(loc.fixAge ?? 0) - (offset - best))
        if isNew { onRiderAppeared?(loc.userId) }
    }

    /// A message from another phone. With a server session it must be signed by the rider it claims to be from.
    func open<T: Decodable>(_ type: T.Type, _ json: JSONObject, event: String, sender: KeyPath<T, UUID>) -> T? {
        guard let session, let rideId = currentRideId else { return Self.decode(type, from: json) }
        guard let m = Self.decode(SignedLiveMessage.self, from: json) else { return nil }
        guard let key = keys[m.s],
              let value = LiveSigner.open(type, m, publicKey: key, event: event, rideId: rideId, epoch: session.epoch),
              value[keyPath: sender] == m.s else {
            onUnknownSender?(m.s)     // perhaps a rider who just restarted the app: ask the server for the new key
            return nil
        }
        return value
    }

    private func broadcast<T: Codable & Sendable>(_ message: T, event: String, on ch: RealtimeChannelV2) async throws {
        guard let session, let rideId = currentRideId, let userId else { return try await ch.broadcast(event: event, message: message) }
        guard let sealed = signer.seal(message, from: userId, event: event, rideId: rideId, epoch: session.epoch) else { return }
        try await ch.broadcast(event: event, message: sealed)
    }

    /// The SDK hands broadcast listeners the envelope `{event, payload: {…}, type}`; the data is in `payload`.
    nonisolated static func decode<T: Decodable>(_ type: T.Type, from json: JSONObject) -> T? {
        let inner: JSONObject = json["payload"]?.objectValue ?? json
        guard let data = try? JSONEncoder().encode(inner) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: Sending

    /// Sends this rider's position when LiveLocationRules says it is good enough and due.
    func sendLocationUpdate(loc: CLLocation, heading: CLHeading?, userId: UUID, displayName: String) {
        guard isSharing, isLocationBroadcastAllowed, let ch = channel, ch.status == .subscribed else { return }
        let now = Date()
        switch LiveLocationRules.rejection(loc, previous: lastGoodFix, now: now) {
        case .jump where jumps >= 3: break      // three in a row agree: it is where the rider really is
        case .jump: jumps += 1; return
        case .some: return
        case nil: break
        }
        jumps = 0
        lastGoodFix = loc
        guard LiveLocationRules.shouldSend(loc, last: lastSent, riders: allowedSenders.count,
                                           lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, now: now) else { return }
        lastSent = (loc, now)

        let compass = heading.map { $0.trueHeading >= 0 ? $0.trueHeading : $0.magneticHeading } ?? -1
        let course = loc.course >= 0 && loc.speed > 1.5 ? loc.course : nil
        let payload = RiderLiveLocation(
            userId: userId, name: displayName,
            latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude,
            heading: course ?? (compass >= 0 ? compass : 0),
            speedKmh: max(0, Int(round(max(0, loc.speed) * 3.6))),
            timestamp: now.timeIntervalSince1970,
            course: course,
            accuracy: loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : nil,
            fixAge: max(0, now.timeIntervalSince(loc.timestamp)))
        Task {
            do { try await self.broadcast(payload, event: "location", on: ch) }
            catch { print("⚠️ [RideLive] location send failed: \(error)") }
        }
    }

    /// Ride events (stops, arrival, leaving, ride ended). Unlike positions these are sent once, so
    /// they wait in an outbox until the server confirms them; anything not confirmed is re-sent when
    /// the channel is live again (receivers ignore duplicates by event id).
    /// Returns true when the server confirmed it now.
    @discardableResult
    func sendEvent(_ event: RideWireEvent) async -> Bool {
        guard isSharing else { return false }
        if !outbox.contains(where: { $0.id == event.id }) { outbox.append(event) }
        await flushOutbox()
        return !outbox.contains { $0.id == event.id }
    }

    @ObservationIgnored private var flushing = false

    private func flushOutbox() async {
        guard !flushing, let ch = channel, ch.status == .subscribed, !outbox.isEmpty else { return }
        flushing = true
        defer { flushing = false }
        for event in outbox {
            do {
                try await broadcast(event, event: "ride_event", on: ch)
                outbox.removeAll { $0.id == event.id }
            } catch {
                print("⚠️ [RideLive] event not confirmed yet (will retry): \(error.localizedDescription)")
                return
            }
        }
    }
}
