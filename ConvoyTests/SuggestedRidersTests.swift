// SuggestedRidersTests.swift — the signed-in rider is never suggested to themselves.
import Foundation
import Testing
@testable import Convoy

@MainActor @Suite struct SuggestedRidersTests {
    func rider(_ id: UUID) -> SuggestedRider {
        SuggestedRider(rider: RiderRef(id: id, name: "R", username: "r", avatarBase64: nil), reason: "", totalKm: 0, rides: 0, monthKm: 0)
    }

    @Test func removesMe() {
        let me = UUID(), other = UUID()
        let out = SocialRepository.excludingMe([rider(me), rider(other)], me: me)
        #expect(out.map(\.id) == [other])
    }

    @Test func keepsAllWhenSignedOut() {
        #expect(SocialRepository.excludingMe([rider(UUID()), rider(UUID())], me: nil).count == 2)
    }
}
