import Foundation
import Testing
@testable import Meridian

struct TimelineTests {
    let chicago = Place(name: "Chicago", detail: "", timeZoneID: "America/Chicago")
    let slough = Place(name: "Slough", detail: "England, United Kingdom", timeZoneID: "Europe/London")
    let london = Place(name: "London", detail: "", timeZoneID: "Europe/London")
    let kolkata = Place(name: "Pune", detail: "", timeZoneID: "Asia/Kolkata")

    @Test func ordinaryDayHas24Columns() {
        #expect(Timeline.slots(on: CivilDay(year: 2026, month: 10, day: 28), in: chicago.timeZone).count == 24)
    }

    @Test func fallBackDayHas25Columns() {
        #expect(Timeline.slots(on: CivilDay(year: 2026, month: 11, day: 1), in: chicago.timeZone).count == 25)
    }

    @Test func springForwardDayHas23Columns() {
        #expect(Timeline.slots(on: CivilDay(year: 2026, month: 3, day: 8), in: chicago.timeZone).count == 23)
    }

    @Test func civilDayAddsAcrossMonths() {
        #expect(CivilDay(year: 2026, month: 10, day: 31).adding(days: 1) == CivilDay(year: 2026, month: 11, day: 1))
        #expect(CivilDay(year: 2026, month: 1, day: 1).adding(days: -1) == CivilDay(year: 2025, month: 12, day: 31))
    }

    /// Late October: Europe falls back a week before the US.
    @Test func transatlanticGapShiftsTwice() {
        let utc = TimeZone(identifier: "UTC")!
        let changes = ClockChanges.find(
            places: [chicago, slough, london],
            referenceZone: chicago.timeZone,
            from: CivilDay(year: 2026, month: 10, day: 20).start(in: utc),
            to: CivilDay(year: 2026, month: 11, day: 10).start(in: utc)
        )
        #expect(changes.count == 2)

        let uk = changes[0]
        #expect(uk.timeZoneID == "Europe/London")
        #expect(uk.placeNames == ["Slough", "London"])
        #expect(!uk.isReference)
        #expect(uk.delta == -3600)

        let us = changes[1]
        #expect(us.timeZoneID == "America/Chicago")
        #expect(us.isReference)
        #expect(us.delta == -3600)
    }

    @Test func zoneWithoutDaylightSavingReportsNothing() {
        let utc = TimeZone(identifier: "UTC")!
        let changes = ClockChanges.find(
            places: [kolkata],
            referenceZone: kolkata.timeZone,
            from: CivilDay(year: 2026, month: 1, day: 1).start(in: utc),
            to: CivilDay(year: 2027, month: 1, day: 1).start(in: utc)
        )
        #expect(changes.isEmpty)
    }

    func groups(_ places: [Place], from: CivilDay, to: CivilDay) -> [ClockChangeGroup] {
        let utc = TimeZone(identifier: "UTC")!
        let changes = ClockChanges.find(places: places, referenceZone: places[0].timeZone, from: from.start(in: utc), to: to.start(in: utc))
        return ClockChangeGroup.grouping(changes)
    }

    /// US zones change on the same date at the same local time (2 am), an
    /// hour apart in real time.
    @Test func usZonesMergeWithTheirSharedLocalTime() {
        let newYork = Place(name: "New York", detail: "", timeZoneID: "America/New_York")
        let denver = Place(name: "Denver", detail: "", timeZoneID: "America/Denver")
        let result = groups([denver, newYork], from: CivilDay(year: 2026, month: 10, day: 28), to: CivilDay(year: 2026, month: 11, day: 5))
        #expect(result.count == 1)
        #expect(result[0].placeNames == ["New York", "Denver"])
        #expect(result[0].localMinuteBefore == 120)
    }

    /// EU zones change at the same instant, so local times differ.
    @Test func euZonesMergeWithoutASharedLocalTime() {
        let stockholm = Place(name: "Stockholm", detail: "", timeZoneID: "Europe/Stockholm")
        let vilnius = Place(name: "Vilnius", detail: "", timeZoneID: "Europe/Vilnius")
        let result = groups([stockholm, vilnius], from: CivilDay(year: 2026, month: 10, day: 20), to: CivilDay(year: 2026, month: 10, day: 28))
        #expect(result.count == 1)
        #expect(result[0].changes.map(\.localMinuteBefore) == [180, 240])
        #expect(result[0].localMinuteBefore == nil)
    }

    /// Lord Howe Island moves 30 minutes on the same day Sydney moves an hour.
    @Test func differentJumpsStaySeparate() {
        let sydney = Place(name: "Sydney", detail: "", timeZoneID: "Australia/Sydney")
        let lordHowe = Place(name: "Lord Howe", detail: "", timeZoneID: "Australia/Lord_Howe")
        let result = groups([sydney, lordHowe], from: CivilDay(year: 2026, month: 9, day: 28), to: CivilDay(year: 2026, month: 10, day: 10))
        #expect(result.count == 2)
        #expect(Set(result.map(\.delta)) == [1800, 3600])
    }

    @Test func availabilityFollowsLocalHours() {
        // 15:00 UTC on 28 Oct 2026 is 10:00 in Chicago and 15:00 in Slough.
        let moment = Date(timeIntervalSince1970: 1_793_199_600)
        #expect(chicago.availability(at: moment) == .working)
        #expect(slough.availability(at: moment) == .working)
        // 20:30 in Pune: within two hours of a 17:00 finish? No — 3.5h.
        #expect(kolkata.availability(at: moment) == .night)
    }

    @Test func overnightWorkWindowWraps() {
        #expect(Place.contains(23 * 60, from: 22 * 60, to: 6 * 60))
        #expect(Place.contains(2 * 60, from: 22 * 60, to: 6 * 60))
        #expect(!Place.contains(12 * 60, from: 22 * 60, to: 6 * 60))
    }

    @Test func formatsGaps() {
        #expect(Format.offset(5 * 3600) == "+5h")
        #expect(Format.offset(-(3 * 3600 + 1800)) == "−3h30")
        #expect(Format.utcOffset(19800) == "UTC+5:30")
    }

    /// Viewing Los Angeles's fall-back day (Nov 1) from Oct 28 includes both
    /// New York (which falls back at 23:00 LA time on Oct 31, before LA's Nov 1
    /// starts) and Los Angeles (02:00 on Nov 1) in one group. The group must
    /// still report `.onDay` and jump to Nov 1.
    @Test func multiZoneGroupOnReferenceTransitionDayIsOnDay() throws {
        let newYork = Place(name: "New York", detail: "", timeZoneID: "America/New_York")
        let losAngeles = Place(name: "Los Angeles", detail: "", timeZoneID: "America/Los_Angeles")
        let today = CivilDay(year: 2026, month: 10, day: 28)
        let fallBack = CivilDay(year: 2026, month: 11, day: 1)
        let range = ClockChanges.lookahead(shown: fallBack, today: today, days: 14, in: losAngeles.timeZone)
        let changes = ClockChanges.find(places: [losAngeles, newYork], referenceZone: losAngeles.timeZone, from: range.lowerBound, to: range.upperBound)
        let group = try #require(ClockChangeGroup.grouping(changes).first)

        // Confirm New York's transition is indeed before LA's Nov 1 starts.
        #expect(group.first.date < fallBack.start(in: losAngeles.timeZone))
        #expect(group.timing(for: fallBack, in: losAngeles.timeZone) == .onDay)
        #expect(group.jumpDay(in: losAngeles.timeZone) == fallBack)
        #expect(group.timing(for: today, in: losAngeles.timeZone) == .upcoming(days: 3))
        #expect(group.timing(for: CivilDay(year: 2026, month: 11, day: 2), in: losAngeles.timeZone) == .before)
    }

    /// Havana springs forward at midnight (00:00 → 01:00) on 8 Mar 2026.
    /// The 01:00 slot must still count as the start of a new local day.
    @Test func midnightSkippingZoneStartsNewDayAtOneAM() {
        let havana = TimeZone(identifier: "America/Havana")!
        let utc = TimeZone(identifier: "UTC")!
        // 8 Mar 2026 04:00 UTC is 7 Mar 23:00 CST; 05:00 UTC is 8 Mar 01:00 CDT.
        let oneAM = Calendar.gregorian(in: utc).date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 5))!
        let twoAM = oneAM.addingTimeInterval(3600)
        #expect(Timeline.isLocalDayStart(in: havana, at: oneAM))
        #expect(!Timeline.isLocalDayStart(in: havana, at: twoAM))
    }

    @Test func hasClockChangeDetectsTransitionDays() {
        let plainSlots = Timeline.slots(on: CivilDay(year: 2026, month: 10, day: 28), in: chicago.timeZone)
        let fallBackSlots = Timeline.slots(on: CivilDay(year: 2026, month: 11, day: 1), in: chicago.timeZone)
        #expect(!Timeline.hasClockChange(for: [chicago, slough], slots: plainSlots))
        #expect(Timeline.hasClockChange(for: [chicago, slough], slots: fallBackSlots))
    }
}
