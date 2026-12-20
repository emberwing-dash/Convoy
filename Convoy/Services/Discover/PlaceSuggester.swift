import Foundation
import MapKit
import Observation
import SwiftUI

/// Type-ahead place suggestions as you type (Apple Maps autocomplete, the same idea as Google Maps search):
/// suggestions arrive per keystroke with the matched characters, and a pick is resolved to a coordinate only on tap.
@MainActor @Observable
final class PlaceSuggester: NSObject, MKLocalSearchCompleterDelegate {
    struct Suggestion: Identifiable, Hashable {
        let id: String
        let title: String
        let subtitle: String
        /// Ranges of `title` that match what was typed, for bold highlighting.
        let highlights: [NSRange]
        fileprivate let completion: MKLocalSearchCompletion
        static func == (a: Suggestion, b: Suggestion) -> Bool { a.id == b.id }
        func hash(into h: inout Hasher) { h.combine(id) }
    }

    private(set) var suggestions: [Suggestion] = []
    private(set) var searching = false
    private let completer = MKLocalSearchCompleter()

    /// - Parameter pointsOfInterest: include named sights and businesses, not just towns and addresses.
    init(pointsOfInterest: Bool = true) {
        super.init()
        completer.delegate = self
        completer.resultTypes = pointsOfInterest ? [.address, .pointOfInterest] : [.address]
        // Bias to India, where Convoy's catalogue is.
        completer.region = MKCoordinateRegion(center: .init(latitude: 22.5, longitude: 80.0),
                                              span: .init(latitudeDelta: 30, longitudeDelta: 30))
    }

    func update(_ query: String, near: Coord? = nil) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { completer.cancel(); suggestions = []; searching = false; return }
        if let near {
            completer.region = MKCoordinateRegion(center: .init(latitude: near.lat, longitude: near.lon),
                                                  span: .init(latitudeDelta: 12, longitudeDelta: 12))
        }
        searching = true
        completer.queryFragment = q
    }

    /// Coordinate and a short "Town, State" name for a picked suggestion.
    func resolve(_ s: Suggestion) async -> (name: String, coord: Coord)? {
        let req = MKLocalSearch.Request(completion: s.completion)
        guard let item = try? await MKLocalSearch(request: req).start().mapItems.first else { return nil }
        let c = item.placemark.coordinate
        let state = item.placemark.administrativeArea
        let name = [s.title, state].compactMap { $0 }.filter { !$0.isEmpty }
        return (Array(NSOrderedSet(array: name)).compactMap { $0 as? String }.joined(separator: ", "), Coord(lat: c.latitude, lon: c.longitude))
    }

    // MapKit calls the completer delegate on the main thread.
    nonisolated func completerDidUpdateResults(_ c: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            suggestions = c.results.prefix(12).map { r in
                Suggestion(id: r.title + "|" + r.subtitle, title: r.title, subtitle: r.subtitle,
                           highlights: r.titleHighlightRanges.map(\.rangeValue), completion: r)
            }
            searching = false
        }
    }

    nonisolated func completer(_ c: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated { searching = false }
    }
}

extension PlaceSuggester.Suggestion {
    /// Title with the typed characters in bold and the rest muted, like Maps suggestions.
    func attributedTitle(base: Color, dim: Color) -> AttributedString {
        var a = AttributedString(title)
        a.foregroundColor = dim
        for r in highlights {
            guard let range = Range(r, in: title),
                  let lo = AttributedString.Index(range.lowerBound, within: a),
                  let hi = AttributedString.Index(range.upperBound, within: a) else { continue }
            a[lo..<hi].foregroundColor = base
            a[lo..<hi].inlinePresentationIntent = .stronglyEmphasized
        }
        return a
    }
}
