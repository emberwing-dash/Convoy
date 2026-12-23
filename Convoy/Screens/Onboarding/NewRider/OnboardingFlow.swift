// OnboardingFlow.swift
// The new-rider journey: Welcome → three feature pages → account (Sign in with Apple or guest)
// → profile → phone (optional) → Home, where a one-time spotlight tour runs.
// Every step after Welcome can be skipped; a returning rider who signs in goes straight Home.

import SwiftUI

enum OnboardingRoute: Hashable {
    case features
    case account
    case profile
    case phone
    case login
}

struct OnboardingFlow: View {
    @Environment(AppState.self) private var app
    @State private var path: [OnboardingRoute] = []
    private var session: AccountSession { .shared }

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeView(onContinueGuest: start)
                .navigationDestination(for: OnboardingRoute.self) { route in
                    switch route {
                    case .features:
                        FeatureIntroView(onDone: { path.append(.account) })
                    case .account:
                        AccountChoiceView(onBack: pop, onNewRider: openProfile,
                                          onReturning: finishReturning, onLogin: { path.append(.login) })
                    case .login:
                        LoginView(onBack: pop)
                    case .profile:
                        ProfileSetupView(onBack: pop, onLogin: nil) { path.append(.phone) }
                    case .phone:
                        PhoneVerifyView(mode: .onboarding, onDone: finishNewRider)
                    }
                }
        }
        .onAppear(perform: resume)
    }

    private func start() {
        // A rider who finished setup on this phone before (offline) goes straight in.
        if let profile = StorageService.shared.loadUserProfile(), profile.hasCompletedOnboarding {
            app.completeOnboarding(name: profile.displayName, handle: profile.handle, imageData: profile.avatarImageData)
            session.finishOnboarding(isNewRider: false)
            return
        }
        path.append(.features)
    }

    /// Re-opens an interrupted onboarding at the step the server says is next.
    private func resume() {
        guard path.isEmpty, case .onboarding(let step) = session.stage else { return }
        switch step {
        case .profile: openProfile()
        case .phone: path = [.phone]
        default: break
        }
    }

    private func openProfile() {
        if let name = session.appleName,
           app.displayName.trimmingCharacters(in: .whitespaces).isEmpty || app.displayName == "Rider" {
            app.displayName = name
        }
        path.append(.profile)
    }

    private func finishReturning(_ row: ProfileRow) {
        app.backendUserId = row.id
        app.completeOnboarding(name: row.display_name, handle: row.username,
                               imageData: row.avatar_data.flatMap { Data(base64Encoded: $0) })
        session.finishOnboarding(isNewRider: false)
    }

    private func finishNewRider() {
        app.completeOnboarding(name: app.displayName, handle: app.handle, imageData: app.avatarImageData)
        session.finishOnboarding(isNewRider: true)
    }

    private func pop() { if !path.isEmpty { path.removeLast() } }
}

// MARK: - Shared bits

/// Top bar used by the onboarding steps: back (optional), progress, Skip (optional).
struct OnboardingTopBar: View {
    var onBack: (() -> Void)?
    var progress: (index: Int, count: Int)?
    var skipTitle = "Skip"
    var onSkip: (() -> Void)?

    var body: some View {
        HStack(spacing: 12) {
            if let onBack {
                CircleBackButton(action: onBack).accessibilityLabel("Back")
            }
            if let progress {
                HStack(spacing: 5) {
                    ForEach(0..<progress.count, id: \.self) { i in
                        Capsule()
                            .fill(i <= progress.index ? Hue.ember : Color.white.opacity(0.16))
                            .frame(width: i == progress.index ? 22 : 8, height: 4)
                    }
                }
                .animation(.spring(response: 0.35, dampingFraction: 0.85), value: progress.index)
                .accessibilityElement()
                .accessibilityLabel("Step \(progress.index + 1) of \(progress.count)")
            }
            Spacer()
            if let onSkip {
                Button(skipTitle, action: onSkip)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(CV.muted)
                    .padding(.horizontal, 14).frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, 20)
        .frame(minHeight: 48)
    }
}
