// PastRideView.swift — the ride summary shown when a ride ends (and from My rides).
// Everything here is what was actually ridden (GPS), never the planned route: the track, stats, who
// rode, a personal insight, points — then "Share card" (Share Studio) and "Post to Crew feed".
import SwiftUI
import MapKit
import PhotosUI

struct PastRideView: View {
    @Environment(AppState.self) private var app
    let pastID: UUID
    @State private var posting = false
    @State private var studio = false
    @State private var studioStart: ShareCardKind?
    @State private var showReturnHome = false
    @State private var roster = RideRosterModel()
    @State private var showAllRiders = false
    @State private var assets = ShareAssets()
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var viewing: RidePhoto?
    @State private var preview: ShareCardInput?

    private var ride: PersistedRideEntity? { app.completedRides.first { $0.id == pastID } }
    /// Read through the recorder so upload / share updates show immediately.
    private var log: RideLog? { RideRecorder.shared.log(forRide: pastID) }
    /// Counted for points/leaderboards and makes share cards (the server ignores rides under 100 m).
    private var hasDistance: Bool { (log?.distanceM ?? 0) >= 100 }
    private var photos: [RidePhoto] { RidePhotoStore.shared.photos(for: pastID) }
    /// Where the ride really ended, compared with the planned destination: a ride stopped early
    /// never claims the destination it didn't reach. nil when either point is unknown.
    private var reachedDestination: Bool? {
        guard let r = ride else { return nil }
        let km = log?.distanceKm ?? 0
        let dest = (r.endLat != 0 || r.endLon != 0) ? Coord(lat: r.endLat, lon: r.endLon) : plannedRoute(r).last
        if let dest, let end = endPoint { return end.distanceKm(to: dest) <= 2 }
        // No destination point saved: a ride far shorter than its planned route didn't get there,
        // and nor did one that barely moved towards a differently named place.
        if r.routeKm > 2 { return km >= r.routeKm * 0.5 }
        let from = short(r.fromLocation).lowercased(), to = short(r.toLocation).lowercased()
        if km < 0.5, !to.isEmpty, from != to { return false }
        return nil
    }
    private func finishName(_ l: RideLog) -> String {
        if reachedDestination == false { return "Ended before \(short(l.endName).isEmpty ? "the destination" : short(l.endName))" }
        return short(l.endName).isEmpty ? "Finish" : short(l.endName)
    }

    var body: some View {
        ZStack(alignment: .top) {
            CV.bg.ignoresSafeArea()
            if let r = ride {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        hero
                        VStack(alignment: .leading, spacing: 22) {
                            header(r)
                            if let log {
                                headline(log)
                                fromTo(log)
                                if !hasDistance { shortRideNote }
                                if hasDistance, let insight = insight(for: log) { insightCard(insight) }
                                if hasDistance { cardsSection }
                                photosSection
                                ridersCard
                                points(log)
                                crewFeedCard(log)
                            } else {
                                notRecorded(r)
                                photosSection
                                ridersCard
                            }
                            returnHomeCard
                            TripRidersSection(rideId: pastID)
                            Color.clear.frame(height: 90)
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, -36)
                    }
                }
                .scrollIndicators(.hidden)
                .ignoresSafeArea(edges: .top)
                bottomBar
            } else {
                EmptyStateCard(icon: "questionmark.circle", title: "Ride not found", message: "This ride may have been removed.",
                               actionTitle: "Back to rides") { app.popToRoot(); app.tab = .ride }
                    .padding(.horizontal, 20).frame(maxHeight: .infinity)
            }
            LinearGradient(colors: [CV.bg.opacity(0.9), CV.bg.opacity(0)], startPoint: .top, endPoint: .bottom)
                .frame(height: 70).ignoresSafeArea(edges: .top).allowsHitTesting(false)
            topBar
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .background(SwipeBackEnabler())
        .task {
            if let data = cardData {
                await assets.load(data: data, rideId: pastID, satelliteSize: CardFormat.story.canvas)
                preview = previewInput(data)
            }
            await app.social.uploadPendingRideLogs()
            await roster.load(rideId: pastID)
        }
        .onChange(of: pickerItems) { _, items in addPhotos(items) }
        .onChange(of: photos.count) { _, _ in if let data = cardData { preview = previewInput(data) } }
        .sheet(isPresented: $posting) {
            if let log { NavigationStack { ShareRideForm(log: log) { posting = false } }.presentationDragIndicator(.visible) }
        }
        .fullScreenCover(isPresented: $studio) {
            if let data = cardData { RideShareStudio(data: data, log: log, rideId: pastID, startAt: studioStart) { studio = false } }
        }
        .fullScreenCover(item: $viewing) { p in
            RidePhotoViewer(photos: photos, start: p) { viewing = nil }
        }
        .sheet(isPresented: $showReturnHome) {
            ReturnHomeSheetView(
                rideId: pastID,
                rideParticipants: rodeWith.map {
                    Rider(id: $0.id, name: $0.rider.name, avatarData: $0.rider.avatarData, status: .accepted)
                }
            )
        }
    }

    // MARK: Return Home (optional, independent of official ride completion)

    private var returnHomeCard: some View {
        let me = app.backendUserId
        let journey = me.flatMap { ReturnJourneyManager.shared.journey(for: pastID, riderId: $0) }
        let confirmed = journey?.isConfirmedReached == true
        let suggested = me.map { ReturnJourneyManager.shared.arrivalSuggestions.contains($0) } ?? false

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                IconBadge(
                    symbol: confirmed ? "checkmark.shield.fill" : "house.fill",
                    color: confirmed ? Hue.sage : Hue.honey,
                    size: 42
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(confirmed ? "Reached home safely" : (journey != nil ? "Return tracking active" : "Heading home?"))
                        .cvText(15, .bold, inter: true)
                    Text(confirmed ? "You can optionally share your arrival message."
                         : suggested ? "GPS suggests you're near home — tap to confirm."
                         : "Optional private return tracking. Separation alerts stay off.")
                        .cvText(12, color: CV.text.opacity(0.6), inter: true)
                }
                Spacer()
                Button { showReturnHome = true } label: {
                    Text(confirmed ? "View" : (journey != nil ? "Open" : "Track"))
                        .cvText(13, .bold, color: CV.onAccent, inter: true)
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(confirmed ? Hue.sage : Hue.honey, in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if confirmed {
                ShareLink(item: ReturnShareMessage.reachedHome) {
                    Label("Share “Reached home safely!”", systemImage: "square.and.arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Hue.sage)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .pxCard(radius: 20, tint: confirmed ? Hue.sage : Hue.honey)
    }

    private func openStudio(_ k: ShareCardKind? = nil) { studioStart = k; studio = true }

    // MARK: Chrome

    private var topBar: some View {
        HStack {
            RoundIconButton(symbol: "xmark", dark: false) { app.pop() }
            Spacer()
        }
        .padding(.horizontal, 20).padding(.top, 4)
    }

    private var bottomBar: some View {
        VStack {
            Spacer()
            HStack(spacing: 10) {
                Button { app.popToRoot(); app.tab = .ride } label: {
                    Text("Done").cvText(16, .semibold, inter: true)
                        .frame(maxWidth: .infinity).frame(height: 56)
                        .background(Color(hex: 0x1C1C20), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                }
                .buttonStyle(PressScale())
                if log != nil && hasDistance {
                    Button { openStudio() } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 15, weight: .bold))
                            Text("Share ride").cvText(16, .bold, color: CV.onAccent, inter: true)
                        }
                        .foregroundStyle(CV.onAccent)
                        .frame(maxWidth: .infinity).frame(height: 56)
                        .background(Color(hex: 0xF3EEE2), in: Capsule())
                    }
                    .buttonStyle(PressScale())
                }
            }
            .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 8)
            .background(
                LinearGradient(colors: [CV.bg.opacity(0), CV.bg.opacity(0.95), CV.bg], startPoint: .top, endPoint: .center)
                    .ignoresSafeArea()
            )
        }
    }

    // MARK: Hero map

    /// The ride as recorded: the GPS track, or — for a ride too short to draw — where it ended.
    /// Never the planned route: that isn't what was ridden.
    @ViewBuilder
    private var hero: some View {
        let recorded = log?.path ?? []
        ZStack(alignment: .bottom) {
            if recorded.count > 1 {
                RouteSnapshotView(coords: recorded, height: 340, corner: 0, lineColor: UIColor(CardInk.ember),
                                  showsEndpoints: true, fitPadding: 1.4, lineWidth: 5)
            } else if let c = endPoint {
                Map(initialPosition: .region(MKCoordinateRegion(center: c.cl, latitudinalMeters: 1200, longitudinalMeters: 1200)),
                    interactionModes: []) {
                    Annotation("", coordinate: c.cl) {
                        ZStack {
                            Circle().fill(CardInk.ember.opacity(0.25)).frame(width: 34, height: 34)
                            Circle().fill(CardInk.ember).frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                        }
                    }
                }
                .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
                .environment(\.colorScheme, .dark)
                .frame(height: 300)
                .allowsHitTesting(false)
            } else {
                Color(hex: 0x15151A).frame(height: 200)
            }
            LinearGradient(colors: [CV.bg.opacity(0), CV.bg], startPoint: .top, endPoint: .bottom).frame(height: 120)
        }
        .overlay(alignment: .top) {
            LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: 120)
        }
    }

    /// The planned route (or its start/end points) — only used to check whether the ride got there.
    private func plannedRoute(_ r: PersistedRideEntity) -> [Coord] {
        if let d = r.routeCoordsJSON.data(using: .utf8),
           let pairs = try? JSONSerialization.jsonObject(with: d) as? [[Double]] {
            let c = pairs.compactMap { $0.count == 2 ? Coord(lat: $0[0], lon: $0[1]) : nil }
            if c.count > 1 { return c }
        }
        return []
    }

    private var endPoint: Coord? {
        if let p = log?.path.last { return p }
        if let lat = log?.endLat, let lon = log?.endLon { return Coord(lat: lat, lon: lon) }
        return nil
    }

    // MARK: Header & stats

    private func header(_ r: PersistedRideEntity) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(CV.green)
                Text(statusLine).cvText(11, .semibold, color: CV.text.opacity(0.75), tracking: 1.1, inter: true)
            }
            .padding(.horizontal, 10).frame(height: 26)
            .background(CV.bg.opacity(0.85), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
            Text(r.title).cvText(28, .bold, tracking: -0.6, inter: true).lineLimit(2)
            Text(dateLine(r)).cvText(14, color: CV.text.opacity(0.55), inter: true)
        }
    }

    private var statusLine: String {
        let n = max(1, log?.participants?.count ?? acceptedRiders.count)
        let word = reachedDestination == false ? "RIDE ENDED" : "RIDE COMPLETE"
        return n > 1 ? "\(word) · \(n) RIDERS" : word
    }

    private func dateLine(_ r: PersistedRideEntity) -> String {
        if let log {
            let day = log.startedAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            return "\(day) · \(log.startedAt.formatted(date: .omitted, time: .shortened)) – \(log.endedAt.formatted(date: .omitted, time: .shortened))"
        }
        return [r.displayDate, r.displayTime].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// Distance big, then only the numbers that were actually recorded.
    private func headline(_ l: RideLog) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(RideFormat.km(l.distanceKm))
                    .font(.system(size: 64, weight: .black).width(.compressed)).monospacedDigit().foregroundStyle(CV.text)
                Text("km").font(.system(size: 20, weight: .bold)).foregroundStyle(CardInk.ember)
                Spacer()
            }
            HStack(spacing: 0) {
                stat(l.movingS >= 60 ? RideFormat.duration(l.movingS) : "—", "Riding time")
                divider
                stat(l.avgSpeedKmh > 0 && l.movingS >= 60 ? "\(Int(l.avgSpeedKmh.rounded())) km/h" : "—", "Avg speed")
                divider
                stat(l.maxSpeedKmh >= 5 ? "\(Int(l.maxSpeedKmh.rounded())) km/h" : "—", "Top speed")
            }
        }
    }

    private var divider: some View { Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 36).padding(.horizontal, 14) }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(v).font(.system(size: 19, weight: .semibold)).monospacedDigit().foregroundStyle(CV.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).cvText(12, color: CV.muted, inter: true).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func short(_ s: String) -> String { s.components(separatedBy: ",").first ?? s }

    /// "Kattankulathur → Red Fort · 6:00 – 7:41 PM · 1h 41m total"
    private func fromTo(_ l: RideLog) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 3) {
                Circle().strokeBorder(CV.text.opacity(0.8), lineWidth: 2.5).frame(width: 11, height: 11)
                Rectangle().fill(Color.white.opacity(0.2)).frame(width: 2, height: 22)
                Circle().fill(CardInk.ember).frame(width: 11, height: 11)
            }
            .padding(.top, 4)
            VStack(alignment: .leading, spacing: 14) {
                place(short(l.startName).isEmpty ? "Start" : short(l.startName), l.startedAt)
                place(finishName(l), l.endedAt)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(RideFormat.duration(l.elapsedS)).cvText(15, .bold, inter: true)
                Text("total time").cvText(11, color: CV.muted, inter: true)
            }
        }
        .padding(16)
        .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.stroke, lineWidth: 1))
    }

    private func place(_ name: String, _ time: Date) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).cvText(15, .semibold, inter: true).lineLimit(1)
            Text(time.formatted(date: .omitted, time: .shortened)).cvText(11, color: CV.muted, inter: true)
        }
    }

    private var shortRideNote: some View {
        InfoBanner(icon: "info.circle.fill", color: CV.muted,
                   text: "Under 100 m — too short for share cards, points and leaderboards.")
    }

    private func sectionTitle(_ t: String, trailing: (String, () -> Void)? = nil) -> some View {
        HStack {
            Text(t).cvText(11, .semibold, color: CV.text.opacity(0.5), tracking: 1.1, inter: true)
            Spacer()
            if let trailing {
                Button(action: trailing.1) {
                    Text(trailing.0).cvText(13, .semibold, color: CardInk.ember, inter: true)
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Share cards

    private var deckKinds: [ShareCardKind] {
        guard let data = cardData else { return [] }
        let pinned = data.path.count > 1 ? photos.filter { $0.coord != nil }.count : 0
        return ShareDeck(data: data, photoCount: photos.count, pinnedPhotoCount: pinned,
                         hasDestinationPhoto: assets.destination != nil).kinds
    }

    @ViewBuilder
    private var cardsSection: some View {
        let kinds = deckKinds
        if let input = preview, !kinds.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("YOUR RIDE CARDS · \(kinds.count)", trailing: ("See all", { openStudio() }))
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(kinds.filter { $0 != .sticker }.prefix(6)) { k in
                            Button { openStudio(k) } label: {
                                let scale: CGFloat = 0.36
                                ShareCardCanvas(kind: k, input: input, format: .story)
                                    .scaleEffect(scale)
                                    .frame(width: 360 * scale, height: 640 * scale)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
                            }
                            .buttonStyle(PressScale())
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .scrollIndicators(.hidden)
                .padding(.horizontal, -20)
            }
        }
    }

    private func previewInput(_ data: RideCardData) -> ShareCardInput {
        let deck = ShareDeck(data: data)
        let path = data.path, cum = PackGeometry.cumulativeLengths(path)
        let pins: [(Coord, UIImage)] = path.count > 1 ? photos.prefix(6).compactMap { p in
            guard let c = p.coord, let pr = PackGeometry.project(c, onto: path, cumulative: cum), pr.off < 2_000,
                  let img = RidePhotoStore.shared.image(p) else { return nil }
            return (c, img.downsized(maxSide: 200))
        } : []
        return ShareCardInput(data: data, stats: deck.stats, satellite: assets.satellite, destination: assets.destination,
                              destinationCredit: assets.destinationCredit, destinationName: assets.destinationName,
                              bike: assets.bike, photos: photos.prefix(4).compactMap { RidePhotoStore.shared.image($0)?.downsized(maxSide: 500) },
                              totalPhotos: photos.count, pins: pins)
    }

    // MARK: Photos

    private var photosSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            let canPost = (log.map { $0.rejectedReason == nil && $0.distanceM >= 100 } ?? false)
            sectionTitle(photos.isEmpty ? "PHOTOS" : "PHOTOS FROM THE RIDE · \(photos.count)",
                         trailing: !photos.isEmpty && canPost ? ("Share to Crew", { openStudio(.photos) }) : nil)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                ForEach(photos) { p in
                    Button { viewing = p } label: {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay { if let img = RidePhotoStore.shared.image(p) { Image(uiImage: img).resizable().scaledToFill() } }
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
                PhotosPicker(selection: $pickerItems, maxSelectionCount: 10, matching: .images) {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                        .overlay {
                            VStack(spacing: 6) {
                                Image(systemName: "plus").font(.system(size: 18, weight: .semibold))
                                Text(photos.isEmpty ? "Add photos" : "Add").cvText(12, .medium, inter: true)
                            }
                            .foregroundStyle(CV.text.opacity(0.7))
                        }
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }
            }
            if photos.isEmpty {
                Text("Photos you take with the camera during a ride appear here.").cvText(12, color: CV.muted, inter: true)
            }
        }
    }

    private func addPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        let taken = log?.endedAt ?? .now
        Task {
            for it in items {
                if let d = try? await it.loadTransferable(type: Data.self) {
                    RidePhotoStore.shared.add(d, rideId: pastID, at: nil, takenAt: taken, fromLibrary: true)
                }
            }
            pickerItems = []
        }
    }

    // MARK: Riders

    private var acceptedRiders: [RosterMember] { roster.members.filter { $0.status == .accepted } }

    /// The people who actually rode: everyone heard on the live ride (recorded in the log), matched to
    /// the roster for photos and roles. Older logs without that record fall back to the accepted roster.
    private var rodeWith: [RosterMember] {
        guard let people = log?.participants, !people.isEmpty else { return acceptedRiders }
        let me = app.backendUserId
        return people.map { p in
            roster.members.first { $0.id == p.id }
                ?? RosterMember(rider: RiderRef(id: p.id, name: p.name, username: nil, avatarBase64: nil),
                                isOrganiser: false, status: .accepted, source: .joined, crewId: nil, crewName: nil,
                                joinedAt: nil, iFollow: false, isMe: p.id == me)
        }
    }

    @ViewBuilder
    private var ridersCard: some View {
        let riders = rodeWith.sorted { ($0.isMe ? 0 : $0.isOrganiser ? 1 : 2) < ($1.isMe ? 0 : $1.isOrganiser ? 1 : 2) }
        if !riders.isEmpty {
            HStack {
                Text(riders.count == 1 ? "RODE SOLO" : "RODE TOGETHER · \(riders.count)")
                    .cvText(11, .semibold, color: CV.text.opacity(0.5), tracking: 1.1, inter: true)
                Spacer()
            }
            .padding(.top, 4)
            let shown = showAllRiders ? riders : Array(riders.prefix(3))
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, m in
                    if i > 0 { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1).padding(.leading, 58) }
                    Button { if !m.isMe { app.push(.riderProfile(m.id)) } } label: {
                        HStack(spacing: 12) {
                            AvatarChip(data: m.rider.avatarData, name: m.rider.name, size: 36)
                            Text(m.isMe ? "\(m.rider.name) (you)" : m.rider.name).cvText(15, .semibold, inter: true).lineLimit(1)
                            Spacer()
                            Text(m.isOrganiser ? "Organizer" : "Rider").cvText(12, color: CV.muted, inter: true)
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if riders.count > 3 {
                    Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1).padding(.leading, 58)
                    Button { withAnimation(.snappy) { showAllRiders.toggle() } } label: {
                        HStack(spacing: 12) {
                            Text(showAllRiders ? "–" : "+\(riders.count - 3)").cvText(13, .bold, inter: true)
                                .frame(width: 36, height: 36).background(Color.white.opacity(0.08), in: Circle())
                            Text(showAllRiders ? "Show less" : riders.dropFirst(3).prefix(3).map { $0.rider.name.components(separatedBy: " ").first ?? "" }
                                    .joined(separator: ", ")).cvText(14, color: CV.text.opacity(0.75), inter: true).lineLimit(1)
                            Spacer()
                            if !showAllRiders {
                                HStack(spacing: 3) {
                                    Text("See all").cvText(13, .semibold, color: Color(hex: 0xFF3B30), inter: true)
                                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Color(hex: 0xFF3B30))
                                }
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                }
            }
            .pxCard(radius: 20)
        }
    }

    // MARK: Insight

    private struct Insight { let symbol: String; let title: String; let detail: String }

    /// One honest, personal highlight computed from the rider's own recorded rides.
    private func insight(for l: RideLog) -> Insight? {
        let all = RideRecorder.shared.logs.filter { $0.rejectedReason == nil && $0.distanceM >= 100 }
        let others = all.filter { $0.id != l.id }
        let cal = Calendar.current
        let month = others.filter { cal.isDate($0.startedAt, equalTo: l.startedAt, toGranularity: .month) }
        let monthName = l.startedAt.formatted(.dateTime.month(.wide))
        if others.isEmpty {
            return Insight(symbol: "sparkles", title: "Your first ride on Convoy", detail: "Every ride from now on adds to your stats and the leaderboards.")
        }
        if let best = others.map(\.distanceM).max(), l.distanceM > best {
            let more = Double(l.distanceM - best) / 1000
            return Insight(symbol: "trophy.fill", title: "Your longest ride yet", detail: "\(RideFormat.km(more)) km further than your previous best.")
        }
        if let best = month.map(\.distanceM).max(), l.distanceM > best {
            let more = Double(l.distanceM - best) / 1000
            return Insight(symbol: "chart.line.uptrend.xyaxis", title: "Your longest ride this month", detail: "\(RideFormat.km(more)) km more than any other ride in \(monthName).")
        }
        let monthKm = (month.map(\.distanceKm).reduce(0, +) + l.distanceKm)
        return Insight(symbol: "flame.fill", title: "Ride \(month.count + 1) in \(monthName)", detail: "\(RideFormat.km(monthKm)) km ridden this month so far.")
    }

    private func insightCard(_ i: Insight) -> some View {
        HStack(spacing: 12) {
            GKIcon(symbol: i.symbol, hue: GK.orange, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(i.title).cvText(15, .bold, inter: true)
                Text(i.detail).cvText(12, color: CV.text.opacity(0.65), inter: true).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(CV.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(CV.stroke, lineWidth: 1))
    }

    // MARK: Points

    @ViewBuilder
    private func points(_ l: RideLog) -> some View {
        if let reason = l.rejectedReason {
            InfoBanner(icon: "exclamationmark.triangle.fill", color: CVSocial.amber, text: reason)
        } else if l.distanceM >= 100 {
            let km = l.distanceM / 1000
            let group = l.riderCount >= 2
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("+\(l.expectedPoints)").cvText(30, .heavy, color: CVSocial.amber, inter: true)
                    Text("rider score").cvText(14, color: CV.muted, inter: true)
                    Spacer()
                    Label(l.isUploaded ? "Counted" : "Counts when online", systemImage: l.isUploaded ? "checkmark.seal.fill" : "icloud.and.arrow.up")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(l.isUploaded ? CV.green : CV.muted)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background((l.isUploaded ? CV.green : Color.white).opacity(l.isUploaded ? 0.15 : 0.08), in: Capsule())
                }
                breakdown("Distance", "\(km) pts")
                if l.distanceM >= 1000 { breakdown("Finished ride", "+10") }
                if l.distanceM >= 1000 && group { breakdown("Group ride", "+10") }
                if l.distanceM >= 1000 && group && l.isHost { breakdown("You hosted", "+5") }
            }
            .padding(16)
            .background(CVSocial.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(CVSocial.amber.opacity(0.35), lineWidth: 1))
        }
    }

    private func breakdown(_ l: String, _ v: String) -> some View {
        HStack { Text(l).cvText(13, color: CV.muted, inter: true); Spacer(); Text(v).cvText(13, .semibold, color: CV.text, inter: true) }
    }

    // MARK: Crew feed

    @ViewBuilder
    private func crewFeedCard(_ l: RideLog) -> some View {
        if l.postId != nil {
            Button { app.popToRoot(); app.tab = .crew } label: {
                feedRow(icon: "checkmark.circle.fill", hue: CV.green, title: "Shared to your Crew feed",
                        detail: "See likes and comments", trailing: "View")
            }
            .buttonStyle(.plain)
        } else if l.rejectedReason == nil && hasDistance {
            Button { posting = true } label: {
                feedRow(icon: "person.3.fill", hue: Hue.lavender, title: "Post to your Crew feed",
                        detail: "Riders can like and comment on your ride", trailing: "Post")
            }
            .buttonStyle(.plain)
        }
    }

    private func feedRow(icon: String, hue: Color, title: String, detail: String, trailing: String) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: icon, color: hue, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).cvText(15, .bold, inter: true)
                Text(detail).cvText(12, color: CV.text.opacity(0.6), inter: true)
            }
            Spacer()
            Text(trailing).cvText(13, .bold, color: CV.onAccent, inter: true)
                .padding(.horizontal, 14).frame(height: 32)
                .background(Color(hex: 0xF3EEE2), in: Capsule())
        }
        .padding(14)
        .pxCard(radius: 20, tint: hue)
    }

    private func notRecorded(_ r: PersistedRideEntity) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            InfoBanner(icon: "location.slash", color: CV.muted,
                       text: "This ride wasn't recorded with GPS, so distance and points weren't counted. Start rides from navigation to record them.")
            if r.routeKm > 0 {
                Text("Planned route: \(RideFormat.km(r.routeKm)) km\(r.routeMinutes > 0 ? " · about \(RideFormat.duration(r.routeMinutes * 60))" : "")")
                    .cvText(13, color: CV.muted, inter: true)
            }
        }
    }

    // MARK: Card data

    /// The ride as cards see it: GPS numbers + who rode + where it ended.
    private var cardData: RideCardData? {
        guard let log else { return nil }
        let logs = RideRecorder.shared.logs.sorted { $0.startedAt < $1.startedAt }
        let number = (logs.firstIndex { $0.id == log.id } ?? logs.count) + 1
        // Only name the destination when the ride actually got there.
        let planned = ride.map { short($0.toLocation) }.flatMap { $0.isEmpty ? nil : $0 } ?? short(log.endName)
        let place = reachedDestination == false ? "" : planned
        let riders = rodeWith.map(\.rider)
        let crew = rodeWith.compactMap(\.crewName).first
        var data = RideCardData(log: log, place: place, riders: riders, crewName: crew, rideNumber: number,
                                riderName: app.displayName, riderAvatar: app.avatarImageData)
        if reachedDestination == false { data.endName = "" }
        return data
    }
}

struct InfoBanner: View {
    var icon: String
    var color: Color
    var text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            IconBadge(symbol: icon, color: color, size: 30)
            Text(text).cvText(13, color: CV.text.opacity(0.85), lineHeight: 18, inter: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(color.opacity(0.3), lineWidth: 1))
    }
}
