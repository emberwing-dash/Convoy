// RideHUD.swift — the ride-screen building blocks shared by the free ride and turn-by-turn navigation,
// so both look and behave the same: bottom bar, side buttons, the ride menu and the end-ride card.
import SwiftUI
import MapKit

enum RideHUD {
    static let panel = Color(hex: 0x1C1C1E)
    static let sheet = Color(hex: 0x1C1C1E)

    /// The rider's map style choice (shared by both ride screens).
    static func mapStyle(_ choice: Int, buildings3D: Bool, poi: PointOfInterestCategories = .excludingAll) -> MapStyle {
        let elevation: MapStyle.Elevation = buildings3D ? .realistic : .flat
        switch choice {
        case 1: return .hybrid(elevation: elevation, pointsOfInterest: poi)
        case 2: return .imagery(elevation: elevation)
        default: return .standard(elevation: elevation, emphasis: .muted, pointsOfInterest: poi)
        }
    }

    static func clock(_ s: Int) -> String {
        s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    static func open(_ url: String) {
        if let u = URL(string: url) { UIApplication.shared.open(u) }
    }

    static func shareURL(_ c: CLLocationCoordinate2D?) -> URL? {
        guard let c else { return nil }
        return URL(string: "https://maps.apple.com/?ll=\(c.latitude),\(c.longitude)&q=My%20location")
    }
}

extension View {
    /// Glass for anything that floats over the ride map. Darker than plain glass, so white text
    /// stays readable over a bright map in the sun; solid when the rider asked for less transparency.
    func rideGlass<S: Shape>(_ shape: S) -> some View { modifier(RideGlass(shape: shape)) }
}

private struct RideGlass<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var solid

    func body(content: Content) -> some View {
        Group {
            if solid {
                content.background(RideHUD.panel, in: shape)
            } else if #available(iOS 26.0, *) {
                content.glassEffect(.regular.tint(.black.opacity(0.55)), in: shape)
            } else {
                content
                    .background(.black.opacity(0.45), in: shape)
                    .background(.ultraThinMaterial, in: shape)
                    .overlay(shape.stroke(.white.opacity(0.16), lineWidth: 1))
            }
        }
        .contentShape(shape)
        .environment(\.colorScheme, .dark)
    }
}

struct RideStat: Hashable {
    var value: String
    var label: String
}

/// One number with its label, used in the bottom bar and the menu header.
struct RideStatView: View {
    var stat: RideStat
    var body: some View {
        VStack(spacing: 2) {
            Text(stat.value).font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(CV.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(stat.label).cvText(12, .medium, color: CV.muted, inter: true).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Pause/resume, the key numbers, and the handle that opens the ride menu (tap or swipe up).
struct RideBottomBar: View {
    var isPaused: Bool
    var stats: [RideStat]
    var onPause: () -> Void
    var onMenu: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button(action: onPause) {
                Image(systemName: isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 24, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 64, height: 64)
                    .background(isPaused ? CV.success.opacity(0.85) : Color(hex: 0x8C5A44), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1))
            }
            .buttonStyle(PressScale())
            .sensoryFeedback(.impact(weight: .medium), trigger: isPaused)
            .accessibilityLabel(isPaused ? "Resume recording" : "Pause recording")

            HStack(spacing: 0) { ForEach(stats, id: \.self) { RideStatView(stat: $0) } }
                .contentShape(Rectangle())
                .onTapGesture(perform: onMenu)

            Button(action: onMenu) {
                Image(systemName: "chevron.up").font(.system(size: 15, weight: .bold)).foregroundStyle(CV.muted)
                    .frame(width: 34, height: 64)
            }
            .accessibilityLabel("Ride options")
        }
        .padding(.leading, 10).padding(.trailing, 6).padding(.vertical, 10)
        .rideGlass(Capsule())
        .gesture(DragGesture(minimumDistance: 20).onEnded { if $0.translation.height < -30 { onMenu() } })
        .padding(.horizontal, 12).padding(.bottom, 4)
    }
}

/// The big red SOS button.
struct RideSOSButton: View {
    var size: CGFloat = 68
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: size * 0.38, weight: .bold)).foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(CV.red, in: Circle())
                .shadow(color: CV.red.opacity(0.45), radius: 12, y: 4)
        }
        .buttonStyle(PressScale())
        .accessibilityLabel("SOS")
    }
}

/// A square glass control on the right edge of the map (music, voice, riders, re-centre).
struct RideSideButton: View {
    var symbol: String
    var tint: Color = CV.text
    var label: String
    var action: () -> Void
    var body: some View {
        Button(action: action) { RideSideButtonFace(symbol: symbol, tint: tint) }
            .buttonStyle(PressScale())
            .accessibilityLabel(label)
    }
}

struct RideSideButtonFace: View {
    var symbol: String
    var tint: Color = CV.text
    var body: some View {
        Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(tint)
            .frame(width: 56, height: 56)
            .rideGlass(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// Music apps, opened over the ride (GPS keeps recording in the background).
struct RideMusicButton: View {
    var body: some View {
        Menu {
            Button { RideHUD.open("music://") } label: { Label("Apple Music", systemImage: "music.note") }
            Button { RideHUD.open("spotify://") } label: { Label("Spotify", systemImage: "headphones") }
        } label: { RideSideButtonFace(symbol: "music.note") }
        .accessibilityLabel("Music")
    }
}

// MARK: - Ride menu

struct RideMenuSection<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct RideMenuDivider: View {
    var body: some View { Rectangle().fill(CV.separator).frame(height: 1).padding(.leading, 60) }
}

struct RideMenuLabel: View {
    var symbol: String
    var title: String
    var trailing: String? = nil
    var tint: Color = CV.text
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 21)).foregroundStyle(tint).frame(width: 30)
            Text(title).cvText(17, .medium, color: tint, inter: true)
            Spacer()
            if let trailing { Text(trailing).cvText(15, color: CV.muted, inter: true) }
        }
        .padding(.horizontal, 16).frame(height: 58)
        .contentShape(Rectangle())
    }
}

struct RideMenuRow: View {
    var symbol: String
    var title: String
    var trailing: String? = nil
    var tint: Color = CV.text
    var action: () -> Void
    var body: some View {
        Button(action: action) { RideMenuLabel(symbol: symbol, title: title, trailing: trailing, tint: tint) }
            .buttonStyle(.plain)
    }
}

struct RideMenuToggle: View {
    var symbol: String
    var title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 21)).foregroundStyle(CV.text).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).cvText(17, .medium, inter: true)
                if let subtitle { Text(subtitle).cvText(13, color: CV.muted, inter: true) }
            }
            Spacer()
            Toggle(title, isOn: $isOn).labelsHidden().tint(CV.success)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

/// Map style picker and 3D buildings, as one menu section.
struct RideMapStyleSection: View {
    @Binding var style: Int
    @Binding var buildings3D: Bool
    var body: some View {
        RideMenuSection {
            HStack(spacing: 14) {
                Image(systemName: "square.3.layers.3d").font(.system(size: 21)).foregroundStyle(CV.text).frame(width: 30)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Map style").cvText(17, .medium, inter: true)
                    Picker("Map style", selection: $style) {
                        Text("Standard").tag(0); Text("Hybrid").tag(1); Text("Satellite").tag(2)
                    }
                    .pickerStyle(.segmented)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            RideMenuDivider()
            RideMenuToggle(symbol: "building.2", title: "3D buildings", isOn: $buildings3D)
        }
    }
}

/// Header of the ride menu: three numbers and SOS.
struct RideMenuHeader: View {
    var stats: [RideStat]
    var onSOS: () -> Void
    var body: some View {
        HStack(spacing: 0) {
            ForEach(stats, id: \.self) { RideStatView(stat: $0) }
            RideSOSButton(size: 58, action: onSOS).padding(.leading, 8)
        }
        .padding(.vertical, 6)
    }
}

/// The big red button at the bottom of the menu.
struct RideEndButton: View {
    var title: String = "End ride"
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "stop.fill")
                .cvText(18, .bold, color: .white, inter: true)
                .frame(maxWidth: .infinity).frame(height: 60)
                .background(CV.danger.opacity(0.92), in: Capsule())
        }
        .buttonStyle(PressScale())
        .padding(.top, 4)
    }
}

extension View {
    /// Presents a ride menu sheet in the shared style.
    func rideMenuSheet<C: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> C) -> some View {
        sheet(isPresented: isPresented) {
            ScrollView {
                VStack(spacing: 12) { content() }
                    .padding(.horizontal, 16).padding(.top, 34).padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .preferredColorScheme(.dark)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationBackground(RideHUD.sheet)
            .presentationCornerRadius(34)
        }
    }
}

// MARK: - End card

struct RideEndTile: Hashable {
    var symbol: String
    var hue: Color
    var title: String
    var value: String
}

/// "End your ride?" with the ride's numbers, a red confirm and a calm way back.
struct RideEndCard: View {
    var title: String
    var message: String
    var tiles: [RideEndTile]
    var confirmTitle: String
    var confirmColor: Color = Color(hex: 0xFF5F5F)
    var busy: Bool
    var error: String? = nil
    var onConfirm: () -> Void
    var onCancel: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
                .onTapGesture { if !busy { onCancel() } }
            VStack(spacing: 18) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(LinearGradient(colors: [Color(hex: 0xFF9F0A), Color(hex: 0xFF453A)], startPoint: .top, endPoint: .bottom))
                VStack(spacing: 6) {
                    Text(title).cvText(26, .bold, inter: true).multilineTextAlignment(.center)
                    Text(message).cvText(15, color: CV.muted, inter: true).multilineTextAlignment(.center)
                }
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
                    ForEach(tiles, id: \.self) { tile($0) }
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .cvText(13, .semibold, color: CV.warning, inter: true)
                        .multilineTextAlignment(.center)
                }
                VStack(spacing: 10) {
                    Button(action: onConfirm) {
                        Group {
                            if busy { ProgressView().tint(.white) } else { Text(confirmTitle).cvText(18, .bold, color: .white, inter: true) }
                        }
                        .frame(maxWidth: .infinity).frame(height: 56)
                        .background(confirmColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(PressScale())
                    .disabled(busy)
                    Button(action: onCancel) {
                        Text("Continue riding").cvText(18, .semibold, inter: true)
                            .frame(maxWidth: .infinity).frame(height: 56)
                            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(PressScale())
                    .disabled(busy)
                }
            }
            .padding(20)
            .background(Color(hex: 0x2A2A2E).opacity(0.96), in: RoundedRectangle(cornerRadius: 32, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
            .padding(.horizontal, 14)
        }
    }

    private func tile(_ t: RideEndTile) -> some View {
        VStack(spacing: 8) {
            Image(systemName: t.symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(t.hue)
            Text(t.title).cvText(14, color: CV.muted, inter: true)
            Text(t.value).cvText(20, .bold, inter: true).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 18)
        .background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

extension RideEndTile {
    /// Distance, duration, average and top speed from the ride recording.
    static func fromRecording(startedAt: Date?) -> [RideEndTile] {
        let t = RideRecorder.shared.session?.totals ?? RideMath.Totals()
        let avg = t.movingS > 0 ? t.distanceM / t.movingS * 3.6 : 0
        let elapsed = Int(Date.now.timeIntervalSince(RideRecorder.shared.session?.startedAt ?? startedAt ?? .now))
        return [
            RideEndTile(symbol: "location.north.fill", hue: Color(hex: 0x0A84FF), title: "Distance", value: String(format: "%.2f km", t.distanceM / 1000)),
            RideEndTile(symbol: "clock.fill", hue: Color(hex: 0xBF5AF2), title: "Duration", value: RideHUD.clock(elapsed)),
            RideEndTile(symbol: "gauge.with.dots.needle.33percent", hue: Color(hex: 0x32D74B), title: "Avg speed", value: String(format: "%.1f km/h", avg)),
            RideEndTile(symbol: "gauge.with.dots.needle.67percent", hue: Color(hex: 0xFF9F0A), title: "Max speed", value: String(format: "%.1f km/h", t.maxSpeed * 3.6)),
        ]
    }
}

/// The system camera, for a photo during the ride (kept with the ride and shown in its summary).
struct CameraCapture: UIViewControllerRepresentable {
    var onDone: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let c = UIImagePickerController()
        c.sourceType = .camera
        c.delegate = context.coordinator
        return c
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (Data?) -> Void
        init(onDone: @escaping (Data?) -> Void) { self.onDone = onDone }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onDone((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.8))
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onDone(nil) }
    }
}
