// CrewDetailView.swift
import SwiftUI

struct CrewDetailView: View {
    @Environment(AppState.self) private var app
    let crewID: UUID

    @State private var showLeaveConfirmation = false
    @State private var memberToRemove: CrewMember?
    @State private var copied = false

    private var crew: CrewGroup? {
        app.crews.first { $0.id == crewID }
    }

    private var isCurrentUserAdmin: Bool {
        guard let crew else { return false }
        return crew.members.first(where: { $0.name == app.displayName })?.detail == "Admin"
    }

    var body: some View {
        ZStack(alignment: .top) {
            ScreenBackground()

            if let crew {
                ScrollView {
                    VStack(spacing: 0) {
                        hero(crew).padding(.top, 70)
                        actions(crew).padding(.top, 24)
                        membersSection(crew).padding(.top, 30)
                        leaveButton.padding(.top, 24)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 40)
                }
                .scrollIndicators(.hidden)
            } else {
                VStack {
                    Spacer()
                    Text("This crew was deleted")
                        .cvText(15, color: CV.muted, inter: true)
                    Spacer()
                }
            }

            CircleBackButton { app.pop() }
                .padding(.leading, 20)
                .padding(.top, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .background(SwipeBackEnabler())
        .alert("Leave Crew", isPresented: $showLeaveConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Leave", role: .destructive) {
                Task {
                    _ = await app.leaveCrew(id: crewID)
                    app.pop()
                }
            }
        } message: {
            Text("Are you sure you want to leave \(crew?.name ?? "this crew")?")
        }
        .alert("Remove Member", isPresented: Binding(get: { memberToRemove != nil }, set: { if !$0 { memberToRemove = nil } })) {
            Button("Cancel", role: .cancel) { memberToRemove = nil }
            Button("Remove", role: .destructive) {
                if let m = memberToRemove {
                    Task {
                        _ = await app.removeCrewMember(crewId: crewID, memberId: m.id)
                        memberToRemove = nil
                    }
                }
            }
        } message: {
            Text("Remove \(memberToRemove?.name ?? "this member") from \(crew?.name ?? "the crew")?")
        }
    }

    // MARK: - Sections

    private func tint(_ c: CrewGroup) -> Color { c.badgeTint }

    private func hero(_ crew: CrewGroup) -> some View {
        let t = tint(crew)
        let riders = max(crew.memberCount, 1)
        return VStack(spacing: 0) {
            Group {
                if let data = crew.avatarData, let img = UIImage(data: data) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Text(crew.initials).font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(t)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(CV.surface)
                }
            }
            .frame(width: 80, height: 80)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))

            Text(crew.name).cvText(24, .bold, color: CV.text, tracking: -0.3, inter: true)
                .multilineTextAlignment(.center).lineLimit(2)
                .padding(.top, 16)
            Text("\(riders) rider\(riders == 1 ? "" : "s") · since \(crew.since.formatted(.dateTime.month(.abbreviated).year()))\(isCurrentUserAdmin ? " · Admin" : "")")
                .cvText(13, color: CV.muted, inter: true)
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }

    private func actions(_ crew: CrewGroup) -> some View {
        VStack(spacing: 12) {
            Button { app.push(.crewInvite(crew.id)) } label: {
                Label("Invite riders", systemImage: "person.badge.plus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(CV.onAccent)
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(Color.white, in: Capsule())
            }
            .buttonStyle(PressScale())

            HStack(spacing: 0) {
                Text("Crew code").cvText(13, color: CV.muted, inter: true)
                Spacer()
                Text(copied ? "Copied" : crew.code.uppercased())
                    .font(.system(size: 14, weight: .semibold, design: .monospaced)).tracking(0.8)
                    .foregroundStyle(copied ? CV.success : CV.text)
                Button { copy(crew) } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CV.muted).frame(width: 36, height: 36)
                }
                .buttonStyle(.plain).padding(.leading, 6)
                ShareLink(item: "Join my ride crew \(crew.name) on Convoy with code \(crew.code.uppercased())") {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(CV.muted).frame(width: 36, height: 36)
                }
            }
            .padding(.leading, 16).padding(.trailing, 6).frame(height: 50)
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        }
    }

    private func membersSection(_ crew: CrewGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("MEMBERS").cvText(12, .semibold, color: CV.muted, tracking: 1.1, inter: true)
                Text("\(max(crew.memberCount, 1))").cvText(12, .semibold, color: CV.dim, inter: true)
                Spacer()
            }
            .padding(.leading, 4)

            VStack(spacing: 0) {
                if crew.members.isEmpty {
                    memberRow(name: app.displayName, detail: "You", avatar: app.avatarImageData, isYou: true, pending: false, removable: nil)
                } else {
                    ForEach(Array(crew.members.enumerated()), id: \.element.id) { i, m in
                        if i > 0 { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1).padding(.leading, 66) }
                        let you = m.name == app.displayName
                        memberRow(name: m.name, detail: m.detail, avatar: m.avatarData, isYou: you, pending: m.pending,
                                  removable: (isCurrentUserAdmin && !you) ? m : nil)
                    }
                }
            }
            .background(CV.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
        }
    }

    private func memberRow(name: String, detail: String, avatar: Data?, isYou: Bool, pending: Bool, removable: CrewMember?) -> some View {
        HStack(spacing: 12) {
            AvatarChip(data: avatar, name: name, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(name).cvText(15, .semibold, color: CV.text, inter: true).lineLimit(1)
                    if isYou && detail != "You" {
                        Text("(you)").cvText(13, color: CV.dim, inter: true)
                    }
                }
                HStack(spacing: 4) {
                    if pending { Image(systemName: "hourglass").font(.system(size: 9)).foregroundStyle(CV.warning) }
                    Text(pending ? "Invite pending" : detail)
                        .cvText(12, color: pending ? CV.warning : CV.muted, inter: true)
                }
            }
            Spacer()
            if let m = removable {
                Menu {
                    Button("Remove from crew", systemImage: "person.fill.xmark", role: .destructive) { memberToRemove = m }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .semibold)).foregroundStyle(CV.muted)
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    private var leaveButton: some View {
        Button { showLeaveConfirmation = true } label: {
            Text("Leave crew").cvText(15, .semibold, color: CV.danger, inter: true)
                .frame(maxWidth: .infinity).frame(height: 44)
        }
        .buttonStyle(.plain)
    }

    private func copy(_ crew: CrewGroup) {
        UIPasteboard.general.string = crew.code
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        withAnimation(.snappy) { copied = true }
        Task { try? await Task.sleep(for: .seconds(1.6)); withAnimation(.snappy) { copied = false } }
    }
}

extension CrewGroup {
    /// Stable per-crew colour so a crew looks the same in the list and on its page.
    var badgeTint: Color {
        let tints: [Color] = [Hue.ember, Hue.sky, Hue.sage, Hue.lavender, Hue.rose, Hue.honey, Hue.teal, Hue.periwinkle]
        let h = id.uuidString.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
        return tints[h % tints.count]
    }
    var initials: String {
        name.split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}
