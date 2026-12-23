// SocialStore.swift — state for the Crew tab: feed, suggestions, leaderboards, join requests,
// the notification inbox (live over Supabase Realtime) and uploading recorded rides.
import Foundation
import Supabase

enum LoadState: Equatable {
    case idle, loading, loaded
    case failed(String)

    var isLoading: Bool { self == .loading }
    var errorMessage: String? { if case .failed(let m) = self { return m }; return nil }
}

@MainActor @Observable
final class SocialStore {
    private let repo = SocialRepository.shared
    private let recorder = RideRecorder.shared

    // Feed
    private(set) var feed: [FeedPost] = []
    private(set) var feedState: LoadState = .idle
    private(set) var feedHasMore = true
    private var feedLoadedAt: Date?

    // Riders
    private(set) var suggestions: [SuggestedRider] = []
    private(set) var suggestionsState: LoadState = .idle
    private(set) var following: Set<UUID> = []
    private(set) var followBusy: Set<UUID> = []

    // Leaderboards
    private(set) var boards: [BoardKey: LeaderboardBoard] = [:]
    private(set) var boardState: [BoardKey: LoadState] = [:]
    struct BoardKey: Hashable { var metric: LeaderboardMetric; var period: LeaderboardPeriod }

    // Requests & inbox
    private(set) var incoming: [IncomingJoinRequest] = []
    private(set) var inbox: [InboxItem] = []
    private(set) var inboxState: LoadState = .idle
    /// Bumped whenever a notification arrives over Realtime, so screens can react.
    private(set) var liveEventCount = 0

    /// Called after inbox / request changes so AppState can rebuild the notification centre.
    var onNotificationsChanged: (() -> Void)?
    /// Called when a notification arrives over Realtime (falls back to refreshing the inbox only).
    var onLiveEvent: (() async -> Void)?

    /// The server changed something about my rides (called once for a burst of changes).
    var onRidesChanged: (() async -> Void)?
    private var ridesChannel: RealtimeChannelV2?
    private var ridesListenTasks: [Task<Void, Never>] = []
    private var ridesReloadTask: Task<Void, Never>?

    private var userId: UUID?
    private var channel: RealtimeChannelV2?
    private var listenTask: Task<Void, Never>?
    private var boardChannel: RealtimeChannelV2?
    private var boardListenTask: Task<Void, Never>?
    private var boardReloadTask: Task<Void, Never>?
    /// Bumped whenever any rider's ride lands on the server, so open boards can animate in fresh numbers.
    private(set) var boardsVersion = 0

    var unreadCount: Int { incoming.count + inbox.filter { !$0.isRead }.count }

    // MARK: Session

    func start(userId: UUID) async {
        guard self.userId != userId || channel == nil else { return }
        await stop()
        self.userId = userId
        let client = SupabaseManager.shared.client
        let ch = client.channel("inbox-\(userId.uuidString.lowercased())")
        let inserts = ch.postgresChange(InsertAction.self, schema: "public", table: "notifications",
                                        filter: .eq("recipient_id", value: userId.uuidString.lowercased()))
        channel = ch
        listenTask = Task { [weak self] in
            for await _ in inserts {
                guard let self else { return }
                self.liveEventCount += 1
                if let onLiveEvent = self.onLiveEvent { await onLiveEvent() } else { await self.refreshInboxAndRequests() }
            }
        }
        do { try await ch.subscribeWithError() }
        catch { print("[Social] realtime subscribe failed: \(error) — falling back to refresh on open") }

        // Leaderboards: the server broadcasts "ride_logged" on the public "leaderboard" topic each time
        // any rider's ride is recorded, so every open board re-ranks within a second or two.
        let bc = client.channel("leaderboard")
        let rides = bc.broadcastStream(event: "ride_logged")
        boardChannel = bc
        boardListenTask = Task { [weak self] in
            for await _ in rides { self?.scheduleBoardRefresh() }
        }
        do { try await bc.subscribeWithError() }
        catch { print("[Social] leaderboard realtime subscribe failed: \(error)") }
        await listenToMyRides(userId, client: client)
    }

    /// My own private topic: "your rides changed" / "someone needs help". No data, just a reason to refresh.
    private func listenToMyRides(_ userId: UUID, client: SupabaseClient) async {
        let topic = "user_rides_\(userId.uuidString.lowercased())"
        await client.realtimeV2.setAuth()
        let ch = client.channel(topic) { $0.isPrivate = true }
        let rides = ch.broadcastStream(event: "rides_changed"), sos = ch.broadcastStream(event: "sos_changed")
        let status = ch.statusChange
        ridesChannel = ch
        ridesListenTasks = [
            Task { [weak self] in
                // Nothing sent while this phone was offline is delivered later: after a rejoin, ask.
                var joined = false
                for await s in status where s == .subscribed {
                    if joined { self?.scheduleRidesReload(); await SOSAlertStore.shared.refresh() }
                    joined = true
                }
            },
            Task { [weak self] in for await _ in rides { self?.scheduleRidesReload() } },
            Task { for await _ in sos { await SOSAlertStore.shared.refresh() } },
        ]
        do { try await ch.subscribeWithError() }
        catch {
            // Older server or no connection: pushes, the inbox and opening the app still refresh the rides.
            print("[Social] my-rides subscribe failed: \(error)")
            ridesListenTasks.forEach { $0.cancel() }; ridesListenTasks = []
            await client.removeChannel(ch)
            if ridesChannel === ch { ridesChannel = nil }
        }
    }

    private func scheduleRidesReload() {
        guard ridesReloadTask == nil else { return }
        ridesReloadTask = Task { [weak self] in
            // A little random delay: on a big ride every phone hears this at the same moment.
            try? await Task.sleep(for: .milliseconds(Int.random(in: 300...1_800)))
            guard let self, !Task.isCancelled else { return }
            self.ridesReloadTask = nil
            await self.onRidesChanged?()
        }
    }

    func stop() async {
        ridesListenTasks.forEach { $0.cancel() }; ridesListenTasks = []
        ridesReloadTask?.cancel(); ridesReloadTask = nil
        if let ridesChannel { await SupabaseManager.shared.client.removeChannel(ridesChannel) }
        ridesChannel = nil
        listenTask?.cancel(); listenTask = nil
        if let channel { await SupabaseManager.shared.client.removeChannel(channel) }
        channel = nil
        boardListenTask?.cancel(); boardListenTask = nil
        boardReloadTask?.cancel(); boardReloadTask = nil
        if let boardChannel { await SupabaseManager.shared.client.removeChannel(boardChannel) }
        boardChannel = nil
        userId = nil
    }

    func reset() async {
        await stop()
        feed = []; feedState = .idle; feedHasMore = true; feedLoadedAt = nil
        suggestions = []; suggestionsState = .idle; following = []
        boards = [:]; boardState = [:]
        RiderProgress.shared.reset()
        incoming = []; inbox = []; inboxState = .idle
    }

    // MARK: Feed

    /// An open ride whose departure time has passed (or that is finished) can't be joined any more,
    /// so its post leaves the feed for everyone, the host included. Ride recaps always stay.
    nonisolated static func isExpired(_ p: FeedPost, now: Date = .now) -> Bool {
        guard let r = p.openRide else { return false }
        if r.isCompleted { return true }
        guard let d = r.departs else { return false }
        return d < now
    }

    /// Server cursor: createdAt of the last post fetched, including posts hidden as expired.
    private var feedCursor: Date?

    func loadFeed(force: Bool = false) async {
        if !force, let at = feedLoadedAt, Date().timeIntervalSince(at) < 60, !feed.isEmpty { return }
        if feed.isEmpty { feedState = .loading }
        do {
            var page = try await repo.feed(before: nil)
            await attachCards(&page)
            feedCursor = page.last?.createdAt
            feedHasMore = page.count == 20
            feed = page.filter { !Self.isExpired($0) }
            feedState = .loaded
            feedLoadedAt = .now
            // A page can be all expired rides: keep going so the feed isn't empty while older posts exist.
            var tries = 0
            while feed.count < 6, feedHasMore, tries < 4 { tries += 1; await loadMoreFeed() }
        } catch {
            feedState = .failed(SocialError.from(error).message)
        }
    }

    func loadMoreFeed() async {
        guard feedHasMore, feedState != .loading, let cursor = feedCursor ?? feed.last?.createdAt else { return }
        do {
            var page = try await repo.feed(before: cursor)
            await attachCards(&page)
            feedCursor = page.last?.createdAt ?? cursor
            let known = Set(feed.map(\.id))
            feed += page.filter { !known.contains($0.id) && !Self.isExpired($0) }
            feedHasMore = page.count == 20
        } catch {
            feedHasMore = false
        }
    }

    func toggleLike(_ post: FeedPost) async {
        guard let i = feed.firstIndex(where: { $0.id == post.id }) else { return }
        let before = feed[i]
        feed[i].likedByMe.toggle()
        feed[i].likeCount += feed[i].likedByMe ? 1 : -1
        do {
            let r = try await repo.toggleLike(postId: post.id)
            if let j = feed.firstIndex(where: { $0.id == post.id }) { feed[j].likedByMe = r.liked; feed[j].likeCount = r.count }
        } catch {
            if let j = feed.firstIndex(where: { $0.id == post.id }) { feed[j] = before }
        }
    }

    func commentAdded(to postId: UUID, count: Int) {
        if let i = feed.firstIndex(where: { $0.id == postId }) { feed[i].commentCount = count }
    }

    func deletePost(_ post: FeedPost) async throws {
        try await repo.deletePost(id: post.id)
        feed.removeAll { $0.id == post.id }
        if let log = recorder.logs.first(where: { $0.postId == post.id }) {
            var l = log; l.postId = nil; recorder.update(l)
        }
    }

    // MARK: Open rides

    /// Posts a ride you planned. `app` makes sure the server has it under your account first, so whoever
    /// made the ride can always post it (see `AppState.ensureOwnRideOnServer`).
    func postOpenRide(ride: Ride, caption: String, maxRiders: Int, app: AppState) async throws {
        let mine = try await app.ensureOwnRideOnServer(ride)
        _ = try await repo.postOpenRide(rideId: mine.id, caption: caption, maxRiders: maxRiders)
        await loadFeed(force: true)
    }

    func postOpenRide(rideId: UUID, caption: String, maxRiders: Int) async throws {
        _ = try await repo.postOpenRide(rideId: rideId, caption: caption, maxRiders: maxRiders)
        await loadFeed(force: true)
    }

    func closeOpenRide(rideId: UUID) async throws {
        try await repo.closeOpenRide(rideId: rideId)
        await loadFeed(force: true)
    }

    /// Sends a join request from the feed and updates the card in place.
    func requestToJoin(_ ride: OpenRide, note: String?) async throws {
        // nil: I had an invitation to this ride, and asking accepted it.
        let id = try await repo.requestToJoin(rideId: ride.rideId, note: note, viaFeed: true)
        setMyRequest(id == nil ? .accepted : .pending, rideId: ride.rideId)
    }

    func cancelRequest(rideId: UUID) async throws {
        guard let me = userId, let id = try await repo.myRequestId(rideId: rideId, userId: me) else {
            setMyRequest(nil, rideId: rideId); return
        }
        try await repo.cancelRequest(requestId: id)
        setMyRequest(.cancelled, rideId: rideId)
    }

    private func setMyRequest(_ s: RideJoinRequestStatus?, rideId: UUID) {
        for i in feed.indices where feed[i].openRide?.rideId == rideId { feed[i].openRide?.myRequest = s }
    }

    // MARK: Requests (admin side) & inbox

    func refreshInboxAndRequests() async {
        if inbox.isEmpty && incoming.isEmpty { inboxState = .loading }
        async let reqs = repo.incomingRequests()
        async let items = repo.inbox()
        do {
            incoming = try await reqs
            inbox = try await items
            inboxState = .loaded
        } catch {
            inboxState = .failed(SocialError.from(error).message)
        }
        syncPendingCounts()
        onNotificationsChanged?()
    }

    /// Accepts or declines; returns the ride's accepted rider count.
    @discardableResult
    func respond(to request: IncomingJoinRequest, accept: Bool) async throws -> Int {
        let count = try await repo.respond(requestId: request.id, accept: accept)
        incoming.removeAll { $0.id == request.id }
        for i in incoming.indices where incoming[i].rideId == request.rideId { incoming[i].members = count }
        syncPendingCounts()
        onNotificationsChanged?()
        return count
    }

    func requests(forRide rideId: UUID) -> [IncomingJoinRequest] { incoming.filter { $0.rideId == rideId } }

    private func syncPendingCounts() {
        for i in feed.indices where feed[i].isMine {
            guard let rid = feed[i].openRide?.rideId else { continue }
            feed[i].openRide?.pendingRequests = incoming.filter { $0.rideId == rid }.count
        }
    }

    func markInboxRead() async {
        let unread = inbox.filter { !$0.isRead }.map(\.id)
        guard !unread.isEmpty else { return }
        for i in inbox.indices { inbox[i].isRead = true }
        try? await repo.markRead(unread)
    }

    // MARK: Riders

    func shuffleSuggestions() {
        if !suggestions.isEmpty {
            suggestions.shuffle()
        }
    }

    func loadSuggestions(force: Bool = false) async {
        if !force, suggestionsState == .loaded {
            suggestions.shuffle()
            return
        }
        if suggestions.isEmpty { suggestionsState = .loading }
        do {
            let fetched = try await repo.suggestions(limit: 30)
            suggestions = SocialRepository.excludingMe(fetched, me: userId).shuffled()
            suggestionsState = .loaded
        } catch {
            suggestionsState = .failed(SocialError.from(error).message)
        }
    }

    func allRiders(limit: Int = 100) async throws -> [SuggestedRider] {
        return SocialRepository.excludingMe(try await repo.allRiders(limit: limit), me: userId)
    }

    func isFollowing(_ id: UUID) -> Bool { following.contains(id) }

    func setFollowing(_ id: UUID, _ on: Bool) async throws {
        guard let me = userId else { throw SocialError(message: "You're not signed in yet.") }
        followBusy.insert(id); defer { followBusy.remove(id) }
        if on { try await repo.follow(id, me: me); following.insert(id) }
        else { try await repo.unfollow(id, me: me); following.remove(id) }
        for i in inbox.indices where inbox[i].actor?.id == id { inbox[i].iFollowActor = on }
        feedLoadedAt = nil   // their posts join or leave the feed on next load
    }

    func noteFollowState(_ id: UUID, _ on: Bool) { if on { following.insert(id) } else { following.remove(id) } }

    func profile(_ id: UUID) async throws -> RiderProfile? {
        let p = try await repo.profile(userId: id)
        if let p { noteFollowState(id, p.iFollow) }
        return p
    }

    func posts(by id: UUID) async throws -> [FeedPost] { try await repo.feed(before: nil, limit: 20, author: id) }

    // MARK: Leaderboards

    func board(_ metric: LeaderboardMetric, _ period: LeaderboardPeriod) -> LeaderboardBoard? {
        boards[BoardKey(metric: metric, period: period)]
    }

    func state(_ metric: LeaderboardMetric, _ period: LeaderboardPeriod) -> LoadState {
        boardState[BoardKey(metric: metric, period: period)] ?? .idle
    }

    func loadBoard(_ metric: LeaderboardMetric, _ period: LeaderboardPeriod, limit: Int = 10) async {
        let key = BoardKey(metric: metric, period: period)
        if boards[key] == nil { boardState[key] = .loading }
        do {
            boards[key] = try await repo.leaderboard(metric, period: period, limit: limit)
            boardState[key] = .loaded
        } catch {
            let e = SocialError.from(error)
            if !e.isCancellation, boards[key] == nil { boardState[key] = .failed(e.message) }
        }
    }

    /// Re-fetches every board already loaded on this device. Bursts (a whole convoy finishing at
    /// once) are coalesced into one refresh.
    func scheduleBoardRefresh(after delay: Duration = .milliseconds(800)) {
        boardReloadTask?.cancel()
        boardReloadTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            await self.refreshLoadedBoards()
        }
    }

    func refreshLoadedBoards() async {
        let keys = Array(boards.keys)
        guard !keys.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for key in keys {
                let limit = max(boards[key]?.entries.count ?? 10, 10)
                group.addTask { await self.loadBoard(key.metric, key.period, limit: limit) }
            }
        }
        boardsVersion += 1
    }

    // MARK: Recorded rides

    /// Uploads every recorded ride the server hasn't confirmed yet. Safe to call repeatedly.
    func uploadPendingRideLogs() async {
        var uploaded = false
        defer {
            if uploaded {
                scheduleBoardRefresh(after: .milliseconds(200))
                Task { await RiderProgress.shared.load(force: true) }   // new XP and achievements
            }
        }
        for log in recorder.logs where log.needsUpload {
            do {
                let r = try await repo.record(log)
                var l = log
                l.serverId = r.serverId; l.points = r.points; l.riderCount = r.riders; l.isHost = r.isHost
                recorder.update(l)
                uploaded = true
            } catch let e as SocialError where e.message.contains("wasn't counted") || e.message.contains("too old") {
                // The server rejected the data itself; keep it on the device but stop retrying.
                var l = log; l.rejectedReason = e.message; recorder.update(l)
            } catch {
                print("[Social] ride log upload will retry: \(error)")
            }
        }
    }

    /// Uploads (if needed) and posts a recorded ride to the Crew feed.
    /// Fills in the designed card images for a page of posts.
    private func attachCards(_ posts: inout [FeedPost]) async {
        let cards = await repo.postCards(ids: posts.filter { $0.kind == .rideLog }.map(\.id))
        for i in posts.indices { if let url = cards[posts[i].id] { posts[i].cardURL = url } }
    }

    /// Attaches the card designed in Share Studio to the rider's post of this ride.
    func attachCard(to log: RideLog, png: Data) async throws {
        guard let postId = recorder.logs.first(where: { $0.id == log.id })?.postId ?? log.postId else {
            throw SocialError(message: "Post the ride first.")
        }
        // The storage folder must be the signed-in user's own id (bucket policy).
        guard let me = try? await SupabaseManager.shared.client.auth.session.user.id else {
            throw SocialError(message: "Sign in again to post your card.")
        }
        let url = try await repo.attachCard(postId: postId, png: png, userId: me)
        for i in feed.indices where feed[i].id == postId { feed[i].cardURL = url }
    }

    func share(_ log: RideLog, caption: String) async throws -> RideLog {
        _ = try? await SupabaseManager.shared.ensureAuthenticatedUser()

        var l = recorder.logs.first { $0.id == log.id } ?? log
        if let reason = l.rejectedReason { throw SocialError(message: reason) }
        if l.serverId == nil {
            let r = try await repo.record(l)
            l.serverId = r.serverId; l.points = r.points; l.riderCount = r.riders; l.isHost = r.isHost
            recorder.update(l)
        }
        guard let sid = l.serverId else { throw SocialError(message: "Something went wrong. Please try again.") }
        l.postId = try await repo.shareRideLog(serverId: sid, caption: caption)
        recorder.update(l)
        await loadFeed(force: true)
        return l
    }
}
