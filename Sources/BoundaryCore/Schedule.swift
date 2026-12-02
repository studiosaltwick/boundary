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

    public static func hours(on date: Date, of b: Boundary, calendar: Calendar = .current) -> WorkHours {
        let key = dayKey(date, calendar: calendar)
        if let o = b.overrides.last(where: { $0.contains(key) }) { return o.hours }
        let weekday = calendar.component(.weekday, from: date) // 1 = Sunday
        let index = (weekday + 5) % 7                           // 0 = Monday
        return index < b.week.count ? b.week[index] : .off
    }

    public static func isWithinHours(_ date: Date, of b: Boundary, calendar: Calendar = .current) -> Bool {
        let h = hours(on: date, of: b, calendar: calendar)
        guard h.isWorking, h.start < h.end else { return false }
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let m = c.hour! * 60 + c.minute!
        return m >= h.start.minutes && m < h.end.minutes
    }

    /// when in/out of hours next flips (gives up after 60 days)
    public static func nextChange(after now: Date, of b: Boundary, calendar: Calendar = .current) -> Date? {
        let current = isWithinHours(now, of: b, calendar: calendar)
        var day = calendar.startOfDay(for: now)
        for _ in 0..<60 {
            let h = hours(on: day, of: b, calendar: calendar)
            if h.isWorking, h.start < h.end {
                for t in [h.start, h.end] {
                    guard let c = calendar.date(bySettingHour: t.hour, minute: t.minute, second: 0, of: day) else { continue }
                    if c > now, isWithinHours(c, of: b, calendar: calendar) != current { return c }
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            day = next
        }
        return nil
    }
}

extension Boundary {
    /// ignores unlocks and the master switch
    public func blocks(at now: Date, calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        switch when {
        case .always: return true
        case .outsideHours: return !Schedule.isWithinHours(now, of: self, calendar: calendar)
        case .duringHours: return Schedule.isWithinHours(now, of: self, calendar: calendar)
        }
    }

    /// in its hours, or all the time for `.always`. when its Dock shows
    public func isInHours(at now: Date, calendar: Calendar = .current) -> Bool {
        enabled && (when == .always || Schedule.isWithinHours(now, of: self, calendar: calendar))
    }

    /// when it next starts or stops blocking. nil if only its switch changes that
    public func nextChange(after now: Date, calendar: Calendar = .current) -> Date? {
        guard enabled, when != .always else { return nil }
        return Schedule.nextChange(after: now, of: self, calendar: calendar)
    }
}

extension Config {
    /// blocking right now, in list order. ignores unlocks
    public func activeBoundaries(at now: Date, calendar: Calendar = .current) -> [Boundary] {
        guard enabled else { return [] }
        return boundaries.filter { $0.blocks(at: now, calendar: calendar) }
    }

    /// soonest time any boundary starts or stops blocking
    public func nextChange(after now: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        return boundaries.compactMap { $0.nextChange(after: now, calendar: calendar) }.min()
    }

    /// soonest time something starts blocking, when nothing is now
    public func nextBlockStart(after now: Date, calendar: Calendar = .current) -> (Boundary, Date)? {
        guard enabled else { return nil }
        return boundaries
            .filter { !$0.blocks(at: now, calendar: calendar) }
            .compactMap { b in b.nextChange(after: now, calendar: calendar).map { (b, $0) } }
            .min { $0.1 < $1.1 }
    }
}

extension Config {
    /// can't lift blocking any sooner than `active`, so ok to apply now
    public func isNoLooser(than active: Config, at now: Date, calendar: Calendar = .current) -> Bool {
        if active.enabled && !enabled { return false }
        guard Set(active.focusApps.map(\.path)).isSubset(of: focusApps.map(\.path)),
              Set(active.focusWebsites.compactMap(Hosts.normalize)).isSubset(of: focusWebsites.compactMap(Hosts.normalize)),
              unlockDurationMinutes <= active.unlockDurationMinutes,
              Phrase.normalize(unlockPhrase) == Phrase.normalize(active.unlockPhrase)
        else { return false }
        // every boundary blocking now has to keep blocking, at least as much, at least as long
        for b in active.activeBoundaries(at: now, calendar: calendar) {
            guard let nb = boundaries.first(where: { $0.id == b.id }),
                  nb.blocks(at: now, calendar: calendar),
                  Set(b.apps.map(\.path)).isSubset(of: nb.apps.map(\.path)),
                  Set(b.folders).isSubset(of: nb.folders),
                  Set(b.websites.compactMap(Hosts.normalize)).isSubset(of: nb.websites.compactMap(Hosts.normalize))
            else { return false }
            if nb.when != .always {
                let mine = nb.nextChange(after: now, calendar: calendar) ?? .distantFuture
                let theirs = b.nextChange(after: now, calendar: calendar) ?? .distantFuture
                if mine < theirs { return false }
            }
        }
        return true
    }
}

extension Config {
    // e.g. ["Work: removed slack.com", "Work: Friday hours"]
    public func changes(from old: Config) -> [String] {
        var out: [String] = []
        if enabled != old.enabled { out.append(enabled ? "turned Boundary on" : "turned Boundary off") }
        func diff(_ new: [String], _ was: [String], _ prefix: String = "") {
            for x in was where !new.contains(x) { out.append("\(prefix)removed \(x)") }
            for x in new where !was.contains(x) { out.append("\(prefix)added \(x)") }
        }
        for b in boundaries {
            guard let o = old.boundaries.first(where: { $0.id == b.id }) else { out.append("added \(b.name)"); continue }
            let p = "\(b.name): "
            if b.enabled != o.enabled { out.append(b.enabled ? "turned on \(b.name)" : "turned off \(b.name)") }
            if b.name != o.name { out.append("renamed \(o.name) to \(b.name)") }
            if b.when != o.when { out.append(p + "when it blocks") }
            for i in 0..<min(b.week.count, o.week.count) where b.week[i] != o.week[i] {
                out.append(p + "\(Config.weekdayNames[i]) hours")
            }
            if b.overrides != o.overrides { out.append(p + "special days") }
            diff(b.apps.map(\.name), o.apps.map(\.name), p)
            diff(b.folders, o.folders, p)
            diff(b.websites, o.websites, p)
        }
        for o in old.boundaries where !boundaries.contains(where: { $0.id == o.id }) { out.append("removed \(o.name)") }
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
