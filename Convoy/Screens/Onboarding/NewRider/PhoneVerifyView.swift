// PhoneVerifyView.swift
// Adds a verified phone to the signed-in account (Supabase phone_change OTP). Optional:
// "Skip" in onboarding, Back in Account. Codes and numbers are never logged.

import SwiftUI

struct PhoneVerifyView: View {
    enum Mode { case onboarding, account }
    var mode: Mode
    var onDone: () -> Void

    @Environment(\.dismiss) private var dismiss
    private var session: AccountSession { .shared }

    @State private var country = PhoneCountry.india
    @State private var national = ""
    @State private var sentTo: String?
    @State private var code = ""
    @State private var busy = false
    @State private var error: AuthFailure?
    @State private var resendAt: Date = .distantPast
    @State private var now = Date()
    @State private var verified = false
    @FocusState private var focus: Field?
    enum Field { case number, code }

    static let resendDelay: TimeInterval = 30

    private var e164: String? { PhoneFormat.e164(country: country, national: national) }
    private var resendIn: Int { max(0, Int(resendAt.timeIntervalSince(now).rounded(.up))) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            content
            footer.padding(.horizontal, 20).padding(.bottom, 8)
        }
        .background { TopoBackground(glow: false) }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear { focus = .number }
        .task(id: sentTo) {
            while !Task.isCancelled && sentTo != nil {
                now = Date()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var topBar: some View {
        var backAction: (() -> Void)? = nil
        if mode == .account || sentTo != nil { backAction = { back() } }
        var skipAction: (() -> Void)? = nil
        if mode == .onboarding && !verified { skipAction = onDone }
        return OnboardingTopBar(onBack: backAction, onSkip: skipAction)
    }

    private var content: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    heading

                    if sentTo == nil { numberField.padding(.top, 28) } else { codeField.padding(.top, 28) }

                    if let error, let text = error.errorDescription {
                        Label(text, systemImage: "exclamationmark.circle.fill")
                            .font(.footnote).foregroundStyle(CV.warning).padding(.top, 14)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if verified {
                        Label("Number verified", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(CV.success).padding(.top, 14)
                    }
                }
                .padding(.horizontal, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)

    }

    @ViewBuilder private var heading: some View {
        Text(sentTo == nil ? "Phone" : "Verify").cvEyebrow(color: Hue.ember).padding(.top, 12)
        Text(sentTo == nil ? "Add your number" : "Enter the code")
            .font(.system(.largeTitle, weight: .semibold)).tracking(-1)
            .foregroundStyle(CV.text).padding(.top, 10)
            .accessibilityAddTraits(.isHeader)
        if mode == .onboarding {
            EllisSays(text: subtitle, tier: .trail, mascotSize: 84).padding(.top, 12)
        } else {
            Text(subtitle)
                .font(.body).foregroundStyle(CV.muted).padding(.top, 12)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var subtitle: String {
        if let sentTo { return "We texted a 6-digit code to \(PhoneFormat.pretty(sentTo))." }
        return "It secures your account and is never shown on your profile. We'll text you a 6-digit code."
    }

    // MARK: Number

    private var numberField: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("Country", selection: $country) {
                    ForEach(PhoneCountry.all) { c in Text("\(c.name) (\(c.code))").tag(c) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(country.code).font(.title3.weight(.semibold).monospacedDigit())
                    Image(systemName: "chevron.down").font(.caption.weight(.bold))
                }
                .foregroundStyle(CV.text)
                .padding(.horizontal, 14).frame(height: 56)
                .background(CV.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .accessibilityLabel("Country code \(country.name), \(country.code)")

            TextField("Mobile number", text: $national)
                .keyboardType(.phonePad)
                .textContentType(.telephoneNumber)
                .font(.title3.weight(.semibold).monospacedDigit())
                .foregroundStyle(CV.text)
                .focused($focus, equals: .number)
                .padding(.horizontal, 16).frame(height: 56)
                .background(CV.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(focus == .number ? Hue.ember.opacity(0.6) : CV.separator, lineWidth: 1))
                .onChange(of: national) { _, _ in error = nil }
        }
    }

    // MARK: Code

    private var codeField: some View {
        ZStack {
            TextField("", text: $code)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($focus, equals: .code)
                .foregroundStyle(.clear).tint(.clear)
                .frame(height: 60)
                .accessibilityLabel("Verification code")
                .onChange(of: code) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(6))
                    if digits != new { code = digits }
                    error = nil
                    if digits.count == 6 { Task { await verify() } }
                }
            HStack(spacing: 8) {
                ForEach(0..<6, id: \.self) { i in
                    let chars = Array(code)
                    Text(i < chars.count ? String(chars[i]) : "")
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(CV.text)
                        .frame(maxWidth: .infinity).frame(height: 60)
                        .background(CV.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(i == chars.count && focus == .code ? Hue.ember : CV.separator, lineWidth: 1))
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture { focus = .code }
    }

    // MARK: Footer

    @ViewBuilder private var footer: some View {
        if verified {
            Button("Continue", action: onDone).buttonStyle(CVPrimaryButtonStyle())
        } else if sentTo == nil {
            Button {
                Task { await send() }
            } label: {
                if busy { ProgressView().tint(CV.onAccent) } else { Text("Send code") }
            }
            .buttonStyle(CVPrimaryButtonStyle())
            .disabled(e164 == nil || busy)
        } else {
            VStack(spacing: 8) {
                Button {
                    Task { await verify() }
                } label: {
                    if busy { ProgressView().tint(CV.onAccent) } else { Text("Verify") }
                }
                .buttonStyle(CVPrimaryButtonStyle())
                .disabled(code.count != 6 || busy)

                Button {
                    Task { await resend() }
                } label: {
                    Text(resendIn > 0 ? "Resend code in \(resendIn)s" : "Resend code")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(resendIn > 0 ? CV.dim : CV.text)
                        .monospacedDigit()
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .disabled(resendIn > 0 || busy)
            }
        }
    }

    // MARK: Actions

    private func back() {
        if sentTo != nil, !verified {
            sentTo = nil; code = ""; error = nil; focus = .number
        } else {
            dismiss()
        }
    }

    private func send() async {
        guard let number = e164 else { error = .phoneInvalid; return }
        busy = true; error = nil
        defer { busy = false }
        do {
            try await session.sendPhoneCode(number)
            sentTo = number
            resendAt = Date().addingTimeInterval(Self.resendDelay)
            now = Date()
            focus = .code
        } catch {
            self.error = (error as? AuthFailure) ?? .server
        }
    }

    private func resend() async {
        guard let number = sentTo else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            try await session.resendPhoneCode(number)
            resendAt = Date().addingTimeInterval(Self.resendDelay)
            code = ""
        } catch {
            self.error = (error as? AuthFailure) ?? .server
        }
    }

    private func verify() async {
        guard let number = sentTo, code.count == 6, !busy else { return }
        busy = true; error = nil
        defer { busy = false }
        do {
            try await session.verifyPhone(number, code: code)
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            verified = true
            focus = nil
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            self.error = (error as? AuthFailure) ?? .server
            code = ""
        }
    }
}
