import BoundaryCore
import Darwin
import Foundation

struct LockedFolder: Codable, Equatable {
    var path: String
    var uid: uid_t
    var gid: gid_t
    var mode: mode_t
}

struct DaemonState: Codable {
    var lockedFolders: [LockedFolder] = []
    var unlock: UnlockState?
    var focus: FocusSession?

    init() {}

    // a missing field mustn't wipe lockedFolders
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lockedFolders = try c.decodeIfPresent([LockedFolder].self, forKey: .lockedFolders) ?? []
        unlock = try c.decodeIfPresent(UnlockState.self, forKey: .unlock)
        focus = try c.decodeIfPresent(FocusSession.self, forKey: .focus)
    }
}

final class Enforcer {
    let home: String
    let ownerUID: uid_t
    let dryRun: Bool

    private var termSent: [pid_t: Date] = [:]
    private var message: (text: String, at: Date)?
    private var lastBlocking: String?
    private var loggedStops = Set<String>()
    private var lastUnlocked = true // so a restart mid-unlock isn't counted again
    /// for the fast sweep
    var blockedApps: [BlockedApp] = []

    init(home: String, ownerUID: uid_t, dryRun: Bool) {
        self.home = home
        self.ownerUID = ownerUID
        self.dryRun = dryRun
    }

    func log(_ s: String) {
        print("[\(ISO8601DateFormatter().string(from: Date()))] \(s)")
        fflush(stdout)
    }

    func prepareDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Paths.systemDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: Paths.sharedDir, withIntermediateDirectories: true)
        guard !dryRun, getuid() == 0 else { return }
        chown(Paths.systemDir.path, 0, 0)
        chmod(Paths.systemDir.path, 0o755)
        chown(Paths.sharedDir.path, ownerUID, 20) // staff
        chmod(Paths.sharedDir.path, 0o755)
    }

    func tick() {
        let now = Date()
        var state = Store.read(DaemonState.self, from: Paths.state) ?? DaemonState()
        let pending = Store.read(Config.self, from: Paths.pendingConfig)
        let storedActive = Store.read(Config.self, from: Paths.activeConfig)
        var active = storedActive ?? pending ?? Config.makeDefault()
        if storedActive == nil { save(active, to: Paths.activeConfig) }

        handleRequest(&state, config: active, now: now)

        if let u = state.unlock, now >= u.until {
            state.unlock = nil
            log("Unlock expired")
        }
        let unlocked = state.unlock?.isActive(at: now) ?? false
        if unlocked, !lastUnlocked, !dryRun { EventLog.append(BoundaryEvent(.unlockUsed, at: now)) }
        lastUnlocked = unlocked

        if let f = state.focus, now >= f.until {
            state.focus = nil
            if !dryRun { EventLog.append(BoundaryEvent(.focusCompleted, at: now, detail: "\(f.minutes)")) }
            log("Focus session complete")
        }
        let focus = state.focus

        func blocking(_ c: Config) -> [Boundary] { unlocked ? [] : c.activeBoundaries(at: now) }

        // loosening has to wait, or it's a way round unlocking
        var pendingWaiting = false
        if let p = pending, p != active {
            if (!blocking(active).isEmpty || focus != nil) && !p.isNoLooser(than: active, at: now) {
                pendingWaiting = true
            } else {
                if unlocked, !p.isNoLooser(than: active, at: now), !dryRun {
                    EventLog.append(BoundaryEvent(.settingsLoosened, at: now))
                }
                active = p
                save(active, to: Paths.activeConfig)
                log("Applied new settings")
            }
        }

        let on = blocking(active)
        let isBlocking = !on.isEmpty
        let names = on.map(\.name).joined(separator: ", ")
        if names != lastBlocking {
            log(names.isEmpty ? "Blocking OFF" : "Blocking ON: \(names)")
            lastBlocking = names
        }

        // first boundary to block each thing gets the credit
        var owner: [String: Boundary] = [:]
        var workSites: [String] = [], folders: [String] = [], workApps: [BlockedApp] = []
        for b in on {
            for s in b.websites where owner["site:" + s] == nil { owner["site:" + s] = b; workSites.append(s) }
            for f in b.folders where !folders.contains(f) { folders.append(f) }
            for a in b.apps where owner["app:" + a.path] == nil { owner["app:" + a.path] = b; workApps.append(a) }
        }
        let focusKeys = Set(focus.map { $0.items ?? active.allFocusKeys } ?? [])
        let focusSites = active.focusWebsites.filter { focusKeys.contains($0) }
        applyHosts(workSites + focusSites.filter { !workSites.contains($0) })
        attemptLock.lock()
        blockedHosts = Set(Hosts.expand(workSites))
        hostOwner = [:]
        for s in workSites { for h in Hosts.expand([s]) { hostOwner[h] = owner["site:" + s] } }
        appOwner = Dictionary(workApps.compactMap { a in owner["app:" + a.path].map { ((a.path as NSString).standardizingPath, $0) } },
                              uniquingKeysWith: { first, _ in first })
        focusHosts = Set(Hosts.expand(focusSites)).subtracting(blockedHosts)
        currentFocus = focus
        attemptLock.unlock()
        applyFolders(folders, state: &state)

        let focusApps = active.focusApps.filter { f in focusKeys.contains(f.path) && !workApps.contains { $0.path == f.path } }
        focusAppPaths = Set(focusApps.map { ($0.path as NSString).standardizingPath })
        blockedApps = workApps + focusApps
        attemptLock.lock()
        let nowBlocked = blockedHosts.union(focusHosts).map { "site:" + $0 }
            + blockedApps.map { "app:" + ($0.path as NSString).standardizingPath }
        blockedSince = Dictionary(uniqueKeysWithValues: nowBlocked.map { ($0, blockedSince[$0] ?? now) })
        attemptLock.unlock()
        if blockedApps.isEmpty { termSent.removeAll(); loggedStops.removeAll() } else { stopApps(blockedApps) }

        save(state, to: Paths.state)

        if let m = message, now.timeIntervalSince(m.at) > 120 { message = nil }
        let status = DaemonStatus(
            updatedAt: now,
            enabled: active.enabled,
            blocking: isBlocking,
            workTime: !isBlocking,
            // blocking: when the first one stops. not: when the next one starts
            nextChange: isBlocking ? on.compactMap { $0.nextChange(after: now) }.min() : active.nextBlockStart(after: now)?.1,
            unlock: state.unlock,
            pendingWaiting: pendingWaiting,
            lockedFolders: state.lockedFolders.map(\.path),
            blockedSites: Hosts.expand(workSites).count,
            message: message?.text,
            focus: focus,
            activeBoundaries: on.map(\.name)
        )
        save(status, to: Paths.status)
    }

    private func handleRequest(_ state: inout DaemonState, config: Config, now: Date) {
        guard let req = Store.read(Request.self, from: Paths.request) else { return }
        try? FileManager.default.removeItem(at: Paths.request)
        switch req.kind {
        case .unlock:
            if state.unlock != nil {
                say("An unlock is already in progress.")
            } else if Phrase.matches(req.phrase ?? "", config.unlockPhrase) {
                let ready = now // app already did the countdown
                let until = ready.addingTimeInterval(TimeInterval(max(1, config.unlockDurationMinutes) * 60))
                state.unlock = UnlockState(requestedAt: now, readyAt: ready, until: until)
                say("Unlocked.")
                if !dryRun { EventLog.append(BoundaryEvent(.unlockRequested, at: now)) }
                log("Unlock requested: ready \(ready), until \(until)")
            } else {
                say("That phrase didn't match. Nothing was unlocked.")
            }
        case .countdownCancelled:
            if !dryRun {
                EventLog.append(req.purpose == "focus" ? BoundaryEvent(.focusKept, at: now) : BoundaryEvent(.unlockCancelled, at: now))
            }
        case .startFocus:
            let minutes = min(max(req.minutes ?? 60, 5), 480)
            let until = now.addingTimeInterval(TimeInterval(minutes * 60))
            if let f = state.focus, f.until >= until, Set(req.items ?? config.defaultFocusKeys).isSubset(of: f.items ?? config.allFocusKeys) { break }
            let extending = state.focus != nil
            let started = state.focus?.started ?? now
            let total = Int((until.timeIntervalSince(started) / 60).rounded())
            let chosen = req.items ?? config.defaultFocusKeys
            // restarting only ever adds
            let items = Array(Set(chosen).union(state.focus?.items ?? []))
            state.focus = FocusSession(started: started, until: max(until, state.focus?.until ?? until), minutes: total, items: items)
            if !dryRun && !extending { EventLog.append(BoundaryEvent(.focusStarted, at: now, detail: "\(minutes)")) }
            say("Focusing until \(until.formatted(date: .omitted, time: .shortened)).")
            log("Focus started for \(minutes) min")
        case .endFocus:
            guard let f = state.focus else { break }
            guard Phrase.matches(req.phrase ?? "", config.unlockPhrase) else {
                say("That phrase didn't match. Still focusing.")
                break
            }
            let done = max(0, Int((now.timeIntervalSince(f.started) / 60).rounded()))
            state.focus = nil
            if !dryRun { EventLog.append(BoundaryEvent(.focusEnded, at: now, detail: "\(done)")) }
            say("Focus ended early.")
            log("Focus ended early after \(done) min")
        case .extend:
            guard Phrase.matches(req.phrase ?? "", config.unlockPhrase) else {
                say("That phrase didn't match. Nothing was extended.")
                break
            }
            let minutes = min(max(req.minutes ?? 30, 5), 240)
            // from block start, or now if we're past it
            let start = config.activeBoundaries(at: now).isEmpty ? (config.nextBlockStart(after: now)?.1 ?? now) : now
            let until = start.addingTimeInterval(TimeInterval(minutes * 60))
            if let u = state.unlock, u.until >= until { break }
            state.unlock = UnlockState(requestedAt: now, readyAt: now, until: until)
            lastUnlocked = true // an extension, not an unlock
            if !dryRun { EventLog.append(BoundaryEvent(.extended, at: now, detail: "\(minutes)")) }
            say("Extended until \(until.formatted(date: .omitted, time: .shortened)).")
            log("Extended by \(minutes) min until \(until)")
        case .relock:
            if let u = state.unlock {
                if !dryRun { EventLog.append(BoundaryEvent(u.isActive(at: now) ? .relockedEarly : .unlockCancelled, at: now)) }
                state.unlock = nil
                say("Locked again.")
                log("Relocked by user")
            }
        }
    }

    private func say(_ text: String) { message = (text, Date()) }

    private func save<T: Encodable>(_ value: T, to url: URL) {
        do { try Store.write(value, to: url) } catch { log("Could not write \(url.path): \(error)") }
    }

    // MARK: - Websites

    /// called when the blocked hostnames change (and once at start)
    var onBlockedHosts: (([String]) -> Void)?
    private var lastBlockedHosts: [String]?

    func applyHosts(_ sites: [String]) {
        let expanded = Hosts.expand(sites)
        if expanded != lastBlockedHosts { lastBlockedHosts = expanded; onBlockedHosts?(expanded) }
        let url = Paths.hostsFile
        let original = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        let updated = Hosts.render(original, sites: sites)
        guard updated != original else { return }
        if dryRun {
            log("[dry-run] would write hosts with \(Hosts.expand(sites).count) blocked hostnames")
            return
        }
        do {
            try updated.write(to: url, atomically: true, encoding: .utf8)
            chmod(url.path, 0o644)
            log("Updated hosts: \(Hosts.expand(sites).count) blocked hostnames")
            flushDNS()
        } catch {
            log("Could not write hosts: \(error)")
        }
    }

    private func flushDNS() {
        for (cmd, args) in [("/usr/bin/dscacheutil", ["-flushcache"]), ("/usr/bin/killall", ["-HUP", "mDNSResponder"])] {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: cmd)
            p.arguments = args
            try? p.run()
            p.waitUntilExit()
        }
    }

    // MARK: - Folders

    func applyFolders(_ patterns: [String], state: inout DaemonState) {
        var targets = Set<String>()
        for p in patterns { targets.formUnion(Folders.matches(p, home: home)) }

        for lf in state.lockedFolders where !targets.contains(lf.path) {
            if release(lf) {
                state.lockedFolders.removeAll { $0.path == lf.path }
                save(state, to: Paths.state)
            }
        }

        // state first, otherwise the original owner can get lost
        for path in targets.sorted() where !state.lockedFolders.contains(where: { $0.path == path }) {
            var st = stat()
            guard lstat(path, &st) == 0 else { continue }
            if dryRun {
                log("[dry-run] would lock \(path)")
                continue
            }
            state.lockedFolders.append(LockedFolder(path: path, uid: st.st_uid, gid: st.st_gid, mode: st.st_mode & 0o7777))
            save(state, to: Paths.state)
            if chown(path, 0, 0) == 0, chmod(path, 0o700) == 0 {
                log("Locked \(path)")
            } else {
                log("Could not lock \(path): \(String(cString: strerror(errno)))")
                state.lockedFolders.removeAll { $0.path == path }
                save(state, to: Paths.state)
            }
        }
    }

    @discardableResult
    func release(_ lf: LockedFolder) -> Bool {
        if dryRun {
            log("[dry-run] would unlock \(lf.path)")
            return true
        }
        guard FileManager.default.fileExists(atPath: lf.path) else { return true }
        if chown(lf.path, lf.uid, lf.gid) == 0, chmod(lf.path, lf.mode) == 0 {
            log("Unlocked \(lf.path)")
            return true
        }
        log("Could not unlock \(lf.path): \(String(cString: strerror(errno)))")
        return false
    }

    // MARK: - Apps

    func stopApps(_ apps: [BlockedApp]) {
        guard !apps.isEmpty else { return }
        let targets: [(prefix: String, main: String?, name: String)] = apps.map {
            let p = ($0.path as NSString).standardizingPath
            let exe = (NSDictionary(contentsOfFile: p + "/Contents/Info.plist")?["CFBundleExecutable"] as? String).map { p + "/Contents/MacOS/" + $0 }
            return (p + "/", exe, $0.name)
        }

        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return }
        var pids = [pid_t](repeating: 0, count: Int(count) * 2)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard n > 0 else { return }

        let now = Date()
        var seen = Set<pid_t>()
        var buf = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(n)) where pid > 1 {
            guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { continue }
            let path = String(cString: buf)
            guard let t = targets.first(where: { path.hasPrefix($0.prefix) }) else { continue }
            seen.insert(pid)
            if dryRun {
                log("[dry-run] would stop \(path) (\(pid))")
                continue
            }
            // SIGKILL, a polite quit just sends Teams to the background
            kill(pid, SIGKILL)
            guard termSent[pid] == nil else { continue }
            termSent[pid] = now
            let exeName = (path as NSString).lastPathComponent
            if loggedStops.insert(exeName).inserted { log("Stopped \(exeName) (further stops not logged until blocking ends)") }
            // only the main binary counts, helpers respawn by themselves
            if path == t.main { recordAttempt(t.name, path: String(t.prefix.dropLast()), at: now) }
        }
        termSent = termSent.filter { seen.contains($0.key) }
    }

    private var lastAttempt: (name: String, at: Date)?

    private let attemptLock = NSLock()
    private var blockedHosts = Set<String>()
    private var focusHosts = Set<String>()
    private var focusAppPaths = Set<String>()
    private var currentFocus: FocusSession?
    private var hostOwner: [String: Boundary] = [:]
    private var appOwner: [String: Boundary] = [:]
    private var siteSeen: [String: Date] = [:]
    /// when each thing started being blocked; what was already open then isn't a slip
    private var blockedSince: [String: Date] = [:]
    private let startGrace: TimeInterval = 120

    private func inGrace(_ key: String, _ now: Date) -> Bool {
        blockedSince[key].map { now.timeIntervalSince($0) < startGrace } ?? false
    }

    // listener threads call this
    func recordSiteAttempt(_ host: String, source: () -> String? = { nil }) {
        let now = Date()
        attemptLock.lock()
        let isFocus = !blockedHosts.contains(host) && focusHosts.contains(host)
        let blocked = blockedHosts.contains(host) || isFocus
        let focus = currentFocus
        let b = hostOwner[host]
        let recent = siteSeen[host].map { now.timeIntervalSince($0) < 600 } ?? false
        let grace = inGrace("site:" + host, now)
        if blocked && !recent { siteSeen[host] = now }
        attemptLock.unlock()
        // browsers retry + preconnect, 1 per site per 10 min
        guard blocked, !recent, !dryRun else { return }
        if grace { log("Closed \(host), already open when blocking began"); return }
        let display = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let from = source()
        let config = Store.read(Config.self, from: Paths.activeConfig) ?? Config.makeDefault()
        let available = isFocus ? focus?.until : b.flatMap { $0.nextChange(after: now) }
        save(BlockedAttempt(app: display, at: now, availableAt: available, reason: reason(isFocus, b)), to: Paths.attempt)
        EventLog.append(BoundaryEvent(.siteBlocked, at: now, detail: display, context: isFocus ? "focus" : nil, source: from))
        log("Blocked visit to \(display) from \(from ?? "unknown app")")
    }

    /// "focus", "boundary:Home", or nil for Work outside hours
    private func reason(_ isFocus: Bool, _ b: Boundary?) -> String? {
        if isFocus { return "focus" }
        guard let b, !(b.isWork && b.when == .outsideHours) else { return nil }
        return "boundary:" + b.name
    }

    private func recordAttempt(_ name: String, path: String, at now: Date) {
        attemptLock.lock()
        defer { attemptLock.unlock() }
        if let last = lastAttempt, last.name == name, now.timeIntervalSince(last.at) < 5 { return }
        lastAttempt = (name, now)
        if inGrace("app:" + path, now) { log("Closed \(name), already open when blocking began"); return }
        let b = appOwner[path]
        let isFocus = b == nil && focusAppPaths.contains(path)
        let config = Store.read(Config.self, from: Paths.activeConfig) ?? Config.makeDefault()
        let available = isFocus ? currentFocus?.until : b.flatMap { $0.nextChange(after: now) }
        save(BlockedAttempt(app: name, at: now, availableAt: available, reason: reason(isFocus, b)), to: Paths.attempt)
        EventLog.append(BoundaryEvent(.appBlocked, at: now, detail: name, context: isFocus ? "focus" : nil))
        log("Blocked attempt to open \(name)")
    }

    func releaseAll() {
        var state = Store.read(DaemonState.self, from: Paths.state) ?? DaemonState()
        for lf in state.lockedFolders where release(lf) {
            state.lockedFolders.removeAll { $0.path == lf.path }
        }
        save(state, to: Paths.state)
        applyHosts([])
        log("Released everything")
    }
}
