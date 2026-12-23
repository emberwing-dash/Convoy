// AuthModels.swift
// Plain value types and pure rules for Convoy's account system. No networking here, so every
// rule (routing, phone formatting, error wording) is unit-tested without Supabase.

import Foundation
import CryptoKit

/// What the app knows about the signed-in Supabase account. Built from the server's user record,
/// never from local flags.
struct AccountSnapshot: Equatable, Sendable {
    let id: UUID
    let isAnonymous: Bool
    /// Identity providers linked to the account ("apple", "email", "phone", "anonymous").
    let providers: [String]
    let email: String?
    /// Phone in E.164 *without* the leading "+", as Supabase Auth stores it.
    let phone: String?
    /// Set only by Supabase Auth after an OTP check; the client never writes it.
    let phoneConfirmed: Bool

    var hasApple: Bool { providers.contains("apple") }
    /// Signed in with a 4-digit PIN from the earlier handle-login flow.
    var hasLegacyPin: Bool { providers.contains("email") && (email?.hasSuffix("@login.convoy.invalid") ?? false) }
    var isPrivateRelayEmail: Bool { email?.hasSuffix("@privaterelay.appleid.com") ?? false }
    var verifiedPhone: String? { phoneConfirmed ? phone.flatMap { $0.isEmpty ? nil : "+" + $0 } : nil }

    var signInMethod: SignInMethod {
        if hasApple { return .apple }
        if isAnonymous { return .guest }
        if hasLegacyPin || providers.contains("email") { return .handlePin }
        if providers.contains("phone") { return .phone }
        return .guest
    }
}

enum SignInMethod: Equatable {
    case apple, guest, handlePin, phone
    var label: String {
        switch self {
        case .apple: "Apple"
        case .guest: "Guest (this iPhone only)"
        case .handlePin: "@handle and PIN"
        case .phone: "Phone number"
        }
    }
}

/// Where the root of the app is.
enum AuthStage: Equatable {
    /// Checking the stored session with the server. The launch animation stays up meanwhile,
    /// so neither Welcome nor Home flashes before we know which one is right.
    case resolving
    case onboarding(OnboardingStep)
    case ready
}

enum OnboardingStep: String, Equatable, Codable {
    case welcome, features, account, profile, phone
}

/// The result of reading the profile row from the server.
enum ProfileLookup: Equatable {
    case found(ProfileRow)
    case missing
    /// Network or server trouble: we don't know.
    case unknown
}

enum AuthRules {
    /// The single routing rule. The server decides: an account with a profile row is a finished
    /// rider. Local data only helps when the server can't be reached.
    static func stage(account: AccountSnapshot?, profile: ProfileLookup, localOnboarded: Bool) -> AuthStage {
        guard let account else { return .onboarding(.welcome) }
        switch profile {
        case .found: return .ready
        case .missing:
            // Finished setup offline earlier: the profile row is created on the way in
            // (`ensureAuthenticatedUser`), exactly as before, so nothing is lost.
            if localOnboarded { return .ready }
            // Signed in (Apple or guest session) but never finished the profile: pick up there.
            // An anonymous session with no profile is just a fresh phone, so start at Welcome.
            return account.isAnonymous ? .onboarding(.welcome) : .onboarding(.profile)
        case .unknown:
            return localOnboarded ? .ready : (account.isAnonymous ? .onboarding(.welcome) : .onboarding(.profile))
        }
    }

    /// The name from Apple's first authorization ("Joydip Saha" → "Joydip Saha"), trimmed.
    static func displayName(given: String?, family: String?) -> String? {
        let n = [given, family].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        return n.isEmpty ? nil : String(n.prefix(40))
    }
}

// MARK: - Apple nonce

enum AppleNonce {
    /// A random, URL-safe nonce. The raw value goes to Supabase; Apple only ever sees its SHA-256.
    static func make(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz-._")
        var result = ""
        var generator = SystemRandomNumberGenerator()
        while result.count < length {
            var bytes = [UInt8](repeating: 0, count: 16)
            let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
            if status != errSecSuccess {
                // Practically never: fall back to the system generator rather than crash.
                bytes = (0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }
            }
            let limit = 256 - (256 % charset.count)   // rejection sampling: no modulo bias
            for b in bytes where result.count < length && Int(b) < limit {
                result.append(charset[Int(b) % charset.count])
            }
        }
        return result
    }

    static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Phone numbers

struct PhoneCountry: Hashable, Identifiable {
    let code: String      // "+91"
    let iso: String       // "IN"
    let name: String
    /// Exact national length when known (India: 10).
    let nationalLength: ClosedRange<Int>
    var id: String { iso }

    static let india = PhoneCountry(code: "+91", iso: "IN", name: "India", nationalLength: 10...10)
    static let all: [PhoneCountry] = [
        .india,
        PhoneCountry(code: "+1", iso: "US", name: "United States", nationalLength: 10...10),
        PhoneCountry(code: "+44", iso: "GB", name: "United Kingdom", nationalLength: 10...10),
        PhoneCountry(code: "+971", iso: "AE", name: "UAE", nationalLength: 9...9),
        PhoneCountry(code: "+65", iso: "SG", name: "Singapore", nationalLength: 8...8),
        PhoneCountry(code: "+61", iso: "AU", name: "Australia", nationalLength: 9...9),
        PhoneCountry(code: "+977", iso: "NP", name: "Nepal", nationalLength: 10...10),
        PhoneCountry(code: "+880", iso: "BD", name: "Bangladesh", nationalLength: 10...10),
        PhoneCountry(code: "+94", iso: "LK", name: "Sri Lanka", nationalLength: 9...9),
    ]
}

enum PhoneFormat {
    /// "+91" + "098765 43210" → "+919876543210". Nil when the number can't be right.
    static func e164(country: PhoneCountry, national raw: String) -> String? {
        var digits = raw.filter(\.isNumber)
        let cc = country.code.filter(\.isNumber)
        // Pasted with the country code ("+91 98765…" or "9198765…" when 12 digits).
        if raw.trimmingCharacters(in: .whitespaces).hasPrefix("+") || (digits.hasPrefix(cc) && digits.count == cc.count + country.nationalLength.upperBound) {
            if digits.hasPrefix(cc) { digits.removeFirst(cc.count) }
        }
        while digits.hasPrefix("0") { digits.removeFirst() }   // trunk prefix
        guard country.nationalLength.contains(digits.count) else { return nil }
        if country.iso == "IN", let first = digits.first, !"6789".contains(first) { return nil }
        let full = "+" + cc + digits
        return full.count <= 16 ? full : nil
    }

    /// "+919876543210" → "+91 98765 43210" for display.
    static func pretty(_ e164: String) -> String {
        let d = e164.filter(\.isNumber)
        if d.hasPrefix("91"), d.count == 12 {
            let n = d.dropFirst(2)
            return "+91 \(n.prefix(5)) \(n.suffix(5))"
        }
        return e164.hasPrefix("+") ? e164 : "+" + e164
    }

    /// Shown in lists so the full number isn't on screen: "+91 ••••• •3210".
    static func masked(_ e164: String) -> String {
        let d = e164.filter(\.isNumber)
        guard d.count > 4 else { return e164 }
        return "•••• " + d.suffix(4)
    }
}

// MARK: - Errors

/// Every auth failure the UI shows, worded for riders. Raw server messages and tokens are never shown or logged.
enum AuthFailure: Error, Equatable, LocalizedError {
    case cancelled
    case appleUnavailable
    case appleNotConfigured
    case linkingDisabled
    /// This Apple ID already has its own Convoy account.
    case appleBelongsToAnotherAccount
    case phoneInvalid
    case phoneInUse
    case smsUnavailable
    case tooManyCodes
    case codeWrongOrExpired
    case offline
    case sessionExpired
    case deletionUnavailable
    /// Another deletion request for this account is still running.
    case deletionInProgress
    /// Shared data was handed over but the account itself wasn't removed yet; retrying finishes it.
    case deletionIncomplete
    case server

    var errorDescription: String? {
        switch self {
        case .cancelled: return nil
        case .appleUnavailable: return "Sign in with Apple isn't available on this device right now."
        case .appleNotConfigured: return "Sign in with Apple isn't switched on for Convoy yet. You can keep riding as a guest; nothing is lost."
        case .linkingDisabled: return "Linking Apple to this account isn't switched on yet. Your guest account is safe — try again later from Account."
        case .appleBelongsToAnotherAccount: return "This Apple ID already has a Convoy account."
        case .phoneInvalid: return "Check the number. It should be a mobile number without the country code."
        case .phoneInUse: return "That number is already verified on another Convoy account."
        case .smsUnavailable: return "We can't send texts right now. You can verify your number later from Account."
        case .tooManyCodes: return "Too many codes sent. Wait a minute, then try again."
        case .codeWrongOrExpired: return "That code is wrong or has expired."
        case .offline: return "You're offline. Connect and try again."
        case .sessionExpired: return "Your session ended. Sign in again."
        case .deletionUnavailable: return "Account deletion isn't available right now. Try again later or contact support."
        case .deletionInProgress: return "Your account is already being deleted. Give it a minute, then try again if it's still here."
        case .deletionIncomplete: return "We couldn't finish deleting your account. Try again; nothing already done is repeated."
        case .server: return "Something went wrong on our side. Try again."
        }
    }

    /// Maps Supabase Auth error codes (and URL errors) to rider-facing failures.
    static func from(code: String?, status: Int? = nil, isOffline: Bool = false) -> AuthFailure {
        if isOffline { return .offline }
        switch code ?? "" {
        case "provider_disabled", "oauth_provider_not_supported", "bad_oidc_token": return .appleNotConfigured
        case "manual_linking_disabled": return .linkingDisabled
        case "identity_already_exists": return .appleBelongsToAnotherAccount
        case "phone_exists": return .phoneInUse
        case "sms_send_failed", "phone_provider_disabled", "hook_timeout", "otp_disabled": return .smsUnavailable
        case "over_sms_send_rate_limit", "over_request_rate_limit": return .tooManyCodes
        case "otp_expired", "invalid_credentials": return .codeWrongOrExpired
        case "validation_failed": return .phoneInvalid
        case "session_not_found", "session_expired", "user_not_found", "refresh_token_not_found",
             "refresh_token_already_used", "bad_jwt": return .sessionExpired
        default:
            if status == 429 { return .tooManyCodes }
            if status == 401 || status == 403 { return .sessionExpired }
            return .server
        }
    }
}

/// What happened to Convoy's Sign in with Apple token when the account was deleted.
enum AppleRevocation: String, Sendable, Equatable {
    case notLinked = "not_linked"
    case revoked
    /// Apple refused or couldn't be reached.
    case failed
    /// No fresh Apple code, or revocation isn't configured on the server.
    case unavailable

    /// Unknown values from a newer server are treated as "do it by hand", never as done.
    init(server value: String?) { self = AppleRevocation(rawValue: value ?? "") ?? .unavailable }

    var needsManualStep: Bool { self == .failed || self == .unavailable }

    static let manualStepText = "Your Convoy account is deleted. To also remove Convoy from your Apple ID, open Settings, tap your name, then Sign-In & Security › Sign in with Apple › Convoy, and choose Stop Using."
}
