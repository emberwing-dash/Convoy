// AuthOnboardingTests.swift — accounts, Apple linking, phone OTP, routing and the Home tour.
// Everything runs against MockAuthBackend; nothing here talks to Supabase.
import Testing
import Foundation
@testable import Convoy

@MainActor
final class MockAuthBackend: AuthBackend {
    var stored: AccountSnapshot?
    var profiles: [UUID: ProfileRow] = [:]
    var profileUnknown = false
    var restoreDelay: Duration = .zero
    /// Apple sub → existing account id that already owns that Apple ID.
    var appleOwners: [String: UUID] = [:]
    var linkError: AuthFailure?
    var phoneError: AuthFailure?
    var validCode = "123456"
    var deleteError: AuthFailure?
    var appleResult: AppleRevocation = .notLinked
    private(set) var sentAppleCode: String?

    private(set) var calls: [String] = []
    private(set) var savedName: String?
    private(set) var pendingPhone: String?
    private(set) var deleted: [UUID] = []

    func restoreAccount() async -> AccountSnapshot? {
        calls.append("restore")
        if restoreDelay > .zero { try? await Task.sleep(for: restoreDelay) }
        return stored
    }
    func lookupProfile(_ id: UUID) async -> ProfileLookup {
        if profileUnknown { return .unknown }
        return profiles[id].map(ProfileLookup.found) ?? .missing
    }
    func linkApple(idToken: String, nonce: String) async throws -> AccountSnapshot {
        calls.append("link")
        if let linkError { throw linkError }
        if appleOwners[idToken] != nil { throw AuthFailure.appleBelongsToAnotherAccount }
        guard let s = stored else { throw AuthFailure.sessionExpired }
        let linked = AccountSnapshot(id: s.id, isAnonymous: false, providers: s.providers + ["apple"],
                                     email: "x@privaterelay.appleid.com", phone: s.phone, phoneConfirmed: s.phoneConfirmed)
        stored = linked
        appleOwners[idToken] = s.id
        return linked
    }
    func signInApple(idToken: String, nonce: String) async throws -> AccountSnapshot {
        calls.append("signIn")
        let id = appleOwners[idToken] ?? UUID()
        appleOwners[idToken] = id
        let acc = AccountSnapshot(id: id, isAnonymous: false, providers: ["apple"], email: nil, phone: nil, phoneConfirmed: false)
        stored = acc
        return acc
    }
    func saveFullName(_ name: String) async { savedName = name }
    func requestPhoneChange(_ e164: String) async throws {
        if let phoneError { throw phoneError }
        pendingPhone = e164
    }
    func resendPhoneCode(_ e164: String) async throws {
        if let phoneError { throw phoneError }
    }
    func verifyPhoneCode(_ e164: String, code: String) async throws -> AccountSnapshot {
        guard code == validCode, e164 == pendingPhone, let s = stored else { throw AuthFailure.codeWrongOrExpired }
        let v = AccountSnapshot(id: s.id, isAnonymous: s.isAnonymous, providers: s.providers, email: s.email,
                                phone: String(e164.dropFirst()), phoneConfirmed: true)
        stored = v
        return v
    }
    func signOut() async { calls.append("signOut"); stored = nil }
    func deleteAccount(appleAuthorizationCode: String?) async throws -> AppleRevocation {
        sentAppleCode = appleAuthorizationCode
        if let deleteError { throw deleteError }
        if let id = stored?.id { deleted.append(id); profiles[id] = nil }
        return appleResult
    }
}

@MainActor
struct AuthOnboardingTests {
    private func defaults() -> UserDefaults {
        let name = "auth-tests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }
    private func guest(_ id: UUID = UUID()) -> AccountSnapshot {
        AccountSnapshot(id: id, isAnonymous: true, providers: [], email: nil, phone: nil, phoneConfirmed: false)
    }
    private func profile(_ id: UUID, _ handle: String = "joy") -> ProfileRow {
        ProfileRow(id: id, username: handle, display_name: "Joy", avatar_data: nil)
    }
    private func cred(_ token: String, name: String? = nil) -> AppleCredential {
        AppleCredential(idToken: token, rawNonce: "nonce", appleUserID: "apple-\(token)", fullName: name, authorizationCode: "code")
    }

    // MARK: Routing (backend is the source of truth)

    @Test func routingRules() {
        let g = guest()
        let apple = AccountSnapshot(id: UUID(), isAnonymous: false, providers: ["apple"], email: nil, phone: nil, phoneConfirmed: false)
        #expect(AuthRules.stage(account: nil, profile: .missing, localOnboarded: false) == .onboarding(.welcome))
        #expect(AuthRules.stage(account: nil, profile: .missing, localOnboarded: true) == .onboarding(.welcome))
        #expect(AuthRules.stage(account: g, profile: .found(profile(g.id)), localOnboarded: false) == .ready)
        #expect(AuthRules.stage(account: g, profile: .missing, localOnboarded: false) == .onboarding(.welcome))
        #expect(AuthRules.stage(account: apple, profile: .missing, localOnboarded: false) == .onboarding(.profile))
        #expect(AuthRules.stage(account: g, profile: .missing, localOnboarded: true) == .ready)
        #expect(AuthRules.stage(account: apple, profile: .unknown, localOnboarded: true) == .ready)
        #expect(AuthRules.stage(account: apple, profile: .unknown, localOnboarded: false) == .onboarding(.profile))
    }

    @Test func returningRiderOnFreshInstallGoesHome() async {
        let mock = MockAuthBackend()
        let id = UUID()
        mock.stored = AccountSnapshot(id: id, isAnonymous: false, providers: ["apple"], email: nil, phone: nil, phoneConfirmed: false)
        mock.profiles[id] = profile(id)
        let s = AccountSession(backend: mock, defaults: defaults())
        #expect(await s.resolve(localOnboarded: false) == .ready)
        #expect(s.profile?.username == "joy")
    }

    @Test func noSessionStartsAtWelcome() async {
        let s = AccountSession(backend: MockAuthBackend(), defaults: defaults())
        #expect(s.stage == .resolving)
        #expect(await s.resolve(localOnboarded: false) == .onboarding(.welcome))
    }

    @Test func slowServerFallsBackToLocalStateWithoutFlashing() async {
        let mock = MockAuthBackend()
        mock.stored = guest()
        mock.restoreDelay = .seconds(2)
        let s = AccountSession(backend: mock, defaults: defaults())
        #expect(await s.resolve(localOnboarded: true, timeout: .milliseconds(50)) == .ready)
        let s2 = AccountSession(backend: mock, defaults: defaults())
        #expect(await s2.resolve(localOnboarded: false, timeout: .milliseconds(50)) == .onboarding(.welcome))
    }

    @Test func interruptedOnboardingResumesAtProfile() async {
        let mock = MockAuthBackend()
        mock.stored = AccountSnapshot(id: UUID(), isAnonymous: false, providers: ["apple"], email: nil, phone: nil, phoneConfirmed: false)
        let s = AccountSession(backend: mock, defaults: defaults())
        #expect(await s.resolve(localOnboarded: false) == .onboarding(.profile))
    }

    // MARK: Apple

    @Test func appleLinksGuestInPlaceKeepingUserId() async throws {
        let mock = MockAuthBackend()
        let id = UUID()
        mock.stored = guest(id)
        mock.profiles[id] = profile(id)   // the guest already has rides, crews… under this id
        let s = AccountSession(backend: mock, defaults: defaults())
        let outcome = try await s.continueWithApple(cred("tokA", name: "Joy Saha"))
        #expect(outcome == .returning(profile(id)))
        #expect(s.account?.id == id)            // same UUID: no rows move, nothing orphaned
        #expect(s.account?.hasApple == true)
        #expect(mock.calls.contains("link"))
        #expect(!mock.calls.contains("signIn"))
        #expect(mock.savedName == "Joy Saha")
    }

    @Test func freshPhoneSignsInAndPrefillsAppleName() async throws {
        let mock = MockAuthBackend()
        let d = defaults()
        let s = AccountSession(backend: mock, defaults: d)
        let outcome = try await s.continueWithApple(cred("tokB", name: "Asha Rao"))
        #expect(outcome == .newRider)
        #expect(s.appleName == "Asha Rao")
        #expect(d.string(forKey: AccountSession.Keys.appleUserID) == "apple-tokB")
        s.finishOnboarding(isNewRider: true)
        #expect(s.appleName == nil)
        #expect(s.stage == .ready)
    }

    @Test func appleOwnedByAnotherAccountNeverDropsAGuestWithData() async throws {
        let mock = MockAuthBackend()
        let guestId = UUID(), ownerId = UUID()
        mock.stored = guest(guestId)
        mock.profiles[guestId] = profile(guestId, "guest")
        mock.profiles[ownerId] = profile(ownerId, "owner")
        mock.appleOwners["tokC"] = ownerId
        let s = AccountSession(backend: mock, defaults: defaults())
        await #expect(throws: AuthFailure.appleBelongsToAnotherAccount) {
            _ = try await s.continueWithApple(cred("tokC"))
        }
        #expect(mock.stored?.id == guestId)       // still signed in as the guest
        #expect(!mock.calls.contains("signOut"))
        // Only an explicit choice switches, and nothing is transferred.
        var cleared = 0
        let outcome = try await s.switchToApple(cred("tokC")) { cleared += 1 }
        #expect(outcome == .returning(profile(ownerId, "owner")))
        #expect(cleared == 1)   // same local cleanup as sign-out ran, before switching
        #expect(mock.profiles[guestId] != nil)
    }

    @Test func emptyGuestSwitchesQuietlyToExistingAppleAccount() async throws {
        let mock = MockAuthBackend()
        let ownerId = UUID()
        mock.stored = guest()
        mock.profiles[ownerId] = profile(ownerId, "owner")
        mock.appleOwners["tokD"] = ownerId
        let s = AccountSession(backend: mock, defaults: defaults())
        #expect(try await s.continueWithApple(cred("tokD")) == .returning(profile(ownerId, "owner")))
    }

    @Test func linkingDisabledIsReportedNotSwallowed() async {
        let mock = MockAuthBackend()
        mock.stored = guest()
        mock.linkError = .linkingDisabled
        let s = AccountSession(backend: mock, defaults: defaults())
        await #expect(throws: AuthFailure.linkingDisabled) { _ = try await s.continueWithApple(cred("tokE")) }
        #expect(mock.stored?.isAnonymous == true)
    }

    @Test func nonceIsRandomAndHashed() {
        let a = AppleNonce.make(), b = AppleNonce.make()
        #expect(a.count == 32 && a != b)
        #expect(AppleNonce.sha256("abc") == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test func appleNameFromFirstAuthorization() {
        #expect(AuthRules.displayName(given: " Joydip ", family: "Saha") == "Joydip Saha")
        #expect(AuthRules.displayName(given: nil, family: nil) == nil)
        #expect(AuthRules.displayName(given: "", family: " ") == nil)
    }

    // MARK: Phone

    @Test func phoneFormatting() {
        #expect(PhoneFormat.e164(country: .india, national: "98765 43210") == "+919876543210")
        #expect(PhoneFormat.e164(country: .india, national: "098765-43210") == "+919876543210")
        #expect(PhoneFormat.e164(country: .india, national: "+91 98765 43210") == "+919876543210")
        #expect(PhoneFormat.e164(country: .india, national: "919876543210") == "+919876543210")
        #expect(PhoneFormat.e164(country: .india, national: "12345 67890") == nil)   // Indian mobiles start 6–9
        #expect(PhoneFormat.e164(country: .india, national: "98765") == nil)
        #expect(PhoneFormat.pretty("+919876543210") == "+91 98765 43210")
        #expect(PhoneFormat.masked("+919876543210") == "•••• 3210")
    }

    @Test func phoneVerificationFlow() async throws {
        let mock = MockAuthBackend()
        mock.stored = guest()
        let s = AccountSession(backend: mock, defaults: defaults())
        try await s.sendPhoneCode("+919876543210")
        await #expect(throws: AuthFailure.codeWrongOrExpired) { try await s.verifyPhone("+919876543210", code: "000000") }
        await #expect(throws: AuthFailure.codeWrongOrExpired) { try await s.verifyPhone("+919876543210", code: "12") }
        try await s.verifyPhone("+919876543210", code: "12 34 56")
        #expect(s.account?.verifiedPhone == "+919876543210")
    }

    @Test func smsNotConfiguredKeepsAppUsable() async {
        let mock = MockAuthBackend()
        mock.stored = guest()
        mock.phoneError = .smsUnavailable
        let s = AccountSession(backend: mock, defaults: defaults())
        await #expect(throws: AuthFailure.smsUnavailable) { try await s.sendPhoneCode("+919876543210") }
        #expect(s.account?.phoneConfirmed != true)
    }

    @Test func authErrorCodesMapToRiderMessages() {
        #expect(AuthFailure.from(code: "phone_exists") == .phoneInUse)
        #expect(AuthFailure.from(code: "sms_send_failed") == .smsUnavailable)
        #expect(AuthFailure.from(code: "phone_provider_disabled") == .smsUnavailable)
        #expect(AuthFailure.from(code: "over_sms_send_rate_limit") == .tooManyCodes)
        #expect(AuthFailure.from(code: "otp_expired") == .codeWrongOrExpired)
        #expect(AuthFailure.from(code: "identity_already_exists") == .appleBelongsToAnotherAccount)
        #expect(AuthFailure.from(code: "manual_linking_disabled") == .linkingDisabled)
        #expect(AuthFailure.from(code: "provider_disabled") == .appleNotConfigured)
        #expect(AuthFailure.from(code: nil, status: 429) == .tooManyCodes)
        #expect(AuthFailure.from(code: "x", isOffline: true) == .offline)
        // Messages never echo server text, numbers or codes.
        #expect(AuthFailure.codeWrongOrExpired.errorDescription?.contains("123456") == false)
        #expect(AuthFailure.cancelled.errorDescription == nil)
    }

    @Test func accountSnapshotDerivedFields() {
        let a = AccountSnapshot(id: UUID(), isAnonymous: false, providers: ["email"], email: "u@login.convoy.invalid", phone: "919876543210", phoneConfirmed: true)
        #expect(a.signInMethod == .handlePin)
        #expect(a.verifiedPhone == "+919876543210")
        let b = AccountSnapshot(id: UUID(), isAnonymous: false, providers: ["apple"], email: "abc@privaterelay.appleid.com", phone: "919876543210", phoneConfirmed: false)
        #expect(b.signInMethod == .apple && b.isPrivateRelayEmail)
        #expect(b.verifiedPhone == nil)   // an unconfirmed number never counts
        #expect(guest().signInMethod == .guest)
    }

    // MARK: Tour, sign-out, deletion

    @Test func homeTourRunsOnceForNewRidersAndCanBeReplayed() {
        let d = defaults()
        let s = AccountSession(backend: MockAuthBackend(), defaults: d)
        s.finishOnboarding(isNewRider: false)
        #expect(!s.homeTourPending)
        s.finishOnboarding(isNewRider: true)
        #expect(s.homeTourPending)
        s.endHomeTour()
        #expect(!s.homeTourPending)
        s.finishOnboarding(isNewRider: true)   // e.g. sign out and back in: not again
        #expect(!s.homeTourPending)
        s.replayHomeTour()
        #expect(s.homeTourPending)
    }

    @Test func signOutClearsLocalDataAndReturnsToWelcome() async {
        let mock = MockAuthBackend()
        let id = UUID()
        mock.stored = guest(id); mock.profiles[id] = profile(id)
        let s = AccountSession(backend: mock, defaults: defaults())
        await s.resolve(localOnboarded: true)
        var cleared = false
        await s.signOut { cleared = true }
        #expect(cleared && s.stage == .onboarding(.welcome) && s.account == nil && mock.stored == nil)
    }

    @Test func failedDeletionKeepsEverything() async {
        let mock = MockAuthBackend()
        let id = UUID()
        mock.stored = guest(id); mock.profiles[id] = profile(id)
        mock.deleteError = .deletionUnavailable
        let s = AccountSession(backend: mock, defaults: defaults())
        await s.resolve(localOnboarded: true)
        var cleared = false
        await #expect(throws: AuthFailure.deletionUnavailable) { try await s.deleteAccount { cleared = true } }
        #expect(!cleared && s.stage == .ready && mock.stored?.id == id)
    }

    private func appleRider(_ mock: MockAuthBackend) -> UUID {
        let id = UUID()
        mock.stored = AccountSnapshot(id: id, isAnonymous: false, providers: ["apple"], email: nil, phone: nil, phoneConfirmed: false)
        mock.profiles[id] = profile(id)
        return id
    }

    @Test func appleRevokedNeedsNoManualStep() async throws {
        let mock = MockAuthBackend(); _ = appleRider(mock)
        mock.appleResult = .revoked
        let s = AccountSession(backend: mock, defaults: defaults())
        s.appleAuthorizationCode = { "fresh-code" }
        await s.resolve(localOnboarded: true)
        try await s.deleteAccount {}
        #expect(mock.sentAppleCode == "fresh-code" && s.deletionNotice == nil && s.stage == .onboarding(.welcome))
    }

    @Test func appleRevocationFailureStillDeletesAndExplainsManualStep() async throws {
        for result in [AppleRevocation.failed, .unavailable] {
            let mock = MockAuthBackend(); let id = appleRider(mock)
            mock.appleResult = result
            let s = AccountSession(backend: mock, defaults: defaults())
            s.appleAuthorizationCode = { "fresh-code" }
            await s.resolve(localOnboarded: true)
            try await s.deleteAccount {}
            #expect(mock.deleted == [id] && s.deletionNotice == AppleRevocation.manualStepText)
        }
    }

    @Test func appleReauthProblemDoesNotBlockDeletion() async throws {
        let mock = MockAuthBackend(); let id = appleRider(mock)
        mock.appleResult = .unavailable
        let s = AccountSession(backend: mock, defaults: defaults())
        s.appleAuthorizationCode = { throw AuthFailure.appleUnavailable }
        await s.resolve(localOnboarded: true)
        try await s.deleteAccount {}
        #expect(mock.deleted == [id] && mock.sentAppleCode == nil && s.deletionNotice != nil)
    }

    @Test func cancellingAppleStopsDeletion() async {
        let mock = MockAuthBackend(); let id = appleRider(mock)
        let s = AccountSession(backend: mock, defaults: defaults())
        s.appleAuthorizationCode = { throw AuthFailure.cancelled }
        await s.resolve(localOnboarded: true)
        await #expect(throws: AuthFailure.cancelled) { try await s.deleteAccount {} }
        #expect(mock.deleted.isEmpty && mock.stored?.id == id && s.stage == .ready)
    }

    @Test func deletionInProgressOrIncompleteKeepsRiderSignedIn() async {
        for failure in [AuthFailure.deletionInProgress, .deletionIncomplete] {
            let mock = MockAuthBackend(); let id = UUID()
            mock.stored = guest(id); mock.profiles[id] = profile(id)
            mock.deleteError = failure
            let s = AccountSession(backend: mock, defaults: defaults())
            await s.resolve(localOnboarded: true)
            var cleared = false
            await #expect(throws: failure) { try await s.deleteAccount { cleared = true } }
            #expect(!cleared && s.stage == .ready && failure.errorDescription != nil)
        }
    }

    @Test func completedRideWhoseOrganiserLeftStillLoads() throws {
        let json = #"{"id":"6F1D8A52-2E4B-4C1E-9A43-1B2C3D4E5F60","title":"Nandi Hills","organiser_id":null,"code":"R2","departs":"2026-12-01T05:00:00Z","is_completed":true}"#
        let row = try JSONDecoder().decode(RideRow.self, from: Data(json.utf8))
        let ride = row.toRide(members: [], currentUserId: UUID())
        #expect(row.organiser_id == nil && ride.organiserId == nil && ride.organiser == "a former rider" && ride.rsvp != .organizing)
    }

    @Test func unknownRevocationValueIsNeverTreatedAsDone() {
        #expect(AppleRevocation(server: "revoked") == .revoked)
        #expect(AppleRevocation(server: "something_new") == .unavailable)
        #expect(AppleRevocation(server: nil).needsManualStep)
    }

    @Test func guestDeletionRemovesAccountAndSignsOut() async throws {
        let mock = MockAuthBackend()
        let id = UUID()
        mock.stored = guest(id); mock.profiles[id] = profile(id)
        let s = AccountSession(backend: mock, defaults: defaults())
        await s.resolve(localOnboarded: true)
        try await s.deleteAccount {}
        #expect(mock.deleted == [id] && s.stage == .onboarding(.welcome))
    }
}
