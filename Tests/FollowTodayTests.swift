import Foundation
import Testing
@testable import Meridian

@MainActor
struct FollowTodayTests {
    let denver = Place(name: "Denver", detail: "", timeZoneID: "America/Denver")
    let pune = Place(name: "Pune", detail: "", timeZoneID: "Asia/Kolkata")

    /// 2026-11-11 23:30 in Denver (06:30 UTC on the 12th).
    let lateEvening = Date(timeIntervalSince1970: 1_794_465_000)

    func makeStore(_ places: [Place], _ clock: FakeLookup) -> PlannerStore {
        let defaults = UserDefaults(suiteName: "MeridianTests-\(UUID())")!
        defaults.set(try! JSONEncoder().encode(places), forKey: "places.v1")
        return PlannerStore(defaults: defaults, lookUpCoordinates: { _ in nil }, now: { clock.time })
    }

    @Test func todayFollowsMidnight() {
        let clock = FakeLookup()
        clock.time = lateEvening
        let store = makeStore([denver], clock)
        #expect(store.day == CivilDay(year: 2026, month: 11, day: 11))
        store.selectedSlot = store.slots[23]
        clock.time += 3600
        store.followToday()
        #expect(store.day == CivilDay(year: 2026, month: 11, day: 12))
        #expect(store.selectedSlot == nil)
        // Days later, e.g. the menu bar panel reopened after a long weekend.
        clock.time += 3 * 86_400
        store.followToday()
        #expect(store.day == CivilDay(year: 2026, month: 11, day: 15))
    }

    @Test func aBrowsedDayStaysPut() {
        let clock = FakeLookup()
        clock.time = lateEvening
        let store = makeStore([denver], clock)
        store.shift(days: 7)
        clock.time += 3600
        store.followToday()
        #expect(store.day == CivilDay(year: 2026, month: 11, day: 18))
    }

    @Test func aBrowsedDayThatBecomesTodayFollowsFromThen() {
        let clock = FakeLookup()
        clock.time = lateEvening
        let store = makeStore([denver], clock)
        store.shift(days: 1)
        clock.time += 3600
        store.followToday()
        #expect(store.day == CivilDay(year: 2026, month: 11, day: 12))
        clock.time += 86_400
        store.followToday()
        #expect(store.day == CivilDay(year: 2026, month: 11, day: 13))
    }

    @Test func aNewReferenceInAnotherDateMovesToItsToday() {
        let clock = FakeLookup()
        clock.time = lateEvening
        let store = makeStore([denver, pune], clock)
        store.makeReference(id: pune.id)
        store.followToday()
        #expect(store.day == CivilDay(year: 2026, month: 11, day: 12))
    }

    @Test func isShowingTodayAndShowTodayUseInjectedClock() {
        let clock = FakeLookup()
        clock.time = lateEvening
        let store = makeStore([denver], clock)
        #expect(store.isShowingToday)
        store.shift(days: 2)
        #expect(!store.isShowingToday)
        store.showToday()
        #expect(store.isShowingToday)
        #expect(store.day == CivilDay(year: 2026, month: 11, day: 11))
    }
}
