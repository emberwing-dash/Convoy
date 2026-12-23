// AuthBackend.swift
// The only place Convoy talks to Supabase Auth for accounts. A protocol so AccountSession is
// tested with a mock and never touches the production project.

import Foundation
import Supabase

@MainActor
protocol AuthBackend: AnyObject {
    /// The stored session, checked with the server when online (nil = no usable session).
    func restoreAccount() async -> AccountSnapshot?
    func lookupProfile(_ id: UUID) async -> ProfileLookup
    /// Upgrades the current (anonymous) account in place: same user id, so every row stays put.
    func linkApple(idToken: String, nonce: String) async throws -> AccountSnapshot
    /// Signs in with Apple when there is no account on this phone (new rider or returning rider).
    func signInApple(idToken: String, nonce: String) async throws -> AccountSnapshot
    /// Keeps the name Apple gives only once, in the account's metadata.
    func saveFullName(_ name: String) async
    /// Starts a phone_change: Supabase texts a code to `e164`.
    func requestPhoneChange(_ e164: String) async throws
    func resendPhoneCode(_ e164: String) async throws
    func verifyPhoneCode(_ e164: String, code: String) async throws -> AccountSnapshot
    func signOut() async
    /// Deletes the account on the server (Edge Function `delete-account`) and reports whether
    /// Convoy's Apple token was revoked.
    func deleteAccount(appleAuthorizationCode: String?) async throws -> AppleRevocation
}

@MainActor
final class SupabaseAuthBackend: AuthBackend {
    private var auth: AuthClient { SupabaseManager.shared.client.auth }

    static func snapshot(_ user: User) -> AccountSnapshot {
        AccountSnapshot(
            id: user.id,
            isAnonymous: user.isAnonymous,
            providers: (user.identities ?? []).map(\.provider),
            email: user.email,
            phone: user.phone,
            phoneConfirmed: user.phoneConfirmedAt != nil && !(user.phone ?? "").isEmpty)
    }

    func restoreAccount() async -> AccountSnapshot? {
        // `getOrRestoreUserId` refreshes an expired token, keeps the cached session when offline
        // and clears it when the server rejects it (deleted user, revoked session).
        guard await SupabaseManager.shared.getOrRestoreUserId() != nil else {
            // A rejected session has been cleared by now. One still stored here only failed to
            // refresh (offline), so keep the rider signed in on it.
            return auth.currentUser.map(Self.snapshot)
        }
        if let user = try? await auth.user() { return Self.snapshot(user) }
        return auth.currentUser.map(Self.snapshot)
    }

    func lookupProfile(_ id: UUID) async -> ProfileLookup {
        do {
            if let row = try await SupabaseManager.shared.fetchProfile(id: id) { return .found(row) }
            return .missing
        } catch {
            return .unknown
        }
    }

    func linkApple(idToken: String, nonce: String) async throws -> AccountSnapshot {
        do {
            let session = try await auth.linkIdentityWithIdToken(
                credentials: OpenIDConnectCredentials(provider: .apple, idToken: idToken, nonce: nonce))
            return Self.snapshot(session.user)
        } catch { throw Self.map(error) }
    }

    func signInApple(idToken: String, nonce: String) async throws -> AccountSnapshot {
        do {
            let session = try await auth.signInWithIdToken(
                credentials: OpenIDConnectCredentials(provider: .apple, idToken: idToken, nonce: nonce))
            return Self.snapshot(session.user)
        } catch { throw Self.map(error) }
    }

    func saveFullName(_ name: String) async {
        _ = try? await auth.update(user: UserAttributes(data: ["full_name": .string(name)]))
    }

    func requestPhoneChange(_ e164: String) async throws {
        do { _ = try await auth.update(user: UserAttributes(phone: e164)) } catch { throw Self.map(error) }
    }

    func resendPhoneCode(_ e164: String) async throws {
        do { _ = try await auth.resend(phone: e164, type: .phoneChange) } catch { throw Self.map(error) }
    }

    func verifyPhoneCode(_ e164: String, code: String) async throws -> AccountSnapshot {
        do {
            let response = try await auth.verifyOTP(phone: e164, token: code, type: .phoneChange)
            return Self.snapshot(response.user)
        } catch { throw Self.map(error) }
    }

    func signOut() async {
        try? await SupabaseManager.shared.signOut()
    }

    func deleteAccount(appleAuthorizationCode: String?) async throws -> AppleRevocation {
        nonisolated struct Req: Encodable, Sendable { let apple_authorization_code: String? }
        nonisolated struct Res: Decodable, Sendable { let ok: Bool; let apple_revocation: String? }
        nonisolated struct Failure: Decodable, Sendable { let error: String? }
        do {
            let res: Res = try await SupabaseManager.shared.client.functions.invoke(
                "delete-account",
                options: FunctionInvokeOptions(body: Req(apple_authorization_code: appleAuthorizationCode)))
            guard res.ok else { throw AuthFailure.deletionUnavailable }
            return AppleRevocation(server: res.apple_revocation)
        } catch let e as AuthFailure {
            throw e
        } catch let FunctionsError.httpError(code, data) {
            let reason = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            switch (code, reason) {
            case (401, _): throw AuthFailure.sessionExpired
            case (409, _): throw AuthFailure.deletionInProgress
            case (_, "deletion_incomplete"): throw AuthFailure.deletionIncomplete
            default: throw AuthFailure.deletionUnavailable
            }
        } catch {
            throw (error as? URLError) != nil ? AuthFailure.offline : AuthFailure.deletionUnavailable
        }
    }

    /// Supabase error → rider-facing failure. Only the error *code* is read; messages, tokens and
    /// codes typed by the rider are never logged.
    static func map(_ error: Error) -> AuthFailure {
        if let f = error as? AuthFailure { return f }
        if let url = error as? URLError {
            return AuthFailure.from(code: nil, isOffline: [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost].contains(url.code))
        }
        if let auth = error as? AuthError {
            if case let .api(_, code, _, response) = auth {
                return AuthFailure.from(code: code.rawValue, status: response.statusCode)
            }
            if case .sessionMissing = auth { return .sessionExpired }
        }
        return .server
    }
}
