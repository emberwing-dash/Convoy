// RideShareStudio.swift — after a ride: swipe through the ride's cards, put your own photo behind
// them, then save, share (Instagram, WhatsApp… via the share sheet) or post to the Crew feed.
// Only cards the ride has real data for are offered (see ShareDeck).
import SwiftUI
import PhotosUI

struct RideShareStudio: View {
    let data: RideCardData
    var log: RideLog?
    var rideId: UUID?
    var startAt: ShareCardKind?
    var onClose: () -> Void

    @State private var assets = ShareAssets()
    @State private var loaded = false
    @State private var format: CardFormat = .story
    @State private var current: ShareCardKind?
    @State private var background: UIImage?
    @State private var choosingBackground = false
    @State private var posting = false
    @State private var postImage: UIImage?
    @State private var toast: String?
    @State private var busy = false
    /// Built once per change (photos are resized here), not on every redraw.
    @State private var input = ShareCardInput(data: .placeholder, stats: [])
    @State private var pins: [(Coord, UIImage)] = []

    private var deck: ShareDeck {
        ShareDeck(data: data, photoCount: assets.ridePhotos.count,
                  pinnedPhotoCount: pins.count, hasDestinationPhoto: assets.destination != nil)
    }
    private var kinds: [ShareCardKind] { deck.kinds }
    private var selected: ShareCardKind? { current.flatMap { kinds.contains($0) ? $0 : nil } ?? kinds.first }

    /// Ride photos taken on (or near) the recorded track, with where.
    private func makePins() -> [(Coord, UIImage)] {
        let path = data.path
        guard path.count > 1 else { return [] }
        let cum = PackGeometry.cumulativeLengths(path)
        return assets.ridePhotos.prefix(6).compactMap { p in
            guard let c = p.coord, let proj = PackGeometry.project(c, onto: path, cumulative: cum), proj.off < 2_000,
                  let img = RidePhotoStore.shared.image(p) else { return nil }
            return (c, img.downsized(maxSide: 300))
        }
    }

    private func rebuild() {
        pins = makePins()
        input = ShareCardInput(data: data, stats: deck.stats, background: background, satellite: assets.satellite,
                       destination: assets.destination, destinationCredit: assets.destinationCredit,
                       destinationName: assets.destinationName, bike: assets.bike,
                       photos: assets.photoImages().map { $0.downsized(maxSide: 1200) }, totalPhotos: assets.ridePhotos.count,
                       pins: pins)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let k = selected {
                ShareCardCanvas(kind: k, input: input, format: format)
                    .scaleEffect(1.4).blur(radius: 60).opacity(0.45)
                    .ignoresSafeArea().allowsHitTesting(false)
            }
            VStack(spacing: 0) {
                topBar
                if kinds.isEmpty {
                    emptyState
                } else {
                    pager
                    caption
                    actions
                }
            }
            if let toast { toastView(toast) }
        }
        .environment(\.colorScheme, .dark)
        .task {
            await assets.load(data: data, rideId: rideId ?? log?.rideId, satelliteSize: format.canvas)
            if current == nil { current = startAt }
            rebuild()
            loaded = true
        }
        .onChange(of: format) { _, f in
            Task { await assets.load(data: data, rideId: rideId ?? log?.rideId, satelliteSize: f.canvas); rebuild() }
        }
        .onChange(of: background) { _, _ in rebuild() }
        .sheet(isPresented: $choosingBackground) {
            BackgroundPickerSheet(ridePhotos: assets.ridePhotos, hasPhoto: background != nil) { img in
                background = img
                choosingBackground = false
                if let k = selected, !k.takesBackgroundPhoto, img != nil { current = .odometer }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $posting) {
            if let log { CrewPostSheet(log: log, image: postImage) { showToast("Posted to your Crew feed") } }
        }
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack {
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(.white.opacity(0.1), in: Circle())
            }
            .accessibilityLabel("Close")
            Spacer()
            Text("Share ride").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
            Spacer()
            if selected?.takesBackgroundPhoto == true || background != nil {
                Button { choosingBackground = true } label: {
                    Image(systemName: background == nil ? "photo.badge.plus" : "photo.on.rectangle.angled")
                        .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 44, height: 44).background(.white.opacity(0.1), in: Circle())
                }
                .accessibilityLabel(background == nil ? "Add photo" : "Change photo")
            } else {
                Color.clear.frame(width: 44, height: 44)
            }
        }
        .padding(.horizontal, 20).padding(.top, 8)
    }

    private var pager: some View {
        GeometryReader { g in
            let c = format.canvas
            let scale = min((g.size.width - 64) / c.width, (g.size.height - 16) / c.height)
            TabView(selection: Binding(get: { selected ?? .odometer }, set: { current = $0 })) {
                ForEach(kinds) { k in
                    ShareCardCanvas(kind: k, input: input, format: format, previewChecker: true)
                        .clipShape(RoundedRectangle(cornerRadius: 20 / scale, style: .continuous))
                        .scaleEffect(scale)
                        .frame(width: c.width * scale, height: c.height * scale)
                        .shadow(color: .black.opacity(0.5), radius: 24, y: 14)
                        .tag(k)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .overlay { if !loaded { ProgressView().tint(.white) } }
        }
        .padding(.top, 10)
    }

    private var caption: some View {
        VStack(spacing: 12) {
            if let k = selected, let n = kinds.firstIndex(of: k) {
                HStack(spacing: 6) {
                    Text(k.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    Text("\(n + 1) / \(kinds.count)").font(.system(size: 13, weight: .medium)).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.5))
                }
            }
            HStack(spacing: 4) {
                ForEach([CardFormat.story, .post]) { f in
                    Button { withAnimation(.snappy) { format = f } } label: {
                        Text(f == .story ? "Story" : "Post").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(format == f ? .black : .white.opacity(0.75))
                            .frame(width: 72, height: 30)
                            .background(format == f ? Color.white : .clear, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(.white.opacity(0.1), in: Capsule())
        }
        .padding(.top, 14)
    }

    private var canPost: Bool { log.map { $0.rejectedReason == nil && $0.distanceM >= 100 } ?? false }

    private var actions: some View {
        HStack(spacing: 28) {
            action("arrow.down.to.line", "Save") { save() }
            action("square.and.arrow.up", "Share") {
                guard let img = render() else { return }
                ShareSheetPresenter.present(items: [img])
            }
            if canPost {
                action("person.3.fill", "Crew") {
                    postImage = render(transparent: false)
                    posting = true
                }
            }
        }
        .padding(.top, 18).padding(.bottom, 12)
        .disabled(busy || !loaded)
    }

    private func action(_ symbol: String, _ title: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 58, height: 58)
                    .background(Color(hex: 0x1C1C1F), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.12), lineWidth: 1))
                Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.8))
            }
        }
        .buttonStyle(PressScale())
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                .font(.system(size: 30, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                .frame(width: 72, height: 72).background(.white.opacity(0.08), in: Circle())
            Text("Nothing to share yet").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
            Text("This ride recorded less than 100 m. Ride a bit further and your cards appear here.")
                .font(.system(size: 14)).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
    }

    // MARK: Export

    private func render(transparent: Bool? = nil) -> UIImage? {
        guard let k = selected else { return nil }
        let clear = transparent ?? (k == .sticker)
        return CardExporter.render(ShareCardCanvas(kind: k, input: input, format: format), scale: format.exportScale, transparent: clear)
    }

    private func save() {
        guard let img = render() else { return }
        busy = true
        Task {
            let ok = await CardExporter.saveToPhotos(img)
            busy = false
            showToast(ok ? "Saved to Photos" : "Allow Photos access in Settings to save")
        }
    }

    private func showToast(_ t: String) {
        withAnimation(.snappy) { toast = t }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            withAnimation(.snappy) { toast = nil }
        }
    }

    private func toastView(_ t: String) -> some View {
        VStack {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(CV.green)
                Text(t).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            }
            .padding(.horizontal, 16).frame(height: 44)
            .background(Color(hex: 0x1C1C1F), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1))
            .padding(.top, 64)
            Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Background photo

private struct BackgroundPickerSheet: View {
    let ridePhotos: [RidePhoto]
    let hasPhoto: Bool
    var onPick: (UIImage?) -> Void
    @State private var item: PhotosPickerItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Background photo").font(.system(size: 20, weight: .bold)).foregroundStyle(.white).padding(.top, 24)
                if !ridePhotos.isEmpty {
                    Text("FROM THIS RIDE").font(.system(size: 11, weight: .semibold)).tracking(1).foregroundStyle(CV.muted)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                        ForEach(ridePhotos) { p in
                            Button { onPick(RidePhotoStore.shared.image(p)?.downsized(maxSide: 2048)) } label: {
                                Color.clear.aspectRatio(1, contentMode: .fit)
                                    .overlay { if let img = RidePhotoStore.shared.image(p) { Image(uiImage: img).resizable().scaledToFill() } }
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                PhotosPicker(selection: $item, matching: .images) {
                    row("photo.on.rectangle", "Choose from library")
                }
                if hasPhoto {
                    Button { onPick(nil) } label: { row("xmark.circle", "Remove photo") }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
        }
        .environment(\.colorScheme, .dark)
        .onChange(of: item) { _, it in
            Task {
                guard let it, let d = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: d) else { return }
                onPick(img.downsized(maxSide: 2048))
            }
        }
    }

    private func row(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).frame(width: 24)
            Text(title).font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
            Spacer()
        }
        .padding(.horizontal, 14).frame(height: 52)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
