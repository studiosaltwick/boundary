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

    var config: Config {
        var c = Config.makeDefault()
        c.week = [.standard, .standard, .standard, .standard, .standard, .off, .off]
        return c
    }

    func testWeekdayHours() {
        // 27th is a friday
        XCTAssertTrue(Schedule.isWorkTime(at(2026, 11, 27, 9, 0), config: config, calendar: cal))
        XCTAssertTrue(Schedule.isWorkTime(at(2026, 11, 27, 17, 29), config: config, calendar: cal))
        XCTAssertFalse(Schedule.isWorkTime(at(2026, 11, 27, 17, 30), config: config, calendar: cal))
        XCTAssertFalse(Schedule.isWorkTime(at(2026, 11, 27, 8, 59), config: config, calendar: cal))
    }

    func testWeekendOff() {
        XCTAssertFalse(Schedule.isWorkTime(at(2026, 11, 28, 12), config: config, calendar: cal))
        XCTAssertFalse(Schedule.isWorkTime(at(2026, 11, 29, 12), config: config, calendar: cal))
    }

    func testOverrides() {
        var c = config
        c.overrides = [
            DateOverride(from: "2026-12-21", to: "2026-12-31", hours: .off, note: "Christmas"),
            DateOverride(from: "2026-11-28", to: "2026-11-28", hours: WorkHours(isWorking: true, start: TimeOfDay(10, 0), end: TimeOfDay(12, 0))),
        ]
        XCTAssertFalse(Schedule.isWorkTime(at(2026, 12, 22, 12), config: c, calendar: cal))
        XCTAssertTrue(Schedule.isWorkTime(at(2027, 1, 4, 12), config: c, calendar: cal))
        XCTAssertTrue(Schedule.isWorkTime(at(2026, 11, 28, 11), config: c, calendar: cal))
        XCTAssertFalse(Schedule.isWorkTime(at(2026, 11, 28, 13), config: c, calendar: cal))
    }

    func testNextChange() {
        // friday evening -> monday 9am
        XCTAssertEqual(Schedule.nextChange(after: at(2026, 11, 27, 18), config: config, calendar: cal), at(2026, 11, 30, 9))
        // friday midday -> 17:30
        XCTAssertEqual(Schedule.nextChange(after: at(2026, 11, 27, 12), config: config, calendar: cal), at(2026, 11, 27, 17, 30))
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
        more.websites.append("slack.com")
        more.apps.append(BlockedApp(name: "Slack", path: "/Applications/Slack.app"))
        XCTAssertTrue(more.isNoLooser(than: active, at: fridayEvening, calendar: cal))

        var fewer = active
        fewer.websites.removeFirst()
        XCTAssertFalse(fewer.isNoLooser(than: active, at: fridayEvening, calendar: cal))

        var off = active
        off.enabled = false
        XCTAssertFalse(off.isNoLooser(than: active, at: fridayEvening, calendar: cal))

        var workSaturday = active
        workSaturday.week[5] = .standard // work resumes sooner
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
        XCTAssertEqual(c.folders, ["~/x*"])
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
