// CrewFeedSection.swift — Crew ▸ Feed: search, suggested riders, ride recaps and open rides.
import SwiftUI

struct CrewFeedSection: View {
    @Environment(AppState.self) private var app
    @State private var joinTarget: FeedPost?
    @State private var commentsFor: FeedPost?
    @State private var actionError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            suggestions
            posts
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            async let f: () = app.social.loadFeed()
            async let s: () = app.social.loadSuggestions()
            _ = await (f, s)
        }
        .sheet(item: $joinTarget) { post in
            if let ride = post.openRide { JoinRequestSheet(ride: ride, admin: post.author) }
        }
        .sheet(item: $commentsFor) { post in CommentsSheet(post: post) }
        .alert("Something went wrong", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(actionError ?? "") }
    }


    // MARK: Suggested for you

    @ViewBuilder
    private var suggestions: some View {
        let s = app.social
        VStack(alignment: .leading, spacing: 12) {
            SectionTitleRow(title: "Suggested for you", trailing: "See all") {
                app.push(.allRiders)
            }
            if s.suggestions.isEmpty {
                switch s.suggestionsState {
                case .loading, .idle:
                    // Same horizontal scroll as the real cards, so placeholders never widen the screen.
                    Skeleton(corner: 20).frame(height: 204).frame(maxWidth: .infinity)
                case .failed(let m):
                    Text(m).cvText(13, color: CV.muted, inter: true)
                case .loaded:
                    EmptyStateCard(icon: "person.2", title: "No other riders yet",
                                   message: "Invite friends to Convoy and they'll show up here.",
                                   actionTitle: "Invite friends") { app.push(.inviteFriends) }
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(s.suggestions.prefix(3).enumerated()), id: \.element.id) { i, r in
                        if i > 0 { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, 70) }
                        SuggestedRiderRow(rider: r)
                    }
                }
                .background(CV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
            }
        }
        .onAppear {
            app.social.shuffleSuggestions()
        }
    }

    // MARK: Posts

    @ViewBuilder
    private var posts: some View {
        let s = app.social
        // Also drops rides that pass their departure while the screen is open.
        let visible = s.feed.filter { !SocialStore.isExpired($0) }
        if visible.isEmpty {
            switch s.feedState {
            case .loading, .idle:
                VStack(spacing: 16) { ForEach(0..<2, id: \.self) { _ in Skeleton(corner: 24).frame(height: 380) } }
            case .failed(let m):
                RetryCard(message: m) { Task { await app.social.loadFeed(force: true) } }
            case .loaded:
                EmptyStateCard(icon: "point.topleft.down.to.point.bottomright.curvepath",
                               title: "No upcoming rides",
                               message: "Open rides show here until they depart. Plan one and open it to riders, or share a finished ride.",
                               actionTitle: "Plan a ride") {
                    app.startNewPlan(); app.push(.planWho)
                }
            }
        } else {
            LazyVStack(spacing: 14) {
                ForEach(visible) { post in
                    FeedPostCard(post: post,
                                 onJoin: { joinTarget = post },
                                 onComments: { commentsFor = post },
                                 onError: { actionError = $0 })
                        .onAppear { if post.id == visible.last?.id { Task { await app.social.loadMoreFeed() } } }
                }
                if s.feedHasMore { ProgressView().tint(CV.muted).padding(.vertical, 8) }
            }
        }
    }
}

// MARK: - Suggested rider row

/// One rider in the "Suggested for you" list: avatar, who they are, one fact, and an Add button.
struct SuggestedRiderRow: View {
    @Environment(AppState.self) private var app
    let rider: SuggestedRider

    var body: some View {
        let p = SuggestedRiderCard.palette(for: rider.id)
        HStack(spacing: 12) {
            Button { app.push(.riderProfile(rider.id)) } label: {
                HStack(spacing: 12) {
                    avatar(p)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(rider.rider.name).cvText(15, .semibold, color: CV.text, inter: true).lineLimit(1)
                            if rider.rides == 0 {
                                Text("NEW").cvText(9, .bold, color: Hue.honey, tracking: 0.8, inter: true)
                                    .padding(.horizontal, 5).frame(height: 16)
                                    .background(Hue.honey.opacity(0.16), in: Capsule())
                            }
                        }
                        HStack(spacing: 5) {
                            if rider.rides > 0 {
                                Image(systemName: "road.lanes").font(.system(size: 10, weight: .bold)).foregroundStyle(Hue.sage)
                            }
                            Text(subline).cvText(12, color: CV.muted, inter: true).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            FriendButton(riderId: rider.id, mini: true).frame(width: 88)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
    }

    private var subline: String {
        var parts: [String] = []
        if rider.rides > 0 { parts.append("\(rider.rides) ride\(rider.rides == 1 ? "" : "s") · \(RideFormat.km(rider.totalKm)) km") }
        let r = rider.reason.trimmingCharacters(in: .whitespaces)
        if !r.isEmpty, r != "Rider on Convoy" { parts.append(r) }
        if parts.isEmpty { parts.append("@\(rider.rider.username)") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder private func avatar(_ p: SuggestedRiderCard.Palette) -> some View {
        Group {
            if let data = rider.rider.avatarData, let img = UIImage(data: data) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Text(String(rider.rider.name.prefix(1)).uppercased())
                    .font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(LinearGradient(colors: [p.mid, p.deep], startPoint: .top, endPoint: .bottom))
            }
        }
        .frame(width: 44, height: 44).clipShape(Circle())
        .padding(2)
        .overlay(Circle().strokeBorder(p.glow.opacity(0.8), lineWidth: 1.5))
    }
}

// MARK: - Suggested rider card

struct SuggestedRiderCard: View {
    @Environment(AppState.self) private var app
    let rider: SuggestedRider

    /// A rider's own colour: muted, premium tones, always the same for the same person.
    struct Palette { let deep: Color; let mid: Color; let glow: Color }
    static let palettes: [Palette] = [
        Palette(deep: Color(hex: 0x10332A), mid: Color(hex: 0x2E7D62), glow: Color(hex: 0x8FE3BF)),   // emerald
        Palette(deep: Color(hex: 0x1C1F4A), mid: Color(hex: 0x4A52B8), glow: Color(hex: 0xA9B2FF)),   // indigo
        Palette(deep: Color(hex: 0x3A1730), mid: Color(hex: 0x8E3E73), glow: Color(hex: 0xF4A9D2)),   // plum
        Palette(deep: Color(hex: 0x3D2408), mid: Color(hex: 0xA8661C), glow: Color(hex: 0xFFC982)),   // amber
        Palette(deep: Color(hex: 0x0D2C40), mid: Color(hex: 0x2378A8), glow: Color(hex: 0x86D2FA)),   // ocean
        Palette(deep: Color(hex: 0x3B1712), mid: Color(hex: 0x9C4434), glow: Color(hex: 0xFFAD9A)),   // terracotta
    ]
    private var palette: Palette { Self.palette(for: rider.id) }
    static func palette(for id: UUID) -> Palette {
        let h = id.uuidString.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
        return palettes[h % palettes.count]
    }

    /// Why this rider is suggested — hidden when it's just the generic filler.
    private var reason: String? {
        let r = rider.reason.trimmingCharacters(in: .whitespaces)
        return r.isEmpty || r == "Rider on Convoy" ? nil : r
    }

    var body: some View {
        let p = palette
        VStack(spacing: 0) {
            Button { app.push(.riderProfile(rider.id)) } label: {
                VStack(spacing: 0) {
                    avatar
                        .padding(2.5)
                        .overlay(Circle().strokeBorder(
                            AngularGradient(colors: [p.glow, p.mid, p.glow], center: .center), lineWidth: 2))
                    Text(rider.rider.name).cvText(14, .semibold, color: CV.text, inter: true).lineLimit(1)
                        .padding(.top, 10)
                    HStack(spacing: 4) {
                        Image(systemName: rider.rides > 0 ? "road.lanes" : "sparkle").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(rider.rides > 0 ? Hue.sage : Hue.honey)
                        Text(subline).cvText(11, color: CV.muted, inter: true).lineLimit(1)
                    }
                    .padding(.top, 3)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            FriendButton(riderId: rider.id, mini: true).padding(.top, 12)
        }
        .padding(.horizontal, 12).padding(.top, 16).padding(.bottom, 12)
        .frame(width: 138)
        .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
    }

    private var subline: String {
        if rider.rides > 0 { return "\(rider.rides) ride\(rider.rides == 1 ? "" : "s") · \(RideFormat.km(rider.totalKm)) km" }
        return reason ?? "New on Convoy"
    }

    @ViewBuilder private var avatar: some View {
        if let data = rider.rider.avatarData, let img = UIImage(data: data) {
            Image(uiImage: img).resizable().scaledToFill().frame(width: 56, height: 56).clipShape(Circle())
        } else {
            Text(String(rider.rider.name.prefix(1)).uppercased())
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .background(LinearGradient(colors: [palette.mid, palette.deep], startPoint: .top, endPoint: .bottom), in: Circle())
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(CV.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.system(size: 10, weight: .medium)).foregroundStyle(CV.muted)
        }
        .frame(maxWidth: .infinity)
    }
}

/// A gentle S-curve like a road across the card banner.
private struct RoadSwoosh: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY * 0.82))
        p.addCurve(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.25),
                   control1: CGPoint(x: r.width * 0.35, y: r.maxY * 0.15),
                   control2: CGPoint(x: r.width * 0.6, y: r.maxY * 1.05))
        return p
    }
}

// MARK: - See All Riders Card

struct SeeAllRidersCard: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: "person.2.wave.2.fill").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Hue.sky)
                    .frame(width: 52, height: 52).background(Hue.sky.opacity(0.15), in: Circle())
                Text("See all").cvText(14, .semibold, color: CV.text, inter: true)
                Text("Find riders").cvText(11, color: CV.muted, inter: true)
            }
            .frame(width: 110)
            .frame(maxHeight: .infinity)
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Feed post

struct FeedPostCard: View {
    @Environment(AppState.self) private var app
    let post: FeedPost
    var onJoin: () -> Void
    var onComments: () -> Void
    var onError: (String) -> Void
    @State private var confirmDelete = false
    @State private var busy = false

    private static let green = UIColor(red: 0.19, green: 0.82, blue: 0.35, alpha: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            authorRow
            if let card = post.cardURL {
                // The exact card the rider designed in Share Studio.
                postedCard(card)
            } else if !mediaPages.isEmpty { FeedMediaCarousel(post: post, pages: mediaPages) }
            if let ride = post.openRide { openRideBody(ride) } else if let recap = post.recap { recapBody(recap) }
        }
        .background(CV.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .confirmationDialog("Delete this post?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete post", role: .destructive) {
                Task { do { try await app.social.deletePost(post) } catch { onError(SocialError.from(error).message) } }
            }
        } message: { Text("It disappears from the Crew feed. Your ride stays in your stats.") }
    }

    // MARK: Author

    private var authorRow: some View {
        HStack(spacing: 11) {
            Button { app.push(.riderProfile(post.author.id)) } label: {
                AvatarChip(data: post.author.avatarData, name: post.author.name, size: 34)
                    .padding(2)
                    .overlay(Circle().strokeBorder(post.kind == .openRide ? CVSocial.amber.opacity(0.8) : Hue.periwinkle.opacity(0.7), lineWidth: 1.5))
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(post.isMine ? "You" : post.author.name).cvText(15, .bold, color: CV.text, inter: true).lineLimit(1)
                    if post.kind == .openRide {
                        HStack(spacing: 3) {
                            Image(systemName: "crown.fill").font(.system(size: 8, weight: .bold))
                            Text("HOST").cvText(9, .bold, color: CVSocial.amber, tracking: 0.8, inter: true)
                        }
                        .foregroundStyle(CVSocial.amber)
                        .padding(.horizontal, 6).frame(height: 18)
                        .background(CVSocial.amber.opacity(0.16), in: Capsule())
                    }
                }
                HStack(spacing: 4) {
                    Image(systemName: post.kind == .openRide ? "megaphone.fill" : "flag.checkered")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(post.kind == .openRide ? Hue.ember : Hue.sage)
                    Text(metaLine).cvText(12, color: CV.muted, inter: true).lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            if let ride = post.openRide { statusPill(ride) }
            if post.isMine {
                Menu {
                    if let ride = post.openRide {
                        Button("Manage ride", systemImage: "slider.horizontal.3") { app.push(.rideDetails(ride.rideId)) }
                        if ride.acceptsRequests {
                            Button("Stop taking requests", systemImage: "hand.raised") {
                                Task { do { try await app.social.closeOpenRide(rideId: ride.rideId) } catch { onError(SocialError.from(error).message) } }
                            }
                        }
                    }
                    Button("Delete post", systemImage: "trash", role: .destructive) { confirmDelete = true }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(CV.muted)
                        .frame(width: 30, height: 30)
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 10)
    }

    private func statusPill(_ ride: OpenRide) -> some View {
        let (text, color): (String, Color) = ride.isCompleted ? ("Done", CV.muted)
            : ride.isFull ? ("Full", CV.muted) : !ride.acceptsRequests ? ("Closed", CV.muted) : ("Open", CV.green)
        return HStack(spacing: 5) {
            Text(text).cvText(11, .semibold, color: color == CV.muted ? CV.muted : color, inter: true)
        }
        .padding(.horizontal, 8).frame(height: 22)
        .background(color.opacity(0.13), in: Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.3), lineWidth: 1))
    }

    /// Photo of the destination first (when the post is about a ride with a destination), then the route.
    private var mediaPages: [FeedMediaPage] {
        var pages: [FeedMediaPage] = []
        if post.cover != nil || post.destination != nil { pages.append(.photo) }
        let routeCount = post.openRide?.preview.count ?? post.recap?.path.count ?? 0
        if routeCount > 1 { pages.append(.route) }
        return pages
    }

    private var metaLine: String {
        let when = RideFormat.relative(post.createdAt)
        switch post.kind {
        case .openRide: return (post.isMine ? "Your ride" : "Open ride") + " · " + when
        case .rideLog:
            let place = post.recap?.startName ?? ""
            return place.isEmpty ? when : "\(when) · \(place)"
        }
    }

    private func postedCard(_ url: URL) -> some View {
        AsyncImage(url: url) { phase in
            switch phase {
            case .success(let img): img.resizable().scaledToFit()
            case .failure: Color(hex: 0x141416).overlay(Image(systemName: "photo").foregroundStyle(CV.muted))
            default: Color(hex: 0x141416).overlay(ProgressView().tint(CV.text))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: 560)
        .background(Color.black)
    }

    // MARK: Ride recap

    @ViewBuilder
    private func recapBody(_ r: RideRecap) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(r.title).cvText(18, .bold, color: CV.text, inter: true).lineLimit(2)
                let from = r.startName.components(separatedBy: ",").first ?? ""
                let to = r.endName.components(separatedBy: ",").first ?? ""
                if !from.isEmpty || !to.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "flag.checkered").font(.system(size: 10, weight: .bold)).foregroundStyle(Hue.sage)
                        Text([from, to].filter { !$0.isEmpty }.joined(separator: " → ")).cvText(12, color: CV.muted, inter: true).lineLimit(1)
                    }
                }
            }
            // The numbers people look for, big — like the cards.
            HStack(alignment: .top, spacing: 0) {
                heroStat(RideCardData(recap: r, author: post.author).kmText, "km", Hue.periwinkle)
                heroStat(RideFormat.duration(r.movingS), "riding", Hue.honey)
                heroStat(r.avgSpeedKmh > 0 ? "\(Int(r.avgSpeedKmh.rounded()))" : "—", "avg km/h", Hue.sage)
                if r.riderCount > 1 { heroStat("\(r.riderCount)", "riders", Hue.lavender) }
            }
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            if !post.caption.isEmpty {
                Text(post.caption).cvText(14, color: CV.text.opacity(0.88), lineHeight: 20, inter: true).lineLimit(4)
            }
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 12)
        actionsRow
    }

    private func heroStat(_ value: String, _ label: String, _ hue: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).cvText(19, .bold, inter: true).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).cvText(11, color: CV.muted, inter: true)
        }
        .frame(maxWidth: .infinity)
    }

    /// Shares the ride as a Convoy Classic card image (falls back to text for open-ride posts).
    private func shareCard() {
        guard let r = post.recap else { ShareSheetPresenter.present(items: [shareText]); return }
        let data = RideCardData(recap: r, author: post.author)
        let canvas = RideCardCanvas(design: .classic, data: data, options: CardOptions(), format: .story)
        if let img = CardExporter.render(canvas, scale: CardFormat.story.exportScale, transparent: false) {
            ShareSheetPresenter.present(items: [img, shareText])
        } else {
            ShareSheetPresenter.present(items: [shareText])
        }
    }

    private var actionsRow: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
            HStack(spacing: 18) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    Task { await app.social.toggleLike(post) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: post.likedByMe ? "heart.fill" : "heart").font(.system(size: 20))
                            .foregroundStyle(post.likedByMe ? Color(hex: 0xFF3B30) : CV.text)
                            .symbolEffect(.bounce, value: post.likedByMe)
                        if post.likeCount > 0 {
                            Text("\(post.likeCount)").cvText(14, .semibold, color: post.likedByMe ? Color(hex: 0xFF3B30) : CV.text, inter: true)
                                .contentTransition(.numericText())
                        }
                    }
                }.buttonStyle(.plain)
                .accessibilityLabel(post.likedByMe ? "Unlike" : "Like")
                Button(action: onComments) {
                    HStack(spacing: 6) {
                        Image(systemName: "bubble.left").font(.system(size: 19)).foregroundStyle(CV.text)
                        if post.commentCount > 0 { Text("\(post.commentCount)").cvText(14, .semibold, inter: true) }
                    }
                }.buttonStyle(.plain)
                .accessibilityLabel("Comments")
                Spacer()
                Button { shareCard() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 16, weight: .medium))
                        if post.recap != nil { Text("Card").cvText(13, .semibold, inter: true) }
                    }
                    .foregroundStyle(CV.text)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share as a card")
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
        }
    }

    private var shareText: String {
        if let r = post.recap {
            return "\(post.isMine ? "I" : post.author.name) rode \(RideFormat.km(Double(r.distanceM) / 1000)) km — \(r.title) on Convoy"
        }
        return "\(post.openRide?.title ?? "A ride") on Convoy"
    }

    // MARK: Open ride

    @ViewBuilder
    private func openRideBody(_ ride: OpenRide) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if mediaPages.isEmpty {
                Text(ride.title).cvText(18, .bold, color: CV.text, tracking: -0.2, inter: true).lineLimit(2)
            }
            routeBlock(ride)
            metaRow(ride)
            if !post.caption.isEmpty {
                Text(post.caption).cvText(13, color: CV.muted, lineHeight: 18, inter: true).lineLimit(2)
            }
            Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1)
            openRideFooter(ride)
        }
        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 12)
    }

    /// Start and finish in full (the area-level names the host chose to share), two tight lines on a mini timeline.
    @ViewBuilder
    private func routeBlock(_ ride: OpenRide) -> some View {
        let from = ride.fromArea.trimmingCharacters(in: .whitespaces)
        let to = ride.toArea.trimmingCharacters(in: .whitespaces)
        if !from.isEmpty || !to.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if !from.isEmpty { stop(color: CV.green, text: from, pin: false, last: to.isEmpty) }
                if !to.isEmpty { stop(color: Hue.rose, text: to, pin: true, last: true) }
            }
        }
    }

    private func stop(color: Color, text: String, pin: Bool, last: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 2) {
                Group {
                    if pin { Image(systemName: "mappin.circle.fill").font(.system(size: 13)).foregroundStyle(color) }
                    else { Circle().strokeBorder(color, lineWidth: 3).frame(width: 11, height: 11) }
                }
                .frame(width: 14, height: 16)
                if !last {
                    Rectangle().fill(Color.white.opacity(0.18)).frame(width: 1.5).frame(minHeight: 6).frame(maxHeight: .infinity)
                }
            }
            Text(text).cvText(14, .semibold, color: CV.text.opacity(pin ? 1 : 0.85), lineHeight: 18, inter: true)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, last ? 0 : 6)
            Spacer(minLength: 0)
        }
    }

    /// One row of colourful facts: time, distance, seats.
    private func metaRow(_ ride: OpenRide) -> some View {
        HStack(spacing: 14) {
            if let d = ride.departs {
                if mediaPages.isEmpty { meta("calendar", Hue.ember, d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) }
                meta("clock.fill", Hue.sky, d.formatted(.dateTime.hour().minute()))
            }
            if ride.routeKm > 0 { meta("road.lanes", Hue.sage, "\(RideFormat.km(ride.routeKm)) km") }
            Spacer(minLength: 0)
        }
    }

    private func meta(_ icon: String, _ tint: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(tint)
            Text(text).cvText(13, .semibold, color: CV.text.opacity(0.9), inter: true).lineLimit(1)
        }
    }

    private func statusTag(_ ride: OpenRide) -> some View {
        if ride.isFull { return CapsuleTag(text: "RIDE FULL", color: CV.muted, dot: true) }
        if !ride.acceptsRequests { return CapsuleTag(text: "NOT TAKING REQUESTS", color: CV.muted, dot: true) }
        return CapsuleTag(text: "OPEN TO REQUESTS", color: CV.green, dot: true)
    }

    @ViewBuilder
    private func openRideFooter(_ ride: OpenRide) -> some View {
        if post.isMine {
            VStack(spacing: 12) {
                if ride.pendingRequests > 0 {
                    let pending = app.social.requests(forRide: ride.rideId)
                    HStack(spacing: 10) {
                        AvatarStack(riders: pending.map(\.rider), size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(ride.pendingRequests) rider\(ride.pendingRequests == 1 ? "" : "s") asked to join")
                                .cvText(14, .bold, color: CV.text, inter: true)
                            if !pending.isEmpty {
                                Text(ListFormatter.localizedString(byJoining: pending.prefix(3).map(\.rider.name)))
                                    .cvText(12, color: CV.muted, inter: true).lineLimit(1)
                            }
                        }
                        Spacer()
                        Text("\(ride.pendingRequests) new").cvText(11, .bold, color: CV.onAccent, inter: true)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(CV.accent, in: Capsule())
                    }
                    .padding(12)
                    .background(CV.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(CV.accent.opacity(0.3), lineWidth: 1))
                }
                HStack(spacing: 10) {
                    secondaryButton("Manage") { app.push(.rideDetails(ride.rideId)) }.frame(width: 110)
                    primaryButton(ride.pendingRequests > 0 ? "Review requests" : "View requests") {
                        app.push(.rideRequests(ride.rideId))
                    }
                }
            }
        } else if ride.iAmMember {
            HStack(spacing: 10) {
                CapsuleTag(text: "YOU'RE IN", color: CV.green, dot: true)
                Spacer()
                primaryButton("Open ride") {
                    Task {
                        await app.refreshRides(force: true)
                        if app.rides.contains(where: { $0.id == ride.rideId }) { app.push(.rideDetails(ride.rideId)) }
                    }
                }.frame(width: 150)
            }
        } else if ride.myRequest == .pending {
            HStack(spacing: 8) {
                Image(systemName: "hourglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(Hue.honey)
                Text("Requested · waiting for \(post.author.name)").cvText(13, .semibold, color: CV.text.opacity(0.85), inter: true).lineLimit(1)
                Spacer(minLength: 6)
                Button(busy ? "…" : "Cancel") {
                    busy = true
                    Task {
                        defer { busy = false }
                        do { try await app.social.cancelRequest(rideId: ride.rideId) } catch { onError(SocialError.from(error).message) }
                    }
                }
                .cvText(13, .semibold, color: CV.muted, inter: true).buttonStyle(.plain)
            }
            .frame(height: 36)
        } else if ride.myRequest == .declined {
            Text("\(post.author.name) couldn't fit you on this ride.")
                .cvText(13, color: CV.muted, inter: true).frame(maxWidth: .infinity, alignment: .leading)
        } else if ride.isFull || !ride.acceptsRequests {
            disabledButton(ride.isFull ? "Ride is full" : "Not taking requests")
        } else {
            joinButton(ride)
        }
    }

    /// Seats on the left, a compact call to action on the right (event-card style).
    private func joinButton(_ ride: OpenRide) -> some View {
        HStack(spacing: 10) {
            if let max = ride.maxRiders {
                HStack(spacing: 3) {
                    ForEach(0..<min(max, 6), id: \.self) { i in
                        Image(systemName: i < ride.members ? "person.fill" : "person")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(i < ride.members ? Hue.lavender : CV.dim)
                    }
                    Text(ride.isFull ? "Full" : "\(ride.spotsLeft ?? 0) left").cvText(12, .semibold, color: ride.isFull ? CV.muted : Hue.lavender, inter: true).padding(.leading, 4)
                }
            } else {
                Text("Host approves riders").cvText(12, color: CV.muted, inter: true)
            }
            Spacer(minLength: 6)
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onJoin()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "hand.raised.fill").font(.system(size: 12, weight: .bold))
                    Text("Request to join").cvText(14, .bold, color: Color(hex: 0x7EE29A), inter: true)
                }
                .foregroundStyle(Color(hex: 0x7EE29A))
                .padding(.horizontal, 16).frame(height: 38)
                .background(Color(hex: 0x30D158).opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(Color(hex: 0x30D158).opacity(0.35), lineWidth: 1))
            }
            .buttonStyle(PressScale())
        }
    }

    private func primaryButton(_ t: String, icon: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(systemName: icon).font(.system(size: 14, weight: .semibold)) }
                Text(t).cvText(15, .bold, color: CV.onAccent, inter: true)
            }
            .foregroundStyle(CV.onAccent)
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(CV.accent, in: Capsule())
        }.buttonStyle(.plain)
    }

    private func secondaryButton(_ t: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).cvText(15, .bold, color: CV.text, inter: true)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(Color.white.opacity(0.08), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        }.buttonStyle(.plain)
    }

    private func disabledButton(_ t: String) -> some View {
        Text(t).cvText(15, .semibold, color: CV.muted, inter: true)
            .frame(maxWidth: .infinity).frame(height: 40)
            .background(Color.white.opacity(0.05), in: Capsule())
    }
}

// MARK: - Feed media (swipe between destination photo and route)

enum FeedMediaPage: Hashable { case photo, route }

/// The image area of a feed card. Only this area swipes; the rest of the card stays put.
struct FeedMediaCarousel: View {
    let post: FeedPost
    let pages: [FeedMediaPage]
    @State private var pageID: FeedMediaPage?
    private var page: FeedMediaPage { pageID ?? pages.first ?? .photo }
    private let height: CGFloat = 176
    private static let green = UIColor(red: 0.19, green: 0.82, blue: 0.35, alpha: 1)

    var body: some View {
        // The card decides the width; each page is exactly that wide so the feed never stretches.
        GeometryReader { geo in
            media(width: geo.size.width)
        }
        .frame(height: height)
        .onAppear { if pageID == nil { pageID = pages.first } }
    }

    private func media(width: CGFloat) -> some View {
        ZStack(alignment: .bottomLeading) {
            // Horizontal paging: only the image area swipes, vertical scrolling of the feed is untouched.
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(pages, id: \.self) { p in
                        content(p, width: width)
                            .frame(width: width, height: height)
                            .clipped()
                            .id(p)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $pageID)
            .scrollDisabled(pages.count < 2)
            .frame(width: width, height: height)

            // Title over the image; the gradient keeps it readable on any photo.
            LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black.opacity(0.78), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).cvText(19, .bold, color: .white, tracking: -0.3, inter: true).lineLimit(2)
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
                // Open rides show start and destination in full below the photo.
                if post.openRide == nil, let sub = subtitle {
                    Text(sub).cvText(13, .medium, color: .white.opacity(0.8), inter: true).lineLimit(1)
                }
            }
            .padding(14)
            .padding(.trailing, 60)
            .allowsHitTesting(false)

            // Top-right: licence credit on the photo, privacy note on an open ride's map.
            VStack {
                HStack(alignment: .top) {
                    if let d = post.openRide?.departs { dateBadge(d) }
                    Spacer()
                    if page == .photo { CoverCreditChip(cover: post.cover) }
                    else if post.openRide != nil {
                        Label("Area only", systemImage: "lock.fill").cvText(10, .semibold, color: .white, inter: true)
                            .padding(.horizontal, 8).padding(.vertical, 4).background(Color.black.opacity(0.5), in: Capsule())
                    }
                }
                Spacer()
                if pages.count > 1 {
                    HStack { Spacer(); pager }
                }
            }
            .padding(12)
        }
        .frame(width: width, height: height)
        .clipped()
    }

    @ViewBuilder
    private func content(_ p: FeedMediaPage, width: CGFloat) -> some View {
        switch p {
        case .photo:
            RideCoverImage(cover: post.cover, destination: post.destination, height: height)
        case .route:
            if let ride = post.openRide {
                RouteSnapshotView(coords: ride.preview, size: CGSize(width: width, height: height),
                                  lineColor: CV.routeUI, showsEndpoints: false)
            } else if let r = post.recap {
                RouteSnapshotView(coords: r.path, size: CGSize(width: width, height: height), lineColor: CV.routeUI)
            }
        }
    }

    private var pager: some View {
        HStack(spacing: 6) {
            ForEach(pages, id: \.self) { p in
                Button { withAnimation(.snappy) { pageID = p } } label: {
                    Image(systemName: p == .photo ? "photo" : "map")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(page == p ? CV.onAccent : .white)
                        .frame(width: 28, height: 24)
                        .background(page == p ? CV.accent : Color.white.opacity(0.15), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(p == .photo ? "Destination photo" : "Route map")
            }
        }
        .padding(3)
        .background(Color.black.opacity(0.4), in: Capsule())
    }

    private var title: String { post.openRide?.title ?? post.recap?.title ?? "" }

    /// Calendar-page date, like event apps: month on a coloured strip, day big.
    private func dateBadge(_ d: Date) -> some View {
        VStack(spacing: 0) {
            Text(d.formatted(.dateTime.month(.abbreviated)).uppercased()).cvText(9, .bold, color: .white, tracking: 0.8, inter: true)
                .frame(maxWidth: .infinity).frame(height: 15).background(Hue.ember)
            Text(d.formatted(.dateTime.day())).cvText(18, .heavy, color: Color(hex: 0x111111), inter: true)
                .frame(maxWidth: .infinity).frame(height: 24)
            Text(d.formatted(.dateTime.weekday(.abbreviated)).uppercased()).cvText(8, .bold, color: Color(hex: 0x666666), tracking: 0.6, inter: true)
                .padding(.bottom, 4)
        }
        .frame(width: 42)
        .background(.white, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
    }

    private var subtitle: String? {
        if let ride = post.openRide {
            let parts = [ride.fromArea, ride.toArea].filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " → ")
        }
        if let r = post.recap {
            let parts = [r.startName, r.endName].filter { !$0.isEmpty }
            return parts.isEmpty ? nil : parts.joined(separator: " → ")
        }
        return nil
    }

    private func statusChip(_ ride: OpenRide) -> some View {
        let (text, color): (String, Color) = ride.isFull ? ("FULL", CV.muted)
            : !ride.acceptsRequests ? ("CLOSED", CV.muted) : ("OPEN TO JOIN", CV.green)
        return HStack(spacing: 5) {
            Text(text).cvText(10, .bold, color: color == CV.muted ? .white : color, tracking: 0.6, inter: true)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.black.opacity(0.5), in: Capsule())
    }
}

/// One compact fact under a card image ("58 km", "1h 42m").
struct FactPill: View {
    let icon: String
    let text: String
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 11, weight: .semibold)).foregroundStyle(CV.muted)
            Text(text).cvText(13, .semibold, color: CV.text, inter: true).lineLimit(1)
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(Color.white.opacity(0.06), in: Capsule())
    }
}

// MARK: - Request to join (rider → admin)

struct JoinRequestSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let ride: OpenRide
    let admin: RiderRef
    @State private var note = ""
    @State private var me: RiderProfile?
    @State private var sending = false
    @State private var error: String?

    private static let quickNotes = ["Hi! I'd love to join 👋", "I'll join from the start point", "Riding solo, happy to follow", "Experienced on long rides"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Request to join").cvText(26, .bold, color: CVSocial.headline, tracking: -0.4, inter: true)
                    Text("\(admin.name) reviews every request before you're added").cvText(13, color: CV.muted, inter: true)
                }
                rideSummary
                connection
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Message to \(admin.name)").cvText(13, .semibold, color: CV.muted, inter: true)
                        Spacer()
                        Text("Optional").cvText(12, color: CV.dim, inter: true)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Self.quickNotes, id: \.self) { q in
                                Button { withAnimation(.snappy) { note = q } } label: {
                                    Text(q).cvText(13, .medium, color: note == q ? CV.onAccent : CV.text, inter: true)
                                        .padding(.horizontal, 12).frame(height: 32)
                                        .background(note == q ? CV.accent : Color.white.opacity(0.07), in: Capsule())
                                        .overlay(Capsule().strokeBorder(Color.white.opacity(note == q ? 0 : 0.1), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    NoteField(placeholder: "Say hello, mention your bike or where you'll join from", text: $note, limit: 200)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill").cvText(13, .semibold, color: CV.danger, inter: true)
                }
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "lock.shield.fill").font(.system(size: 14)).foregroundStyle(Hue.sage)
                    Text("You'll get the exact meeting point and ride code once \(admin.name) accepts. You can cancel any time.")
                        .cvText(12, color: CV.muted, lineHeight: 17, inter: true)
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            Button(action: send) {
                HStack(spacing: 10) {
                    if sending { ProgressView().tint(CV.onAccent) } else { Image(systemName: "paperplane.fill").font(.system(size: 15, weight: .bold)) }
                    Text(sending ? "Sending…" : "Send request").cvText(17, .bold, color: CV.onAccent, inter: true)
                }
                .foregroundStyle(CV.onAccent)
                .frame(maxWidth: .infinity).frame(height: 56)
                .background(CV.accent, in: Capsule())
            }
            .buttonStyle(PressScale()).disabled(sending)
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
            .background(CV.bg2.opacity(0.95))
        }
        .background(CV.bg2.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .sensoryFeedback(.selection, trigger: note)
        .task {
            if let id = await app.resolvedUserId() { me = try? await app.social.profile(id) }
        }
    }

    /// The ride you're asking to join: title, full start and destination, and when.
    private var rideSummary: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(ride.title).cvText(18, .bold, color: CV.text, inter: true).lineLimit(2)
            if !ride.fromArea.isEmpty || !ride.toArea.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    if !ride.fromArea.isEmpty { place("circle.circle.fill", CV.green, ride.fromArea) }
                    if !ride.toArea.isEmpty { place("mappin.circle.fill", Hue.rose, ride.toArea) }
                }
            }
            HStack(spacing: 8) {
                chip("calendar", Hue.ember, ride.departs.map { $0.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) } ?? "Date TBD")
                chip("clock.fill", Hue.sky, ride.departs.map { $0.formatted(.dateTime.hour().minute()) } ?? "TBD")
                if ride.routeKm > 0 { chip("road.lanes", Hue.sage, "\(RideFormat.km(ride.routeKm)) km") }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func place(_ icon: String, _ tint: Color, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).font(.system(size: 14)).foregroundStyle(tint).padding(.top, 1)
            Text(text).cvText(14, .medium, color: CV.text.opacity(0.9), inter: true).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func chip(_ icon: String, _ tint: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundStyle(tint)
            Text(text).cvText(12, .semibold, color: CV.text, inter: true).lineLimit(1)
        }
        .padding(.horizontal, 9).frame(height: 28)
        .background(tint.opacity(0.13), in: Capsule())
    }

    /// You → host: who sends, who decides, and what the host will see about you.
    private var connection: some View {
        HStack(spacing: 0) {
            person(data: app.avatarImageData, name: app.displayName, role: "You", detail: meLine, tint: Hue.sky)
            VStack(spacing: 4) {
                Image(systemName: "paperplane.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(Hue.ember)
                    .frame(width: 30, height: 30).background(Hue.ember.opacity(0.16), in: Circle())
                HStack(spacing: 3) { ForEach(0..<3, id: \.self) { _ in Circle().fill(CV.dim).frame(width: 3, height: 3) } }
            }
            .frame(width: 44)
            person(data: admin.avatarData, name: admin.name, role: "Host", detail: "Approves riders", tint: CVSocial.amber)
        }
        .padding(.vertical, 14).padding(.horizontal, 8)
        .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func person(data: Data?, name: String, role: String, detail: String, tint: Color) -> some View {
        VStack(spacing: 6) {
            AvatarChip(data: data, name: name, size: 46)
                .padding(2).overlay(Circle().strokeBorder(tint.opacity(0.8), lineWidth: 1.5))
            Text(role.uppercased()).cvText(9, .bold, color: tint, tracking: 1, inter: true)
            Text(name).cvText(14, .bold, color: CV.text, inter: true).lineLimit(1)
            Text(detail).cvText(11, color: CV.muted, inter: true).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
    }

    private var meLine: String {
        guard let me else { return "Loading your stats…" }
        if me.rides == 0 { return "New to Convoy" }
        return "\(me.rides) ride\(me.rides == 1 ? "" : "s") · \(RideFormat.km(me.totalKm)) km ridden"
    }

    private func send() {
        sending = true; error = nil
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            defer { sending = false }
            do {
                try await app.social.requestToJoin(ride, note: trimmed.isEmpty ? nil : trimmed)
                await app.refreshMyPendingRideJoins()
                dismiss()
            } catch {
                self.error = SocialError.from(error).message
            }
        }
    }
}

// MARK: - Comments

struct CommentsSheet: View {
    @Environment(AppState.self) private var app
    let post: FeedPost
    @State private var comments: [PostComment] = []
    @State private var state: LoadState = .loading
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            Text("Comments").cvText(17, .bold, color: CVSocial.headline, inter: true).padding(.top, 18).padding(.bottom, 12)
            Divider().overlay(Color.white.opacity(0.1))
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch state {
                    case .loading, .idle:
                        ProgressView().tint(CV.muted).frame(maxWidth: .infinity).padding(.top, 40)
                    case .failed(let m):
                        RetryCard(message: m) { Task { await load() } }
                    case .loaded where comments.isEmpty:
                        EmptyStateCard(icon: "bubble.left", title: "No comments yet", message: "Be the first to say something about this ride.")
                    case .loaded:
                        ForEach(comments) { c in
                            HStack(alignment: .top, spacing: 10) {
                                AvatarChip(data: c.author.avatarData, name: c.author.name, size: 34)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(c.isMine ? "You" : c.author.name).cvText(14, .bold, color: CV.text, inter: true)
                                        Text(RideFormat.relative(c.createdAt)).cvText(12, color: CV.dim, inter: true)
                                    }
                                    Text(c.body).cvText(14, color: CV.text.opacity(0.9), lineHeight: 19, inter: true)
                                }
                                Spacer()
                            }
                        }
                    }
                }
                .padding(20)
            }
            if let error { Text(error).cvText(12, .semibold, color: CV.danger, inter: true).padding(.bottom, 6) }
            HStack(spacing: 10) {
                TextField("", text: $draft, prompt: Text("Add a comment").foregroundColor(CV.text.opacity(0.35)), axis: .vertical)
                    .font(.system(size: 15)).foregroundStyle(CV.text).tint(CV.accent).lineLimit(1...4)
                    .onChange(of: draft) { _, v in if v.count > 500 { draft = String(v.prefix(500)) } }
                Button(action: send) {
                    Image(systemName: sending ? "ellipsis" : "arrow.up")
                        .font(.system(size: 15, weight: .bold)).foregroundStyle(canSend ? CV.onAccent : CV.dim)
                        .frame(width: 36, height: 36).background(canSend ? CV.accent : Color.white.opacity(0.1), in: Circle())
                }
                .buttonStyle(.plain).disabled(!canSend)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Color.white.opacity(0.05))
        }
        .background(CV.bg2.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task { await load() }
    }

    private var canSend: Bool { !sending && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func load() async {
        do { comments = try await SocialRepository.shared.comments(postId: post.id); state = .loaded }
        catch { state = .failed(SocialError.from(error).message) }
    }

    private func send() {
        let body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return }
        sending = true; error = nil
        Task {
            defer { sending = false }
            do {
                try await SocialRepository.shared.addComment(postId: post.id, body: body)
                draft = ""
                await load()
                app.social.commentAdded(to: post.id, count: comments.count)
            } catch {
                self.error = SocialError.from(error).message
            }
        }
    }
}
