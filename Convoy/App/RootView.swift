// RootView.swift
import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    // The Convoy cinematic brand animation plays on app launch
    @State private var isPlayingOpeningAnimation = true

    private var session: AccountSession { .shared }
    private static let isTesting = ProcessInfo.processInfo.arguments.contains("-skipAnimation")
        || ProcessInfo.processInfo.arguments.contains("-pushRoute")
        || ProcessInfo.processInfo.arguments.contains("-initialTabDiscover")
        || ProcessInfo.processInfo.arguments.contains("-mainPhase")

    var body: some View {
        ZStack {
            // Main app content. The account session (server-checked) picks the root, so a
            // signed-out phone never flashes Home and a signed-in one never flashes Welcome.
            switch session.stage {
            case .resolving:
                CV.bg.ignoresSafeArea()
            case .onboarding:
                OnboardingFlow()
            case .ready:
                MainShell()
            }

            #if DEBUG
            // A Debug build pointed at staging says so on every screen.
            if SupabaseManager.isUsingNonProductionBackend {
                VStack {
                    Text("STAGING").font(.caption2.weight(.heavy)).foregroundStyle(.black)
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(Color.yellow))
                        .accessibilityLabel("Connected to the staging server")
                    Spacer()
                }
                .allowsHitTesting(false)
            }
            #endif

            // Cinematic Brand Launch Animation
            if isPlayingOpeningAnimation {
                ConvoyOpeningAnimationView {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        isPlayingOpeningAnimation = false
                    }
                }
                .transition(.opacity)
                .zIndex(999)
            } else if session.stage == .resolving {
                ProgressView().tint(CV.muted).zIndex(998)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: session.stage)
        .alert("Account deleted", isPresented: Binding(
            get: { session.deletionNotice != nil },
            set: { if !$0 { session.deletionNotice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.deletionNotice ?? "")
        }
        .onAppear {
            // Read the weather while the opening animation plays, so Home has it ready.
            if app.phase == .main { WeatherService.shared.warmUp() }
            LandingArtCache.warmUp()
            if Self.isTesting {
                isPlayingOpeningAnimation = false
            }
        }
        .task {
            session.onForcedSignOut = { await app.signOut() }
            #if DEBUG
            if Self.isTesting {
                session.forceStage(app.phase == .main ? .ready : .onboarding(.welcome))
                return
            }
            #endif
            await session.resolve(localOnboarded: app.phase == .main)
        }
        .onChange(of: session.stage) { old, stage in
            // Coming out of sign-up or sign-in the app is already in the foreground, so the scene-phase
            // refresh below won't run: connect the live channels (ride changes, SOS) and load data now.
            var justSignedIn = app.phase != .main
            if case .onboarding = old { justSignedIn = true }
            Task {
                await apply(stage)
                if stage == .ready, justSignedIn { await app.refreshEverything(force: true) }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, app.phase == .main else { return }
            Task { await app.refreshEverything(force: true) }
        }
        .onOpenURL { url in
            Task { await handleDeepLink(url) }
        }
    }

    private func handleDeepLink(_ url: URL) async {
        guard url.scheme?.lowercased() == "convoy" else { return }
        guard app.phase == .main else { return }

        let host = url.host?.lowercased() ?? ""
        let parts = url.pathComponents.filter { $0 != "/" }
        // Links carried by push notifications (some have no path).
        if ["ride-details", "crew-detail", "notifications"].contains(host) {
            app.openNotificationLink(url)
            return
        }
        guard let payload = parts.first, !payload.isEmpty else { return }

        switch host {
        case "details":
            app.tab = .ride
            app.popToRoot()
            if let first = app.rides.first {
                app.push(.rideDetails(first.id))
            }

        case "friend":
            // convoy://friend/<handle> → open Add Friend with the handle already searched.
            app.tab = .crew
            app.crewSegment = .friends
            app.popToRoot()
            app.pendingUserSearch = payload.replacingOccurrences(of: "@", with: "")
            app.push(.userSearch(.friends))

        case "crew":
            // Same as Join Ride: show the code, the rider confirms with one tap.
            app.tab = .crew
            app.popToRoot()
            app.push(.joinCrew(payload))

        case "ride":
            switch await app.joinRideByCode(payload) {
            case .joined(let id):
                app.tab = .ride
                app.popToRoot()
                app.push(.rideDetails(id))
            case .requestPending:
                app.tab = .ride
                app.popToRoot()
                app.push(.joinCode(payload)) // ✅ Pass the code
            case .failed:
                app.tab = .ride
                app.popToRoot()
                app.push(.joinCode(payload)) // ✅ Pass the code
            }

        default: break
        }
    }
}

// Onboarding lives in Screens/Onboarding/NewRider/OnboardingFlow.swift.

extension RootView {
    /// Keeps AppState in step with the account session.
    fileprivate func apply(_ stage: AuthStage) async {
        switch stage {
        case .resolving:
            break
        case .ready:
            if let id = session.account?.id { app.backendUserId = id }
            if app.phase != .main {
                if let row = session.profile {
                    // Returning rider on a fresh install: Home opens as them, from the server.
                    app.completeOnboarding(name: row.display_name, handle: row.username,
                                           imageData: row.avatar_data.flatMap { Data(base64Encoded: $0) })
                } else {
                    app.phase = .main
                }
            }
        case .onboarding:
            // The server no longer has a session for this phone (signed out, revoked or deleted
            // elsewhere): clear what the last rider left here before the next one starts.
            if app.phase == .main { await app.signOut() }
        }
    }
}

#Preview("Full app") {
    RootView()
        .environment(AppState())
        .preferredColorScheme(.dark)
}
