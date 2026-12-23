// RideEvents.swift — what riders tell each other during a ride (besides positions), and the
// in-app feed of those moments (shown as cards on the map and on the "ride live" pill).
import SwiftUI
import CoreLocation

/// A stop one rider added for the whole group (fuel, food, rest…).
nonisolated struct SharedStop: Identifiable, Codable, Hashable, Sendable {
    var id: UUID = UUID()
    var name: String
    var address: String
    var lat: Double
    var lon: Double
    /// `StopKind.rawValue` ("Fuel", "Food", …).
    var kind: String
    var addedBy: UUID
    var addedByName: String
    var addedAt: TimeInterval = Date().timeIntervalSince1970

    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    @MainActor var stopKind: StopKind { StopKind(rawValue: kind) ?? .rest }
}

/// A ride event sent over the ride channel.
nonisolated struct RideWireEvent: Codable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable {
        case stopAdded, stopRemoved, stopsSync, riderArrived, riderLeft, rideEnded
        /// Meetup phase events (version-compatible additions).
        case meetupStatus, meetupArrived
        /// Return-home phase events. Never carry private destination coordinates or addresses.
        case returnHomeStarted, returnHomeStatus, returnHomeReached
        /// The sender turned their location off: drop their last position now instead of leaving it on
        /// the map until it ages out. Older versions decode this as .unknown and ignore it.
        case sharingStopped
        /// Fallback for unknown event kinds from newer app versions so decoding never crashes.
        case unknown

        init(from decoder: Decoder) throws {
            let raw = (try? decoder.singleValueContainer().decode(String.self)) ?? ""
            self = Kind(rawValue: raw) ?? .unknown
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.singleValueContainer()
            try c.encode(rawValue)
        }
    }
    var kind: Kind
    var id: UUID = UUID()
    var senderId: UUID
    var senderName: String
    var stop: SharedStop? = nil
    var stops: [SharedStop]? = nil
    /// Extra value for some kinds.
    var value: String? = nil
    /// Optional participant status for meetup/return-home events.
    var participantStatus: ParticipantRideStatus? = nil
    /// Optional schema version for forward compatibility (v1 = legacy, v2 = lifecycle events).
    var schemaVersion: Int? = nil
    var at: TimeInterval = Date().timeIntervalSince1970

    init(
        kind: Kind,
        id: UUID = UUID(),
        senderId: UUID,
        senderName: String,
        stop: SharedStop? = nil,
        stops: [SharedStop]? = nil,
        value: String? = nil,
        participantStatus: ParticipantRideStatus? = nil,
        schemaVersion: Int? = 2,
        at: TimeInterval = Date().timeIntervalSince1970
    ) {
        self.kind = kind
        self.id = id
        self.senderId = senderId
        self.senderName = senderName
        self.stop = stop
        self.stops = stops
        self.value = value
        self.participantStatus = participantStatus
        self.schemaVersion = schemaVersion
        self.at = at
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = (try? c.decode(Kind.self, forKey: .kind)) ?? .unknown
        id = (try? c.decodeIfPresent(UUID.self, forKey: .id)) ?? UUID()
        senderId = try c.decode(UUID.self, forKey: .senderId)
        senderName = (try? c.decodeIfPresent(String.self, forKey: .senderName)) ?? "Rider"
        stop = try? c.decodeIfPresent(SharedStop.self, forKey: .stop)
        stops = try? c.decodeIfPresent([SharedStop].self, forKey: .stops)
        value = try? c.decodeIfPresent(String.self, forKey: .value)
        if let rawStatus = try? c.decodeIfPresent(String.self, forKey: .participantStatus) {
            participantStatus = ParticipantRideStatus(rawValue: rawStatus) ?? .unknown
        } else {
            participantStatus = nil
        }
        schemaVersion = try? c.decodeIfPresent(Int.self, forKey: .schemaVersion)
        at = (try? c.decodeIfPresent(TimeInterval.self, forKey: .at)) ?? Date().timeIntervalSince1970
    }
}

/// One card in the ride feed.
struct RideFeedItem: Identifiable, Hashable {
    enum Action: Hashable { case none, showStop(UUID), showRider(UUID), openRiders }
    enum Tone: Hashable { case info, good, warning }

    let id = UUID()
    var symbol: String
    var hue: Color
    var title: String
    var detail: String
    var tone: Tone = .info
    var action: Action = .none
    var date = Date()
}
