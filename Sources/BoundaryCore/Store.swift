import Foundation

public enum Paths {
    // BOUNDARY_ROOT = sandbox folder for testing
    static var root: String { ProcessInfo.processInfo.environment["BOUNDARY_ROOT"] ?? "" }

    /// root-owned
    public static var systemDir: URL { URL(fileURLWithPath: root + "/Library/Application Support/Boundary") }
    public static var activeConfig: URL { systemDir.appendingPathComponent("config.json") }
    public static var state: URL { systemDir.appendingPathComponent("state.json") }
    // lives here so it can't be quietly wiped
    public static var events: URL { systemDir.appendingPathComponent("events.jsonl") }

    /// user-writable, how the app and daemon talk
    public static var sharedDir: URL { URL(fileURLWithPath: root + "/Users/Shared/Boundary") }
    public static var pendingConfig: URL { sharedDir.appendingPathComponent("pending-config.json") }
    public static var request: URL { sharedDir.appendingPathComponent("request.json") }
    public static var status: URL { sharedDir.appendingPathComponent("status.json") }
    public static var attempt: URL { sharedDir.appendingPathComponent("attempt.json") }

    public static var hostsFile: URL {
        root.isEmpty ? URL(fileURLWithPath: "/private/etc/hosts") : URL(fileURLWithPath: root + "/etc/hosts")
    }
}

public struct UnlockState: Codable, Equatable {
    public var requestedAt: Date
    public var readyAt: Date
    public var until: Date

    public init(requestedAt: Date, readyAt: Date, until: Date) {
        self.requestedAt = requestedAt
        self.readyAt = readyAt
        self.until = until
    }

    public func isActive(at now: Date) -> Bool { now >= readyAt && now < until }
}

public struct Request: Codable {
    public enum Kind: String, Codable { case unlock, relock, countdownCancelled, extend, startFocus, endFocus }
    public var kind: Kind
    public var phrase: String?
    public var minutes: Int?
    /// "unlock" or "focus", for countdownCancelled
    public var purpose: String?
    /// nil = defaults
    public var items: [String]?
    public var createdAt: Date

    public init(kind: Kind, phrase: String? = nil, minutes: Int? = nil, purpose: String? = nil,
                items: [String]? = nil, createdAt: Date = Date()) {
        self.kind = kind
        self.items = items
        self.phrase = phrase
        self.minutes = minutes
        self.purpose = purpose
        self.createdAt = createdAt
    }
}

public struct BlockedAttempt: Codable, Equatable {
    public var app: String
    public var at: Date
    public var availableAt: Date?
    public var reason: String?

    public init(app: String, at: Date, availableAt: Date?, reason: String? = nil) {
        self.app = app
        self.at = at
        self.availableAt = availableAt
        self.reason = reason
    }
}

public struct FocusSession: Codable, Equatable {
    public var started: Date
    public var until: Date
    public var minutes: Int
    /// nil (older versions) = everything
    public var items: [String]?

    public init(started: Date, until: Date, minutes: Int, items: [String]? = nil) {
        self.started = started
        self.until = until
        self.minutes = minutes
        self.items = items
    }
}

public struct DaemonStatus: Codable {
    public var updatedAt: Date
    public var enabled: Bool
    public var blocking: Bool
    public var workTime: Bool
    public var nextChange: Date?
    public var unlock: UnlockState?
    public var pendingWaiting: Bool
    public var lockedFolders: [String]
    public var blockedSites: Int
    public var message: String?
    public var focus: FocusSession?
    /// names of the boundaries blocking now, Work included
    public var activeBoundaries: [String]?

    public init(updatedAt: Date, enabled: Bool, blocking: Bool, workTime: Bool, nextChange: Date?,
                unlock: UnlockState?, pendingWaiting: Bool, lockedFolders: [String], blockedSites: Int, message: String?,
                focus: FocusSession? = nil, activeBoundaries: [String]? = nil) {
        self.updatedAt = updatedAt
        self.enabled = enabled
        self.blocking = blocking
        self.workTime = workTime
        self.nextChange = nextChange
        self.unlock = unlock
        self.pendingWaiting = pendingWaiting
        self.lockedFolders = lockedFolders
        self.blockedSites = blockedSites
        self.message = message
        self.focus = focus
        self.activeBoundaries = activeBoundaries
    }

    public var anyBlocking: Bool { blocking }
}

public enum Store {
    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(T.self, from: data)
    }

    static let lineEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }()

    public static func encodeLine<T: Encodable>(_ value: T) throws -> Data {
        try lineEncoder.encode(value) + Data("\n".utf8)
    }

    public static func decodeLine<T: Decodable>(_ type: T.Type, _ line: String) -> T? {
        try? decoder.decode(T.self, from: Data(line.utf8))
    }

    public static func json<T: Encodable>(_ value: T) -> String {
        (try? encoder.encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    public static func write<T: Encodable>(_ value: T, to url: URL, mode: mode_t = 0o644) throws {
        let data = try encoder.encode(value)
        try data.write(to: url, options: .atomic)
        chmod(url.path, mode)
    }
}
