@testable import BoundaryCore
import XCTest

final class ScheduleTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }()

    func at(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    var config: Boundary { Boundary(name: "Work", week: Boundary.standardWeek) }

    func testWeekdayHours() {
        // 27th is a friday
        XCTAssertTrue(Schedule.isWithinHours(at(2026, 11, 27, 9, 0), of: config, calendar: cal))
        XCTAssertTrue(Schedule.isWithinHours(at(2026, 11, 27, 17, 29), of: config, calendar: cal))
        XCTAssertFalse(Schedule.isWithinHours(at(2026, 11, 27, 17, 30), of: config, calendar: cal))
        XCTAssertFalse(Schedule.isWithinHours(at(2026, 11, 27, 8, 59), of: config, calendar: cal))
    }

    func testWeekendOff() {
        XCTAssertFalse(Schedule.isWithinHours(at(2026, 11, 28, 12), of: config, calendar: cal))
        XCTAssertFalse(Schedule.isWithinHours(at(2026, 11, 29, 12), of: config, calendar: cal))
    }

    func testOverrides() {
        var c = config
        c.overrides = [
            DateOverride(from: "2026-12-21", to: "2026-12-31", hours: .off, note: "Christmas"),
            DateOverride(from: "2026-11-28", to: "2026-11-28", hours: WorkHours(isWorking: true, start: TimeOfDay(10, 0), end: TimeOfDay(12, 0))),
        ]
        XCTAssertFalse(Schedule.isWithinHours(at(2026, 12, 22, 12), of: c, calendar: cal))
        XCTAssertTrue(Schedule.isWithinHours(at(2027, 1, 4, 12), of: c, calendar: cal))
        XCTAssertTrue(Schedule.isWithinHours(at(2026, 11, 28, 11), of: c, calendar: cal))
        XCTAssertFalse(Schedule.isWithinHours(at(2026, 11, 28, 13), of: c, calendar: cal))
    }

    func testNextChange() {
        // friday evening -> monday 9am
        XCTAssertEqual(Schedule.nextChange(after: at(2026, 11, 27, 18), of: config, calendar: cal), at(2026, 11, 30, 9))
        // friday midday -> 17:30
        XCTAssertEqual(Schedule.nextChange(after: at(2026, 11, 27, 12), of: config, calendar: cal), at(2026, 11, 27, 17, 30))
    }
}

final class HostsTests: XCTestCase {
    func testNormalize() {
        XCTAssertEqual(Hosts.normalize("https://www.Outlook.com/mail/inbox"), "outlook.com")
        XCTAssertEqual(Hosts.normalize("*.teams.microsoft.com"), "teams.microsoft.com")
        XCTAssertNil(Hosts.normalize("not a host"))
        XCTAssertNil(Hosts.normalize("localhost"))
    }

    func testRenderAndStripRoundTrip() {
        let original = "127.0.0.1 localhost\n::1 localhost\n"
        let blocked = Hosts.render(original, sites: ["outlook.com"])
        XCTAssertTrue(blocked.contains("127.0.0.1 outlook.com"))
        XCTAssertTrue(blocked.contains("::1 www.outlook.com"))
        XCTAssertEqual(Hosts.render(blocked, sites: ["outlook.com"]), blocked)
        XCTAssertEqual(Hosts.render(blocked, sites: []), original)
        XCTAssertEqual(Hosts.render(original, sites: []), original)
    }
}

final class FolderTests: XCTestCase {
    func testSafety() {
        XCTAssertTrue(Folders.isSafe("/Users/me/Projects/client-a", home: "/Users/me"))
        XCTAssertFalse(Folders.isSafe("/Users/me", home: "/Users/me"))
        XCTAssertFalse(Folders.isSafe("/Users/me/Library/Mail", home: "/Users/me"))
        XCTAssertFalse(Folders.isSafe("/Applications", home: "/Users/me"))
        XCTAssertFalse(Folders.isSafe("/Users/me/../other", home: "/Users/me"))
    }

    func testGlob() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("boundary-test-\(UUID())").path
        let fm = FileManager.default
        for d in ["Projects/client-a", "Projects/client-b", "Projects/other"] {
            try fm.createDirectory(atPath: home + "/" + d, withIntermediateDirectories: true)
        }
        fm.createFile(atPath: home + "/Projects/client-file", contents: Data())
        defer { try? fm.removeItem(atPath: home) }
        let matches = Folders.matches("~/Projects/client*", home: home).map { ($0 as NSString).lastPathComponent }.sorted()
        XCTAssertEqual(matches, ["client-a", "client-b"])
    }
}

final class LoosenTests: XCTestCase {
    func testTighteningIsAllowedLooseningIsNot() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        let fridayEvening = cal.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 20))!
        let active = Config.makeDefault()

        var more = active
        more.boundaries[0].websites.append("slack.com")
        more.boundaries[0].apps.append(BlockedApp(name: "Slack", path: "/Applications/Slack.app"))
        XCTAssertTrue(more.isNoLooser(than: active, at: fridayEvening, calendar: cal))

        var fewer = active
        fewer.boundaries[0].websites.removeFirst()
        XCTAssertFalse(fewer.isNoLooser(than: active, at: fridayEvening, calendar: cal))

        var off = active
        off.enabled = false
        XCTAssertFalse(off.isNoLooser(than: active, at: fridayEvening, calendar: cal))

        var workSaturday = active
        workSaturday.boundaries[0].week[5] = .standard // work resumes sooner
        XCTAssertFalse(workSaturday.isNoLooser(than: active, at: fridayEvening, calendar: cal))

        var longerUnlock = active
        longerUnlock.unlockDurationMinutes = 240
        XCTAssertFalse(longerUnlock.isNoLooser(than: active, at: fridayEvening, calendar: cal))
    }
}

final class InsightsTests: XCTestCase {
    func testStreaksAndTrend() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/London")!
        func d(_ day: Int, _ h: Int = 20) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h))! }
        let events = [
            BoundaryEvent(.started, at: d(1, 9)),
            BoundaryEvent(.appBlocked, at: d(3), detail: "Teams"),
            BoundaryEvent(.appBlocked, at: d(4), detail: "Teams"),
            BoundaryEvent(.unlockUsed, at: d(5)),
            BoundaryEvent(.appBlocked, at: d(12), detail: "Slack"),
            BoundaryEvent(.unlockCancelled, at: d(25)),
        ]
        let r = Insights.compute(events, now: d(27, 18), calendar: cal)
        XCTAssertEqual(r.currentStreak, 15)   // 13th to 27th
        XCTAssertEqual(r.bestStreak, 15)
        XCTAssertEqual(r.slipsThisWeek, 0)
        XCTAssertEqual(r.winsThisWeek, 1)
        XCTAssertEqual(r.topApps.first?.app, "Teams")
        XCTAssertEqual(r.daily.count, 14)
        XCTAssertEqual(Insights.compute([], now: d(27)).currentStreak, 0)
    }

    func testFirstAccidentEachDayIsForgiven() {
        let now = Date()
        let one = [BoundaryEvent(.appBlocked, at: now.addingTimeInterval(-60), detail: "Slack")]
        XCTAssertEqual(Insights.compute(one, now: now, forgiveAccidents: true).slipsThisWeek, 0)
        XCTAssertEqual(Insights.compute(one, now: now, forgiveAccidents: true).currentStreak, 1)
        let two = one + [BoundaryEvent(.siteBlocked, at: now.addingTimeInterval(-30), detail: "slack.com")]
        XCTAssertEqual(Insights.compute(two, now: now, forgiveAccidents: true).slipsThisWeek, 1)
        let unlock = [BoundaryEvent(.unlockUsed, at: now.addingTimeInterval(-60))]
        XCTAssertEqual(Insights.compute(unlock, now: now, forgiveAccidents: true).slipsThisWeek, 1)
        XCTAssertEqual(Insights.compute(one, now: now).slipsThisWeek, 1)
    }
}

final class FocusTests: XCTestCase {
    func testOldConfigGetsDefaultDistractions() throws {
        let old = #"{"enabled":true,"week":[],"overrides":[],"apps":[],"folders":["~/x*"],"websites":["a.com"],"unlockPhrase":"p","unlockDelayMinutes":0,"unlockDurationMinutes":60}"#
        let c = try JSONDecoder().decode(Config.self, from: Data(old.utf8))
        XCTAssertEqual(c.boundaries.map(\.name), ["Work"])
        XCTAssertEqual(c.boundaries[0].folders, ["~/x*"])
        XCTAssertEqual(c.boundaries[0].websites, ["a.com"])
        XCTAssertEqual(c.boundaries[0].id, Boundary.workID)
        XCTAssertTrue(c.focusWebsites.contains("youtube.com"))
    }

    func testFocusStatsAreSeparateFromWorkSlips() {
        let now = Date()
        let events = [
            BoundaryEvent(.started, at: now.addingTimeInterval(-3600)),
            BoundaryEvent(.focusStarted, at: now.addingTimeInterval(-3000), detail: "25"),
            BoundaryEvent(.siteBlocked, at: now.addingTimeInterval(-2500), detail: "youtube.com", context: "focus"),
            BoundaryEvent(.focusCompleted, at: now.addingTimeInterval(-1500), detail: "25"),
        ]
        let r = Insights.compute(events, now: now)
        XCTAssertEqual(r.slipsThisWeek, 0)
        XCTAssertEqual(r.focusSessions, 1)
        XCTAssertEqual(r.focusCompleted, 1)
        XCTAssertEqual(r.focusMinutes, 25)
        XCTAssertEqual(r.focusDistractions, 1)
        XCTAssertEqual(r.topDistractions.first?.name, "youtube.com")
    }

    func testRemovingADistractionIsLoosening() {
        let active = Config.makeDefault()
        var fewer = active
        fewer.focusWebsites.removeFirst()
        XCTAssertFalse(fewer.isNoLooser(than: active, at: Date()))
    }
}

final class FocusItemTests: XCTestCase {
    func testSwitchedOffItemsAreLeftOutOfDefaults() {
        var c = Config.makeDefault()
        c.focusApps = [BlockedApp(name: "Discord", path: "/Applications/Discord.app")]
        c.focusWebsites = ["youtube.com", "reddit.com"]
        c.focusOff = ["reddit.com"]
        XCTAssertEqual(c.allFocusKeys, ["/Applications/Discord.app", "youtube.com", "reddit.com"])
        XCTAssertEqual(c.defaultFocusKeys, ["/Applications/Discord.app", "youtube.com"])
        XCTAssertEqual(c.focusName("/Applications/Discord.app"), "Discord")
    }
}

final class BoundaryTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/London")!
        return c
    }()
    func d(_ day: Int, _ h: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h))! }

    // Work 9-17:30 outside, Home 9-17:30 during, Holiday off
    func config() -> Config {
        var c = Config.makeDefault()
        c.boundaries += [
            Boundary(name: "Home", enabled: true, when: .duringHours, websites: ["youtube.com"]),
            Boundary(name: "Holiday", enabled: false, when: .always, apps: [BlockedApp(name: "Slack", path: "/Applications/Slack.app")]),
        ]
        return c
    }

    func testWhichBoundariesBlock() {
        var c = config()
        // Monday 30th, 11:00 is in hours, 20:00 isn't
        XCTAssertEqual(c.activeBoundaries(at: d(30, 11), calendar: cal).map(\.name), ["Home"])
        XCTAssertEqual(c.activeBoundaries(at: d(30, 20), calendar: cal).map(\.name), ["Work"])
        c.boundaries[2].enabled = true
        XCTAssertEqual(c.activeBoundaries(at: d(30, 11), calendar: cal).map(\.name), ["Home", "Holiday"])
        c.enabled = false
        XCTAssertTrue(c.activeBoundaries(at: d(30, 11), calendar: cal).isEmpty)
    }

    func testEachBoundaryHasItsOwnHours() {
        var c = config()
        c.boundaries[1].week = Array(repeating: WorkHours(isWorking: true, start: TimeOfDay(12, 0), end: TimeOfDay(13, 0)), count: 7)
        XCTAssertEqual(c.activeBoundaries(at: d(30, 11), calendar: cal).map(\.name), [])
        XCTAssertEqual(c.activeBoundaries(at: d(30, 12), calendar: cal).map(\.name), ["Home"])
        // nothing blocking at 11, Home starts at 12
        XCTAssertEqual(c.nextBlockStart(after: d(30, 11), calendar: cal)?.0.name, "Home")
        XCTAssertEqual(c.nextBlockStart(after: d(30, 11), calendar: cal)?.1, d(30, 12))
    }

    func testLooseningABoundaryThatsOn() {
        let active = config()
        let now = d(30, 11)
        var off = active
        off.boundaries[1].enabled = false
        XCTAssertFalse(off.isNoLooser(than: active, at: now, calendar: cal))
        var fewer = active
        fewer.boundaries[1].websites = []
        XCTAssertFalse(fewer.isNoLooser(than: active, at: now, calendar: cal))
        var gone = active
        gone.boundaries.remove(at: 1)
        XCTAssertFalse(gone.isNoLooser(than: active, at: now, calendar: cal))
        var shorter = active
        shorter.boundaries[1].week[0].end = TimeOfDay(12, 0)
        XCTAssertFalse(shorter.isNoLooser(than: active, at: now, calendar: cal))
        // Holiday and Work aren't blocking, so changing them is fine
        var free = active
        free.boundaries[2].apps = []
        free.boundaries[0].websites = []
        XCTAssertTrue(free.isNoLooser(than: active, at: now, calendar: cal))
        var more = active
        more.boundaries[1].websites.append("reddit.com")
        XCTAssertTrue(more.isNoLooser(than: active, at: now, calendar: cal))
    }

    func testSavedBoundariesRoundTrip() throws {
        let c = config()
        let back = try JSONDecoder().decode(Config.self, from: JSONEncoder().encode(c))
        XCTAssertEqual(back, c)
    }
}
