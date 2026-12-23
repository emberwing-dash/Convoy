import Foundation

/// A participant's status is phase-specific; it is not a separation classification.
enum ParticipantRideStatus: String, Codable, CaseIterable, Sendable {
    case approaching
    case arrived
    case ready
    case riding
    case returning
    case reachedHome
    case notAttending
    case unknown

    var displayLabel: String {
        switch self {
        case .approaching: return "Approaching"
        case .arrived: return "Arrived"
        case .ready: return "Ready"
        case .riding: return "Riding"
        case .returning: return "Heading home"
        case .reachedHome: return "Reached home"
        case .notAttending: return "Not attending"
        case .unknown: return "Unknown"
        }
    }

    var symbol: String {
        switch self {
        case .approaching: return "figure.walk"
        case .arrived: return "mappin.circle.fill"
        case .ready: return "checkmark.circle.fill"
        case .riding: return "location.fill"
        case .returning: return "house.circle"
        case .reachedHome: return "house.fill"
        case .notAttending: return "xmark.circle"
        case .unknown: return "questionmark.circle"
        }
    }

    var isAtMeetup: Bool { self == .arrived || self == .ready }
    var isReturnStatus: Bool { self == .returning || self == .reachedHome }
}
