// build_routes.swift — turn routes_spec.json (names only) into discover_routes.json with real geometry.
// Run on a Mac with network:  swift scripts/discover/build_routes.swift scripts/discover/routes_spec.json <out.json>
//
// * Every stop is geocoded with Apple's geocoder ("<name>, <state>, India"); a result is accepted only when the
//   placemark's state matches the stated state (Ladakh / Jammu and Kashmir are accepted for each other).
// * Each leg is drawn with Apple Maps directions (automobile — the closest road profile to a motorcycle).
// * The line is simplified (Douglas–Peucker, ~60 m tolerance) to keep the bundle small.
// A route with any stop or leg that fails is left out and reported; nothing is guessed.
import Foundation
import MapKit
import CoreLocation

struct Spec: Decodable { let routes: [R]
    struct R: Decodable { let id, title, region: String; let tags: [String]; let season: String?; let stops: [String] } }

struct P: Codable { let lat: Double; let lon: Double }

func sameState(_ a: String?, _ want: String) -> Bool {
    guard let a = a?.lowercased() else { return false }
    let w = want.lowercased()
    if a.contains(w) || w.contains(a) { return true }
    let jk: Set<String> = ["ladakh", "jammu and kashmir", "jammu & kashmir"]
    if jk.contains(w) && jk.contains(where: { a.contains($0) }) { return true }
    if w == "puducherry" && a.contains("pondicherry") { return true }
    if w == "odisha" && a.contains("orissa") { return true }
    return false
}

func geocode(_ name: String, _ state: String) async -> CLLocationCoordinate2D? {
    let g = CLGeocoder()
    for q in ["\(name), \(state), India", "\(name), India"] {
        if let marks = try? await g.geocodeAddressString(q) {
            if let m = marks.first(where: { sameState($0.administrativeArea, state) }), let c = m.location?.coordinate { return c }
        }
        try? await Task.sleep(nanoseconds: 1_300_000_000)
    }
    return nil
}

func leg(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) async -> MKRoute? {
    let r = MKDirections.Request()
    r.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
    r.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
    r.transportType = .automobile
    for _ in 0..<3 {
        if let res = try? await MKDirections(request: r).calculate(), let route = res.routes.first { return route }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
    }
    return nil
}

/// Fallback for roads Apple Maps does not route (e.g. Zoji La, Baralacha La): the public OSRM router on OpenStreetMap roads.
func osrmLeg(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) async -> (pts: [CLLocationCoordinate2D], m: Double, s: Double)? {
    let u = URL(string: "https://router.project-osrm.org/route/v1/driving/\(a.longitude),\(a.latitude);\(b.longitude),\(b.latitude)?overview=full&geometries=geojson")!
    var req = URLRequest(url: u); req.setValue("DiscoverDataPipeline/1.0 (route builder)", forHTTPHeaderField: "User-Agent")
    for _ in 0..<3 {
        if let (d, _) = try? await URLSession.shared.data(for: req),
           let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any], (j["code"] as? String) == "Ok",
           let r = (j["routes"] as? [[String: Any]])?.first, let g = r["geometry"] as? [String: Any],
           let c = g["coordinates"] as? [[Double]], let m = r["distance"] as? Double, let s = r["duration"] as? Double {
            return (c.map { CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) }, m, s)
        }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
    }
    return nil
}

func simplify(_ pts: [P], tol: Double) -> [P] {
    guard pts.count > 2 else { return pts }
    func d(_ p: P, _ a: P, _ b: P) -> Double {
        let k = cos(a.lat * .pi / 180) * 111_320, m = 110_540.0
        let (x, y) = ((p.lon - a.lon) * k, (p.lat - a.lat) * m), (dx, dy) = ((b.lon - a.lon) * k, (b.lat - a.lat) * m)
        let len = dx * dx + dy * dy
        if len == 0 { return (x * x + y * y).squareRoot() }
        let t = max(0, min(1, (x * dx + y * dy) / len))
        return ((x - t * dx) * (x - t * dx) + (y - t * dy) * (y - t * dy)).squareRoot()
    }
    var keep = [Bool](repeating: false, count: pts.count); keep[0] = true; keep[pts.count - 1] = true
    var stack = [(0, pts.count - 1)]
    while let (i, j) = stack.popLast() {
        var best = 0.0, idx = -1
        for k in (i + 1)..<j { let v = d(pts[k], pts[i], pts[j]); if v > best { best = v; idx = k } }
        if best > tol, idx > 0 { keep[idx] = true; stack.append((i, idx)); stack.append((idx, j)) }
    }
    return pts.enumerated().filter { keep[$0.offset] }.map(\.element)
}

let args = CommandLine.arguments
let spec = try JSONDecoder().decode(Spec.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
var geo: [String: CLLocationCoordinate2D] = [:]
// Optional third argument: stops resolved from Wikidata by resolve_route_stops.py ({"Name|State": {"lat":…,"lon":…}}).
// Those are used as-is; Apple's geocoder is only asked for stops missing there.
if args.count > 3, let d = try? Data(contentsOf: URL(fileURLWithPath: args[3])),
   let m = try? JSONDecoder().decode([String: P].self, from: d) {
    for (k, v) in m { geo[k] = CLLocationCoordinate2D(latitude: v.lat, longitude: v.lon) }
}
var out: [[String: Any]] = []
var failed: [String] = []

for r in spec.routes {
    var coords: [CLLocationCoordinate2D] = [], names: [String] = [], ok = true
    for s in r.stops {
        let parts = s.split(separator: "|").map(String.init)
        let key = s
        if geo[key] == nil { geo[key] = await geocode(parts[0], parts[1]); try? await Task.sleep(nanoseconds: 1_300_000_000) }
        guard let c = geo[key] else { failed.append("\(r.id): could not place \(s)"); ok = false; break }
        coords.append(c); names.append(parts[0])
    }
    guard ok else { continue }
    var line: [P] = [], meters = 0.0, seconds = 0.0, cum: [Double] = [0], osmLegs = 0
    for i in 0..<(coords.count - 1) {
        var buf: [CLLocationCoordinate2D]
        let crow = CLLocation(latitude: coords[i].latitude, longitude: coords[i].longitude)
            .distance(from: CLLocation(latitude: coords[i + 1].latitude, longitude: coords[i + 1].longitude))
        var apple = await leg(coords[i], coords[i + 1])
        // Apple sometimes detours hundreds of km where a direct road exists (e.g. Udhampur → Banihal); prefer OSM's road then.
        var osm: (pts: [CLLocationCoordinate2D], m: Double, s: Double)? = nil
        if let a = apple, crow > 5000, a.distance > 3 * crow, let o = await osrmLeg(coords[i], coords[i + 1]), o.m < a.distance { apple = nil; osm = o }
        if let l = apple {
            buf = [CLLocationCoordinate2D](repeating: .init(), count: l.polyline.pointCount)
            l.polyline.getCoordinates(&buf, range: NSRange(location: 0, length: buf.count))
            meters += l.distance; seconds += l.expectedTravelTime
        } else if let o: (pts: [CLLocationCoordinate2D], m: Double, s: Double) = await { if let osm { return osm }; return await osrmLeg(coords[i], coords[i + 1]) }() {
            buf = o.pts; meters += o.m; seconds += o.s; osmLegs += 1
        } else { failed.append("\(r.id): no road \(names[i]) → \(names[i + 1])"); ok = false; break }
        line += buf.map { P(lat: ($0.latitude * 1e5).rounded() / 1e5, lon: ($0.longitude * 1e5).rounded() / 1e5) }
        cum.append(meters / 1000)
        let straight = CLLocation(latitude: coords[i].latitude, longitude: coords[i].longitude)
            .distance(from: CLLocation(latitude: coords[i + 1].latitude, longitude: coords[i + 1].longitude)) / 1000
        if straight > 5, (cum[cum.count - 1] - cum[cum.count - 2]) > 4 * straight {
            failed.append("\(r.id): leg \(names[i]) → \(names[i + 1]) is \(Int(cum[cum.count - 1] - cum[cum.count - 2])) km by road for \(Int(straight)) km straight — check stop placement")
        }
        try? await Task.sleep(nanoseconds: 700_000_000)
    }
    guard ok else { continue }
    let simple = simplify(line, tol: 60)
    func stop(_ i: Int) -> [String: Any] {
        ["name": names[i], "coord": ["lat": coords[i].latitude, "lon": coords[i].longitude], "km": (cum[i] * 10).rounded() / 10,
         "state": r.stops[i].split(separator: "|").last.map(String.init) ?? ""]
    }
    var rec: [String: Any] = [
        "id": "rt-" + r.id, "title": r.title, "region": r.region, "tags": r.tags,
        "start": stop(0), "end": stop(coords.count - 1),
        "stops": (1..<(coords.count - 1)).map(stop),
        "geometry": simple.map { ["lat": $0.lat, "lon": $0.lon] },
        "road_km": (meters / 100).rounded() / 10, "drive_minutes": Int((seconds / 60).rounded()),
        "source": osmLegs == 0 ? "convoy-curated; stops geocoded and line drawn with Apple Maps directions"
            : "convoy-curated; stops geocoded; line drawn with Apple Maps directions, \(osmLegs) leg\(osmLegs == 1 ? "" : "s") with OSRM on OpenStreetMap roads (© OpenStreetMap contributors, ODbL)",
        "summary": "\(names.first!) to \(names.last!) through \(names.dropFirst().dropLast().joined(separator: ", ")).".replacingOccurrences(of: " through .", with: "."),
    ]
    if let s = r.season { rec["season"] = s }
    out.append(rec)
    print("✓ \(r.id): \(Int(meters / 1000)) km, \(simple.count) points", terminator: "\n")
}
let doc: [String: Any] = ["schema": "convoy.discoverRoutes/1", "count": out.count, "routes": out,
                          "attribution": "Road lines and town positions: Apple Maps. Route selection: Convoy."]
try JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys]).write(to: URL(fileURLWithPath: args[2]))
print("\(out.count) routes written; \(failed.count) problems")
failed.forEach { print("  ✗ \($0)") }
