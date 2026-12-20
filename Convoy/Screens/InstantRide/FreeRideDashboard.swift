// FreeRideDashboard.swift — the live screen of an instant (free) ride.
//
// Map with your trail, a stats card on top (tap to expand), SOS / music / re-centre on the right,
// and a bottom bar with pause and the key numbers. Tapping the bar opens the ride menu
// (fuel, navigate, share location, photo, fill-up, map style, auto-pause, end ride).
import SwiftUI
import MapKit

struct FreeRideDashboard: View {
    @Environment(AppState.self) private var app
    @State private var camera: MapCameraPosition = InstantRideView.followMe
    @State private var following = true
    @State private var expanded = false
    @State private var showMenu = false
    @State private var showSOS = false
    @State private var confirmEnd = false
    @State private var ending = false
    @State private var picker: PickerRequest?
    @State private var takingPhoto = false
    @AppStorage("ride.autoPause") private var autoPause = true
    @AppStorage("ride.mapStyle") private var mapStyle = 0
    @AppStorage("ride.buildings3D") private var buildings3D = true

    struct PickerRequest: Identifiable { let id = UUID(); var category: String? }

    private var session: ActiveRideSession { .shared }
    private var recorder: RideRecorder { .shared }
    private var location: LocationService { .shared }

    var body: some View {
        ZStack {
            map.ignoresSafeArea()
            if recorder.isPaused {
                Color.black.opacity(0.35).ignoresSafeArea().allowsHitTesting(false)
            }
            VStack(spacing: 0) {
                topBar
                Spacer()
                HStack(alignment: .bottom) {
                    Spacer()
                    sideButtons
                }
                .padding(.horizontal, 16).padding(.bottom, 14)
                bottomBar
            }
            if confirmEnd { endCard.transition(.opacity.combined(with: .scale(scale: 0.96))) }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: expanded)
        .animation(.spring(response: 0.35, dampingFraction: 0.9), value: confirmEnd)
        .rideMenuSheet(isPresented: $showMenu) { menuContent }
        .sheet(item: $picker) { req in
            InstantDestinationSheet(initialCategory: req.category) { item in
                picker = nil
                app.navigateActiveRide(to: item)
            }
        }
        .sheet(isPresented: $showSOS) { SOSSheet() }
        .fullScreenCover(isPresented: $takingPhoto) {
            CameraCapture { data in
                takingPhoto = false
                guard let data else { return }
                app.activeRideMedia.append(RideMediaItem(rideId: app.activeRideID, type: .photo, photoData: data))
            }
            .ignoresSafeArea()
        }
    }

    // MARK: Numbers

    private var totals: RideMath.Totals { recorder.session?.totals ?? RideMath.Totals() }
    /// Live speed: 0 unless you're really moving (GPS drift while parked never shows as speed).
    private var speedKmh: Double { Double(recorder.liveSpeedKmh(location.currentLocation)) }
    private var km: Double { totals.distanceM / 1000 }
    private var avgKmh: Double { totals.movingS > 0 ? totals.distanceM / totals.movingS * 3.6 : 0 }
    private var maxKmh: Double { totals.maxSpeed * 3.6 }
    private var elevation: Int? {
        guard let l = location.currentLocation, l.verticalAccuracy >= 0 else { return nil }
        return Int(l.altitude.rounded())
    }
    private var startedAt: Date { recorder.session?.startedAt ?? session.startedAt ?? .now }
    /// Auto-pause on: the clock shows moving time (it stops while you're stopped). Off: time since the start.
    private var rideSeconds: Int { autoPause ? Int(totals.movingS) : Int(Date.now.timeIntervalSince(startedAt)) }

    /// Range left on a full tank, from the bike in your garage. Nil when the garage doesn't know it.
    private var rangeKm: Int? {
        guard let bike = GarageStore.shared.bikes.first, let tank = bike.tankL, let kmpl = bike.mileageKMPL,
              tank > 0, kmpl > 0 else { return nil }
        return max(0, Int(tank * kmpl - km))
    }

    private func clock(_ s: Int) -> String { RideHUD.clock(s) }

    // MARK: Map

    private var map: some View {
        Map(position: $camera) {
            UserAnnotation()
            // A free ride has no destination. The start is a small "Start" label (never a flag), and the
            // ridden line only appears once you've really moved, so a parked phone draws nothing.
            if totals.distanceM >= 50, totals.path.count > 1, let start = totals.path.first {
                Annotation("Start", coordinate: start.cl) {
                    Text("Start").cvText(11, .bold, color: CV.onAccent, inter: true)
                        .padding(.horizontal, 8).frame(height: 22)
                        .background(.white, in: Capsule())
                        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                }
                .annotationTitles(.hidden)
                MapPolyline(coordinates: totals.path.map(\.cl))
                    .stroke(Color(hex: 0xFF5A4E), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
        }
        .mapStyle(currentMapStyle)
        .mapControls { }
        .onMapCameraChange(frequency: .onEnd) { _ in
            if !camera.followsUserLocation { following = false }
        }
    }

    private var currentMapStyle: MapStyle { RideHUD.mapStyle(mapStyle, buildings3D: buildings3D) }

    // MARK: Top card

    private var topBar: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button { app.pop() } label: {
                        Image(systemName: "chevron.down").font(.system(size: 13, weight: .bold)).foregroundStyle(CV.muted)
                            .frame(width: 30, height: 30).background(CV.fill.opacity(0.6), in: Circle())
                    }
                    .accessibilityLabel("Minimise ride")
                    Text(recorder.isPaused ? "PAUSED" : "FREE RIDE")
                        .cvText(11, .bold, color: recorder.isPaused ? CV.warning : CV.red, tracking: 1.2, inter: true)
                    Spacer()
                    signal
                }
                .padding(.bottom, 6)

                HStack(alignment: .top, spacing: 0) {
                    metric(clock(rideSeconds), unit: nil, label: autoPause ? "Moving" : "Time")
                    VStack(spacing: 2) {
                        HStack(alignment: .lastTextBaseline, spacing: 3) {
                            Text("\(Int(speedKmh.rounded()))")
                                .font(.system(size: 58, weight: .heavy, design: .rounded)).monospacedDigit()
                                .contentTransition(.numericText()).foregroundStyle(CV.text)
                                .lineLimit(1).fixedSize()
                            Text("km/h").cvText(14, .bold, color: CV.route, inter: true).fixedSize()
                        }
                        Text("SPEED").cvText(11, .semibold, color: CV.muted, tracking: 1.6, inter: true)
                    }
                    .frame(minWidth: 130)
                    .layoutPriority(1)
                    metric(String(format: km < 10 ? "%.2f" : "%.1f", km), unit: "km", label: "Distance")
                }

                if expanded {
                    Rectangle().fill(CV.separator).frame(height: 1).padding(.vertical, 12)
                    HStack(spacing: 0) {
                        metric(String(format: "%.1f", avgKmh), unit: "km/h", label: "Avg", small: true)
                        metric(elevation.map { "\($0)" } ?? "–", unit: "m", label: "Elev", small: true)
                        metric(String(format: "%.1f", maxKmh), unit: "km/h", label: "Max", small: true)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                Image(systemName: expanded ? "chevron.compact.up" : "chevron.compact.down")
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(CV.dim)
                    .padding(.top, 6)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 8)
            .background(Color(hex: 0x1C1C1E).opacity(0.88), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .liquidGlass(RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: false)
            .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .onTapGesture { expanded.toggle() }
            .accessibilityHint(expanded ? "Shows fewer stats" : "Shows average, elevation and top speed")
        }
        .padding(.horizontal, 12).padding(.top, 6)
    }

    /// GPS and network quality as words and symbols (no status dots).
    private var signal: some View {
        let status = session.trackingStatus
        return HStack(spacing: 10) {
            HStack(spacing: 4) {
                Text("GPS").cvText(10, .bold, color: CV.dim, tracking: 0.6, inter: true)
                Image(systemName: status.isProblem ? "location.slash.fill" : "location.fill")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(status.isProblem ? CV.danger : CV.success)
            }
            HStack(spacing: 4) {
                Text("NET").cvText(10, .bold, color: CV.dim, tracking: 0.6, inter: true)
                Image(systemName: session.networkAvailable ? "wifi" : "wifi.slash")
                    .font(.system(size: 10, weight: .bold)).foregroundStyle(session.networkAvailable ? CV.success : CV.warning)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(status.label)
    }

    private func metric(_ value: String, unit: String?, label: String, small: Bool = false) -> some View {
        VStack(spacing: 4) {
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(value).font(.system(size: small ? 24 : 28, weight: .bold, design: .rounded)).monospacedDigit()
                    .foregroundStyle(CV.text).lineLimit(1).minimumScaleFactor(0.7)
                if let unit { Text(unit).cvText(12, .bold, color: CV.route, inter: true) }
            }
            Text(label.uppercased()).cvText(10, .semibold, color: CV.muted, tracking: 1.4, inter: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, small ? 0 : 14)
    }

    // MARK: Side buttons

    private var sideButtons: some View {
        VStack(spacing: 14) {
            if !following {
                RideSideButton(symbol: "location.fill", tint: CV.route, label: "Re-centre on me") {
                    withAnimation { camera = InstantRideView.followMe; following = true }
                }
            }
            RideMusicButton()
            RideSOSButton { showSOS = true }
        }
    }

    // MARK: Bottom bar

    private var barStats: [RideStat] {
        [RideStat(value: clock(rideSeconds), label: autoPause ? "moving" : "riding"),
         RideStat(value: String(format: "%.2f", km), label: "km"),
         rangeKm.map { RideStat(value: "~\($0)", label: "km range") } ?? RideStat(value: String(format: "%.0f", avgKmh), label: "avg km/h")]
    }

    private var bottomBar: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            RideBottomBar(isPaused: recorder.isPaused, stats: barStats,
                          onPause: { if recorder.isPaused { recorder.resume() } else { recorder.pause() } },
                          onMenu: { showMenu = true })
        }
    }

    // MARK: Ride menu

    @ViewBuilder private var menuContent: some View {
        RideMenuHeader(stats: [RideStat(value: clock(rideSeconds), label: autoPause ? "moving" : "riding"),
                               RideStat(value: String(format: "%.2f", km), label: "km"),
                               RideStat(value: String(format: "%.0f", maxKmh), label: "max km/h")]) {
            showMenu = false; showSOS = true
        }
        RideMenuSection {
            RideMenuRow(symbol: "fuelpump", title: "Find fuel nearby", trailing: rangeKm.map { "~\($0) km range" }) {
                showMenu = false; picker = PickerRequest(category: "Fuel")
            }
            RideMenuDivider()
            RideMenuRow(symbol: "magnifyingglass", title: "Navigate to a place") {
                showMenu = false; picker = PickerRequest(category: nil)
            }
            RideMenuDivider()
            RideMenuRow(symbol: "cross.case", title: "Nearest hospital") {
                showMenu = false; picker = PickerRequest(category: "Hospital")
            }
        }
        RideMenuSection {
            if let url = RideHUD.shareURL(location.currentLocation?.coordinate) {
                ShareLink(item: url, subject: Text("My location"),
                          message: Text("I'm out on a ride with Convoy. This is where I am right now.")) {
                    RideMenuLabel(symbol: "square.and.arrow.up", title: "Share my location")
                }
                .buttonStyle(.plain)
                RideMenuDivider()
            }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                RideMenuRow(symbol: "camera", title: "Take a photo",
                            trailing: app.activeRideMedia.isEmpty ? nil : "\(app.activeRideMedia.count)") {
                    showMenu = false; takingPhoto = true
                }
                RideMenuDivider()
            }
            RideMenuRow(symbol: "drop", title: "Log a fill-up") { showMenu = false; app.push(.logFillUp) }
        }
        RideMapStyleSection(style: $mapStyle, buildings3D: $buildings3D)
        RideMenuSection {
            RideMenuToggle(symbol: "pause.circle", title: "Auto-pause", subtitle: "Clock stops while you're stopped", isOn: $autoPause)
        }
        RideEndButton { showMenu = false; confirmEnd = true }
    }

    // MARK: End ride

    private var endCard: some View {
        RideEndCard(title: "End your ride?", message: "This saves your ride and stops GPS tracking.",
                    tiles: RideEndTile.fromRecording(startedAt: session.startedAt),
                    confirmTitle: "End ride", busy: ending,
                    onConfirm: {
                        guard !ending, let id = app.activeRideID else { return }
                        ending = true
                        Task {
                            if recorder.isPaused { recorder.resume() }
                            _ = await app.completeRide(id: id)
                        }
                    },
                    onCancel: { confirmEnd = false })
    }
}
