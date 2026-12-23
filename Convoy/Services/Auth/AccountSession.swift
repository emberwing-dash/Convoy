// AccountSession.swift
// One session manager for the whole app. It decides what the root shows (launch → onboarding
// step → Home) from the server's view of the account, and owns every account-changing action:
// Sign in with Apple, phone verification, sign-out and deletion.

import Foundation
import AuthenticationServices
import Observation

@MainActor
@Observable
final class AccountSession {
    static let shared = AccountSession(backend: SupabaseAuthBackend(), defaults: .standard)

    private(set) var stage: AuthStage = .resolving
    private(set) var account: AccountSnapshot?
    private(set) var profile: ProfileRow?
    /// Name from Apple's first authorization, used to prefill profile setup.
    private(set) var appleName: String?

    @ObservationIgnored private let backend: AuthBackend
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var revokeObserver: NSObjectProtocol?

    enum Keys {
        static let appleUserID = "auth.appleUserID"
        static let pendingAppleName = "auth.pendingAppleName"
        static let homeTourPending = "tour.home.pending"
        static let homeTourDone = "tour.home.done"
    }

    init(backend: AuthBackend, defaults: UserDefaults) {
        self.backend = backend
        self.defaults = defaults
        self.appleName = defaults.string(forKey: Keys.pendingAppleName)
    }

    // MARK: - Launch

    /// Restores the session and decides the root screen. `timeout` caps how long the launch
    /// animation waits for the server; past it, the last known local state is used.
    @discardableResult
    func resolve(localOnboarded: Bool, timeout: Duration = .seconds(4)) async -> AuthStage {
        let backend = self.backend
        let work = Task { @MainActor () -> (AccountSnapshot?, ProfileLookup) in
            guard let acc = await backend.restoreAccount() else { return (nil, .missing) }
            return (acc, await backend.lookupProfile(acc.id))
        }
        // Whichever comes first: the answer, or the timeout. (Both run on the main actor.)
        let result: (AccountSnapshot?, ProfileLookup)? = await withCheckedContinuation { cont in
            let once = Once()
            Task { @MainActor in let v = await work.value; if once.claim() { cont.resume(returning: v) } }
            Task { @MainActor in try? await Task.sleep(for: timeout); if once.claim() { cont.resume(returning: nil) } }
        }

        let next: AuthStage
        if let (acc, lookup) = result {
            account = acc
            if case .found(let row) = lookup { profile = row }
            next = AuthRules.stage(account: acc, profile: lookup, localOnboarded: localOnboarded)
            if acc != nil { await checkAppleRevocation() }
        } else {
            // Server too slow: trust the phone for now; the work keeps going and fills in `account`.
            next = localOnboarded ? .ready : .onboarding(.welcome)
            Task { @MainActor in
                let (acc, lookup) = await work.value
                self.account = acc
                if case .found(let row) = lookup { self.profile = row }
            }
        }
        if stage == .resolving || stage != next { stage = next }
        observeRevocation()
        return stage
    }

    // MARK: - Onboarding moves

    func go(_ step: OnboardingStep) { stage = .onboarding(step) }

    /// Profile saved (and phone step done or skipped): enter Home, with the one-time tour.
    func finishOnboarding(isNewRider: Bool) {
        if isNewRider && !defaults.bool(forKey: Keys.homeTourDone) {
            defaults.set(true, forKey: Keys.homeTourPending)
        }
        defaults.removeObject(forKey: Keys.pendingAppleName)
        appleName = nil
        stage = .ready
    }

    func profileSaved(_ row: ProfileRow?) {
        if let row { profile = row }
    }

    enum AppleOutcome: Equatable {
        /// New rider: continue to profile setup (name prefilled when Apple gave one).
        case newRider
        /// Returning rider: their profile already exists on the server.
        case returning(ProfileRow)
    }

    /// Sign in with Apple from onboarding or Account. A guest account on this phone is upgraded
    /// in place (same user id), so its rides, crews, achievements and SOS data stay with it.
    func continueWithApple(_ cred: AppleCredential) async throws -> AppleOutcome {
        let current = await backend.restoreAccount()
        let acc: AccountSnapshot
        if let current, current.isAnonymous {
            do {
                acc = try await backend.linkApple(idToken: cred.idToken, nonce: cred.rawNonce)
            } catch AuthFailure.appleBelongsToAnotherAccount {
                // The Apple ID already owns an account. A guest with no profile has nothing to
                // lose, so switch quietly; otherwise the rider must choose (see `switchToApple`).
                guard case .missing = await backend.lookupProfile(current.id) else {
                    throw AuthFailure.appleBelongsToAnotherAccount
                }
                await backend.signOut()
                acc = try await backend.signInApple(idToken: cred.idToken, nonce: cred.rawNonce)
            }
        } else if let current, current.hasApple {
            acc = current
        } else if current != nil {
            // Signed in another way (legacy PIN): add Apple to the same account.
            acc = try await backend.linkApple(idToken: cred.idToken, nonce: cred.rawNonce)
        } else {
            acc = try await backend.signInApple(idToken: cred.idToken, nonce: cred.rawNonce)
        }
        return await afterApple(acc, cred)
    }

    /// The rider chose to leave the guest account on this phone and use the Apple ID's own
    /// account. Nothing is moved between accounts; the guest account stays as it is on the server.
    /// `clearLocal` is the same cleanup sign-out runs (the guest's rides, meetup and return-home
    /// state, saved home destination), so nothing of the guest's is left behind for the next account.
    func switchToApple(_ cred: AppleCredential, clearLocal: () async -> Void) async throws -> AppleOutcome {
        await clearLocal()
        await backend.signOut()
        let acc = try await backend.signInApple(idToken: cred.idToken, nonce: cred.rawNonce)
        return await afterApple(acc, cred)
    }

    private func afterApple(_ acc: AccountSnapshot, _ cred: AppleCredential) async -> AppleOutcome {
        account = acc
        defaults.set(cred.appleUserID, forKey: Keys.appleUserID)
        if let name = cred.fullName {
            appleName = name
            defaults.set(name, forKey: Keys.pendingAppleName)
            await backend.saveFullName(name)
        }
        if case .found(let row) = await backend.lookupProfile(acc.id) {
            profile = row
            return .returning(row)
        }
        return .newRider
    }

    // MARK: - Phone

    func sendPhoneCode(_ e164: String) async throws { try await backend.requestPhoneChange(e164) }
    func resendPhoneCode(_ e164: String) async throws { try await backend.resendPhoneCode(e164) }
    func verifyPhone(_ e164: String, code: String) async throws {
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else { throw AuthFailure.codeWrongOrExpired }
        account = try await backend.verifyPhoneCode(e164, code: digits)
    }

    func refreshAccount() async {
        if let acc = await backend.restoreAccount() { account = acc }
    }

    // MARK: - Tour

    var homeTourPending: Bool { defaults.bool(forKey: Keys.homeTourPending) }
    func endHomeTour() {
        defaults.set(false, forKey: Keys.homeTourPending)
        defaults.set(true, forKey: Keys.homeTourDone)
        tourVersion += 1
    }
    func replayHomeTour() {
        defaults.set(true, forKey: Keys.homeTourPending)
        tourVersion += 1
    }
    /// Bumped whenever the tour flags change, so views re-read them.
    private(set) var tourVersion = 0

    // MARK: - Leaving

    /// Clears the session and this phone's account data, back to Welcome.
    func signOut(clearLocal: () async -> Void) async {
        await clearLocal()
        await backend.signOut()
        forget()
    }

    /// Shown once after a deletion whose Apple token couldn't be revoked, so the rider can
    /// remove Convoy from their Apple ID by hand.
    var deletionNotice: String?
    /// Fresh Apple authorization code for revocation (replaced in tests).
    @ObservationIgnored var appleAuthorizationCode: () async throws -> String? = {
        try await AppleSignIn.authorize().authorizationCode
    }

    func deleteAccount(clearLocal: () async -> Void) async throws {
        var code: String? = nil
        let hadApple = account?.hasApple == true
        if hadApple {
            // A fresh one-time code lets the server revoke Convoy's Apple token (App Store 5.1.1(v)).
            // Cancelling stops the deletion; any other Apple problem must not block it.
            do { code = try await appleAuthorizationCode() }
            catch AuthFailure.cancelled { throw AuthFailure.cancelled }
            catch { code = nil }
        }
        let apple = try await backend.deleteAccount(appleAuthorizationCode: code)
        await clearLocal()
        await backend.signOut()
        forget()
        if hadApple && apple.needsManualStep { deletionNotice = AppleRevocation.manualStepText }
    }

    private func forget() {
        account = nil
        profile = nil
        appleName = nil
        defaults.removeObject(forKey: Keys.appleUserID)
        defaults.removeObject(forKey: Keys.pendingAppleName)
        stage = .onboarding(.welcome)
    }

    /// Hook for AppState: set by the root view so revocation can clear local data.
    @ObservationIgnored var onForcedSignOut: (() async -> Void)?

    private func checkAppleRevocation() async {
        guard let id = defaults.string(forKey: Keys.appleUserID), account?.hasApple == true else { return }
        if await AppleSignIn.isRevoked(appleUserID: id) {
            await signOut(clearLocal: { await self.onForcedSignOut?() })
        }
    }

    private func observeRevocation() {
        guard revokeObserver == nil else { return }
        revokeObserver = NotificationCenter.default.addObserver(
            forName: ASAuthorizationAppleIDProvider.credentialRevokedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.checkAppleRevocation() }
        }
    }

    @MainActor private final class Once {
        private var done = false
        func claim() -> Bool { defer { done = true }; return !done }
    }

    #if DEBUG
    /// Tests and `-pushRoute` launches skip the server check.
    func forceStage(_ s: AuthStage) { stage = s }
    #endif
}
