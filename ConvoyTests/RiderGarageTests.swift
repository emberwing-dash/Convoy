import Foundation
import Testing
@testable import Convoy

@MainActor
struct RiderGarageTests {
    @Test func newLookAndBikeEveryTwentyLevelsUpToHundred() {
        #expect(RiderTier.allCases.map(\.startLevel) == [1, 20, 40, 60, 80, 100])
        #expect(RiderTier.forLevel(0) == .rookie)
        #expect(RiderTier.forLevel(1) == .rookie)
        #expect(RiderTier.forLevel(19) == .rookie)
        #expect(RiderTier.forLevel(20) == .street)
        #expect(RiderTier.forLevel(39) == .street)
        #expect(RiderTier.forLevel(40) == .trail)
        #expect(RiderTier.forLevel(60) == .cafe)
        #expect(RiderTier.forLevel(80) == .track)
        #expect(RiderTier.forLevel(99) == .track)
        #expect(RiderTier.forLevel(100) == .legend)
        #expect(RiderTier.forLevel(250) == .legend)
    }

    @Test func levelsToNextTier() {
        #expect(RiderTier.rookie.levelsToNext(from: 1) == 19)
        #expect(RiderTier.street.levelsToNext(from: 33) == 7)
        #expect(RiderTier.legend.levelsToNext(from: 100) == nil)
    }

    @Test func tierProgressFollowsXP() {
        #expect(RiderTier.rookie.progress(xp: 0) == 0)
        #expect(RiderTier.rookie.progress(xp: RiderLevel.start(20)) == 1)
        let mid = (RiderLevel.start(20) + RiderLevel.start(40)) / 2
        #expect(abs(RiderTier.street.progress(xp: mid) - 0.5) < 0.001)
        #expect(RiderTier.legend.progress(xp: 0) == 1)
    }
}
