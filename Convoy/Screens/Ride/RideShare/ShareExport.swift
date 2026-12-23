// ShareExport.swift — saving, sharing and posting a rendered share card.
import SwiftUI
import Photos

// MARK: - Post the card to the Crew feed

struct CrewPostSheet: View {
    @Environment(AppState.self) private var app
    @Environment(\.dismiss) private var dismiss
    let log: RideLog
    let image: UIImage?
    var onPosted: () -> Void
    @State private var caption = ""
    @State private var posting = false
    @State private var error: String?

    private var alreadyPosted: Bool { (RideRecorder.shared.logs.first { $0.id == log.id }?.postId ?? log.postId) != nil }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(alreadyPosted ? "Update your Crew post" : "Post to your Crew feed").cvText(22, .bold, inter: true)
                    .padding(.top, 20)
                if let image {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(maxWidth: .infinity).frame(maxHeight: 340)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                if !alreadyPosted {
                    TextField("", text: $caption, prompt: Text("How was the ride?").foregroundColor(CV.text.opacity(0.35)), axis: .vertical)
                        .lineLimit(3...6)
                        .font(.system(size: 15)).foregroundStyle(CV.text)
                        .padding(14)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
                        .onChange(of: caption) { _, v in if v.count > 500 { caption = String(v.prefix(500)) } }
                }
                Label("Visible to everyone on Convoy. Riders can like and comment.", systemImage: "globe")
                    .font(.system(size: 12)).foregroundStyle(CV.muted)
                if let error { Text(error).cvText(13, .semibold, color: CV.danger, inter: true) }
                Button(action: post) {
                    HStack(spacing: 8) {
                        if posting { ProgressView().tint(CV.onAccent) }
                        Text(alreadyPosted ? "Use this card" : "Post to Crew feed").cvText(16, .bold, color: CV.onAccent, inter: true)
                    }
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .background(Color(hex: 0xF3EEE2), in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(posting || image == nil)
            }
            .padding(.horizontal, 20)
        }
        .environment(\.colorScheme, .dark)
    }

    private func post() {
        guard let png = image?.pngData() else { return }
        posting = true; error = nil
        Task {
            defer { posting = false }
            do {
                var l = RideRecorder.shared.logs.first { $0.id == log.id } ?? log
                if l.postId == nil {
                    l = try await app.social.share(l, caption: caption.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                try await app.social.attachCard(to: l, png: png)
                dismiss()
                onPosted()
            } catch {
                self.error = SocialError.from(error).message
            }
        }
    }
}

// MARK: - Export

@MainActor
enum CardExporter {
    static func render<V: View>(_ view: V, scale: CGFloat, transparent: Bool) -> UIImage? {
        let r = ImageRenderer(content: view)
        r.scale = scale
        r.isOpaque = !transparent
        return r.uiImage
    }

    /// Saves a PNG to Photos (asks for add-only access the first time).
    static func saveToPhotos(_ image: UIImage) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited, let png = image.pngData() else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
            }
            return true
        } catch { return false }
    }

    static func copyToPasteboard(_ image: UIImage) {
        guard let png = image.pngData() else { return }
        UIPasteboard.general.setData(png, forPasteboardType: "public.png")
    }
}

enum ShareSheetPresenter {
    @MainActor static func present(items: [Any]) {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              var top = scene.windows.first(where: \.isKeyWindow)?.rootViewController else { return }
        while let next = top.presentedViewController { top = next }
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        top.present(vc, animated: true)
    }
}

extension UIImage {
    func downsized(maxSide: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        guard longest > maxSide else { return self }
        let k = maxSide / longest
        let target = CGSize(width: size.width * k, height: size.height * k)
        return UIGraphicsImageRenderer(size: target).image { _ in draw(in: CGRect(origin: .zero, size: target)) }
    }
}
