import Foundation
import Testing
@testable import Meridian

@MainActor
struct ZoneMatchTests {
    func ids(_ query: String) -> [String] {
        PlaceSearch.zones(matching: query).map(\.timeZoneID)
    }

    @Test(arguments: ["time", "Time", "in", "co", "al", "ver", "zone"])
    func unrelatedQueriesDontPinUTC(_ query: String) {
        #expect(ids(query).first != "UTC")
    }

    @Test(arguments: ["utc", "UTC", "UT", "ut", "universal", "Universal Time", "coordinated"])
    func utcQueriesOfferUTCFirst(_ query: String) {
        #expect(ids(query).first == "UTC")
    }

    @Test(arguments: ["utc", "UT", "universal", "coordinated universal time"])
    func utcAppearsOnce(_ query: String) {
        #expect(ids(query).count(where: { $0 == "UTC" }) == 1)
    }

    @Test func utcDoesNotPullInUnrelatedGMTZones() {
        #expect(ids("UTC") == ["UTC"])
    }

    @Test func cityQueryUnchanged() {
        #expect(ids("tokyo") == ["Asia/Tokyo"])
    }

    @Test(arguments: [
        ("EST", "America/New_York"),
        ("EDT", "America/New_York"),
        ("CST", "America/Chicago"),
        ("MDT", "America/Denver"),
        ("MST", "America/Phoenix"),
        ("PST", "America/Los_Angeles"),
        ("PDT", "America/Los_Angeles"),
        ("GMT", "GMT"),
        ("CET", "Europe/Paris"),
        ("JST", "Asia/Tokyo"),
        // Foundation's knownTimeZoneIdentifiers uses the legacy Asia/Calcutta ID.
        ("IST", "Asia/Calcutta"),
    ])
    func abbreviationsMatchYearRoundAndRankCanonicalFirst(_ query: String, _ expectedTop: String) {
        let matches = ids(query)
        #expect(matches.first == expectedTop)
    }

    @Test func sharedAndSummerAbbreviationsMatch() {
        #expect(ids("BST").contains("Europe/London"))
        #expect(ids("CEST").contains("Europe/Paris"))
    }

    @Test func genericNamesSurfaceMajorZones() {
        #expect(ids("Eastern").contains("America/New_York"))
        #expect(ids("Pacific").contains("America/Los_Angeles"))
        #expect(ids("Central").contains("America/Chicago"))
    }
}
