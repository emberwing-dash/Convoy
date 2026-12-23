// AppleSignIn.swift
// Native Sign in with Apple (AuthenticationServices) with a SHA-256 nonce.

import AuthenticationServices
import UIKit

/// What a successful Apple authorization gives us.
struct AppleCredential: Sendable {
    let idToken: String
    /// The raw nonce. Its SHA-256 was sent to Apple; Supabase checks the pair.
    let rawNonce: String
    /// Apple's stable user identifier, used to check for revoked credentials.
    let appleUserID: String
    /// Only on the very first authorization for this app.
    let fullName: String?
    /// One-time code (5 min). Sent to the delete-account function so it can revoke Apple's token.
    let authorizationCode: String?
}

@MainActor
enum AppleSignIn {
    /// The request for `SignInWithAppleButton(onRequest:)`. Returns the raw nonce to keep.
    static func configure(_ request: ASAuthorizationAppleIDRequest, scopes: [ASAuthorization.Scope] = [.fullName, .email]) -> String {
        let nonce = AppleNonce.make()
        request.requestedScopes = scopes
        request.nonce = AppleNonce.sha256(nonce)
        return nonce
    }

    /// Reads the credential out of a completed authorization.
    static func credential(from result: Result<ASAuthorization, Error>, rawNonce: String?) throws -> AppleCredential {
        switch result {
        case .failure(let error):
            if let e = error as? ASAuthorizationError {
                switch e.code {
                case .canceled: throw AuthFailure.cancelled
                // .unknown (1000) is what a build without the Sign in with Apple entitlement gets.
                case .unknown: throw AuthFailure.appleNotConfigured
                case .notHandled, .notInteractive: throw AuthFailure.appleUnavailable
                default: throw AuthFailure.appleUnavailable
                }
            }
            throw AuthFailure.appleUnavailable
        case .success(let auth):
            guard let cred = auth.credential as? ASAuthorizationAppleIDCredential,
                  let tokenData = cred.identityToken, let token = String(data: tokenData, encoding: .utf8),
                  let rawNonce else { throw AuthFailure.appleUnavailable }
            return AppleCredential(
                idToken: token,
                rawNonce: rawNonce,
                appleUserID: cred.user,
                fullName: AuthRules.displayName(given: cred.fullName?.givenName, family: cred.fullName?.familyName),
                authorizationCode: cred.authorizationCode.flatMap { String(data: $0, encoding: .utf8) })
        }
    }

    /// Runs an authorization without a button (used to re-confirm before deleting an account).
    static func authorize(scopes: [ASAuthorization.Scope] = []) async throws -> AppleCredential {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        let nonce = configure(request, scopes: scopes)
        let runner = Runner()
        let result = await runner.run(request)
        return try credential(from: result, rawNonce: nonce)
    }

    /// Whether Apple still considers this Apple ID signed in to Convoy.
    static func isRevoked(appleUserID: String) async -> Bool {
        await withCheckedContinuation { cont in
            ASAuthorizationAppleIDProvider().getCredentialState(forUserID: appleUserID) { state, _ in
                cont.resume(returning: state == .revoked)
            }
        }
    }

    private final class Runner: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
        private var continuation: CheckedContinuation<Result<ASAuthorization, Error>, Never>?
        private var controller: ASAuthorizationController?

        func run(_ request: ASAuthorizationAppleIDRequest) async -> Result<ASAuthorization, Error> {
            await withCheckedContinuation { cont in
                continuation = cont
                let c = ASAuthorizationController(authorizationRequests: [request])
                c.delegate = self
                c.presentationContextProvider = self
                controller = c
                c.performRequests()
            }
        }

        nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
            MainActor.assumeIsolated { finish(.success(authorization)) }
        }

        nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
            MainActor.assumeIsolated { finish(.failure(error)) }
        }

        nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
            MainActor.assumeIsolated {
                UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
            }
        }

        private func finish(_ r: Result<ASAuthorization, Error>) {
            continuation?.resume(returning: r)
            continuation = nil
            controller = nil
        }
    }
}
