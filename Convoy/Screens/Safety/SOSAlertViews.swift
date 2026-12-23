// SOSAlertViews.swift — someone needs help: the banner over every screen and the page behind it.
// Also the "your ride has started" banner, which shares the same place at the top.
import SwiftUI
import MapKit

struct GroupRideBanners: View {
    @Environment(AppState.self) private var app
    private var sos: SOSAlertStore { .shared }

    var body: some View {
        VStack(spacing: 8) {
            // The ride map shows it under the turn instruction, which stays readable.
            if let a = sos.banner, app.path.last != .rideNav { SOSBanner(a: a) }
            if let id = app.startedRidePrompt, let ride = app.rides.first(where: { $0.id == id }), app.path.last != .rideNav { started(ride) }
        }
        .padding(.horizontal, 12).padding(.top, 6)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: sos.banner?.id)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: app.startedRidePrompt)
    }

    private func started(_ ride: Ride) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "flag.2.crossed.fill").font(.headline).foregroundStyle(Hue.ember)
                .frame(width: 44, height: 44).background(Hue.ember.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("\(ride.title) has started").font(.headline).foregroundStyle(CV.text).lineLimit(2)
                Text("You choose whether to share your location").font(.subheadline).foregroundStyle(CV.muted).lineLimit(2)
            }
            Spacer(minLength: 4)
            Button("Join") { app.startedRidePrompt = nil; app.startRide(id: ride.id); app.push(.rideNav) }
                .font(.subheadline.bold()).foregroundStyle(CV.onAccent)
                .padding(.horizontal, 18).frame(minHeight: 44).background(Hue.ember, in: Capsule())
            Button { app.startedRidePrompt = nil } label: {
                Image(systemName: "xmark").font(.subheadline.bold()).foregroundStyle(CV.muted).frame(width: 36, height: 44)
            }
            .accessibilityLabel("Not now")
        }
        .buttonStyle(.plain)
        .padding(12)
        .rideGlass(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// "Asha needs help". Solid red, never glass: nothing behind it may distract from it.
struct SOSBanner: View {
    let a: SOSAlert
    private var sos: SOSAlertStore { .shared }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "sos").font(.headline.weight(.black)).foregroundStyle(.white)
                .frame(width: 44, height: 44).background(.white.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text("\(a.name) needs help").font(.headline).foregroundStyle(.white).lineLimit(2)
                Text(a.coordinate == nil ? "Position not known yet" : "Position from \(a.positionAge())")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.85))
            }
            Spacer(minLength: 4)
            Button("Open") { sos.shown = a }
                .font(.subheadline.bold()).foregroundStyle(CV.danger)
                .padding(.horizontal, 16).frame(minHeight: 44).background(.white, in: Capsule())
            Button { sos.putAway(a.id) } label: {
                Image(systemName: "xmark").font(.subheadline.bold()).foregroundStyle(.white.opacity(0.9)).frame(width: 36, height: 44)
            }
            .accessibilityLabel("Hide this banner")
        }
        .buttonStyle(.plain)
        .padding(12)
        .background(CV.danger, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityElement(children: .contain)
    }
}

struct SOSAlertView: View {
    let alert: SOSAlert
    @Environment(\.dismiss) private var dismiss

    /// The server no longer lists it: they tapped "I'm safe", or the SOS was closed.
    private var hasEnded: Bool { !SOSAlertStore.shared.alerts.contains { $0.id == alert.id } }

    private var ended: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(CV.green)
            Text("\(alert.name)'s SOS has ended").font(.title2.bold()).multilineTextAlignment(.center)
            Text("They no longer need help through Convoy.").font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.top, 80)
        .accessibilityElement(children: .combine)
    }

    private var distance: String? {
        guard let c = alert.coordinate, let me = LocationService.shared.currentLocation else { return nil }
        let now = Date()
        let d = RiderDistance.between(
            .init(coord: Coord(me.coordinate), accuracy: me.horizontalAccuracy, age: now.timeIntervalSince(me.timestamp)),
            // The age is shown next to it, so an older position still gives a useful distance to ride to.
            .init(coord: Coord(c), accuracy: alert.accuracy ?? 50, age: 0))
        return d.text.map { $0 == "Nearby" ? "Very close to you" : "\($0) from you, in a straight line" }
    }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 20)) { _ in
                ScrollView {
                    if hasEnded { ended } else { VStack(alignment: .leading, spacing: 18) {
                        if let c = alert.coordinate {
                            Map(position: .constant(.region(.init(center: c, latitudinalMeters: 1_200, longitudinalMeters: 1_200)))) {
                                Marker(alert.name, systemImage: "sos", coordinate: c).tint(.red)
                                if let r = alert.accuracy, r > 20 { MapCircle(center: c, radius: r).foregroundStyle(.red.opacity(0.15)) }
                                UserAnnotation()
                            }
                            .frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(alert.name) needs help").font(.title2.bold())
                            Text(alert.coordinate == nil ? "Convoy doesn't have a position yet. Call them."
                                                         : "Position from \(alert.positionAge())").font(.body).foregroundStyle(.secondary)
                            if let distance { Text(distance).font(.body).foregroundStyle(.secondary) }
                        }
                        if let c = alert.coordinate {
                            Button {
                                let item = MKMapItem(placemark: MKPlacemark(coordinate: c)); item.name = alert.name
                                item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
                            } label: { Label("Directions to \(alert.name)", systemImage: "arrow.triangle.turn.up.right.diamond.fill").frame(maxWidth: .infinity, minHeight: 34) }
                                .buttonStyle(.borderedProminent).tint(.white).foregroundStyle(.black)
                            ShareLink(item: String(format: "%@ needs help. Last position: %.5f, %.5f https://maps.apple.com/?q=%.5f,%.5f", alert.name, c.latitude, c.longitude, c.latitude, c.longitude)) {
                                Label("Share the position", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 34)
                            }
                            .buttonStyle(.bordered)
                        }
                        Button { if let u = URL(string: "tel://112") { UIApplication.shared.open(u) } } label: {
                            Label("Call 112", systemImage: "phone.fill").frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(.borderedProminent).tint(.red)
                        Text("Stop somewhere safe before you use your phone.").font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(20) }
                }
            }
            .navigationTitle("SOS").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
        .onAppear { SOSAlertStore.shared.putAway(alert.id) }
        .onDisappear { if SOSAlertStore.shared.shown?.id == alert.id { SOSAlertStore.shared.shown = nil } }
        .task { while !Task.isCancelled { await SOSAlertStore.shared.refresh(); try? await Task.sleep(for: .seconds(20)) } }
    }
}
