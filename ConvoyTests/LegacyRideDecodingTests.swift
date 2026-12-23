import Foundation
import Testing
@testable import Convoy

// Copied verbatim from the last committed build (HEAD 8df1199 and every earlier commit): the
// ride and membership models older installed builds decode with.
private struct LegacyRideRow: Codable {
    let id: UUID
    let title: String
    let place: String?
    let subtitle: String?
    let tag: String?
    let organiser_id: UUID
    let code: String
    let departs: String
    let distance: String?
    let duration: String?
    let display_date: String?
    let display_time: String?
    let from_location: String?
    let to_location: String?
    let stops_json: String?
    let style_raw: String?
    let route_set: Bool?
    let start_lat: Double?
    let start_lon: Double?
    let end_lat: Double?
    let end_lon: Double?
    let route_coords_json: String?
    let route_km: Double?
    let route_minutes: Int?
    var cover_source: String? = nil
    var cover_url: String? = nil
    var cover_credit: String? = nil
    var cover_license: String? = nil
    var cover_page_url: String? = nil
}

private struct LegacyRideMemberRow: Codable {
    let id: UUID
    let ride_id: UUID
    let user_id: UUID
    let role: String
    let status: String?
    let joined_at: String?
}

/// Old app builds against a completed group ride after its organiser deleted their account.
/// The fixture is exactly what PostgREST returns to rider B (`select *`) after the deletion
/// workflow ran on the local production replica (supabase/tests/account_deletion/run.sh,
/// FIXTURE_OUT): B organises R1 (handed over), rode completed R2 (organiser left) and rides R6.
struct LegacyRideDecodingTests {
    static let fixture = #"{"memberships":[{"id":"b00048cc-0e84-4715-97f0-0b04f38f1316","ride_id":"01b3dd27-ce16-4d0c-8a7c-f9e3d57ff10f","user_id":"00000000-0000-0000-0000-00000000000b","role":"rider","status":"accepted","joined_at":"2026-12-10T19:19:41.574789+00:00","source":"joined","crew_id":null},{"id":"15f5c555-1fea-482c-96f4-0c3d3f6e7458","ride_id":"ed88543c-af6b-4a0f-b426-ba9ac53ced4a","user_id":"00000000-0000-0000-0000-00000000000b","role":"organiser","status":"accepted","joined_at":"2026-12-16T19:19:41.574789+00:00","source":"admin","crew_id":null},{"id":"7117ace7-1c9b-4f2d-adf0-6a0030e73cea","ride_id":"d389bd23-0369-4c4b-88d8-a9b3511e9c84","user_id":"00000000-0000-0000-0000-00000000000b","role":"organiser","status":"accepted","joined_at":"2026-12-17T19:19:41.574789+00:00","source":"admin","crew_id":null}],"rides":[{"id":"ed88543c-af6b-4a0f-b426-ba9ac53ced4a","title":"Breakfast Cruise","place":null,"subtitle":null,"tag":null,"organiser_id":"00000000-0000-0000-0000-00000000000b","code":"R1","departs":"2026-12-26T19:19:41.574789+00:00","distance":null,"duration":null,"display_date":null,"display_time":null,"from_location":null,"to_location":null,"stops_json":"[]","style_raw":"Fastest","route_set":false,"start_lat":0,"start_lon":0,"end_lat":0,"end_lon":0,"route_coords_json":"[]","route_km":0,"route_minutes":0,"is_completed":false,"completed_at":null,"max_speed_kmh":0,"created_at":"2026-12-12T19:19:41.574789+00:00","updated_at":"2026-12-21T19:19:41.608432+00:00","max_riders":null,"accepts_requests":false,"cover_source":null,"cover_url":null,"cover_credit":null,"cover_license":null,"cover_page_url":null,"cover_set_at":null,"organiser_deleted_at":null},{"id":"01b3dd27-ce16-4d0c-8a7c-f9e3d57ff10f","title":"Nandi Hills","place":null,"subtitle":null,"tag":null,"organiser_id":"de1e7ed0-0000-4000-8000-000000000001","code":"R2","departs":"2026-12-11T19:19:41.574789+00:00","distance":null,"duration":null,"display_date":null,"display_time":null,"from_location":null,"to_location":null,"stops_json":"[]","style_raw":"Fastest","route_set":false,"start_lat":0,"start_lon":0,"end_lat":0,"end_lon":0,"route_coords_json":"[]","route_km":0,"route_minutes":0,"is_completed":true,"completed_at":"2026-12-11T19:19:41.574789+00:00","max_speed_kmh":0,"created_at":"2026-12-13T19:19:41.574789+00:00","updated_at":"2026-12-21T19:19:41.608432+00:00","max_riders":null,"accepts_requests":false,"cover_source":null,"cover_url":null,"cover_credit":null,"cover_license":null,"cover_page_url":null,"cover_set_at":null,"organiser_deleted_at":"2026-12-21T19:19:41.608432+00:00"},{"id":"d389bd23-0369-4c4b-88d8-a9b3511e9c84","title":"Bina's ride","place":null,"subtitle":null,"tag":null,"organiser_id":"00000000-0000-0000-0000-00000000000b","code":"R6","departs":"2026-12-25T19:19:41.574789+00:00","distance":null,"duration":null,"display_date":null,"display_time":null,"from_location":null,"to_location":null,"stops_json":"[]","style_raw":"Fastest","route_set":false,"start_lat":0,"start_lon":0,"end_lat":0,"end_lon":0,"route_coords_json":"[]","route_km":0,"route_minutes":0,"is_completed":false,"completed_at":null,"max_speed_kmh":0,"created_at":"2026-12-17T19:19:41.574789+00:00","updated_at":"2026-12-21T19:19:41.574789+00:00","max_riders":null,"accepts_requests":false,"cover_source":null,"cover_url":null,"cover_credit":null,"cover_license":null,"cover_page_url":null,"cover_set_at":null,"organiser_deleted_at":null}]}"#

    private struct Payload<R: Decodable, M: Decodable>: Decodable { let memberships: [M]; let rides: [R] }
    private let rider = UUID(uuidString: "00000000-0000-0000-0000-00000000000b")!

    /// The two calls fetchUserRides makes in released builds, decoded the way they decode them.
    @Test func releasedBuildLoadsWholeRideHistory() throws {
        let p = try JSONDecoder().decode(Payload<LegacyRideRow, LegacyRideMemberRow>.self, from: Data(Self.fixture.utf8))
        #expect(p.memberships.count == 3 && p.rides.map(\.code) == ["R1", "R2", "R6"])
        let r2 = try #require(p.rides.first { $0.code == "R2" })
        #expect(r2.organiser_id == RideRow.formerRiderID)
        // Released toRide(): organiser shown by member lookup, else "host"; organiser rights only
        // when organiser_id is the signed-in rider.
        #expect(r2.organiser_id != rider)
        #expect(p.rides.first { $0.code == "R1" }?.organiser_id == rider)
    }

    /// Postgres adds microseconds when a time has them; the ride must not then look like it leaves now.
    @Test func departureWithFractionalSecondsIsRead() throws {
        let p = try JSONDecoder().decode(Payload<RideRow, LegacyRideMemberRow>.self, from: Data(Self.fixture.utf8))
        let r1 = try #require(p.rides.first { $0.code == "R1" })
        let expected = try #require(ISO8601DateFormatter().date(from: "2026-12-26T19:19:41Z"))
        #expect(abs(r1.toRide().departs.timeIntervalSince(expected) - 0.574) < 0.01)
    }

    /// Why organiser_id must not become NULL: one such ride fails the released build's whole list.
    @Test func nullOrganiserWouldBreakReleasedBuildsWholeHistory() {
        let broken = Self.fixture.replacingOccurrences(of: #""organiser_id":"de1e7ed0-0000-4000-8000-000000000001""#,
                                                       with: #""organiser_id":null"#)
        #expect(broken != Self.fixture)
        #expect(throws: DecodingError.self) {
            _ = try JSONDecoder().decode(Payload<LegacyRideRow, LegacyRideMemberRow>.self, from: Data(broken.utf8))
        }
    }

    /// The current build shows the kept ride as organised by a former rider, with no organiser rights.
    @Test func currentBuildShowsFormerRider() throws {
        let p = try JSONDecoder().decode(Payload<RideRow, RideMemberRow>.self, from: Data(Self.fixture.utf8))
        let r2 = try #require(p.rides.first { $0.code == "R2" }).toRide(members: [], currentUserId: rider)
        let r1 = try #require(p.rides.first { $0.code == "R1" }).toRide(members: [], currentUserId: rider)
        #expect(r2.organiser == "a former rider" && r2.rsvp != .organizing)
        #expect(r1.rsvp == .organizing)
    }
}
