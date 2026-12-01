import BoundaryCore
import Foundation

// MCP over stdio. writes the pending config, same as the app
// no unlock tool, on purpose

typealias JSON = [String: Any]

let home = NSHomeDirectory()
let dayNames = Config.weekdayNames.map { $0.lowercased() }

struct ToolError: Error { let message: String }

func loadConfig() -> Config {
    Store.read(Config.self, from: Paths.pendingConfig)
        ?? Store.read(Config.self, from: Paths.activeConfig)
        ?? Config.makeDefault()
}

func saveConfig(_ c: Config) throws -> String {
    try FileManager.default.createDirectory(at: Paths.sharedDir, withIntermediateDirectories: true)
    try Store.write(c, to: Paths.pendingConfig)
    let active = Store.read(Config.self, from: Paths.activeConfig) ?? c
    if let s = Store.read(DaemonStatus.self, from: Paths.status), s.anyBlocking, !c.isNoLooser(than: active, at: Date()) {
        return s.blocking
            ? "Saved. It's outside work hours, so this applies when the user unlocks or at their next work period."
            : "Saved. A boundary that's on is affected, so this applies when it's off or the user unlocks."
    }
    return "Saved. Applies within a few seconds."
}

func str(_ args: JSON, _ key: String) throws -> String {
    guard let v = args[key] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty else {
        throw ToolError(message: "Missing '\(key)'")
    }
    return v.trimmingCharacters(in: .whitespaces)
}

func time(_ s: String) throws -> TimeOfDay {
    let p = s.split(separator: ":").compactMap { Int($0) }
    guard p.count == 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else {
        throw ToolError(message: "Times must be HH:MM, got '\(s)'")
    }
    return TimeOfDay(p[0], p[1])
}

func day(_ s: String) throws -> String {
    guard Schedule.date(fromKey: s) != nil else { throw ToolError(message: "Dates must be YYYY-MM-DD, got '\(s)'") }
    return s
}

func days(_ s: String) throws -> [Int] {
    switch s.lowercased() {
    case "weekdays": return Array(0...4)
    case "weekend", "weekends": return [5, 6]
    case "all", "every day", "everyday": return Array(0...6)
    default:
        let parts = s.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return try parts.map { p in
            guard let i = dayNames.firstIndex(where: { $0 == p || $0.hasPrefix(p) && p.count >= 3 }) else {
                throw ToolError(message: "Unknown day '\(p)'")
            }
            return i
        }
    }
}

func findApp(_ query: String) throws -> BlockedApp {
    let q = (query as NSString).expandingTildeInPath
    if q.hasSuffix(".app"), FileManager.default.fileExists(atPath: q) {
        return BlockedApp(name: ((q as NSString).lastPathComponent as NSString).deletingPathExtension, path: q)
    }
    let dirs = ["/Applications", home + "/Applications", "/Applications/Utilities", "/System/Applications"]
    var all: [String] = []
    for d in dirs {
        for f in (try? FileManager.default.contentsOfDirectory(atPath: d)) ?? [] where f.hasSuffix(".app") {
            all.append(d + "/" + f)
        }
    }
    let name = { (p: String) in ((p as NSString).lastPathComponent as NSString).deletingPathExtension }
    let needle = query.lowercased().replacingOccurrences(of: ".app", with: "")
    if let exact = all.first(where: { name($0).lowercased() == needle }) {
        return BlockedApp(name: name(exact), path: exact)
    }
    let partial = all.filter { name($0).lowercased().contains(needle) }
    if partial.count == 1 { return BlockedApp(name: name(partial[0]), path: partial[0]) }
    if partial.isEmpty { throw ToolError(message: "No installed app matches '\(query)'.") }
    throw ToolError(message: "Several apps match '\(query)': \(partial.map(name).joined(separator: ", ")). Be more specific.")
}

// MARK: - Tools

let kindSchema: JSON = ["type": "string", "enum": ["app", "folder", "website"],
                        "description": "app: a macOS app name or .app path. folder: a path or glob like ~/Projects/client-*. website: a domain like slack.com."]

let listSchema: JSON = ["type": "string",
                        "description": "A boundary's name (default Work; see get_status settings.boundaries), or focus for the distractions blocked during Focus sessions (no folders)."]

let whenSchema: JSON = ["type": "string", "enum": ["outsideHours", "duringHours", "always"],
                        "description": "When the boundary blocks, relative to its own hours (set with set_work_hours boundary=<name>; new boundaries start with Mon–Fri 09:00–17:30)."]

func boundaryIndex(_ c: Config, _ name: String) -> Int? {
    c.boundaries.firstIndex { $0.name.lowercased() == name.lowercased() }
}

/// a named boundary, or Work by default
func target(_ c: Config, _ name: String?) throws -> Int {
    let n = name?.trimmingCharacters(in: .whitespaces) ?? ""
    if !n.isEmpty, let i = boundaryIndex(c, n) { return i }
    if n.isEmpty || n.lowercased() == "work", let i = c.boundaries.firstIndex(where: \.isWork) ?? c.boundaries.indices.first { return i }
    throw ToolError(message: "No boundary named '\(n)'. Boundaries: \(c.boundaries.map(\.name).joined(separator: ", ")). Create one with set_boundary.")
}

let boundarySchema: JSON = ["type": "string", "description": "Which boundary, by name. Defaults to Work."]

let tools: [JSON] = [
    ["name": "get_status",
     "description": "Whether Boundary is currently blocking, the next change, any unlock in progress, and the full settings.",
     "inputSchema": ["type": "object", "properties": [:]]],
    ["name": "get_insights",
     "description": "Streaks, slips (tried to open blocked apps, used unlocks, loosened settings) and wins (cancelled or ended unlocks early), with weekly trend and recent activity.",
     "inputSchema": ["type": "object", "properties": [:]]],
    ["name": "add_block",
     "description": "Block an app, folder or website in a boundary (Work by default) or the Focus list. For a service like Slack, add the app and its websites (e.g. slack.com, app.slack.com) separately.",
     "inputSchema": ["type": "object", "required": ["kind", "value"],
                     "properties": ["kind": kindSchema, "value": ["type": "string"], "list": listSchema]]],
    ["name": "remove_block",
     "description": "Stop blocking an app, folder or website. If that boundary is blocking now, this only applies after the user unlocks.",
     "inputSchema": ["type": "object", "required": ["kind", "value"],
                     "properties": ["kind": kindSchema, "value": ["type": "string"], "list": listSchema]]],
    ["name": "start_focus",
     "description": "Start an on-demand Focus session that blocks the distraction list (any time of day). Only the user can end it early.",
     "inputSchema": ["type": "object", "required": ["minutes"], "properties": ["minutes": ["type": "integer", "minimum": 5, "maximum": 480]]]],
    ["name": "set_work_hours",
     "description": "Set a boundary's weekly hours for one or more days (Work by default). Whether it blocks inside or outside them is its 'when'.",
     "inputSchema": ["type": "object", "required": ["days", "working"],
                     "properties": [
                        "boundary": boundarySchema,
                        "days": ["type": "string", "description": "monday … sunday, a comma list, 'weekdays', 'weekend' or 'all'"],
                        "working": ["type": "boolean"],
                        "start": ["type": "string", "description": "HH:MM, 24h"],
                        "end": ["type": "string", "description": "HH:MM, 24h"]]]],
    ["name": "add_date_override",
     "description": "Replace a boundary's hours for a date range (Work by default): time off (working=false) or a day with given hours.",
     "inputSchema": ["type": "object", "required": ["from", "working"],
                     "properties": [
                        "boundary": boundarySchema,
                        "from": ["type": "string", "description": "YYYY-MM-DD"],
                        "to": ["type": "string", "description": "YYYY-MM-DD, defaults to 'from'"],
                        "working": ["type": "boolean"],
                        "start": ["type": "string"], "end": ["type": "string"],
                        "note": ["type": "string"]]]],
    ["name": "remove_date_override",
     "description": "Remove a date override by its id (see get_status).",
     "inputSchema": ["type": "object", "required": ["id"], "properties": ["id": ["type": "string"]]]],
    ["name": "set_unlock_rules",
     "description": "Change the unlock phrase or how long an unlock lasts.",
     "inputSchema": ["type": "object", "properties": [
        "phrase": ["type": "string"],
        "duration_minutes": ["type": "integer", "minimum": 15, "maximum": 480]]]],
    ["name": "set_boundary",
     "description": "Create or change a boundary: a named block list with its own hours and on/off switch, e.g. Home blocking YouTube during work hours, or Holiday blocking work apps all the time. Add things to it with add_block list=<name>. Turning one off while it's blocking waits for an unlock.",
     "inputSchema": ["type": "object", "required": ["name"], "properties": [
        "name": ["type": "string"],
        "enabled": ["type": "boolean"],
        "when": whenSchema,
        "rename": ["type": "string"]]]],
    ["name": "delete_boundary",
     "description": "Delete a boundary besides Work. If it's blocking, this waits for an unlock.",
     "inputSchema": ["type": "object", "required": ["name"], "properties": ["name": ["type": "string"]]]],
    ["name": "set_enabled",
     "description": "Turn every boundary on or off at once. Turning it off while something is blocked waits for an unlock.",
     "inputSchema": ["type": "object", "required": ["enabled"], "properties": ["enabled": ["type": "boolean"]]]],
]

func callTool(_ name: String, _ args: JSON) throws -> String {
    var c = loadConfig()
    switch name {
    case "get_status":
        let status = Store.read(DaemonStatus.self, from: Paths.status)
        let running = status.map { Date().timeIntervalSince($0.updatedAt) < 15 } ?? false
        return """
        enforcer_running: \(running)
        status: \(status.map(Store.json) ?? "none")
        settings: \(Store.json(c))
        """

    case "get_insights":
        let r = Insights.compute(EventLog.readAll(), forgiveAccidents: loadConfig().forgiveAccidents)
        let daily = r.daily.map { "\(Schedule.dayKey($0.day)): \($0.slips)" }.joined(separator: ", ")
        let apps = r.topApps.map { "\($0.app) \($0.count)" }.joined(separator: ", ")
        let recent = r.recent.prefix(15).map { "\($0.at.formatted(.iso8601)) \($0.summary)" }.joined(separator: "\n")
        return """
        current_streak_days: \(r.currentStreak)
        best_streak_days: \(r.bestStreak)
        tracked_days: \(r.trackedDays)
        slips_last_7_days: \(r.slipsThisWeek)
        slips_previous_7_days: \(r.slipsLastWeek)
        wins_last_7_days: \(r.winsThisWeek)
        trend: \(r.trend.rawValue)
        daily_slips_14d: \(daily)
        top_apps_30d: \(apps.isEmpty ? "none" : apps)
        recent:
        \(recent.isEmpty ? "none" : recent)
        """

    case "add_block", "remove_block":
        let kind = try str(args, "kind"), value = try str(args, "value")
        let adding = name == "add_block"
        let list = (args["list"] as? String)?.trimmingCharacters(in: .whitespaces).lowercased() ?? "work"
        let focus = list == "focus"
        var appsPath: WritableKeyPath<Config, [BlockedApp]> = \.focusApps
        var sitesPath: WritableKeyPath<Config, [String]> = \.focusWebsites
        var foldersPath: WritableKeyPath<Config, [String]> = \.focusWebsites // unused for focus
        var listName = " to distractions"
        if !focus {
            let i = try target(c, list)
            appsPath = \.boundaries[i].apps
            sitesPath = \.boundaries[i].websites
            foldersPath = \.boundaries[i].folders
            listName = " to \(c.boundaries[i].name)"
        }
        switch kind {
        case "app":
            if adding {
                let app = try findApp(value)
                guard !c[keyPath: appsPath].contains(where: { $0.path == app.path }) else { return "\(app.name) is already blocked." }
                c[keyPath: appsPath].append(app)
                return "Added app \(app.name)\(listName) (\(app.path)). " + (try saveConfig(c))
            }
            let before = c[keyPath: appsPath].count
            c[keyPath: appsPath].removeAll { $0.name.lowercased() == value.lowercased() || $0.path == value }
            guard c[keyPath: appsPath].count < before else { return "No blocked app named '\(value)'." }
            return "Removed app \(value). " + (try saveConfig(c))
        case "folder":
            if focus { throw ToolError(message: "Folders can't be blocked in Focus.") }
            let pattern = Folders.toTilde((value as NSString).standardizingPath, home: home)
            if adding {
                guard !c[keyPath: foldersPath].contains(pattern) else { return "\(pattern) is already blocked." }
                let n = Folders.matches(pattern, home: home).count
                c[keyPath: foldersPath].append(pattern)
                return "Added folder pattern \(pattern)\(listName) (matches \(n) folder\(n == 1 ? "" : "s") now). " + (try saveConfig(c))
            }
            guard c[keyPath: foldersPath].contains(pattern) else { return "No blocked folder pattern '\(pattern)'. Current: \(c[keyPath: foldersPath])" }
            c[keyPath: foldersPath].removeAll { $0 == pattern }
            return "Removed folder pattern \(pattern). " + (try saveConfig(c))
        case "website":
            guard let host = Hosts.normalize(value) else { throw ToolError(message: "'\(value)' isn't a domain.") }
            if adding {
                guard !c[keyPath: sitesPath].contains(host) else { return "\(host) is already blocked." }
                c[keyPath: sitesPath].append(host)
                return "Added website \(host)\(listName) (and www.\(host)). " + (try saveConfig(c))
            }
            guard c[keyPath: sitesPath].contains(host) else { return "\(host) isn't blocked." }
            c[keyPath: sitesPath].removeAll { $0 == host }
            return "Removed website \(host). " + (try saveConfig(c))
        default:
            throw ToolError(message: "kind must be app, folder or website")
        }

    case "start_focus":
        let minutes = min(max(args["minutes"] as? Int ?? 60, 5), 480)
        try FileManager.default.createDirectory(at: Paths.sharedDir, withIntermediateDirectories: true)
        try Store.write(Request(kind: .startFocus, minutes: minutes), to: Paths.request)
        return "Focus started for \(minutes) minutes. Distractions are blocked until then."

    case "set_work_hours":
        let b = try target(c, args["boundary"] as? String)
        let idx = try days(try str(args, "days"))
        let working = args["working"] as? Bool ?? true
        for i in idx {
            c.boundaries[b].week[i].isWorking = working
            if let s = args["start"] as? String { c.boundaries[b].week[i].start = try time(s) }
            if let e = args["end"] as? String { c.boundaries[b].week[i].end = try time(e) }
            if working, c.boundaries[b].week[i].end <= c.boundaries[b].week[i].start { throw ToolError(message: "End must be after start.") }
        }
        let week = c.boundaries[b].week
        let summary = idx.map { i in
            "\(Config.weekdayNames[i]): " + (week[i].isWorking ? "\(week[i].start.display)–\(week[i].end.display)" : "off")
        }.joined(separator: ", ")
        return "\(c.boundaries[b].name) hours: " + summary + ". " + (try saveConfig(c))

    case "add_date_override":
        let from = try day(try str(args, "from"))
        let to = try day((args["to"] as? String) ?? from)
        guard to >= from else { throw ToolError(message: "'to' is before 'from'.") }
        var hours = WorkHours(isWorking: args["working"] as? Bool ?? false)
        if let s = args["start"] as? String { hours.start = try time(s) }
        if let e = args["end"] as? String { hours.end = try time(e) }
        let o = DateOverride(from: from, to: to, hours: hours, note: args["note"] as? String ?? "")
        let b = try target(c, args["boundary"] as? String)
        c.boundaries[b].overrides.append(o)
        return "\(c.boundaries[b].name): added \(hours.isWorking ? "work" : "time off") \(from)…\(to) (id \(o.id)). " + (try saveConfig(c))

    case "remove_date_override":
        let id = try str(args, "id")
        let before = c.boundaries.map(\.overrides.count).reduce(0, +)
        for i in c.boundaries.indices { c.boundaries[i].overrides.removeAll { $0.id.uuidString.lowercased() == id.lowercased() } }
        guard c.boundaries.map(\.overrides.count).reduce(0, +) < before else { return "No override with id \(id)." }
        return "Removed. " + (try saveConfig(c))

    case "set_unlock_rules":
        if let p = args["phrase"] as? String, !p.isEmpty { c.unlockPhrase = p }
        if let d = args["duration_minutes"] as? Int { c.unlockDurationMinutes = min(max(d, 15), 480) }
        return "Unlock lasts \(c.unlockDurationMinutes) min. " + (try saveConfig(c))

    case "set_boundary":
        let name = try str(args, "name")
        var when: Boundary.When?
        if let w = args["when"] as? String {
            guard let v = Boundary.When(rawValue: w) else { throw ToolError(message: "when must be outsideHours, duringHours or always") }
            when = v
        }
        let i: Int
        var created = false
        if let found = boundaryIndex(c, name) { i = found } else {
            c.boundaries.append(Boundary(name: name, enabled: false))
            i = c.boundaries.count - 1
            created = true
        }
        if let w = when { c.boundaries[i].when = w }
        if let e = args["enabled"] as? Bool { c.boundaries[i].enabled = e }
        if let r = (args["rename"] as? String)?.trimmingCharacters(in: .whitespaces), !r.isEmpty {
            guard boundaryIndex(c, r) == nil || boundaryIndex(c, r) == i else { throw ToolError(message: "There's already a boundary called \(r).") }
            c.boundaries[i].name = r
        }
        let b = c.boundaries[i]
        return "\(created ? "Created" : "Updated") \(b.name): \(b.enabled ? "on" : "off"), blocks \(b.when.label.lowercased()). " + (try saveConfig(c))

    case "delete_boundary":
        let name = try str(args, "name")
        guard let i = boundaryIndex(c, name) else { return "No boundary named '\(name)'." }
        c.boundaries.remove(at: i)
        return "Deleted \(name). " + (try saveConfig(c))

    case "set_enabled":
        c.enabled = args["enabled"] as? Bool ?? true
        return "Boundary \(c.enabled ? "on" : "off"). " + (try saveConfig(c))

    default:
        throw ToolError(message: "Unknown tool \(name)")
    }
}

func send(_ obj: JSON) {
    guard let data = try? JSONSerialization.data(withJSONObject: obj),
          let s = String(data: data, encoding: .utf8) else { return }
    print(s)
    fflush(stdout)
}

while let line = readLine() {
    guard let data = line.data(using: .utf8),
          let msg = (try? JSONSerialization.jsonObject(with: data)) as? JSON,
          let method = msg["method"] as? String else { continue }
    let id = msg["id"]
    guard let id else { continue } // notification
    let params = msg["params"] as? JSON ?? [:]

    switch method {
    case "initialize":
        send(["jsonrpc": "2.0", "id": id, "result": [
            "protocolVersion": params["protocolVersion"] as? String ?? "2025-06-18",
            "capabilities": ["tools": [:]],
            "serverInfo": ["name": "boundary", "version": "0.1.0"],
            "instructions": "Manages Boundary, which blocks work apps, folders and websites outside the user's work hours. There is no way to unlock through this server; the user unlocks from the menu bar.",
        ]])
    case "ping":
        send(["jsonrpc": "2.0", "id": id, "result": [:]])
    case "tools/list":
        send(["jsonrpc": "2.0", "id": id, "result": ["tools": tools]])
    case "tools/call":
        let name = params["name"] as? String ?? ""
        let args = params["arguments"] as? JSON ?? [:]
        do {
            let text = try callTool(name, args)
            send(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": text]]]])
        } catch let e as ToolError {
            send(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": e.message]], "isError": true]])
        } catch {
            send(["jsonrpc": "2.0", "id": id, "result": ["content": [["type": "text", "text": "\(error)"]], "isError": true]])
        }
    default:
        send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
    }
}
