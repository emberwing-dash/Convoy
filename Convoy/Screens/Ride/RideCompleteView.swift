// RideCompleteView.swift — `Route.rideComplete`: shown when the rider arrives, before the ride is
// closed. Shows what this phone actually measured so far, then closes the ride into its summary.
import SwiftUI

struct RideCompleteView: View {
    @Environment(AppState.self) private var app
    @State private var closing = false
    @State private var appeared = false

    private var recorder: RideRecorder { RideRecorder.shared }
    private var km: Double { recorder.liveDistanceM / 1000 }
    private var recorded: Bool { recorder.isRecording && km >= 0.1 }
    private var movingS: Int { Int(recorder.session?.totals.movingS ?? 0) }
    private var photoCount: Int { app.activeRideMedia.count }

    var body: some View {
        let dest = app.upcomingRide?.place ?? app.draft.to
        let place = (dest.components(separatedBy: ",").first ?? dest).trimmingCharacters(in: .whitespaces)
        ZStack {
            CV.bg.ignoresSafeArea()
            RadialGradient(colors: [CardInk.ember.opacity(0.22), .clear], center: UnitPoint(x: 0.5, y: 0.2), startRadius: 0, endRadius: 320)
                .ignoresSafeArea()
            VStack(spacing: 0) {
                Spacer(minLength: 40)
                ZStack {
                    Circle().fill(CardInk.ember.opacity(0.14)).frame(width: 150, height: 150)
                        .scaleEffect(appeared ? 1 : 0.6)
                    Circle().fill(CardInk.ember).frame(width: 96, height: 96)
                    Image(systemName: "flag.checkered").font(.system(size: 38, weight: .semibold)).foregroundStyle(.white)
                }
                Text("You made it").cvText(34, .bold, tracking: -0.8, inter: true).padding(.top, 28)
                Text(place.isEmpty ? "Ride finished" : "Arrived at \(place)")
                    .cvText(16, color: CV.text.opacity(0.6), inter: true).multilineTextAlignment(.center).padding(.top, 6)
                    .padding(.horizontal, 30)

                HStack(spacing: 0) {
                    stat(recorded ? RideFormat.km(km) : "—", "km ridden")
                    Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 44)
                    stat(movingS >= 60 ? RideFormat.duration(movingS) : "—", "riding")
                    Rectangle().fill(Color.white.opacity(0.1)).frame(width: 1, height: 44)
                    stat("\(photoCount)", photoCount == 1 ? "photo" : "photos")
                }
                .padding(.vertical, 20)
                .background(CV.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(CV.stroke, lineWidth: 1))
                .padding(.horizontal, 20).padding(.top, 36)

                HStack(spacing: 8) {
                    Image(systemName: recorded ? "location.fill" : "location.slash")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(recorded ? CV.green : CV.muted)
                    Text(recorded ? "Measured from your GPS track" : "Too little GPS distance — this ride won't add to your stats")
                        .cvText(13, color: CV.muted, inter: true).multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 24).padding(.top, 14)

                Spacer()

                Button(action: close) {
                    HStack(spacing: 8) {
                        if closing { ProgressView().tint(CV.onAccent) }
                        Text("See ride summary").cvText(17, .bold, color: CV.onAccent, inter: true)
                    }
                    .frame(maxWidth: .infinity).frame(height: 58)
                    .background(Color(hex: 0xF3EEE2), in: Capsule())
                }
                .buttonStyle(PressScale())
                .disabled(closing)
                .padding(.horizontal, 20).padding(.bottom, 12)
            }
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { withAnimation(.spring(response: 0.6, dampingFraction: 0.6)) { appeared = true } }
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 4) {
            Text(v).font(.system(size: 24, weight: .bold)).monospacedDigit().foregroundStyle(CV.text).lineLimit(1).minimumScaleFactor(0.6)
            Text(l).cvText(12, color: CV.muted, inter: true)
        }
        .frame(maxWidth: .infinity)
    }

    private func close() {
        guard let r = app.upcomingRide else { app.pop(); return }
        let isOrganiser = r.organiser == "you" || r.organiser.lowercased() == app.displayName.lowercased()
        closing = true
        Task {
            let ok = await app.completeRide(id: r.id, isGroupClosure: isOrganiser)
            if !ok { closing = false }
        }
    }
}
