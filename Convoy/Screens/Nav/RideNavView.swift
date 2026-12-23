// RideNavView.swift
import SwiftUI
import MapKit
import CoreLocation

// MARK: - Navigation

struct RideNavView: View {
    @Environment(AppState.self) private var app
    private let locationService = LocationService.shared
    @State private var liveLocationManager = RideLiveLocationManager.shared

    enum Alert: Equatable {
        case none
        case stopAdded(ViaStop)
        case rerouting
    }
    enum Panel: Equatable { case none, endRide }
    /// One sheet at a time; the map and the turn banner stay usable above the smaller ones.
    enum NavSheet: Identifiable {
        case riders, nearby, consent, sos, sosAlert(SOSAlert)
        var id: String {
            switch self {
            case .riders: "riders"; case .nearby: "nearby"; case .consent: "consent"; case .sos: "sos"
            case .sosAlert(let a): a.id.uuidString
            }
        }
    }
    enum Phase { case riding, arriving, arrived }

    @State private var alert: Alert = .none
    @State private var panel: Panel = .none
    @State private var phase: Phase = .riding
    @State private var sheet: NavSheet?
    @State private var nearby = NearbyStopsModel()
    @State private var detour: DetourState?
    @State private var detourTask: Task<Void, Never>?
    /// Stops still ahead on the route being ridden.
    @State private var viaStops: [ViaStop] = []

    @State private var isSheetExpanded = false
    @State private var isVoiceMuted = false
    // Ride menu and settings shared with the free ride (RideHUD).
    @State private var showMenu = false
    @State private var takingPhoto = false
    @AppStorage(RideAlertPrefs.quietKey) private var quietUpdates = true
    @AppStorage(RideAlertPrefs.importantKey) private var importantAlerts = true
    @AppStorage("ride.mapStyle") private var mapStyle = 0
    @AppStorage("ride.buildings3D") private var buildings3D = true

    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var isTrackingUser = true
    @State private var hasAutoCenteredOnConvoy = false
    @State private var navSteps: [NavStep] = []
    @State private var currentStepIndex = 0
    @State private var announcedThresholds: Set<String> = []
    @State private var offRouteTask: Task<Void, Never>? = nil
    @State private var isRerouting = false
    /// Along-route progress to each turn (nil until a road route is loaded).
    @State private var navProgress: NavProgress?
    /// The planned route is an estimate and Apple Maps couldn't give real turns: no turn prompts.
    @State private var isApproximateRoute = false
    private var session: ActiveRideSession { .shared }
    private var rally: RallyCoordinator { .shared }

    // MARK: Computed data

    private var currentRide: Ride? {
        app.activeRide ?? app.openRides.first
    }

    private var destinationName: String {
        if let ride = currentRide, !ride.place.isEmpty { return ride.place }
        if !app.draft.to.isEmpty { return app.draft.to.components(separatedBy: ",")[0] }
        return "Destination"
    }

    private var destinationCoordinate: CLLocationCoordinate2D? {
        currentRide?.plan.endCoord?.cl ?? app.draft.endCoord?.cl
    }

    private var startCoordinate: CLLocationCoordinate2D? {
        currentRide?.plan.startCoord?.cl ?? app.draft.startCoord?.cl
    }

    private var currentSpeedKmh: Int {
        // 0 unless you're really moving (GPS drift while parked never shows as speed).
        RideRecorder.shared.liveSpeedKmh(locationService.currentLocation)
    }

    private var remainingDistanceMeters: Double {
        if locationService.remainingDistance > 0 { return locationService.remainingDistance }
        guard let loc = locationService.currentLocation,
              let dest = destinationCoordinate else {
            return currentRide?.plan.selected?.rawDistance
                ?? app.draft.selected?.rawDistance ?? 0
        }
        return loc.distance(from: CLLocation(latitude: dest.latitude, longitude: dest.longitude))
    }

    private static let newsTransition = AnyTransition.scale(scale: 0.7, anchor: .leading).combined(with: .opacity)

    /// Group alerts belong to the active group ride, and an SOS always comes first.
    private var shownWarning: RallyCoordinator.RallyWarning? {
        guard phase == .riding, session.lifecyclePhase == nil || session.lifecyclePhase == .active,
              SOSAlertStore.shared.banner == nil else { return nil }
        return rally.activeBanner
    }

    /// About 12 seconds before the next turn (at least 150 m) the rider needs the instruction and nothing else.
    private var turnIsClose: Bool {
        guard phase == .riding, currentStepIndex < navSteps.count, let v = locationService.currentLocation?.speed, v > 1.5 else { return false }
        return distanceToStep(navSteps[currentStepIndex]) < max(150, v * 12)
    }

    var body: some View {
        ZStack {
            liveNavigationMap

            VStack(spacing: 0) {
                topTurnBanner.padding(.top, 6).padding(.horizontal, 12)

                if let a = SOSAlertStore.shared.banner {
                    SOSBanner(a: a).padding(.horizontal, 12).padding(.top, 8)
                }

                // One line for the group: normally a small pill, and for a few seconds the news itself.
                HStack(spacing: 8) {
                    if let card = session.currentCard {
                        RideEventCard(item: card, actionTitle: cardActionTitle(card),
                                      onAction: { handleCardAction(card) }, onDismiss: { session.dismissCard() })
                            .transition(Self.newsTransition)
                    } else if let warning = shownWarning {
                        RallyBannerView(warning: warning, onOpen: { rally.dismissBanner(); sheet = .riders },
                                        onDismiss: { rally.dismissBanner() })
                            .transition(Self.newsTransition)
                    } else {
                    if let lifecyclePhase = session.lifecyclePhase, lifecyclePhase != .active, currentRide != nil {
                        RideLifecycleBadge(phase: lifecyclePhase)
                    }
                    if isGroupRide { ConvoyGroupPill(ride: currentRide, me: app.backendUserId) { sheet = .riders } }
                    // Sharing is shown when it needs a look; the live state is part of the riders sheet.
                    if currentRide != nil, !isGroupRide || session.trackingStatus != .live {
                        Button { sheet = isGroupRide ? .riders : nil } label: { TrackingStatusChip(status: session.trackingStatus) }
                            .buttonStyle(.plain).disabled(!isGroupRide)
                    }
                    if isApproximateRoute {
                        Label("Approximate route · no turn-by-turn", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Hue.honey)
                            .padding(.horizontal, 10).frame(height: 30)
                            .rideGlass(Capsule())
                    }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16).padding(.top, 8)

                Spacer()

                if let detour {
                    DetourCard(state: detour, isGroup: isGroupRide,
                               onConfirm: { confirmDetour(tellGroup: $0) },
                               onRetry: { previewDetour(detour.stop, kind: detour.kind) },
                               onCancel: cancelDetour)
                        .padding(.horizontal, 12).padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if phase != .arrived {
                    HStack(alignment: .bottom) {
                        speedBadge
                        Spacer()
                        sideControls
                    }
                    .padding(.horizontal, 16).padding(.bottom, 14)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    navBottomBar
                }
            }

            if alert != .none {
                VStack {
                    alertView.padding(.top, 136).padding(.horizontal, 16)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            if phase == .arrived {
                VStack {
                    Spacer()
                    arrivedPanel.padding(.horizontal, 16).padding(.bottom, 34)
                }
                .ignoresSafeArea(edges: .bottom)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if panel == .endRide {
                endRideDialog.transition(.scale(scale: 0.96).combined(with: .opacity))
            }

            if isRerouting {
                VStack {
                    HStack(spacing: 8) {
                        ProgressView().tint(.white).scaleEffect(0.75)
                        Text("Rerouting…")
                            .cvText(13, .semibold, inter: true)
                    }
                    .padding(.horizontal, 14).frame(height: 36)
                    .rideGlass(Capsule())
                    .padding(.top, 130)
                    Spacer()
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: isSheetExpanded)
        .animation(.snappy(duration: 0.25), value: panel)
        .animation(.snappy(duration: 0.25), value: alert)
        .animation(.snappy(duration: 0.25), value: isRerouting)
        .animation(.snappy(duration: 0.3), value: RallyCoordinator.shared.activeBanner?.id)
        .animation(.snappy(duration: 0.3), value: session.currentCard?.id)
        .animation(.snappy(duration: 0.3), value: SOSAlertStore.shared.banner?.id)
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .background(SwipeBackEnabler())
        .rideMenuSheet(isPresented: $showMenu) { navMenuContent }
        .sheet(item: $sheet, onDismiss: askAboutSharing) { which in
            switch which {
            case .riders: ConvoyRidersSheet(ride: currentRide) { id in
                if let r = liveLocationManager.otherRidersLocations[id] { sheet = nil; focusOnRider(r) }
            }
            case .nearby: NearbyStopsSheet(model: nearby, destination: destinationCoordinate.map(Coord.init)) { place in
                sheet = nil
                previewDetour(ViaStop(name: place.name, coord: place.coord), kind: place.category.stopKind)
            }
            case .consent: ShareLocationSheet(rideTitle: currentRide?.title ?? "this ride", riders: session.groupSize) { share in
                sheet = nil
                Task { await session.setLocationSharing(share) }
            }
            case .sos: SOSSheet().presentationDragIndicator(.visible).presentationCornerRadius(32)
            case .sosAlert(let a): SOSAlertView(alert: SOSAlertStore.shared.alerts.first { $0.id == a.id } ?? a)
            }
        }
        .onChange(of: session.needsSharingAnswer, initial: true) { _, _ in askAboutSharing() }
        .onChange(of: turnIsClose, initial: true) { _, close in rally.turnIsClose = close }
        .onDisappear { rally.turnIsClose = false }
        .onChange(of: SOSAlertStore.shared.shown?.id, initial: true) { _, id in
            if id != nil, let a = SOSAlertStore.shared.shown { showMenu = false; sheet = .sosAlert(a) }
        }
        .animation(.snappy(duration: 0.3), value: detour?.stop.id)
        .fullScreenCover(isPresented: $takingPhoto) {
            CameraCapture { data in
                takingPhoto = false
                guard let data else { return }
                app.captureRidePhoto(data, rideId: currentRide?.id)
            }
            .ignoresSafeArea()
        }
        .onAppear {
            session.isNavVisible = true
            session.markFeedSeen()
            if let r = currentRide {
                // Returning from another screen never restarts an active session.
                // Never start the official session if this ride is in meetup/return-home/completed.
                let lp = RideLifecycleManager.shared.snapshot
                let blockedByLifecycle = lp?.rideId == r.id && (lp?.phase == .returnHome || lp?.phase == .completed)
                if !(session.isActive && session.rideId == r.id), !blockedByLifecycle {
                    app.startRide(id: r.id)
                }
            } else {
                locationService.startNavigationTracking()
            }
            setupConfirmedRoute()
        }
        .onDisappear {
            detourTask?.cancel()
            // Leaving the map does NOT stop the ride (GPS and sharing belong to the session).
            session.isNavVisible = false
        }
        .onChange(of: locationService.currentLocation) { _, newLocation in
            if let loc = newLocation { processRealLocationUpdate(loc) }
        }
        .onChange(of: locationService.currentHeading) { _, newHeading in
            if isTrackingUser, let loc = locationService.currentLocation {
                updateCamera(location: loc, heading: newHeading)
            }
        }
        .onChange(of: liveLocationManager.otherRidersLocations) { _, newMap in
            guard !newMap.isEmpty, !liveLocationManager.visibleRiders.isEmpty else { return }
            let ownLoc = locationService.currentLocation
            let isSimulatorOrFar = ownLoc == nil ||
                (newMap.values.first.map { ownLoc!.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) > 50_000 } ?? false)
            if isSimulatorOrFar && !hasAutoCenteredOnConvoy {
                hasAutoCenteredOnConvoy = true
                focusOnConvoy()
            }
        }
        .onChange(of: locationService.isOffRoute) { _, off in
            if off {
                offRouteTask?.cancel()
                offRouteTask = Task {
                    try? await Task.sleep(for: .seconds(4))
                    // Keep trying while still off route (no signal, or Apple had no route): a new route
                    // clears "off route", which cancels this task.
                    var first = true
                    while !Task.isCancelled, locationService.isOffRoute {
                        await reroute(announce: first)
                        first = false
                        try? await Task.sleep(for: .seconds(15))
                    }
                }
            } else {
                offRouteTask?.cancel()
            }
        }
    }

    // MARK: - Route setup

    private func setupConfirmedRoute() {
        // Rerouted or with stops added earlier on this ride: carry on with that, not with the original plan.
        if let ride = currentRide, let saved = RideRoute.load(ride.id), saved.coords.count > 1 {
            locationService.setRoute(saved.coords.map(\.cl))
            navSteps = saved.steps
            viaStops = saved.stops
            loadProgress(route: saved.coords, steps: saved.steps)
            if let loc = locationService.currentLocation { updateCamera(location: loc, heading: locationService.currentHeading) }
            return
        }
        viaStops = zip(currentRide?.plan.stops ?? app.draft.stops, currentRide?.plan.stopCoords ?? app.draft.stopCoords)
            .map { ViaStop(name: $0, coord: $1, planned: true) }
        let selectedRoute = currentRide?.plan.selected ?? app.draft.selected
        let isEstimate = selectedRoute?.isEstimate ?? false
        if let route = selectedRoute {
            locationService.setRoute(route.coords.map(\.cl))
            // Estimated (straight-line corridor) routes have no real turns.
            navSteps = isEstimate ? [] : route.steps
            loadProgress(route: route.coords, steps: navSteps)
        }
        if navSteps.isEmpty,
           let start = startCoordinate ?? locationService.currentLocation?.coordinate,
           let end = destinationCoordinate {
            Task {
                let req = MKDirections.Request()
                req.source = MKMapItem(placemark: MKPlacemark(coordinate: start))
                req.destination = MKMapItem(placemark: MKPlacemark(coordinate: end))
                req.transportType = .automobile
                if let res = try? await MKDirections(request: req).calculate(),
                   let r = res.routes.first {
                    await MainActor.run {
                        self.locationService.setRoute(r.polyline.coords)
                        self.navSteps = r.steps.compactMap(NavStep.from)
                        self.loadProgress(route: r.polyline.coords.map(Coord.init), steps: self.navSteps)
                        self.isApproximateRoute = false
                    }
                } else {
                    await MainActor.run { self.isApproximateRoute = isEstimate }
                }
            }
        }
        if let loc = locationService.currentLocation {
            updateCamera(location: loc, heading: locationService.currentHeading)
        } else if let sc = startCoordinate {
            cameraPosition = .region(MKCoordinateRegion(
                center: sc, span: .init(latitudeDelta: 0.02, longitudeDelta: 0.02)))
        }
    }

    private func loadProgress(route: [Coord], steps: [NavStep]) {
        let p = NavProgress(route: route, steps: steps)
        navProgress = p.isUsable ? p : nil
        currentStepIndex = 0
        announcedThresholds.removeAll()
    }

    // MARK: - Location processing

    private func processRealLocationUpdate(_ loc: CLLocation) {
        if isTrackingUser { updateCamera(location: loc, heading: locationService.currentHeading) }

        if currentStepIndex < navSteps.count {
            if var progress = navProgress, progress.maneuverS.count == navSteps.count {
                // Along-the-road distance to the turn; the next instruction only appears once this
                // turn point has actually been passed.
                progress.update(Coord(loc.coordinate))
                navProgress = progress
                while currentStepIndex + 1 < navSteps.count, progress.hasPassed(currentStepIndex) {
                    let straight = loc.distance(from: CLLocation(latitude: navSteps[currentStepIndex].coordinate.lat,
                                                                 longitude: navSteps[currentStepIndex].coordinate.lon))
                    guard straight < 40 || (progress.distanceToManeuver(currentStepIndex) ?? 0) < -25 else { break }
                    withAnimation { currentStepIndex += 1 }
                }
                if let d = progress.distanceToManeuver(currentStepIndex) {
                    announceManeuver(step: navSteps[currentStepIndex], index: currentStepIndex, distanceMeters: max(0, d))
                }
            } else {
                let step = navSteps[currentStepIndex]
                let target = CLLocation(latitude: step.coordinate.lat, longitude: step.coordinate.lon)
                let dist = loc.distance(from: target)
                announceManeuver(step: step, index: currentStepIndex, distanceMeters: dist)
                if dist < 30, currentStepIndex + 1 < navSteps.count {
                    withAnimation { currentStepIndex += 1 }
                }
            }
        }

        if let dest = destinationCoordinate {
            let d = loc.distance(from: CLLocation(latitude: dest.latitude, longitude: dest.longitude))
            if d < 40 && phase == .riding {
                withAnimation { phase = .arrived }
                NavigationVoice.shared.speak("You have arrived at \(destinationName).")
            } else if d < 150 && phase == .riding {
                withAnimation { phase = .arriving }
            }
        }
    }

    private func announceManeuver(step: NavStep, index: Int, distanceMeters: Double) {
        let buckets: [(Double, String)] = [
            (500, "In 500 meters,"),
            (200, "In 200 meters,"),
            (50, ""),
        ]
        for (threshold, prefix) in buckets {
            let key = "\(index)_\(Int(threshold))"
            if distanceMeters < threshold, distanceMeters >= threshold - 120,
               !announcedThresholds.contains(key) {
                announcedThresholds.insert(key)
                let text = prefix.isEmpty ? step.instructions : "\(prefix) \(step.instructions)"
                NavigationVoice.shared.speak(text)
                return
            }
        }
    }

    private func updateCamera(location: CLLocation, heading: CLHeading?) {
        let trueHeading = heading?.trueHeading ?? heading?.magneticHeading ?? 0
        let camera = MapCamera(
            centerCoordinate: location.coordinate,
            distance: 400,
            heading: trueHeading >= 0 ? trueHeading : 0,
            pitch: 55)
        withAnimation(.easeInOut(duration: 0.4)) { cameraPosition = .camera(camera) }
    }

    private func recentreOnUser() {
        isTrackingUser = true
        if let loc = locationService.currentLocation {
            updateCamera(location: loc, heading: locationService.currentHeading)
        }
    }

    private func focusOnRider(_ rider: RiderLiveLocation) {
        isTrackingUser = false
        withAnimation(.easeInOut(duration: 0.5)) {
            cameraPosition = .region(MKCoordinateRegion(
                center: rider.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
            ))
        }
    }

    private func focusOnConvoy() {
        isTrackingUser = false
        var coords: [CLLocationCoordinate2D] = []
        if let loc = locationService.currentLocation?.coordinate {
            let isNearConvoyOrDest = destinationCoordinate.map {
                CLLocation(latitude: loc.latitude, longitude: loc.longitude).distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude)) < 150_000
            } ?? true
            if isNearConvoyOrDest {
                coords.append(loc)
            }
        }
        coords.append(contentsOf: liveLocationManager.otherRiders.map(\.coordinate))
        if let dest = destinationCoordinate {
            coords.append(dest)
        }
        guard !coords.isEmpty else { return }

        if coords.count == 1, let c = coords.first {
            withAnimation(.easeInOut(duration: 0.5)) {
                cameraPosition = .region(MKCoordinateRegion(center: c, span: .init(latitudeDelta: 0.02, longitudeDelta: 0.02)))
            }
            return
        }

        var minLat = coords[0].latitude
        var maxLat = coords[0].latitude
        var minLon = coords[0].longitude
        var maxLon = coords[0].longitude

        for c in coords {
            minLat = min(minLat, c.latitude)
            maxLat = max(maxLat, c.latitude)
            minLon = min(minLon, c.longitude)
            maxLon = max(maxLon, c.longitude)
        }

        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(
            latitudeDelta: max(0.015, (maxLat - minLat) * 1.4),
            longitudeDelta: max(0.015, (maxLon - minLon) * 1.4)
        )
        withAnimation(.easeInOut(duration: 0.5)) {
            cameraPosition = .region(MKCoordinateRegion(center: center, span: span))
        }
    }

    // MARK: - Reroute

    /// Back onto the planned route: a detour to a point on the plan just ahead, then the rest of the
    /// plan, so the chosen style and planned stops are kept. Only when the plan is nearly over (or no
    /// detour could be found) does it fall back to the fastest route to the destination.
    private func reroute(announce: Bool = true) async {
        guard let dest = destinationCoordinate,
              let current = locationService.currentLocation?.coordinate else { return }
        await MainActor.run {
            isRerouting = true
            if announce { NavigationVoice.shared.speak("Rerouting.") }
        }

        let plan = locationService.routePolyline.map(Coord.init)
        let planSteps = navSteps
        let progress = locationService.routeProgressIndex
        let stops = RouteDetour.remaining(viaStops, route: plan, progress: progress, rider: Coord(current))
        if let join = RouteDetour.rejoin(route: plan, progress: progress, rider: Coord(current), stops: stops),
           let detour = await Self.directions(from: current, to: plan[join].cl) {
            let merged = RerouteJoin.merge(detour: detour.coords, detourSteps: detour.steps,
                                           route: plan, steps: planSteps, rejoinIndex: join)
            applyRoute(merged.route, steps: merged.steps, stops: stops)
            return
        }
        // Straight to the destination only when no stop would be lost by it. Otherwise the route stays and
        // the next try (every 15 s while off route) may work.
        if stops.isEmpty, let direct = await Self.directions(from: current, to: dest) {
            applyRoute(direct.coords, steps: direct.steps, stops: [])
        } else {
            isRerouting = false
        }
    }

    private func applyRoute(_ route: [Coord], steps: [NavStep], stops: [ViaStop]) {
        locationService.setRoute(route.map(\.cl))
        navSteps = steps
        viaStops = stops
        loadProgress(route: route, steps: steps)
        isApproximateRoute = false
        isRerouting = false
        if let id = currentRide?.id, session.isActive { RideRoute(coords: route, steps: steps, stops: stops).save(id) }
    }

    // MARK: - Stops on the way

    private func askAboutSharing() {
        guard session.needsSharingAnswer, sheet == nil, !showMenu else { return }
        sheet = .consent
    }

    /// A menu row that opens another sheet: the menu has to be gone first.
    private func afterMenu(_ next: @escaping () -> Void) {
        showMenu = false
        Task { try? await Task.sleep(for: .milliseconds(450)); next() }
    }

    private static func leg(_ a: Coord, _ b: Coord) async -> RouteLeg? {
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: a.cl))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b.cl))
        req.transportType = .automobile
        guard let r = try? await MKDirections(request: req).calculate().routes.first else { return nil }
        return RouteLeg(coords: r.polyline.coords.map(Coord.init), steps: r.steps.compactMap(NavStep.from),
                        meters: r.distance, seconds: r.expectedTravelTime)
    }

    private func plannedDetour(_ stop: ViaStop) async -> DetourPreview? {
        guard let loc = locationService.currentLocation else { return nil }
        let route = locationService.routePolyline.map(Coord.init), progress = locationService.routeProgressIndex, rider = Coord(loc.coordinate)
        return await RouteDetour.plan(place: stop, route: route, steps: navSteps, progress: progress, rider: rider,
                                      stops: RouteDetour.remaining(viaStops, route: route, progress: progress, rider: rider),
                                      directions: Self.leg)
    }

    /// Works out what the stop would do to the route and shows it. Nothing changes yet.
    private func previewDetour(_ stop: ViaStop, kind: StopKind) {
        detourTask?.cancel()
        detour = .working(stop, kind)
        detourTask = Task {
            let p = await plannedDetour(stop)
            guard !Task.isCancelled, detour?.stop.id == stop.id else { return }
            if let p { detour = .ready(p, kind); show(p.changed + [p.riderAt]) } else { detour = .failed(stop, kind) }
        }
    }

    private func cancelDetour() {
        detourTask?.cancel()
        detour = nil
        recentreOnUser()
    }

    private func confirmDetour(tellGroup: Bool) {
        guard case .ready(let shown, let kind) = detour else { return }
        detour = .working(shown.stop, kind)
        detourTask?.cancel()
        detourTask = Task {
            // Worked out again from where the rider is now: they kept riding while they read the card.
            guard let p = await plannedDetour(shown.stop), !Task.isCancelled else {
                if !Task.isCancelled { detour = .failed(shown.stop, kind) }
                return
            }
            let kept = RouteDetour.remaining(viaStops, route: locationService.routePolyline.map(Coord.init),
                                             progress: locationService.routeProgressIndex, rider: p.riderAt)
            applyRoute(p.route, steps: p.steps, stops: kept + [p.stop])
            detour = nil
            if tellGroup {
                session.addStop(StopPlace(name: p.stop.name, address: "", coordinate: p.stop.coord.cl), kind: kind)
            }
            alert = .stopAdded(p.stop)
            recentreOnUser()
            try? await Task.sleep(for: .seconds(8))
            if alert == .stopAdded(p.stop) { alert = .none }
        }
    }

    private func removeStop(_ stop: ViaStop) {
        alert = .none
        guard let loc = locationService.currentLocation else { return }
        isRerouting = true
        Task {
            let route = locationService.routePolyline.map(Coord.init), progress = locationService.routeProgressIndex, rider = Coord(loc.coordinate)
            let left = RouteDetour.remaining(viaStops, route: route, progress: progress, rider: rider)
            if let r = await RouteDetour.without(stop, route: route, steps: navSteps, progress: progress, rider: rider, stops: left, directions: Self.leg) {
                applyRoute(r.route, steps: r.steps, stops: left.filter { $0.id != stop.id })
                if let mine = session.sharedStops.first(where: { $0.addedBy == app.backendUserId && $0.name == stop.name }) { session.removeStop(mine.id) }
            } else {
                isRerouting = false
                session.warn("Couldn't take the stop out", "Your route hasn't changed. Try again with a connection.")
            }
        }
    }

    private func show(_ coords: [Coord]) {
        guard let a = coords.map(\.lat).min(), let b = coords.map(\.lat).max(),
              let c = coords.map(\.lon).min(), let d = coords.map(\.lon).max() else { return }
        isTrackingUser = false
        withAnimation(.easeInOut(duration: 0.5)) {
            // Extra room below, where the card is.
            cameraPosition = .region(.init(center: .init(latitude: (a + b) / 2 - (b - a) * 0.25, longitude: (c + d) / 2),
                                           span: .init(latitudeDelta: max(0.01, (b - a) * 2.2), longitudeDelta: max(0.01, (d - c) * 1.5))))
        }
    }

    private static func directions(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) async
        -> (coords: [Coord], steps: [NavStep])? {
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
        req.transportType = .automobile
        guard let r = try? await MKDirections(request: req).calculate().routes.first else { return nil }
        return (r.polyline.coords.map(Coord.init), r.steps.compactMap(NavStep.from))
    }

    // MARK: - Map

    private var liveNavigationMap: some View {
        Map(position: $cameraPosition) {
            if let loc = locationService.currentLocation {
                Annotation("You", coordinate: loc.coordinate) {
                    ZStack {
                        Circle().fill(CV.route.opacity(0.25)).frame(width: 48, height: 48)
                        Circle().fill(.white).frame(width: 24, height: 24)
                            .shadow(color: .black.opacity(0.4), radius: 4)
                        Circle().fill(CV.route).frame(width: 18, height: 18)
                        if let h = locationService.currentHeading, h.trueHeading >= 0 {
                            Image(systemName: "location.north.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .rotationEffect(.degrees(h.trueHeading))
                        }
                    }
                }
            }

            ForEach(liveLocationManager.visibleRiders) { rider in
                Annotation(rider.name, coordinate: rider.coordinate) {
                    ConvoyRiderMapMarker(
                        rider: rider,
                        avatarData: currentRide?.riders.first(where: { $0.id == rider.userId })?.avatarData,
                        freshness: liveLocationManager.freshness(of: rider.userId),
                        status: rally.displayStatus[rider.userId]
                    )
                    .onTapGesture {
                        focusOnRider(rider)
                    }
                }
            }

            if !locationService.routePolyline.isEmpty {
                if locationService.routeProgressIndex > 0 {
                    MapPolyline(coordinates: Array(locationService.routePolyline.prefix(locationService.routeProgressIndex + 1)))
                        .stroke(Color.gray.opacity(0.7), lineWidth: 7)
                }
                if locationService.routeProgressIndex < locationService.routePolyline.count - 1 {
                    MapPolyline(coordinates: Array(locationService.routePolyline.suffix(from: locationService.routeProgressIndex)))
                        .stroke(CV.route, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                    MapPolyline(coordinates: Array(locationService.routePolyline.suffix(from: locationService.routeProgressIndex)))
                        .stroke(Color.white.opacity(0.4), lineWidth: 2)
                }
            }

            if let dest = destinationCoordinate {
                Annotation(destinationName, coordinate: dest) {
                    ZStack {
                        Circle().fill(CV.accent).frame(width: 32, height: 32)
                            .overlay(Circle().strokeBorder(.white, lineWidth: 2.5))
                            .shadow(color: CV.accent.opacity(0.5), radius: 6)
                        Image(systemName: "flag.checkered")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }

            if case .ready(let p, _) = detour {
                MapPolyline(coordinates: p.changed.map(\.cl))
                    .stroke(Hue.ember, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round, dash: [2, 12]))
            }
            if let detour, !viaStops.contains(where: { $0.id == detour.stop.id }) {
                Marker(detour.stop.name, systemImage: detour.kind.symbol, coordinate: detour.stop.coord.cl).tint(Hue.ember)
            }
            ForEach(viaStops) { s in
                Marker(s.name, systemImage: "mappin", coordinate: s.coord.cl).tint(Hue.ember)
            }

            ForEach(session.sharedStops.filter { s in !viaStops.contains { $0.name == s.name } }) { s in
                Annotation(s.name, coordinate: s.coordinate) {
                    Button { previewDetour(ViaStop(name: s.name, coord: Coord(s.coordinate)), kind: s.stopKind) } label: { sharedStopPin(s) }
                        .buttonStyle(.plain).accessibilityHint("Shows the detour to this stop")
                }
            }

            ForEach(SOSAlertStore.shared.alerts) { a in
                if let c = a.coordinate { Marker("\(a.name) · SOS", systemImage: "sos", coordinate: c).tint(.red) }
            }
        }
        .mapStyle(RideHUD.mapStyle(mapStyle, buildings3D: buildings3D, poi: .including([.gasStation, .restaurant])))
        .ignoresSafeArea()
        .simultaneousGesture(
            DragGesture().onChanged { _ in isTrackingUser = false }
        )
    }

    private func sharedStopPin(_ s: SharedStop) -> some View {
        let mine = s.addedBy == app.backendUserId
        return VStack(spacing: 3) {
            VStack(alignment: .leading, spacing: 0) {
                Text(s.name).cvText(12, .semibold, color: .white, inter: true).lineLimit(1)
                Text(mine ? "Your stop" : "Added by \(s.addedByName)")
                    .cvText(10, color: .white.opacity(0.65), inter: true).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(navPanel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Image(systemName: s.stopKind.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.black)
                .frame(width: 34, height: 34)
                .background(ActiveRideSession.hue(for: s.stopKind), in: Circle())
                .overlay(Circle().strokeBorder(.white, lineWidth: 2))
        }
    }

    private func focus(on stop: SharedStop) {
        isTrackingUser = false
        withAnimation(.easeInOut(duration: 0.5)) {
            cameraPosition = .region(MKCoordinateRegion(center: stop.coordinate,
                                                        span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)))
        }
    }

    private func cardActionTitle(_ card: RideFeedItem) -> String? {
        switch card.action {
        case .showStop: return "Show"
        case .showRider: return "View"
        case .openRiders: return "Riders"
        case .none: return nil
        }
    }

    private func handleCardAction(_ card: RideFeedItem) {
        switch card.action {
        case .showStop(let id): if let s = session.sharedStops.first(where: { $0.id == id }) { focus(on: s) }
        case .showRider(let id): if let r = liveLocationManager.otherRidersLocations[id] { focusOnRider(r) }
        case .openRiders: sheet = .riders
        case .none: break
        }
        session.dismissCard()
    }

    // MARK: - Turn banner

    @ViewBuilder
    private var topTurnBanner: some View {
        switch phase {
        case .riding:
            if alert == .none {
                if currentStepIndex < navSteps.count {
                    let step = navSteps[currentStepIndex]
                    let distToStep = distanceToStep(step)
                    let nextSub = currentStepIndex + 1 < navSteps.count
                        ? "Then: " + navSteps[currentStepIndex + 1].instructions
                        : "Towards \(destinationName)"
                    AppleMapsTopBanner(
                        symbol: step.symbol,
                        tint: .white,
                        distance: formatManeuverDistance(distToStep),
                        instruction: step.instructions,
                        subInstruction: nextSub,
                        onBack: { app.pop() })
                } else {
                    AppleMapsTopBanner(
                        symbol: "arrow.triangle.turn.up.right.diamond.fill",
                        tint: .white,
                        distance: "Ahead",
                        instruction: "Proceed to the route",
                        subInstruction: "Towards \(destinationName)",
                        onBack: { app.pop() })
                }
            }
        case .arriving:
            AppleMapsTopBanner(
                symbol: "flag.fill",
                tint: amberC,
                distance: "Arriving",
                instruction: "Approaching \(destinationName)",
                subInstruction: "Destination is ahead on your route",
                onBack: { app.pop() })
            .onTapGesture { withAnimation { phase = .arrived } }
        case .arrived:
            AppleMapsTopBanner(
                symbol: "flag.checkered",
                tint: CV.green,
                distance: "Arrived",
                instruction: destinationName,
                subInstruction: "Route completed successfully",
                onBack: { app.pop() })
        }
    }

    private func distanceToStep(_ step: NavStep) -> Double {
        if let p = navProgress, p.maneuverS.count == navSteps.count,
           let i = navSteps.firstIndex(where: { $0.id == step.id }), let d = p.distanceToManeuver(i) {
            return max(0, d)
        }
        guard let loc = locationService.currentLocation else { return step.distance }
        let c = step.coordinate.cl
        return loc.distance(from: CLLocation(latitude: c.latitude, longitude: c.longitude))
    }

    private func formatManeuverDistance(_ meters: Double) -> String {
        if meters < 50 { return "Now" }
        if meters < 1000 { return "\(Int(meters) / 10 * 10) m" }
        return String(format: "%.1f km", meters / 1000)
    }

    // MARK: - Bottom sheet

    private var arrivalTimeString: String {
        let remainingSeconds = (remainingDistanceMeters / 1000 / 45) * 3600
        let arrival = Date().addingTimeInterval(remainingSeconds)
        let f = DateFormatter()
        f.dateFormat = "h:mm"
        return f.string(from: arrival)
    }

    private var durationStat: (value: String, unit: String) {
        let mins = max(1, Int(ceil((remainingDistanceMeters / 1000) / 45 * 60)))
        if mins >= 60 { return (String(format: "%d:%02d", mins / 60, mins % 60), "hrs") }
        return ("\(mins)", "min")
    }

    private var distanceStat: (value: String, unit: String) {
        let m = remainingDistanceMeters
        if m >= 1000 {
            let km = m / 1000
            return km >= 10
                ? (String(format: "%.0f", km), "km")
                : (String(format: "%.1f", km), "km")
        }
        return ("\(max(1, Int(m)))", "m")
    }

    private func shareETA() {
        let text = "Convoy ETA: arriving at \(destinationName) around \(arrivalTimeString) (\(durationStat.value) \(durationStat.unit) · \(distanceStat.value) \(distanceStat.unit) left)."
        let av = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let root = scene.windows.first?.rootViewController {
            root.present(av, animated: true)
        }
    }

    // MARK: - Ride HUD (shared style with the free ride)

    private var isGroupRide: Bool { (currentRide?.acceptedRiders.count ?? 1) > 1 }
    private var ridersOnMap: Int { max(currentRide?.acceptedRiders.count ?? 1, liveLocationManager.visibleRiders.count + 1) }

    private var navStats: [RideStat] {
        [RideStat(value: arrivalTimeString, label: "arrival"),
         RideStat(value: durationStat.value, label: durationStat.unit),
         RideStat(value: distanceStat.value, label: distanceStat.unit)]
    }

    private var navBottomBar: some View {
        RideBottomBar(isPaused: RideRecorder.shared.isPaused, stats: navStats,
                      onPause: {
                          if RideRecorder.shared.isPaused { RideRecorder.shared.resume() } else { RideRecorder.shared.pause() }
                      },
                      onMenu: { showMenu = true })
    }

    /// Current speed, in the same card style as the rest of the ride screen.
    private var speedBadge: some View {
        // Re-read every second so the speed drops to 0 when you stop, even if no new fix arrives.
        TimelineView(.periodic(from: .now, by: 1)) { _ in speedFace }
    }

    private var speedFace: some View {
        VStack(spacing: 0) {
            Text("\(currentSpeedKmh)")
                .font(.system(size: 34, weight: .heavy, design: .rounded)).monospacedDigit()
                .foregroundStyle(CV.text).contentTransition(.numericText())
                .lineLimit(1).minimumScaleFactor(0.6)
            Text("km/h").cvText(12, .bold, color: CV.route, inter: true)
        }
        .frame(width: 84, height: 84)
        .rideGlass(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(currentSpeedKmh) kilometres per hour")
    }

    private var sideControls: some View {
        VStack(spacing: 12) {
            if !isTrackingUser {
                RideSideButton(symbol: "location.fill", tint: CV.route, label: "Re-centre on me") { recentreOnUser() }
            }
            if !liveLocationManager.visibleRiders.isEmpty {
                RideSideButton(symbol: "person.3.fill", label: "Show the group") { focusOnConvoy() }
            }
            RideSideButton(symbol: isVoiceMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           tint: isVoiceMuted ? CV.muted : CV.text,
                           label: isVoiceMuted ? "Turn voice guidance on" : "Mute voice guidance") { toggleVoice() }
            RideMusicButton()
            RideSOSButton { sheet = .sos }
        }
    }

    private func toggleVoice() {
        isVoiceMuted.toggle()
        NavigationVoice.shared.isMuted = isVoiceMuted
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    private var endTitle: String { !isGroupRide ? "End ride" : isOrganiser ? "End for everyone" : "Leave ride" }

    @ViewBuilder private var navMenuContent: some View {
        RideMenuHeader(stats: navStats) { afterMenu { sheet = .sos } }
        RideMenuSection {
            RideMenuRow(symbol: "fuelpump", title: "Fuel, repair, food and more") { afterMenu { sheet = .nearby } }
            ForEach(viaStops) { stop in
                RideMenuDivider()
                RideMenuRow(symbol: "mappin.slash", title: "Skip \(stop.name)") { showMenu = false; removeStop(stop) }
            }
            if isGroupRide || !liveLocationManager.visibleRiders.isEmpty {
                RideMenuDivider()
                RideMenuRow(symbol: "person.3", title: "Riders", trailing: "\(ridersOnMap)") { afterMenu { sheet = .riders } }
            }
        }
        RideMenuSection {
            RideMenuRow(symbol: "clock.arrow.circlepath", title: "Share ETA") { showMenu = false; shareETA() }
            RideMenuDivider()
            if let url = RideHUD.shareURL(locationService.currentLocation?.coordinate) {
                ShareLink(item: url, subject: Text("My location"),
                          message: Text("I'm riding to \(destinationName) with Convoy. This is where I am right now.")) {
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
        RideMenuSection {
            RideMenuToggle(symbol: "speaker.wave.2", title: "Voice guidance", subtitle: "Spoken turns and alerts",
                           isOn: Binding(get: { !isVoiceMuted }, set: { on in if on == isVoiceMuted { toggleVoice() } }))
        }
        if isGroupRide {
            RideMenuSection {
                RideMenuToggle(symbol: "bell.slash", title: "Quiet group updates", subtitle: "Small news stays in Convoy riders", isOn: $quietUpdates)
                RideMenuDivider()
                RideMenuToggle(symbol: "exclamationmark.bubble", title: "Important group alerts", subtitle: "When somebody drops away", isOn: $importantAlerts)
            }
        }
        RideMapStyleSection(style: $mapStyle, buildings3D: $buildings3D)
        RideEndButton(title: endTitle) { showMenu = false; panel = .endRide }
    }

    // MARK: - Alert view

    @ViewBuilder
    private var alertView: some View {
        switch alert {
        case .none:
            EmptyView()
        case .stopAdded(let stop):
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(Hue.ember)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Stop added").font(.headline).foregroundStyle(CV.text)
                    Text(stop.name).font(.subheadline).foregroundStyle(CV.muted).lineLimit(1)
                }
                Spacer(minLength: 4)
                Button("Undo") { removeStop(stop) }
                    .font(.subheadline.bold()).foregroundStyle(CV.text).buttonStyle(.plain)
                    .padding(.horizontal, 16).frame(minHeight: 44).background(.white.opacity(0.14), in: Capsule())
            }
            .padding(14)
            .rideGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
        case .rerouting:
            HStack(spacing: 10) {
                ProgressView().tint(.white)
                Text("Rerouting to \(destinationName)…")
                    .cvText(13, .semibold, inter: true)
                Spacer()
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .rideGlass(Capsule())
        }
    }

    /// Measures the ride actually ridden (distance, moving time, top speed) for stats and leaderboards.
    private func startRecording() {
        guard let ride = app.upcomingRide else { return }
        let start = ride.plan.from.components(separatedBy: ",").first ?? ride.plan.from
        let isHost = (ride.organiserId != nil && ride.organiserId == app.backendUserId) || ride.organiser == "you"
        RideRecorder.shared.begin(rideId: ride.id, title: ride.title, startName: start,
                                  riderCount: ride.acceptedRiders.count, isHost: isHost)
    }

    // MARK: - Arrived panel

    private var arrivedPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "flag.checkered.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(CV.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("You Have Arrived!")
                        .cvText(17, .bold, inter: true)
                    Text("Completed ride to \(destinationName)")
                        .cvText(13, color: CV.text.opacity(0.6), inter: true)
                }
                Spacer()
            }
            Button {
                if let ride = app.upcomingRide {
                    let isOrganiser = ride.organiser == "you" || ride.organiser.lowercased() == app.displayName.lowercased()
                    Task {
                        await app.completeRide(id: ride.id, isGroupClosure: isOrganiser)
                    }
                } else {
                    app.push(.rideComplete)
                }
            } label: {
                Text("Complete Ride & Summary")
                    .cvText(15, .bold, color: CV.onAccent, inter: true)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(CV.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(18)
        .navCard(26)
    }

    // MARK: - End ride

    /// The session knows the organiser from the server; fall back to the ride record.
    private var isOrganiser: Bool {
        if session.isActive, session.rideId == currentRide?.id { return session.isOrganiser }
        return currentRide.map { ActiveRideSession.isOrganiser($0, me: app.backendUserId) } ?? false
    }

    private var endRideDialog: some View {
        let organiser = isOrganiser
        let title = !isGroupRide ? "End your ride?" : organiser ? "End the ride for everyone?" : "Leave the ride?"
        let detail = !isGroupRide ? "This saves your ride to \(destinationName) and stops GPS tracking."
            : organiser ? "Every rider's navigation and location sharing stops, and everyone gets the ride summary."
            : "You'll stop navigating and sharing your location. The group carries on without you."
        return RideEndCard(title: title, message: detail,
                           tiles: RideEndTile.fromRecording(startedAt: session.startedAt),
                           confirmTitle: endTitle,
                           confirmColor: organiser || !isGroupRide ? Color(hex: 0xFF5F5F) : Color(hex: 0x8A5A12),
                           busy: session.phase == .ending, error: session.endError,
                           onConfirm: {
                               if RideRecorder.shared.isPaused { RideRecorder.shared.resume() }
                               finish()
                           },
                           onCancel: { session.endError = nil; panel = .none })
    }

    /// Organiser (by account id) ends the ride for everyone; any other rider only leaves.
    private func finish() {
        guard let ride = currentRide else { panel = .none; app.pop(); return }
        if !session.isActive || session.rideId != ride.id || !session.sharesLive {
            // No session, or a ride that only exists on this phone (never synced): finish locally.
            panel = .none
            Task { await app.completeRide(id: ride.id, isGroupClosure: false) }
            return
        }
        Task {
            if isOrganiser {
                await session.endForEveryone()
            } else {
                await session.leave()
            }
            if session.endError == nil { panel = .none }
        }
    }
}

// MARK: - RideStartingView

struct RideStartingView: View {
    @Environment(AppState.self) private var app
    @State private var count = 3

    private var startingRide: Ride? { app.activeRide ?? app.openRides.first }
    private var rideTitle: String {
        startingRide?.title ?? app.draft.effectiveName
    }
    private var rideDistance: String {
        startingRide?.distance ?? app.draft.distanceText(app.draft.style)
    }
    private var rideDuration: String {
        startingRide?.duration ?? app.draft.durationText(app.draft.style)
    }

    var body: some View {
        DesignCanvas {
            ScreenBackground()
            Circle().strokeBorder(CV.accent, lineWidth: 6).frame(width: 140, height: 140)
                .overlay(
                    Text("\(count)")
                        .cvText(92, .bold, inter: true)
                        .contentTransition(.numericText())
                )
                .at(126, 150)
            Text("Starting your ride")
                .cvText(26, .semibold, inter: true)
                .frame(width: 393).at(0, 318)
            Text("\(rideTitle) · \(rideDistance)")
                .cvText(14, color: CV.text.opacity(0.6), inter: true)
                .frame(width: 393).at(0, 356)
            VStack(alignment: .leading, spacing: 0) {
                check("Route loaded", "\(rideDistance) · about \(rideDuration)").padding(.top, 16)
                check("Location", LocationService.shared.locationStatusText, ok: gpsCheckOK).padding(.top, 16)
                check("Turn-by-turn maneuvers", "Real-time navigation ready").padding(.top, 16)
            }
            .padding(.horizontal, 16)
            .frame(width: 353, height: 232, alignment: .topLeading)
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(CV.separator, lineWidth: 1))
            .at(20, 404)
            Button { app.pop() } label: {
                Text("Cancel")
                    .cvText(17, .semibold, inter: true)
                    .frame(width: 353, height: 56)
                    .background(CV.elevated, in: Capsule())
            }
            .buttonStyle(.plain)
            .at(20, 750)
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .task {
            // The ride was chosen on its details screen; only fall back when nothing is active.
            if app.activeRide == nil, let ride = app.openRides.first {
                app.startRide(id: ride.id)
            }
            for n in [2, 1] {
                try? await Task.sleep(for: .seconds(1))
                withAnimation { count = n }
            }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            app.path.removeLast()
            app.push(.rideNav)
        }
    }

    private var gpsCheckOK: Bool {
        let q = LocationService.shared.locationQuality
        return q == .live || q == .searching || q == .notDetermined
    }

    private func check(_ t: String, _ s: String, ok: Bool = true) -> some View {
        HStack(spacing: 12) {
            Image(systemName: ok ? "checkmark" : "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(ok ? CV.success : .orange)
                .frame(width: 26, height: 26)
                .background((ok ? CV.success : .orange).opacity(0.22), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(t).cvText(15, .bold, inter: true)
                Text(s).cvText(12, color: CV.text.opacity(0.55), inter: true)
            }
        }
    }
}

