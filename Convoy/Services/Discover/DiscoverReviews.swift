// DiscoverReviews.swift — rider reviews for Discover places and routes.
//
// Reviews are kept on this phone for now. The shared table (supabase/migrations/20261216000000_discover_reviews.sql)
// is review-only and NOT deployed; once it is, a remote source can be added behind `DiscoverReviewStore` without
// changing the screens. Nothing here invents reviews or ratings: an item with none says so.
import SwiftUI
import Observation

nonisolated struct DiscoverReview: Codable, Identifiable, Hashable, Sendable {
    var id = UUID().uuidString
    var targetId: String
    var rating: Int            // 1…5
    var text: String
    var author: String
    var createdAt = Date()
}

@MainActor @Observable
final class DiscoverReviewStore {
    static let shared = DiscoverReviewStore()
    private(set) var all: [DiscoverReview] = []
    private let defaults: UserDefaults
    private let key = "discover.reviews.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let d = defaults.data(forKey: key), let r = try? JSONDecoder().decode([DiscoverReview].self, from: d) { all = r }
    }

    func reviews(for id: String) -> [DiscoverReview] {
        all.filter { $0.targetId == id }.sorted { $0.createdAt > $1.createdAt }
    }

    /// Average and count, or nil when there are no reviews (never a placeholder rating).
    func summary(for id: String) -> (average: Double, count: Int)? {
        let r = reviews(for: id)
        guard !r.isEmpty else { return nil }
        return (Double(r.map(\.rating).reduce(0, +)) / Double(r.count), r.count)
    }

    func add(_ review: DiscoverReview) {
        var r = review
        r.rating = min(5, max(1, r.rating))
        r.text = r.text.trimmingCharacters(in: .whitespacesAndNewlines)
        all.append(r)
        persist()
    }

    func delete(_ id: String) { all.removeAll { $0.id == id }; persist() }

    private func persist() { if let d = try? JSONEncoder().encode(all) { defaults.set(d, forKey: key) } }
}

// MARK: - UI

struct ReviewsSection: View {
    let targetId: String
    let targetName: String
    @Environment(AppState.self) private var app
    @State private var writing = false
    @State private var showAll = false
    private var store: DiscoverReviewStore { .shared }

    var body: some View {
        let reviews = store.reviews(for: targetId)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "star.fill").foregroundStyle(Hue.honey)
                Text("Reviews").cvText(20, .bold)
                if let s = store.summary(for: targetId) {
                    Text(String(format: "%.1f · %d", s.average, s.count)).cvText(14, .semibold, color: CV.muted)
                }
                Spacer()
                Button { writing = true } label: {
                    Label("Write a review", systemImage: "square.and.pencil").cvText(14, .semibold, color: Hue.ember)
                }
                .buttonStyle(.plain)
            }
            if reviews.isEmpty {
                Text("No reviews yet. Ridden here? Be the first to tell other riders.").cvText(14, color: CV.muted)
            } else {
                ForEach(showAll ? reviews : Array(reviews.prefix(3))) { r in row(r) }
                if reviews.count > 3 && !showAll {
                    Button("Show all \(reviews.count)") { withAnimation(.snappy) { showAll = true } }
                        .cvText(14, .semibold, color: Hue.ember).buttonStyle(.plain)
                }
            }
            Text("Reviews are saved on this phone for now.").cvText(11, color: CV.dim)
        }
        .sheet(isPresented: $writing) {
            WriteReviewSheet(targetName: targetName) { rating, text in
                store.add(DiscoverReview(targetId: targetId, rating: rating, text: text,
                                         author: app.displayName.isEmpty ? "Rider" : app.displayName))
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func row(_ r: DiscoverReview) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(r.author).cvText(14, .semibold)
                Stars(value: r.rating, size: 11)
                Spacer()
                Text(r.createdAt, format: .dateTime.day().month(.abbreviated).year()).cvText(12, color: CV.dim)
            }
            if !r.text.isEmpty { Text(r.text).cvText(14, color: CV.text.opacity(0.9), lineHeight: 20) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CV.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

struct Stars: View {
    let value: Int
    var size: CGFloat = 14
    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...5, id: \.self) { i in
                Image(systemName: i <= value ? "star.fill" : "star").font(.system(size: size, weight: .semibold))
                    .foregroundStyle(i <= value ? Hue.honey : CV.dim)
            }
        }
        .accessibilityLabel("\(value) out of 5 stars")
    }
}

struct WriteReviewSheet: View {
    let targetName: String
    var onSubmit: (Int, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rating = 0
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Review \(targetName)").cvText(22, .bold).lineLimit(2)
            HStack(spacing: 10) {
                ForEach(1...5, id: \.self) { i in
                    Button { rating = i } label: {
                        Image(systemName: i <= rating ? "star.fill" : "star").font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(i <= rating ? Hue.honey : CV.dim)
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(i) stars")
                }
            }
            .sensoryFeedback(.selection, trigger: rating)
            TextField("Road condition, best time, where to eat, what to watch out for…", text: $text, axis: .vertical)
                .lineLimit(4...8)
                .cvText(15)
                .padding(14)
                .background(CV.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            DiscoverButton(title: "Post review", style: .primary) {
                onSubmit(rating, text); dismiss()
            }
            .disabled(rating == 0)
            .opacity(rating == 0 ? 0.5 : 1)
            Spacer(minLength: 0)
        }
        .padding(20)
        .presentationBackground(CV.bg2)
    }
}
