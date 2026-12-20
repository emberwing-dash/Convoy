import SwiftUI
import UIKit
import ImageIO
import Combine

// ============================================================
// CONVOY BIKE DATASET READER
// The team's bike images live on the `datasets` branch of the Convoy repo (not in the app):
//   bike/<Brand>/<Brand Model Year>.png   ~10k transparent PNGs, 80 brands
//   logo/<brand>.png                      131 brand logos
// The app lists that branch once a day and downloads each picture on first use.
// ============================================================
let githubRepoLink = "https://github.com/emberwing-dash/Convoy"
let imagesFolder   = "bike"
let logosFolder    = "logo"

enum BikeDataset {
    static let owner = "emberwing-dash"
    static let repo  = "Convoy"
    /// Branch that holds the images. The repo's default branch is the app itself, so never use HEAD.
    static let ref   = "datasets"
    /// Where the images used to live. Saved bikes and old catalog entries may still point here.
    static let legacyPrefix = "https://raw.githubusercontent.com/CodeBreakerYT/Convoy-dataset/HEAD/"
    static var rawPrefix: String { "https://raw.githubusercontent.com/\(owner)/\(repo)/\(ref)/" }

    /// Public URL of a file on the dataset branch (`bike/Honda/Honda CB300R 2022.png`).
    static func rawURL(_ path: String) -> URL? {
        let enc = path.split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        return URL(string: rawPrefix + enc)
    }

    /// Maps an image link from the old personal repo onto the team branch (same file paths).
    static func migrate(_ link: String) -> String {
        link.hasPrefix(legacyPrefix) ? rawPrefix + link.dropFirst(legacyPrefix.count) : link
    }
    static func url(_ link: String?) -> URL? { link.flatMap { URL(string: migrate($0)) } }

    /// Brand logo straight from the dataset (`logo/royal enfield.png`).
    static func logoURL(for brand: String) -> URL? {
        let b = brand.lowercased()
            .replacingOccurrences(of: "hero motocorp", with: "hero")
            .replacingOccurrences(of: "-", with: " ")
        return rawURL("logo/\(b).png")
    }
}

// MARK: - Model

struct Bike: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let name: String
    let category: String
    let url: URL

    /// Model year, from the trailing "2022" in "Honda CB300R 2022 STD" style names.
    var year: Int? {
        // Also reads ranges like "2013-14" as 2013.
        name.split(separator: " ").reversed().lazy
            .compactMap { t -> Int? in
                let head = t.prefix(4)
                guard head.count == 4, head.allSatisfy(\.isNumber), t.count == 4 || t.dropFirst(4).first == "-" else { return nil }
                return Int(head)
            }
            .first { (1900...2100).contains($0) }
    }
    /// Name without the brand prefix: "Honda CB300R 2022 STD" → "CB300R 2022 STD".
    var model: String {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard n.lowercased().hasPrefix(category.lowercased() + " ") else { return n }
        return String(n.dropFirst(category.count + 1))
    }
}

struct BikeLibrary {
    var bikes: [Bike] = []
    var logos: [String: URL] = [:]            // logo file name (no extension) -> url
    var brands: [String] { Array(Set(bikes.map(\.category))).sorted() }

    static func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }

    /// "Harley-Davidson" matches "harley davidson.png"; "Hero MotoCorp" matches "hero.png".
    func logo(for brand: String) -> URL? {
        let b = Self.norm(brand)
        if let exact = logos.first(where: { Self.norm($0.key) == b }) { return exact.value }
        return logos.first { let l = Self.norm($0.key); return !l.isEmpty && (b.hasPrefix(l) || l.hasPrefix(b)) }?.value
    }

    /// Checks if a local bundled asset logo is available
    static func localLogoAsset(for brand: String) -> String? {
        let b = Self.norm(brand)
        let localMap: [String: String] = [
            "bajaj": "logo_bajaj",
            "bmw": "logo_bmw",
            "ducati": "logo_ducati",
            "harleydavidson": "logo_harley_davidson",
            "hero": "logo_hero",
            "heromotocorp": "logo_hero",
            "honda": "logo_honda",
            "kawasaki": "logo_kawasaki",
            "ktm": "logo_ktm",
            "royalenfield": "logo_royal_enfield",
            "triumph": "logo_triumph",
            "tvs": "logo_tvs",
            "yamaha": "logo_yamaha",
            "suzuki": "logo_suzuki"
        ]
        if let direct = localMap[b] { return direct }
        for (k, v) in localMap {
            if b.contains(k) || k.contains(b) { return v }
        }
        return nil
    }
}

// MARK: - GitHub reader (lists the repo tree; no manifest needed)

enum GitHubReader {
    private struct Tree: Decodable { struct Node: Decodable { let path: String; let type: String }; let tree: [Node] }

    static func ownerRepo(from link: String) -> (String, String)? {
        let parts = link.replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "").split(separator: "/").map(String.init)
        guard parts.count >= 3, parts[0].contains("github.com") else { return nil }
        return (parts[1], parts[2].replacingOccurrences(of: ".git", with: ""))
    }

    private static var cacheFile: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("bike-dataset-\(BikeDataset.ref).json")
    }
    private static func cached(maxAge: TimeInterval?) -> [String]? {
        let f = cacheFile
        guard let d = try? Data(contentsOf: f), let list = try? JSONDecoder().decode([String].self, from: d) else { return nil }
        if let maxAge {
            let modified = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            guard Date().timeIntervalSince(modified) < maxAge else { return nil }
        }
        return list
    }

    static func load() async throws -> BikeLibrary {
        let owner = BikeDataset.owner, repo = BikeDataset.repo
        // GitHub allows 60 unauthenticated calls/hour per IP and the list is ~3 MB, so keep it a day.
        if let list = cached(maxAge: 24 * 3600) { return library(from: list, owner: owner, repo: repo) }
        guard let apiURL = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/git/trees/\(BikeDataset.ref)?recursive=1") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: apiURL, timeoutInterval: 30)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let paths = try JSONDecoder().decode(Tree.self, from: data).tree.filter { $0.type == "blob" }.map(\.path)
            if let enc = try? JSONEncoder().encode(paths) { try? enc.write(to: cacheFile, options: .atomic) }
            return library(from: paths, owner: owner, repo: repo)
        } catch {   // offline / rate-limited -> fall back to the last saved list, however old
            if let list = cached(maxAge: nil) { return library(from: list, owner: owner, repo: repo) }
            throw error
        }
    }

    private static func rawURL(_ p: String, _ owner: String, _ repo: String) -> URL? { BikeDataset.rawURL(p) }

    private static func library(from paths: [String], owner: String, repo: String) -> BikeLibrary {
        let exts = ["png", "jpg", "jpeg", "webp"]
        let bp = imagesFolder.isEmpty ? "" : imagesFolder + "/"
        let lp = logosFolder.isEmpty ? "" : logosFolder + "/"
        var lib = BikeLibrary()
        for p in paths {
            if p.hasPrefix(bp) {
                let rel = String(p.dropFirst(bp.count)).split(separator: "/").map(String.init)
                guard rel.count == 2, exts.contains((rel[1] as NSString).pathExtension.lowercased()),
                      let url = rawURL(p, owner, repo) else { continue }
                lib.bikes.append(Bike(path: p, name: (rel[1] as NSString).deletingPathExtension, category: rel[0], url: url))
            } else if p.hasPrefix(lp) {
                let rel = String(p.dropFirst(lp.count))
                guard !rel.contains("/"), exts.contains((rel as NSString).pathExtension.lowercased()),
                      let url = rawURL(p, owner, repo) else { continue }
                lib.logos[(rel as NSString).deletingPathExtension] = url
            }
        }
        lib.bikes.sort { ($0.category, $0.name) < ($1.category, $1.name) }
        return lib
    }
}

// MARK: - Cached image (downloads once, then loads from disk/memory)

enum ImageCache {
    static let session: URLSession = {
        let c = URLSessionConfiguration.default
        c.urlCache = URLCache(memoryCapacity: 50_000_000, diskCapacity: 500_000_000)
        c.requestCachePolicy = .returnCacheDataElseLoad
        return URLSession(configuration: c)
    }()
    static let mem = NSCache<NSURL, UIImage>()

    nonisolated static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixel]
        guard let src, let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return UIImage(data: data) }
        return UIImage(cgImage: cg)
    }
}

struct CachedImage<Placeholder: View>: View {
    let url: URL?
    var placeholder: () -> Placeholder
    @State private var image: UIImage?
    @State private var failed = false

    init(url: URL?, @ViewBuilder placeholder: @escaping () -> Placeholder) {
        self.url = url
        self.placeholder = placeholder
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if failed || url == nil {
                placeholder()
            } else {
                // Quiet themed placeholder while the picture downloads.
                Image(systemName: "motorcycle")
                    .font(.system(size: 22, weight: .regular))
                    .foregroundStyle(CV.muted.opacity(0.35))
                    .symbolEffect(.pulse, options: .repeating)
            }
        }
        .task(id: url) {
            guard let url else { return }
            if let hit = ImageCache.mem.object(forKey: url as NSURL) {
                image = hit
                return
            }
            do {
                let (d, _) = try await ImageCache.session.data(from: url)
                // Decode at screen size, not the PNG's full size, so long lists scroll smoothly.
                if let img = await Task.detached(priority: .userInitiated, operation: { ImageCache.downsample(d, maxPixel: 900) }).value {
                    ImageCache.mem.setObject(img, forKey: url as NSURL)
                    image = img
                } else {
                    failed = true
                }
            } catch {
                failed = true
            }
        }
    }
}

extension CachedImage where Placeholder == AnyView {
    init(url: URL?) {
        self.init(url: url) {
            AnyView(
                Image(systemName: "motorcycle")
                    .font(.system(size: 24))
                    .foregroundStyle(CV.red)
            )
        }
    }
}

// MARK: - ViewModel

@MainActor
final class BikeGalleryModel: ObservableObject {
    @Published var library = BikeLibrary()
    @Published var selected: String?          // nil = brand picker
    @Published var search = ""
    @Published var loading = false
    @Published var error: String?

    var results: [Bike] {
        library.bikes.filter {
            (selected == nil || $0.category == selected) &&
            (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.category.localizedCaseInsensitiveContains(search))
        }
    }

    func load() async {
        loading = true
        error = nil
        do {
            library = try await GitHubReader.load()
        } catch {
            self.error = "Couldn't read the repo. Check connection."
        }
        loading = false
    }
}


// MARK: - Shared dataset store (Add Bike search)

/// Loads the bike list once per launch and searches it. Searching is word-based, so
/// "duke 390", "re hunter" or "yamaha r15" all work.
@MainActor @Observable
final class BikeDatasetStore {
    static let shared = BikeDatasetStore()
    private(set) var library = BikeLibrary()
    private(set) var loading = false
    private(set) var failed = false
    private var index: [(bike: Bike, key: String)] = []

    var isEmpty: Bool { library.bikes.isEmpty }

    func loadIfNeeded() async {
        guard library.bikes.isEmpty, !loading else { return }
        loading = true; failed = false
        do {
            let lib = try await GitHubReader.load()
            library = lib
            index = lib.bikes.map { ($0, Self.key("\($0.category) \($0.name)")) }
        } catch { failed = true }
        loading = false
    }

    private static let aliases: [String: String] = ["re": "royal enfield", "hero motocorp": "hero", "harley": "harley davidson"]
    static func key(_ s: String) -> String {
        s.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }.reduce(into: "") { $0.append($1) }
            .split(separator: " ").joined(separator: " ")
    }

    /// Bikes whose brand + name contain every word of `query`, newest first, at most `limit`.
    func search(_ query: String, limit: Int = 60) -> [Bike] {
        var q = Self.key(query)
        for (a, full) in Self.aliases where q == a || q.hasPrefix(a + " ") { q = full + q.dropFirst(a.count) }
        let words = q.split(separator: " ")
        guard !words.isEmpty else { return [] }
        let hits = index.lazy.filter { e in
            return words.allSatisfy { e.key.contains($0) }
        }.map(\.bike)
        return Array(hits.sorted { ($0.year ?? 0) > ($1.year ?? 0) }.prefix(limit))
    }

    func count(for query: String) -> Int { search(query, limit: .max).count }
}

// MARK: - Bike specs (bundled)

/// Engine, power, torque, weight, tank, top speed and mileage for ~9,700 dataset bikes, converted from
/// the dataset's spec file by `scripts/build_bike_specs.py` and shipped in the app (Resources/bike-specs.json).
struct BikeSpecs: Equatable, Sendable {
    var cc: Int?, bhp: Double?, nm: Double?, kg: Int?, tankL: Double?, topKmh: Int?, kmpl: Double?

    private struct File: Decodable { let bikes: [String: [Double?]] }
    nonisolated(unsafe) private static var table: [String: [Double?]]?
    private static let lock = NSLock()

    private static func all() -> [String: [Double?]] {
        lock.lock(); defer { lock.unlock() }
        if let table { return table }
        let t = Bundle.main.url(forResource: "bike-specs", withExtension: "json")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode(File.self, from: $0).bikes } ?? [:]
        table = t
        return t
    }

    /// Specs for a dataset path such as `bike/KTM/KTM 390 Duke 2021.png`.
    static func lookup(path: String) -> BikeSpecs? {
        var key = path.hasPrefix("bike/") ? String(path.dropFirst(5)) : path
        if let dot = key.lastIndex(of: ".") { key = String(key[..<dot]) }
        guard let r = all()[key], r.count >= 7 else { return nil }
        return BikeSpecs(cc: r[0].map { Int($0) }, bhp: r[1], nm: r[2], kg: r[3].map { Int($0) },
                         tankL: r[4], topKmh: r[5].map { Int($0) }, kmpl: r[6])
    }

    /// Specs for a saved picture link on the dataset branch (old personal-repo links work too).
    static func lookup(imageURL: String?) -> BikeSpecs? {
        guard let link = imageURL.map(BikeDataset.migrate), link.hasPrefix(BikeDataset.rawPrefix),
              let path = String(link.dropFirst(BikeDataset.rawPrefix.count)).removingPercentEncoding else { return nil }
        return lookup(path: path)
    }
}

extension GarageBike {
    /// Fills only the spec fields that are still empty; anything the rider typed is kept.
    func fillingMissingSpecs() -> GarageBike {
        guard let s = BikeSpecs.lookup(imageURL: imageURL) else { return self }
        var b = self
        b.engineCC = b.engineCC ?? s.cc
        b.powerBHP = b.powerBHP ?? s.bhp
        b.torqueNM = b.torqueNM ?? s.nm
        b.weightKG = b.weightKG ?? s.kg
        b.tankL = b.tankL ?? s.tankL
        b.topSpeedKMH = b.topSpeedKMH ?? s.topKmh
        b.mileageKMPL = b.mileageKMPL ?? s.kmpl
        return b
    }
}
