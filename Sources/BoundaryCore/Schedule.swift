import Foundation

public enum Schedule {
    public static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    public static func date(fromKey key: String, calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    public static func hours(on date: Date, config: Config, calendar: Calendar = .current) -> WorkHours {
        let key = dayKey(date, calendar: calendar)
        if let o = config.overrides.last(where: { $0.contains(key) }) { return o.hours }
        let weekday = calendar.component(.weekday, from: date) // 1 = Sunday
        let index = (weekday + 5) % 7                           // 0 = Monday
        return index < config.week.count ? config.week[index] : .off
    }

    public static func isWorkTime(_ date: Date, config: Config, calendar: Calendar = .current) -> Bool {
        let h = hours(on: date, config: config, calendar: calendar)
        guard h.isWorking, h.start < h.end else { return false }
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let m = c.hour! * 60 + c.minute!
        return m >= h.start.minutes && m < h.end.minutes
    }

    /// when work/off next flips (gives up after 60 days)
    public static func nextChange(after now: Date, config: Config, calendar: Calendar = .current) -> Date? {
        let current = isWorkTime(now, config: config, calendar: calendar)
        var day = calendar.startOfDay(for: now)
        for _ in 0..<60 {
            let h = hours(on: day, config: config, calendar: calendar)
            if h.isWorking, h.start < h.end {
                for t in [h.start, h.end] {
                    guard let c = calendar.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: day) else { continue }
                    if c > now, isWorkTime(c, config: config, calendar: calendar) != current { return c }
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        }
        return nil
    }
}

extension Config {
    /// can't lift blocking any sooner than `active`, so ok to apply now
    public func isNoLooser(than active: Config, at now: Date, calendar: Calendar = .current) -> Bool {
        if active.enabled && !enabled { return false }
        guard Set(active.apps.map(\.path)).isSubset(of: apps.map(\.path)),
              Set(active.folders).isSubset(of: folders),
              Set(active.websites.compactMap(Hosts.normalize)).isSubset(of: websites.compactMap(Hosts.normalize)),
              Set(active.focusApps.map(\.path)).isSubset(of: focusApps.map(\.path)),
              Set(active.focusWebsites.compactMap(Hosts.normalize)).isSubset(of: focusWebsites.compactMap(Hosts.normalize)),
              unlockDurationMinutes <= active.unlockDurationMinutes,
              Phrase.normalize(unlockPhrase) == Phrase.normalize(active.unlockPhrase)
        else { return false }
        if active.enabled, !Schedule.isWorkTime(now, config: active, calendar: calendar) {
            if Schedule.isWorkTime(now, config: self, calendar: calendar) { return false }
            let mine = Schedule.nextChange(after: now, config: self, calendar: calendar) ?? .distantFuture
            let theirs = Schedule.nextChange(after: now, config: active, calendar: calendar) ?? .distantFuture
            if mine < theirs { return false }
        }
        return true
    }
}

extension Config {
    // e.g. ["removed slack.com", "Friday hours"]
    public func changes(from old: Config) -> [String] {
        var out: [String] = []
        if enabled != old.enabled { out.append(enabled ? "turned Boundary on" : "turned Boundary off") }
        for i in 0..<min(week.count, old.week.count) where week[i] != old.week[i] {
            out.append("\(Config.weekdayNames[i]) hours")
        }
        if overrides != old.overrides { out.append("time off") }
        func diff(_ new: [String], _ was: [String]) {
            for x in was where !new.contains(x) { out.append("removed \(x)") }
            for x in new where !was.contains(x) { out.append("added \(x)") }
        }
        diff(apps.map(\.name), old.apps.map(\.name))
        diff(folders, old.folders)
        diff(websites, old.websites)
        diff(focusApps.map(\.name), old.focusApps.map(\.name))
        diff(focusWebsites, old.focusWebsites)
        if why != old.why || intentions != old.intentions { out.append("your profile") }
        if Set(focusOff) != Set(old.focusOff) { out.append("which distractions Focus blocks") }
        if Phrase.normalize(unlockPhrase) != Phrase.normalize(old.unlockPhrase) { out.append("unlock phrase") }
        if unlockDurationMinutes != old.unlockDurationMinutes { out.append("unlock length") }
        if unlockDelayMinutes != old.unlockDelayMinutes { out.append("unlock wait") }
        if forgiveAccidents != old.forgiveAccidents { out.append("slip forgiveness") }
        return out
    }
}
