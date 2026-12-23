// AccountView.swift
// Account management: how you sign in, your phone, name and @handle, the app tour,
// sign out and account deletion (done by the `delete-account` Edge Function).

import SwiftUI
import AuthenticationServices

struct AccountView: View {
    @Environment(AppState.self) private var app
    private var session: AccountSession { .shared }

    @State private var rawNonce: String?
    @State private var busy = false
    @State private var message: String?
    @State private var showPhone = false
    @State private var showEdit = false
    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var deleting = false

    private var account: AccountSnapshot? { session.account }

    var body: some View {
        List {
            Section {
                row("Signed in with", value: account?.signInMethod.label ?? "Not signed in", symbol: "person.badge.key.fill")
                if let email = account?.email, account?.hasApple == true {
                    row("Email", value: account?.isPrivateRelayEmail == true ? "Hidden by Apple" : email, symbol: "envelope.fill")
                }
                if account?.hasApple != true {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(account?.isAnonymous == true
                             ? "You're riding as a guest. Add Sign in with Apple so this account, its rides and crews come with you to a new phone."
                             : "Add Sign in with Apple as a quicker way back in.")
                            .font(.footnote).foregroundStyle(CV.muted)
                        SignInWithAppleButton(.continue) { request in
                            rawNonce = AppleSignIn.configure(request)
                        } onCompletion: { result in
                            linkApple(result)
                        }
                        .signInWithAppleButtonStyle(.white)
                        .frame(height: 48)
                        .clipShape(Capsule())
                        .disabled(busy)
                        if let message {
                            Text(message).font(.footnote).foregroundStyle(CV.warning)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 6)
                }
            } header: { Text("Sign-in") }

            Section {
                Button { showPhone = true } label: {
                    HStack {
                        label("Phone", symbol: "phone.fill")
                        Spacer()
                        if let phone = account?.verifiedPhone {
                            Text(PhoneFormat.pretty(phone)).foregroundStyle(CV.muted).monospacedDigit()
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(CV.success)
                                .accessibilityLabel("Verified")
                        } else {
                            Text("Verify").foregroundStyle(Hue.ember).fontWeight(.semibold)
                        }
                    }
                }
                .disabled(account == nil)
            } header: { Text("Phone") } footer: {
                Text("Your number is never shown on your profile.")
            }

            Section {
                Button { showEdit = true } label: {
                    HStack {
                        label("Name and @handle", symbol: "pencil")
                        Spacer()
                        Text("@\(app.handle)").foregroundStyle(CV.muted)
                    }
                }
                Button {
                    session.replayHomeTour()
                    app.tab = .ride
                    app.popToRoot()
                } label: { label("Show the app tour again", symbol: "sparkles") }
            } header: { Text("Profile") }

            Section {
                Button(role: .destructive) { confirmSignOut = true } label: {
                    Text("Sign out").frame(maxWidth: .infinity)
                }
            } footer: {
                if account?.isAnonymous == true {
                    Text("Guest accounts can't be signed back into. Add Sign in with Apple first to keep this account.")
                }
            }

            Section {
                Button(role: .destructive) { confirmDelete = true } label: {
                    HStack {
                        Text("Delete account")
                        Spacer()
                        if deleting { ProgressView() }
                    }
                }
                .disabled(deleting || account == nil)
            } footer: {
                Text("Deletes your profile, rides, crews you created, emergency contacts and SOS history. This can't be undone.")
            }

            if let message, account?.hasApple == true {
                Section { Text(message).font(.footnote).foregroundStyle(CV.warning) }
            }
        }
        .scrollContentBackground(.hidden)
        .background(CV.bg)
        .navigationTitle("Account")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .task { await session.refreshAccount() }
        .navigationDestination(isPresented: $showPhone) {
            PhoneVerifyView(mode: .account) { showPhone = false }
        }
        .sheet(isPresented: $showEdit) { EditProfileSheet() }
        .confirmationDialog("Sign out of Convoy?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button(account?.isAnonymous == true ? "Sign out and lose this guest account" : "Sign out", role: .destructive) {
                Task { await session.signOut { await app.signOut() } }
            }
        }
        .alert("Delete your account?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Task { await deleteAccount() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(account?.hasApple == true
                 ? "Apple will ask you to confirm. Your rides, crews you created and safety details are removed for good."
                 : "Your rides, crews you created and safety details are removed for good.")
        }
    }

    private func label(_ title: String, symbol: String) -> some View {
        Label { Text(title).foregroundStyle(CV.text) } icon: {
            Image(systemName: symbol).foregroundStyle(Hue.ember)
        }
    }

    private func row(_ title: String, value: String, symbol: String) -> some View {
        HStack {
            label(title, symbol: symbol)
            Spacer()
            Text(value).foregroundStyle(CV.muted).multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private func linkApple(_ result: Result<ASAuthorization, Error>) {
        message = nil
        let cred: AppleCredential
        do { cred = try AppleSignIn.credential(from: result, rawNonce: rawNonce) } catch {
            let f = (error as? AuthFailure) ?? .appleUnavailable
            if f != .cancelled { message = f.errorDescription }
            return
        }
        Task {
            busy = true
            defer { busy = false }
            do {
                _ = try await session.continueWithApple(cred)
                await session.refreshAccount()
            } catch AuthFailure.appleBelongsToAnotherAccount {
                message = "This Apple ID already has its own Convoy account. To use it, sign out here first; nothing is moved between accounts."
            } catch {
                message = ((error as? AuthFailure) ?? .server).errorDescription
            }
        }
    }

    private func deleteAccount() async {
        deleting = true
        message = nil
        defer { deleting = false }
        do {
            try await session.deleteAccount { await app.signOut() }
        } catch let f as AuthFailure {
            if f != .cancelled { message = f.errorDescription }
        } catch {
            message = AuthFailure.server.errorDescription
        }
    }
}

/// Change display name and @handle. The server keeps the old handle if the new one is taken.
struct EditProfileSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var handle = ""
    @State private var available: Bool?
    @State private var saving = false
    @State private var error: String?

    private var clean: String { SupabaseManager.normalizeHandle(handle) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Your name", text: $name).textContentType(.name).autocorrectionDisabled().submitLabel(.next)
                }
                Section {
                    HStack(spacing: 2) {
                        Text("@").foregroundStyle(CV.muted)
                        TextField("handle", text: $handle)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                } header: { Text("@handle") } footer: {
                    if clean.count < 3 { Text("3–20 characters: letters, numbers or _") }
                    else if available == false { Text("@\(clean) is taken.").foregroundStyle(CV.warning) }
                    else if available == true && clean != app.handle { Text("@\(clean) is free.").foregroundStyle(CV.success) }
                }
                if let error { Section { Text(error).foregroundStyle(CV.warning) } }
            }
            .scrollContentBackground(.hidden)
            .background(CV.bg)
            .navigationTitle("Edit profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(saving || name.trimmingCharacters(in: .whitespaces).isEmpty || clean.count < 3 || available == false)
                }
            }
            .task(id: clean) {
                available = nil
                guard clean.count >= 3, clean != app.handle else { return }
                try? await Task.sleep(for: .milliseconds(400))
                guard !Task.isCancelled else { return }
                available = await SupabaseManager.shared.usernameAvailable(clean)
            }
        }
        .onAppear { name = app.displayName; handle = app.handle }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        saving = true
        error = nil
        defer { saving = false }
        do {
            let r = try await SupabaseManager.shared.claimProfile(displayName: name, username: clean, avatarData: nil)
            app.displayName = name.trimmingCharacters(in: .whitespaces)
            app.handle = r.username
            StorageService.shared.saveOnboardingCompleted(name: app.displayName, handle: r.username, imageData: app.avatarImageData)
            if r.username != clean { error = "@\(clean) was just taken, so you kept @\(r.username)."; return }
            dismiss()
        } catch {
            self.error = "Couldn't save. Check your connection and try again."
        }
    }
}
