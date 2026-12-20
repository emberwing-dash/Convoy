// ExploreRegion.swift — riding regions used to group Discover places and routes.
// Places are assigned from their own "District, State" region string, routes from their curated `region`.
import SwiftUI

enum ExploreRegion: String, CaseIterable, Identifiable, Hashable, Sendable {
    case ladakh = "Ladakh", spiti = "Spiti", kashmir = "Kashmir", himachal = "Himachal", uttarakhand = "Uttarakhand"
    case northeast = "Northeast", rajasthan = "Rajasthan", konkan = "Konkan & Goa", karnataka = "Karnataka"
    case kerala = "Kerala", tamilNadu = "Tamil Nadu", eastCoast = "East Coast", central = "Central India"

    var id: String { rawValue }
    var title: String { rawValue }

    var symbol: String {
        switch self {
        case .ladakh, .spiti, .kashmir, .himachal, .uttarakhand: "mountain.2.fill"
        case .northeast: "cloud.rain.fill"
        case .rajasthan: "sun.max.fill"
        case .konkan, .eastCoast: "beach.umbrella.fill"
        case .karnataka, .kerala, .tamilNadu: "leaf.fill"
        case .central: "tree.fill"
        }
    }

    var tint: Color {
        switch self {
        case .ladakh, .spiti: Hue.sky
        case .kashmir, .himachal, .uttarakhand: Hue.periwinkle
        case .northeast, .karnataka, .kerala, .tamilNadu, .central: Hue.sage
        case .rajasthan: Hue.honey
        case .konkan, .eastCoast: Hue.teal
        }
    }

    var subtitle: String {
        switch self {
        case .ladakh: "High passes and cold desert"
        case .spiti: "Lahaul, Spiti and Kinnaur valleys"
        case .kashmir: "Meadows, lakes and valleys"
        case .himachal: "Kullu, Kangra and Shimla hills"
        case .uttarakhand: "Garhwal and Kumaon Himalaya"
        case .northeast: "Sikkim, Darjeeling and the Seven Sisters"
        case .rajasthan: "Forts, palaces and desert roads"
        case .konkan: "Maharashtra and Goa — coast and ghats"
        case .karnataka: "Coffee hills and Western Ghats"
        case .kerala: "Backwaters, tea and rain forest"
        case .tamilNadu: "Nilgiris, temples and the coast"
        case .eastCoast: "Andhra, Telangana and Odisha"
        case .central: "Madhya Pradesh and Chhattisgarh"
        }
    }

    private static let northeastStates: Set<String> = ["Assam", "Meghalaya", "Arunachal Pradesh", "Nagaland", "Manipur",
                                                       "Mizoram", "Tripura", "Sikkim"]

    /// Region of a place from its "District, State" string; nil for places outside these riding regions.
    static func of(_ place: DiscoverPlace) -> ExploreRegion? {
        let parts = place.region.components(separatedBy: ", ")
        let state = parts.last ?? "", district = parts.count > 1 ? parts[0] : ""
        switch state {
        case "Ladakh": return .ladakh
        case "Jammu and Kashmir": return .kashmir
        case "Himachal Pradesh": return district.contains("Lahaul") || district.contains("Kinnaur") ? .spiti : .himachal
        case "Uttarakhand": return .uttarakhand
        case "Rajasthan": return .rajasthan
        case "Maharashtra", "Goa": return .konkan
        case "Karnataka": return .karnataka
        case "Kerala": return .kerala
        case "Tamil Nadu", "Puducherry": return .tamilNadu
        case "Andhra Pradesh", "Telangana", "Odisha": return .eastCoast
        case "Madhya Pradesh", "Chhattisgarh": return .central
        case "West Bengal": return district.contains("Darjeeling") || district.contains("Kalimpong") ? .northeast : nil
        default: return northeastStates.contains(state) ? .northeast : nil
        }
    }

    static func of(_ route: DiscoverRoute) -> ExploreRegion? {
        route.region.flatMap { r in allCases.first { $0.rawValue == r } }
    }
}
