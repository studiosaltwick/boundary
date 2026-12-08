import AppKit
import BoundaryCore
import Foundation
import ServiceManagement
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    @Published var config: Config
    @Published private(set) var savedConfig: Config
    @Published private(set) var status: DaemonStatus?
    @Published var phrase = ""
    @Published var notice: String?
    @Published private(set) var now = Date()
    @Published private(set) var insights = Insights()
    @Published var pane: Pane? = Pane(rawValue: Int(ProcessInfo.processInfo.environment["BOUNDARY_TAB"] ?? "0") ?? 0) ?? .insights {
        didSet { boundary = nil }
    }
    /// a boundary's page is showing instead of `pane`
    @Published var boundary: UUID?

    let home = NSHomeDirectory()
    private var timer: Timer?
    private let blockedAlerts = BlockedAlertController()
    private let endOfDay = EndOfDayWarning()
    private let dock = DockSwitcher()

    init() {
        let c = Self.loadConfig()
        config = c
        savedConfig = c
        refresh()
        // for screenshots, BOUNDARY_PAGE=<boundary name>
        if let name = ProcessInfo.processInfo.environment["BOUNDARY_PAGE"] {
            boundary = c.boundaries.first { $0.name == name }?.id
        }
        if ProcessInfo.processInfo.environment["BOUNDARY_PREVIEW_WARNING"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                self.endOfDay.preview(model: self)
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    static func loadConfig() -> Config {
        Store.read(Config.self, from: Paths.pendingConfig)
            ?? Store.read(Config.self, from: Paths.activeConfig)
            ?? Config.makeDefault()
    }

    func refresh() {
        now = Date()
        status = Store.read(DaemonStatus.self, from: Paths.status)
        insights = Insights.compute(EventLog.readAll(), now: now, forgiveAccidents: config.forgiveAccidents)
        if daemonRunning { endOfDay.check(status: status, model: self) }
        dock.update(active: activeConfig.boundaries.filter { $0.isInHours(at: now) })
        // mcp server etc can change things too. don't clobber edits
        if !hasChanges {
            let onDisk = Self.loadConfig()
            if onDisk != savedConfig {
                savedConfig = onDisk
                config = onDisk
            }
        }
    }

    var daemonRunning: Bool {
        guard let s = status else { return false }
        return now.timeIntervalSince(s.updatedAt) < 15
    }

    var hasChanges: Bool { config != savedConfig }

    // the daemon's phrase, not an unsaved one
    var activePhrase: String {
        Store.read(Config.self, from: Paths.activeConfig)?.unlockPhrase ?? savedConfig.unlockPhrase
    }

    var activeConfig: Config {
        Store.read(Config.self, from: Paths.activeConfig) ?? savedConfig
    }

    func save() {
        do {
            try FileManager.default.createDirectory(at: Paths.sharedDir, withIntermediateDirectories: true)
            try Store.write(config, to: Paths.pendingConfig)
            savedConfig = config
            notice = nil
        } catch {
            notice = "Couldn't save: \(error.localizedDescription)"
        }
    }

    func revert() { config = savedConfig }

    func requestUnlock() {
        guard Phrase.matches(phrase, activePhrase) else {
            notice = "That phrase doesn't match."
            return
        }
        send(Request(kind: .unlock, phrase: phrase))
        phrase = ""
        notice = nil
    }

    func relock() { send(Request(kind: .relock)) }

    func extend(minutes: Int, phrase: String) { send(Request(kind: .extend, phrase: phrase, minutes: minutes)) }

    func startFocus(minutes: Int, items: [String]? = nil) { send(Request(kind: .startFocus, minutes: minutes, items: items)) }

    var focus: FocusSession? {
        guard let f = status?.focus, f.until > now else { return nil }
        return f
    }

    // MARK: Countdown

    enum CountdownPurpose { case unlock, endFocus }

    static let countdownSeconds = 10
    @Published private(set) var countdownEnds: Date?
    @Published private(set) var countdownPurpose: CountdownPurpose = .unlock
    private var countdownWork: DispatchWorkItem?

    func startCountdown(_ purpose: CountdownPurpose = .unlock) {
        guard Phrase.matches(phrase, purpose == .endFocus ? Config.endFocusPhrase : activePhrase) else {
            notice = "That phrase doesn't match."
            return
        }
        countdownPurpose = purpose
        countdownEnds = Date().addingTimeInterval(TimeInterval(Self.countdownSeconds))
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.countdownEnds != nil else { return }
            self.countdownEnds = nil
            switch purpose {
            case .unlock: self.requestUnlock()
            case .endFocus:
                self.send(Request(kind: .endFocus, phrase: self.phrase))
                self.phrase = ""
            }
        }
        countdownWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(Self.countdownSeconds), execute: work)
    }

    func cancelCountdown() {
        countdownWork?.cancel()
        countdownWork = nil
        countdownEnds = nil
        phrase = ""
        send(Request(kind: .countdownCancelled, purpose: countdownPurpose == .endFocus ? "focus" : "unlock"))
    }

    private func send(_ r: Request) {
        do {
            try FileManager.default.createDirectory(at: Paths.sharedDir, withIntermediateDirectories: true)
            try Store.write(r, to: Paths.request)
        } catch {
            notice = "Couldn't send request: \(error.localizedDescription)"
        }
    }

    var opensAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                notice = "Couldn't change login item: \(error.localizedDescription)"
            }
            objectWillChange.send()
        }
    }
}
