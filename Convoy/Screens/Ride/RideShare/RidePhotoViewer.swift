// RidePhotoViewer.swift — full-screen view of a ride's photos: swipe through, share or delete.
import SwiftUI

struct RidePhotoViewer: View {
    let photos: [RidePhoto]
    let start: RidePhoto
    var onClose: () -> Void
    @State private var current: UUID?
    @State private var confirmDelete = false

    private var shown: RidePhoto? { photos.first { $0.id == (current ?? start.id) } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: Binding(get: { current ?? start.id }, set: { current = $0 })) {
                ForEach(photos) { p in
                    Group {
                        if let img = RidePhotoStore.shared.image(p) {
                            Image(uiImage: img).resizable().scaledToFit()
                        } else {
                            Image(systemName: "photo").font(.system(size: 30)).foregroundStyle(.white.opacity(0.4))
                        }
                    }
                    .tag(p.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            VStack {
                HStack {
                    circle("xmark", "Close", onClose)
                    Spacer()
                    if let p = shown, let n = photos.firstIndex(of: p) {
                        VStack(spacing: 2) {
                            Text("\(n + 1) of \(photos.count)").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            Text(p.takenAt.formatted(date: .abbreviated, time: .shortened) + (p.fromLibrary ? " · added" : ""))
                                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                        }
                    }
                    Spacer()
                    circle("square.and.arrow.up", "Share") {
                        if let p = shown, let img = RidePhotoStore.shared.image(p) { ShareSheetPresenter.present(items: [img]) }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 8)
                Spacer()
                Button { confirmDelete = true } label: {
                    Label("Delete", systemImage: "trash").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).frame(height: 40).background(.white.opacity(0.12), in: Capsule())
                }
                .padding(.bottom, 16)
            }
        }
        .environment(\.colorScheme, .dark)
        .confirmationDialog("Delete this photo from the ride?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete photo", role: .destructive) {
                guard let p = shown else { return }
                let remaining = photos.filter { $0.id != p.id }
                RidePhotoStore.shared.delete(p)
                if remaining.isEmpty { onClose() } else { current = remaining.first?.id }
            }
        } message: {
            Text("It's removed from this ride on this phone. This can't be undone.")
        }
    }

    private func circle(_ symbol: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 44, height: 44).background(.white.opacity(0.12), in: Circle())
        }
        .accessibilityLabel(label)
    }
}
