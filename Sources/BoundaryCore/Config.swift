import Foundation

public struct TimeOfDay: Codable, Hashable, Comparable {
    public var hour: Int
    public var minute: Int

    public init(_ hour: Int, _ minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    public var minutes: Int { hour * 60 + minute }
    public var display: String { String(format: "%02d:%02d", hour, minute) }

    public static func < (a: TimeOfDay, b: TimeOfDay) -> Bool { a.minutes < b.minutes }
}

public struct WorkHours: Codable, Hashable {
    public var isWorking: Bool
    public var start: TimeOfDay
    public var end: TimeOfDay

    public init(isWorking: Bool, start: TimeOfDay = TimeOfDay(9, 0), end: TimeOfDay = TimeOfDay(17, 30)) {
        self.isWorking = isWorking
        self.start = start
        self.end = end
    }

    public static let off = WorkHours(isWorking: false)
    public static let standard = WorkHours(isWorking: true)
}

/// yyyy-MM-dd, both ends included. beats the weekly hours
public struct DateOverride: Codable, Hashable, Identifiable {
    public var id: UUID
    public var from: String
    public var to: String
    public var hours: WorkHours
    public var note: String

    public init(id: UUID = UUID(), from: String, to: String, hours: WorkHours, note: String = "") {
        self.id = id
        self.from = from
        self.to = to
        self.hours = hours
        self.note = note
    }

    public func contains(_ dayKey: String) -> Bool { dayKey >= from && dayKey <= to }
}

public struct BlockedApp: Codable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var path: String

    public init(id: UUID = UUID(), name: String, path: String) {
        self.id = id
        self.name = name
        self.path = path
    }
}

/// a named set of things to block, with its own hours and its own switch
public struct Boundary: Codable, Hashable, Identifiable {
    public enum When: String, Codable, CaseIterable {
        case outsideHours, duringHours, always

        public var label: String {
            switch self {
            case .outsideHours: return "Outside its hours"
            case .duringHours: return "During its hours"
            case .always: return "All the time"
            }
        }
    }

    /// Work, made from settings saved before there were boundaries
    public static let workID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    public static let standardWeek: [WorkHours] = [.standard, .standard, .standard, .standard, .standard, .off, .off]

    public var id: UUID
    public var name: String
    public var enabled: Bool
    public var when: When
    /// 0 = Monday ... 6 = Sunday
    public var week: [WorkHours]
    /// beat the weekly hours
    public var overrides: [DateOverride]
    public var apps: [BlockedApp]
    public var folders: [String]
    public var websites: [String]
    /// the Dock's apps during its hours. empty leaves the Dock alone
    public var dock: [BlockedApp]

    public init(id: UUID = UUID(), name: String, enabled: Bool = true, when: When = .outsideHours,
                week: [WorkHours] = Boundary.standardWeek, overrides: [DateOverride] = [],
                apps: [BlockedApp] = [], folders: [String] = [], websites: [String] = [], dock: [BlockedApp] = []) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.when = when
        self.week = week
        self.overrides = overrides
        self.apps = apps
        self.folders = folders
        self.websites = websites
        self.dock = dock
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Boundary"
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        when = try c.decodeIfPresent(When.self, forKey: .when) ?? .outsideHours
        week = try c.decodeIfPresent([WorkHours].self, forKey: .week) ?? Boundary.standardWeek
        overrides = try c.decodeIfPresent([DateOverride].self, forKey: .overrides) ?? []
        apps = try c.decodeIfPresent([BlockedApp].self, forKey: .apps) ?? []
        folders = try c.decodeIfPresent([String].self, forKey: .folders) ?? []
        websites = try c.decodeIfPresent([String].self, forKey: .websites) ?? []
        dock = try c.decodeIfPresent([BlockedApp].self, forKey: .dock) ?? []
    }

    public var isWork: Bool { id == Boundary.workID }
}

public struct Config: Codable, Equatable {
    /// master switch
    public var enabled: Bool
    public var boundaries: [Boundary]
    public var unlockPhrase: String
    public var unlockDelayMinutes: Int
    public var unlockDurationMinutes: Int
    /// blocked during focus sessions
    public var focusApps: [BlockedApp] = []
    public var focusWebsites: [String] = []
    /// distractions turned off by default (app paths / hosts), still listed
    /// but focus only blocks them if you pick them
    public var focusOff: [String] = []
    // shown in the blocked alert
    public var why: String = ""
    public var intentions: [String] = []
    /// first accidental open each day isn't a slip
    public var forgiveAccidents: Bool = true

    /// typed to end a focus session early
    public static let endFocusPhrase = "I am choosing to stop focusing early"

    public static let weekdayNames = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]

    public static func defaultWork() -> Boundary {
        let candidates = [
            "/Applications/Microsoft Teams.app",
            "/Applications/Microsoft Outlook.app",
        ]
        let apps = candidates
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { BlockedApp(name: (($0 as NSString).lastPathComponent as NSString).deletingPathExtension, path: $0) }
        return Boundary(
            id: Boundary.workID, name: "Work", enabled: true, when: .outsideHours,
            apps: apps,
            websites: [
                "outlook.com",
                "outlook.office.com",
                "outlook.office365.com",
                "outlook.live.com",
                "outlook.cloud.microsoft",
                "teams.microsoft.com",
                "teams.live.com",
                "teams.cloud.microsoft",
            ])
    }

    public static func makeDefault() -> Config {
        Config(
            enabled: true,
            boundaries: [defaultWork()],
            unlockPhrase: "I am choosing to work outside my working hours",
            unlockDelayMinutes: 0,
            unlockDurationMinutes: 60,
            focusApps: [],
            focusWebsites: ["youtube.com", "reddit.com", "x.com", "twitter.com", "facebook.com", "instagram.com", "tiktok.com"],
            focusOff: [],
            why: "",
            intentions: [],
            forgiveAccidents: true
        )
    }
}

extension Config {
    private enum LegacyKeys: String, CodingKey { case week, overrides, apps, folders, websites }

    // lenient so old settings still load. extension keeps the memberwise init
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config.makeDefault()
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? d.enabled
        if let b = try c.decodeIfPresent([Boundary].self, forKey: .boundaries) {
            boundaries = b
        } else {
            // from before boundaries: the top-level lists and hours were Work
            let l = try decoder.container(keyedBy: LegacyKeys.self)
            let w = d.boundaries[0]
            boundaries = [Boundary(
                id: Boundary.workID, name: "Work", enabled: true, when: .outsideHours,
                week: try l.decodeIfPresent([WorkHours].self, forKey: .week) ?? w.week,
                overrides: try l.decodeIfPresent([DateOverride].self, forKey: .overrides) ?? [],
                apps: try l.decodeIfPresent([BlockedApp].self, forKey: .apps) ?? [],
                folders: try l.decodeIfPresent([String].self, forKey: .folders) ?? [],
                websites: try l.decodeIfPresent([String].self, forKey: .websites) ?? [])]
        }
        unlockPhrase = try c.decodeIfPresent(String.self, forKey: .unlockPhrase) ?? d.unlockPhrase
        unlockDelayMinutes = try c.decodeIfPresent(Int.self, forKey: .unlockDelayMinutes) ?? 0
        unlockDurationMinutes = try c.decodeIfPresent(Int.self, forKey: .unlockDurationMinutes) ?? d.unlockDurationMinutes
        focusApps = try c.decodeIfPresent([BlockedApp].self, forKey: .focusApps) ?? d.focusApps
        focusWebsites = try c.decodeIfPresent([String].self, forKey: .focusWebsites) ?? d.focusWebsites
        focusOff = try c.decodeIfPresent([String].self, forKey: .focusOff) ?? []
        why = try c.decodeIfPresent(String.self, forKey: .why) ?? ""
        intentions = try c.decodeIfPresent([String].self, forKey: .intentions) ?? []
        forgiveAccidents = try c.decodeIfPresent(Bool.self, forKey: .forgiveAccidents) ?? true
    }
}

extension Config {
    public var allFocusKeys: [String] { focusApps.map(\.path) + focusWebsites }
    public var defaultFocusKeys: [String] { allFocusKeys.filter { !focusOff.contains($0) } }

    public static let intentionSuggestions = [
        "Read", "Write", "Draw", "Make something", "Go for a walk", "Bake", "Cook a proper meal",
        "Call a friend", "Exercise", "Play music", "Garden", "Play with the kids", "Rest", "Tidy up",
    ]

    public func focusName(_ key: String) -> String {
        focusApps.first { $0.path == key }?.name ?? key
    }
}

public enum Phrase {
    public static func normalize(_ s: String) -> String {
        s.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    public static func matches(_ typed: String, _ expected: String) -> Bool {
        let e = normalize(expected)
        return !e.isEmpty && normalize(typed) == e
    }
}
