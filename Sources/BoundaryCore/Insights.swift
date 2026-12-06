import Foundation

/// one json line in the activity log
public struct BoundaryEvent: Codable, Equatable {
    public enum Kind: String, Codable {
        case started           // daemon started, marks where tracking begins
        case appBlocked        // tried a blocked app           -> slip
        case unlockRequested
        case unlockUsed        // unlock went ahead      -> slip
        case unlockCancelled   // backed out during the wait   -> win
        case relockedEarly     // relocked early   -> win
        case settingsLoosened  // loosened rules while unlocked   -> slip
        case siteBlocked       // hit a blocked site      -> slip
        case extended          // worked past end of day   -> slip
        case focusStarted
        case focusCompleted    // finished a focus session   -> focus win
        case focusEnded        // bailed on focus early   -> focus slip
        case focusKept         // didn't bail   -> focus win
    }

    public var kind: Kind
    public var at: Date
    public var detail: String?
    /// "focus" = leave it out of work stats
    public var context: String?
    /// app that made a site attempt, when it could be found
    public var source: String?

    public init(_ kind: Kind, at: Date = Date(), detail: String? = nil, context: String? = nil, source: String? = nil) {
        self.kind = kind
        self.source = source
        self.at = at
        self.detail = detail
        self.context = context
    }

    public var isFocus: Bool { context == "focus" || [.focusStarted, .focusCompleted, .focusEnded, .focusKept].contains(kind) }
    public var isSlip: Bool { !isFocus && [.appBlocked, .unlockUsed, .settingsLoosened, .siteBlocked, .extended].contains(kind) }
    /// opened something blocked, could be a misclick
    public var isAccident: Bool { kind == .appBlocked || kind == .siteBlocked }
    public var isWin: Bool { [.unlockCancelled, .relockedEarly].contains(kind) }

    public var summary: String {
        switch kind {
        case .started: return "Boundary started"
        case .appBlocked: return "Tried to open \(detail ?? "a blocked app")"
        case .unlockRequested: return "Requested an unlock"
        case .unlockUsed: return "Unlocked out of hours"
        case .unlockCancelled: return "Cancelled an unlock"
        case .relockedEarly: return "Locked again early"
        case .settingsLoosened: return "Loosened settings out of hours"
        case .siteBlocked: return "Tried to visit \(detail ?? "a blocked site")" + (source.map { " from \($0)" } ?? "")
        case .extended: return "Worked late (+\(detail ?? "?") min)"
        case .focusStarted: return "Started focusing (\(detail ?? "?") min)"
        case .focusCompleted: return "Finished a focus session"
        case .focusEnded: return "Ended focus early"
        case .focusKept: return "Kept focusing"
        }
    }
}

public enum EventLog {
    public static func append(_ event: BoundaryEvent) {
        let url = Paths.events
        guard let data = try? Store.encodeLine(event) else { return }
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o644])
        }
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data)
    }

    public static func readAll() -> [BoundaryEvent] {
        guard let text = try? String(contentsOf: Paths.events, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { Store.decodeLine(BoundaryEvent.self, String($0)) }
    }
}

public struct Insights {
    public enum Trend: String { case new, improving, steady, slipping }

    public var currentStreak = 0      // clean days in a row, today counts if clean so far
    public var bestStreak = 0
    public var trackedDays = 0
    public var slipsThisWeek = 0
    public var slipsLastWeek = 0
    public var winsThisWeek = 0
    public var trend: Trend = .new
    public var daily: [(day: Date, slips: Int)] = []   // 14 days, oldest first
    public var topApps: [(app: String, count: Int)] = [] // 30 days
    public var recent: [BoundaryEvent] = []

    // focus, last 7 days
    public var focusSessions = 0
    public var focusCompleted = 0
    public var focusEndedEarly = 0
    public var focusMinutes = 0
    public var focusDistractions = 0
    public var topDistractions: [(name: String, count: Int)] = []

    public init() {}

    public static func compute(_ events: [BoundaryEvent], now: Date = Date(), forgiveAccidents: Bool = false, calendar cal: Calendar = .current) -> Insights {
        var r = Insights()
        let today = cal.startOfDay(for: now)
        guard let first = events.map(\.at).min() else { return r }
        let firstDay = cal.startOfDay(for: first)

        // optionally the first accident each day is forgiven
        var forgivenDays: Set<Date> = []
        let slips = events.sorted { $0.at < $1.at }.filter { e in
            guard e.isSlip else { return false }
            guard forgiveAccidents, e.isAccident else { return true }
            return !forgivenDays.insert(cal.startOfDay(for: e.at)).inserted
        }

        var slipsByDay: [Date: Int] = [:]
        for e in slips { slipsByDay[cal.startOfDay(for: e.at), default: 0] += 1 }

        var day = firstDay
        var run = 0
        while day <= today {
            r.trackedDays += 1
            if slipsByDay[day, default: 0] == 0 { run += 1; r.bestStreak = max(r.bestStreak, run) } else { run = 0 }
            guard let next = cal.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        r.currentStreak = run

        let weekAgo = now.addingTimeInterval(-7 * 86400)
        let twoWeeksAgo = now.addingTimeInterval(-14 * 86400)
        r.slipsThisWeek = slips.filter { $0.at > weekAgo }.count
        r.slipsLastWeek = slips.filter { $0.at > twoWeeksAgo && $0.at <= weekAgo }.count
        r.winsThisWeek = events.filter { $0.isWin && $0.at > weekAgo }.count

        if r.trackedDays < 8 { r.trend = .new }
        else if r.slipsThisWeek < r.slipsLastWeek { r.trend = .improving }
        else if r.slipsThisWeek > r.slipsLastWeek { r.trend = .slipping }
        else { r.trend = .steady }

        r.daily = (0..<14).reversed().compactMap { offset in
            cal.date(byAdding: .day, value: -offset, to: today).map { ($0, slipsByDay[$0, default: 0]) }
        }

        var apps: [String: Int] = [:]
        let monthAgo = now.addingTimeInterval(-30 * 86400)
        for e in events where !e.isFocus && (e.kind == .appBlocked || e.kind == .siteBlocked) && e.at > monthAgo { apps[e.detail ?? "?", default: 0] += 1 }
        r.topApps = apps.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }

        let focusWeek = events.filter { $0.isFocus && $0.at > weekAgo }
        r.focusSessions = focusWeek.filter { $0.kind == .focusStarted }.count
        r.focusCompleted = focusWeek.filter { $0.kind == .focusCompleted }.count
        r.focusEndedEarly = focusWeek.filter { $0.kind == .focusEnded }.count
        r.focusMinutes = focusWeek.filter { $0.kind == .focusCompleted || $0.kind == .focusEnded }
            .compactMap { Int($0.detail ?? "") }.reduce(0, +)
        let distractions = focusWeek.filter { $0.kind == .appBlocked || $0.kind == .siteBlocked }
        r.focusDistractions = distractions.count
        var dc: [String: Int] = [:]
        for e in distractions { dc[e.detail ?? "?", default: 0] += 1 }
        r.topDistractions = dc.sorted { $0.value > $1.value }.map { ($0.key, $0.value) }

        r.recent = Array(events.filter { $0.kind != .started }.suffix(30).reversed())
        return r
    }
}
