// AccountChoiceView.swift
// Why an account helps, then Sign in with Apple (Apple's own button) or continue as a guest.

import SwiftUI
import AuthenticationServices

struct AccountChoiceView: View {
    var onBack: () -> Void
    var onNewRider: () -> Void
    var onReturning: (ProfileRow) -> Void
    var onLogin: () -> Void

    @State private var rawNonce: String?
    @State private var busy = false
    @State private var error: AuthFailure?
    @State private var conflict: AppleCredential?
    @Environment(AppState.self) private var app
    private var session: AccountSession { .shared }

    var body: some View {
        VStack(spacing: 0) {
            OnboardingTopBar(onBack: onBack)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Your account").cvEyebrow(color: Hue.ember).padding(.top, 12)
                    Text("Keep your rides\nwith you.")
                        .font(.system(size: 34, weight: .bold)).tracking(-1)
                        .foregroundStyle(CV.text).padding(.top, 8)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)

                    Text("Sign in so your rides and crews are saved, even on a new phone.")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(CV.muted)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
                .padding(.horizontal, 24)
            }
            .scrollBounceBehavior(.basedOnSize)

            VStack(spacing: 10) {
                if let error, let text = error.errorDescription {
                    Text(text).font(.footnote).foregroundStyle(CV.warning)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                SignInWithAppleButton(.continue) { request in
                    rawNonce = AppleSignIn.configure(request)
                } onCompletion: { result in
                    handle(result)
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 52)
                .clipShape(Capsule())
                .disabled(busy)
                .overlay { if busy { Capsule().fill(.black.opacity(0.35)); ProgressView().tint(.black) } }
                .accessibilityHint("Creates or opens your Convoy account with your Apple ID")

                Button { onNewRider() } label: { Text("Continue as guest") }
                    .buttonStyle(CVSecondaryButtonStyle())
                    .disabled(busy)

                Button(action: onLogin) {
                    Text("Have a @handle and PIN? ").foregroundStyle(CV.dim)
                    + Text("Log in").foregroundStyle(CV.text).fontWeight(.semibold)
                }
                .font(.footnote)
                .frame(minHeight: 44)
                .disabled(busy)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
        .background { TopoBackground(glow: false) }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .alert("This Apple ID already has an account",
               isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil } })) {
            Button("Use that account", role: .destructive) {
                if let cred = conflict { Task { await run { try await session.switchToApple(cred) { await app.signOut() } } } }
            }
            Button("Stay as guest", role: .cancel) {}
        } message: {
            Text("Switching signs this phone out of the guest account you're using now. Nothing is moved between accounts.")
        }
    }

    private func handle(_ result: Result<ASAuthorization, Error>) {
        let cred: AppleCredential
        do {
            cred = try AppleSignIn.credential(from: result, rawNonce: rawNonce)
        } catch let f as AuthFailure {
            error = f == .cancelled ? nil : f
            return
        } catch {
            self.error = .appleUnavailable
            return
        }
        Task { await run(fallbackConflict: cred) { try await session.continueWithApple(cred) } }
    }

    private func run(fallbackConflict: AppleCredential? = nil, _ op: () async throws -> AccountSession.AppleOutcome) async {
        busy = true
        error = nil
        defer { busy = false }
        do {
            switch try await op() {
            case .newRider: onNewRider()
            case .returning(let row): onReturning(row)
            }
        } catch AuthFailure.appleBelongsToAnotherAccount {
            conflict = fallbackConflict
            if fallbackConflict == nil { error = .appleBelongsToAnotherAccount }
        } catch let f as AuthFailure {
            error = f
        } catch {
            self.error = .server
        }
    }
}
