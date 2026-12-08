import AppKit
import BoundaryCore
import SwiftUI

@main
struct BoundaryApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        MenuBarExtra {
            MenuView()
                .environmentObject(model)
        } label: {
            MenuLabel(symbol: menuIcon)
        }
        .menuBarExtraStyle(.window)

        Window("Boundary", id: "settings") {
            SettingsView()
                .environmentObject(model)
        }
        .defaultSize(width: 820, height: 620)

        // for screenshots, BOUNDARY_PREVIEW_MENU=1
        Window("Menu Preview", id: "menu-preview") {
            MenuView().environmentObject(model)
        }
        .windowResizability(.contentSize)
    }

    private var menuIcon: String {
        guard model.daemonRunning, let s = model.status else { return "exclamationmark.shield" }
        if s.anyBlocking { return "lock.shield.fill" }
        if let f = s.focus, f.until > model.now { return "scope" }
        if s.unlock?.isActive(at: model.now) == true { return "lock.open.trianglebadge.exclamationmark" }
        return "shield"
    }
}

let timeFormat: Date.FormatStyle = .dateTime.hour().minute()
let dayTimeFormat: Date.FormatStyle = .dateTime.weekday(.abbreviated).hour().minute()

struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var unlocking = false
    @State private var choosingFocus = false
    @State private var customisingFocus = false
    @State private var focusPick = Set<String>()
    @State private var endingFocus = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 10)
            MenuDivider()

            actions
            MenuDivider()
            focusActions

            if let n = model.notice ?? model.status?.message {
                Text(n)
                    .font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 10).padding(.vertical, 5)
            }

            MenuDivider()
            if model.daemonRunning, model.insights.trackedDays > 0 {
                let r = model.insights
                MenuInfo(text: "\(r.currentStreak)-day streak · \(r.slipsThisWeek) slip\(r.slipsThisWeek == 1 ? "" : "s") this week")
            }
            MenuRow(title: "Insights") { open(.insights) }
            MenuRow(title: "Settings…", shortcut: "⌘,") { openBoundary() }
                .keyboardShortcut(",")
            MenuDivider()
            MenuRow(title: "Quit Boundary", shortcut: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        }
        .padding(5)
        .frame(width: 290)
        .onChange(of: model.status?.anyBlocking) { _, _ in unlocking = false }
        .onChange(of: model.focus == nil) { _, _ in endingFocus = false; choosingFocus = false; customisingFocus = false }
    }

    private func openBoundary() {
        open(.insights)
        model.boundary = model.config.boundaries.first?.id
    }

    private func open(_ pane: Pane) {
        model.pane = pane
        NSApp.activate(ignoringOtherApps: true)
        openWindow(id: "settings")
    }

    private var header: some View {
        let (symbol, tint, title, subtitle) = headerContent
        return HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.headline)
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
        }
    }

    private var headerContent: (String, Color, String, String?) {
        guard model.daemonRunning, let s = model.status else {
            return ("exclamationmark.shield.fill", .orange, "Not running", "Nothing is blocked. Run: sudo boundary install")
        }
        if let u = s.unlock, u.isActive(at: model.now) {
            return ("lock.open.fill", .orange, "Unlocked", "Blocking resumes at \(u.until.formatted(timeFormat))")
        }
        let on = s.activeBoundaries ?? []
        if s.blocking {
            let title = on == ["Work"] ? "Outside working hours" : on.formatted(.list(type: .and)) + " on"
            return ("lock.shield.fill", brandGreen, title,
                    s.nextChange.map { "Blocked until \($0.formatted(dayTimeFormat))" })
        }
        if let f = model.focus {
            let left = Int(max(1, f.until.timeIntervalSince(model.now) / 60).rounded(.up))
            let keys = f.items ?? []
            let what = (1...2).contains(keys.count) ? "Blocking " + keys.map { model.activeConfig.focusName($0) }.joined(separator: " & ") + " · " : ""
            return ("scope", .purple, "Focusing", "\(what)until \(f.until.formatted(timeFormat)) · \(left) min left")
        }
        if !s.enabled { return ("shield.slash", .secondary, "Boundary is off", "Nothing is blocked") }
        let next = model.activeConfig.nextBlockStart(after: model.now)
        return ("briefcase.fill", .blue, "Nothing blocked",
                next.map { "\($0.0.name) starts \($0.1.formatted(dayTimeFormat))" })
    }

    @ViewBuilder private var actions: some View {
        if let s = model.status, model.daemonRunning {
            let c = model.activeConfig
            if let u = s.unlock, u.isActive(at: model.now) {
                MenuInfo(text: "Ends in \(Int(max(1, u.until.timeIntervalSince(model.now) / 60).rounded(.up))) min")
                MenuRow(title: "Lock Now") { model.relock() }
            } else if s.anyBlocking {
                if let ends = model.countdownEnds, model.countdownPurpose == .unlock {
                    countdown(ends: ends, subtitle: "Unlocking for \(durationText(c.unlockDurationMinutes))")
                } else if unlocking {
                    phraseForm(c, prompt: "Type this to unlock:", confirm: "Unlock", purpose: .unlock) { unlocking = false }
                } else {
                    MenuRow(title: "Unlock for \(durationText(c.unlockDurationMinutes))…") { unlocking = true }
                }
            } else {
                MenuInfo(text: "Nothing is blocked right now")
            }
        }
    }

    @ViewBuilder private var focusActions: some View {
        if model.daemonRunning {
            let c = model.activeConfig
            if let f = model.focus {
                if let ends = model.countdownEnds, model.countdownPurpose == .endFocus {
                    countdown(ends: ends, subtitle: "Ending focus early")
                } else if endingFocus {
                    phraseForm(c, prompt: "Type this to stop focusing:", confirm: "End Focus", purpose: .endFocus) { endingFocus = false }
                } else {
                    MenuRow(title: "Add 25 Minutes") {
                        model.startFocus(minutes: Int(f.until.timeIntervalSince(model.now) / 60) + 25, items: f.items)
                    }
                    MenuRow(title: "End Focus Early…") { endingFocus = true }
                }
            } else if choosingFocus {
                let items: [String]? = customisingFocus ? c.allFocusKeys.filter { focusPick.contains($0) } : nil
                if customisingFocus {
                    MenuInfo(text: "Block these:")
                    ForEach(c.allFocusKeys, id: \.self) { key in
                        MenuCheckRow(title: c.focusName(key), on: focusPick.contains(key)) {
                            if focusPick.contains(key) { focusPick.remove(key) } else { focusPick.insert(key) }
                        }
                    }
                    MenuDivider()
                    MenuInfo(text: "For…")
                } else {
                    MenuInfo(text: "Block \(c.defaultFocusKeys.count) distraction\(c.defaultFocusKeys.count == 1 ? "" : "s") for…")
                }
                Group {
                    MenuRow(title: "25 minutes") { model.startFocus(minutes: 25, items: items); choosingFocus = false }
                    MenuRow(title: "1 hour") { model.startFocus(minutes: 60, items: items); choosingFocus = false }
                    MenuRow(title: "2 hours") { model.startFocus(minutes: 120, items: items); choosingFocus = false }
                }
                .disabled(items?.isEmpty == true)
                if !customisingFocus {
                    MenuRow(title: "Choose What to Block…") {
                        focusPick = Set(c.defaultFocusKeys)
                        customisingFocus = true
                    }
                }
            } else {
                MenuRow(title: "Start Focus…") { choosingFocus = true; customisingFocus = false }
            }
        }
    }

    private func phraseForm(_ c: Config, prompt: String, confirm: String, purpose: AppModel.CountdownPurpose,
                            cancel: @escaping () -> Void) -> some View {
        let target = purpose == .endFocus ? Config.endFocusPhrase : c.unlockPhrase
        let ready = Phrase.matches(model.phrase, target)
        return VStack(alignment: .leading, spacing: 8) {
            Text(prompt).font(.callout).foregroundStyle(.secondary)
            Text(target)
                .font(.callout.italic())
                .textSelection(.disabled)
                .fixedSize(horizontal: false, vertical: true)
            TextField("Type it here", text: $model.phrase)
                .textFieldStyle(.roundedBorder)
                .onSubmit { if ready { model.startCountdown(purpose) } }
            HStack {
                Button("Cancel") { cancel(); model.phrase = "" }
                Spacer()
                Button(confirm) { model.startCountdown(purpose) }
                    .buttonStyle(.borderedProminent)
                    .disabled(!ready)
            }
            .controlSize(.small)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
    }

    private func countdown(ends: Date, subtitle: String) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
            let left = max(1, Int(ends.timeIntervalSince(ctx.date).rounded(.up)))
            HStack(spacing: 12) {
                Text("\(left)")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.default, value: left)
                    .frame(width: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Are you sure?").font(.headline)
                    Text(subtitle).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Stop") { model.cancelCountdown(); unlocking = false; endingFocus = false }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
    }

    private func durationText(_ m: Int) -> String {
        m % 60 == 0 ? "\(m / 60) hour\(m == 60 ? "" : "s")" : "\(m) minutes"
    }
}

struct MenuRow: View {
    let title: String
    var shortcut: String?
    let action: () -> Void
    @State private var hover = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                if let shortcut { Text(shortcut).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .contentShape(Rectangle())
            .background(hover && enabled ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .foregroundStyle(enabled ? .primary : .tertiary)
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct MenuCheckRow: View {
    let title: String
    let on: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.caption.weight(.semibold)).opacity(on ? 1 : 0).frame(width: 12)
                Text(title).lineLimit(1)
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 4)
            .contentShape(Rectangle())
            .background(hover ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

struct MenuInfo: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10).padding(.vertical, 5)
    }
}

struct MenuDivider: View {
    var body: some View {
        Divider().padding(.horizontal, 10).padding(.vertical, 5)
    }
}

// BOUNDARY_OPEN_SETTINGS=1 opens settings on launch, also for screenshots
struct MenuLabel: View {
    let symbol: String
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(systemName: symbol)
            .onAppear {
                if ProcessInfo.processInfo.environment["BOUNDARY_PREVIEW_MENU"] != nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        NSApp.activate(ignoringOtherApps: true)
                        openWindow(id: "menu-preview")
                    }
                }
                guard ProcessInfo.processInfo.environment["BOUNDARY_OPEN_SETTINGS"] != nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: "settings")
                }
            }
    }
}
