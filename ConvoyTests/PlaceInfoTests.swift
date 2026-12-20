import Testing
import Foundation
@testable import Convoy

struct PlaceInfoTests {
    /// Tirupati-like: dry cool winter, hot summer, NE-monsoon rain in Oct–Nov.
    let southIndia = PlaceInfo.Climate(
        t:    [24, 26, 29, 31, 32, 30, 28, 28, 27, 26, 24, 23],
        rain: [10, 5, 14, 28, 59, 68, 103, 115, 132, 195, 186, 71])

    /// Ladakh-like: freezing winters, short dry summer.
    let ladakh = PlaceInfo.Climate(
        t:    [-18, -17, -12, -5, -1, 4, 8, 7, 2, -4, -11, -16],
        rain: [5, 6, 8, 6, 9, 10, 25, 28, 12, 4, 3, 4])

    @Test func bestMonthsWrapAcrossTheYearEnd() {
        #expect(southIndia.ranges(.best) == ["Dec – Feb"])
    }

    @Test func avoidRunsCarryTheirOwnReason() {
        let runs = southIndia.runs(.avoid)
        #expect(runs.map(\.label) == ["May", "Oct – Nov"])
        #expect(southIndia.months[4].reason?.contains("hot") == true)
        #expect(southIndia.months[9].reason?.contains("rain") == true)
    }

    @Test func coldDryHighAltitudeSummerIsRideable() {
        #expect(ladakh.ranges(.best).isEmpty)
        #expect(ladakh.ranges(.fair) == ["Jun – Sep"])
        #expect(ladakh.ranges(.avoid) == ["Oct – May"])
    }

    @Test func allYearWhenEveryMonthMatches() {
        let mild = PlaceInfo.Climate(t: Array(repeating: 20, count: 12), rain: Array(repeating: 30, count: 12))
        #expect(mild.ranges(.best) == ["All year"])
    }

    @Test func sunTimesAreSaneForIndia() throws {
        // Bengaluru, 21 June: sunrise ~05:53 IST, sunset ~18:48 IST.
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let day = try #require(c.date(from: DateComponents(year: 2026, month: 6, day: 21, hour: 12)))
        let s = try #require(SunTimes.today(at: Coord(lat: 12.97, lon: 77.59), date: day))
        let rise = c.dateComponents([.hour, .minute], from: s.rise), set = c.dateComponents([.hour, .minute], from: s.set)
        #expect(rise.hour == 5 && (40...59).contains(rise.minute ?? 0))
        #expect(set.hour == 18 && (35...59).contains(set.minute ?? 0))
    }
}
