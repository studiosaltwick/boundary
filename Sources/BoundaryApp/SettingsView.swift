import AppKit
import BoundaryCore
import SwiftUI
import UniformTypeIdentifiers

enum Pane: Int, CaseIterable, Identifiable {
    case insights, profile, focusApps, focusWebsites, unlocking

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .insights: return "Insights"
        case .profile: return "You"
        case .focusApps: return "Distracting Apps"
        case .focusWebsites: return "Distracting Sites"
        case .unlocking: return "Unlocking"
        }
    }

    var symbol: String {
        switch self {
        case .insights: return "flame.fill"
        case .profile: return "person.fill"
        case .focusApps: return "app.badge.fill"
        case .focusWebsites: return "play.rectangle.fill"
        case .unlocking: return "key.fill"
        }
    }

    var color: Color {
        switch self {
        case .insights: return .orange
        case .profile: return .yellow
        case .focusApps: return .purple
        case .focusWebsites: return .pink
        case .unlocking: return .gray
        }
    }

    var blurb: String {
        switch self {
        case .insights: return "Your streaks, slips and wins. A slip is opening something blocked or unlocking out of hours."
        case .profile: return "What you'd rather be doing. When you hit a block, Boundary reminds you."
        case .focusApps: return "Apps that pull you away. Switched-on apps close during Focus sessions; use Block for to block one on its own."
        case .focusWebsites: return "Sites that pull you away. Switched-on sites are blocked during Focus sessions; use Block for to block one on its own."
        case .unlocking: return "How you get access when you really need it."
        }
    }
}

/// System Settings style icon
struct SettingsIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
    }
}

enum SidebarItem: Hashable {
    case pane(Pane)
    case boundary(UUID)
}

struct SettingsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        // not NavigationSplitView: in a menu bar app it ends up under the traffic lights
        HStack(spacing: 0) {
            List(selection: selection) {
                Section("Overview") { row(.insights); row(.profile) }
                Section("Boundaries") {
                    ForEach(model.config.boundaries) { b in
                        Label { Text(b.name).foregroundStyle(b.enabled ? .primary : .secondary) } icon: {
                            SettingsIcon(symbol: BoundaryPane.symbol(b.when), color: b.enabled ? .brown : .gray)
                        }
                        .tag(SidebarItem.boundary(b.id))
                    }
                    Button { addBoundary() } label: {
                        Label { Text("Add Boundary") } icon: { SettingsIcon(symbol: "plus", color: .gray) }
                    }
                    .buttonStyle(.plain)
                }
                Section("Focus") { row(.focusApps); row(.focusWebsites) }
                Section { row(.unlocking) }
            }
            .listStyle(.sidebar)
            .frame(width: 210)

            Divider()

            Group {
                if let id = model.boundary { BoundaryPane(id: id) } else { detail(model.pane ?? .insights) }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .safeAreaInset(edge: .bottom, spacing: 0) { SaveBar() }
        }
        .frame(minWidth: 760, minHeight: 540)
    }

    private func row(_ p: Pane) -> some View {
        Label { Text(p.title) } icon: { SettingsIcon(symbol: p.symbol, color: p.color) }
            .tag(SidebarItem.pane(p))
    }

    private var selection: Binding<SidebarItem?> {
        Binding(
            get: { model.boundary.map(SidebarItem.boundary) ?? model.pane.map(SidebarItem.pane) },
            set: {
                switch $0 {
                case .pane(let p): model.pane = p
                case .boundary(let id): model.boundary = id
                case nil: break
                }
            })
    }

    private func addBoundary() {
        let taken = Set(model.config.boundaries.map(\.name))
        let name = ["Work", "Home", "Holiday", "Weekend"].first { !taken.contains($0) } ?? "Boundary \(model.config.boundaries.count + 1)"
        let b = Boundary(name: name, enabled: false, when: name == "Home" ? .duringHours : name == "Holiday" ? .always : .outsideHours)
        model.config.boundaries.append(b)
        model.boundary = b.id
    }

    @ViewBuilder private func detail(_ p: Pane) -> some View {
        switch p {
        case .insights: InsightsPane()
        case .profile: ProfilePane()
        case .focusApps: AppsPane(pane: .focusApps, list: \.focusApps)
        case .focusWebsites: WebsitesPane(pane: .focusWebsites, list: \.focusWebsites)
        case .unlocking: UnlockingPane()
        }
    }
}

// MARK: - Shared pieces

struct PaneHeader: View {
    let pane: Pane

    var body: some View {
        VStack(spacing: 8) {
            SettingsIcon(symbol: pane.symbol, color: pane.color, size: 52)
            Text(pane.title).font(.title3.weight(.semibold))
            Text(pane.blurb)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }
}

/// hidden unless there's something to say
struct SaveBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let (symbol, color, text) = message {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 10) {
                    Image(systemName: symbol).foregroundStyle(color)
                    Text(text).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if model.hasChanges {
                        Button("Revert") { model.revert() }
                        Button("Save") { model.save() }
                            .keyboardShortcut("s")
                            .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
            }
            .background(.bar)
        }
    }

    private var message: (String, Color, String)? {
        if let n = model.notice { return ("exclamationmark.triangle.fill", .orange, n) }
        let when = model.status?.nextChange.map { $0.formatted(.dateTime.weekday(.abbreviated).hour().minute()) } ?? "it's off"
        if model.hasChanges {
            let looser = !model.config.isNoLooser(than: model.activeConfig, at: model.now)
            if model.status?.blocking == true && looser {
                return ("lock.fill", .orange, "Saving now? This loosens a boundary that's on, so it won't apply until \(when) or you unlock.")
            }
            return ("pencil.circle.fill", .accentColor, "You have unsaved changes.")
        }
        if model.status?.pendingWaiting == true {
            let list = model.savedConfig.changes(from: model.activeConfig)
            let what = list.isEmpty ? "A saved change" : list.prefix(3).joined(separator: ", ").prefix(1).uppercased() + list.prefix(3).joined(separator: ", ").dropFirst()
            return ("clock.fill", .orange, "\(what): waiting until \(when). Changes that loosen a boundary only apply while it's off or you're unlocked.")
        }
        if !model.daemonRunning {
            return ("exclamationmark.triangle.fill", .orange, "The enforcer isn't running, so nothing is blocked. Run: sudo boundary install")
        }
        return nil
    }
}

// "Block for" menu + the In Focus switch
struct FocusControls: View {
    @EnvironmentObject var model: AppModel
    let key: String

    var body: some View {
        HStack(spacing: 10) {
            Menu("Block for") {
                Button("30 minutes") { model.startFocus(minutes: 30, items: [key]) }
                Button("1 hour") { model.startFocus(minutes: 60, items: [key]) }
                Button("2 hours") { model.startFocus(minutes: 120, items: [key]) }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Block just this now, without starting a full Focus session")
            .disabled(!model.config.allFocusKeys.contains(key) || model.hasChanges)

            Toggle("In Focus", isOn: Binding(
                get: { !model.config.focusOff.contains(key) },
                set: { on in
                    if on { model.config.focusOff.removeAll { $0 == key } } else { model.config.focusOff.append(key) }
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .help("Include in Focus sessions by default")
        }
    }
}

struct EmptyRow: View {
    let text: String

    var body: some View {
        Text(text)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 6)
    }
}

struct RemoveButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "minus.circle.fill")
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, .red)
        }
        .buttonStyle(.borderless)
        .help("Remove")
    }
}

func timeBinding(_ b: Binding<TimeOfDay>) -> Binding<Date> {
    Binding(
        get: { Calendar.current.date(bySettingHour: b.wrappedValue.hour, minute: b.wrappedValue.minute, second: 0, of: Date()) ?? Date() },
        set: {
            let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
            b.wrappedValue = TimeOfDay(c.hour ?? 0, c.minute ?? 0)
        }
    )
}

func dayBinding(_ b: Binding<String>) -> Binding<Date> {
    Binding(
        get: { Schedule.date(fromKey: b.wrappedValue) ?? Date() },
        set: { b.wrappedValue = Schedule.dayKey($0) }
    )
}

struct TimeRange: View {
    @Binding var hours: WorkHours

    var body: some View {
        HStack(spacing: 6) {
            DatePicker("Start", selection: timeBinding($hours.start), displayedComponents: .hourAndMinute)
                .labelsHidden()
            Text("–").foregroundStyle(.secondary)
            DatePicker("End", selection: timeBinding($hours.end), displayedComponents: .hourAndMinute)
                .labelsHidden()
            if hours.end <= hours.start {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help("End must be after start")
            }
        }
    }
}

// MARK: - Panes

struct InsightsPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                PaneHeader(pane: .insights)
                Toggle(isOn: $model.config.forgiveAccidents) {
                    Text("Forgive one accident a day")
                    Text("Your first open of something blocked each day doesn't count as a slip.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .frame(maxWidth: .infinity, alignment: .leading)
                InsightsTab()
            }
            .padding(20)
        }
    }
}

struct ProfilePane: View {
    @EnvironmentObject var model: AppModel
    @State private var draft = ""

    var body: some View {
        Form {
            Section { PaneHeader(pane: .profile) }
            Section {
                TextField("Why", text: $model.config.why, prompt: Text("e.g. Be present for my family in the evenings"), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(2...4)
            } header: {
                Text("Why this matters to you")
            } footer: {
                Text("Shown when you hit a block, as a reminder in your own words.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                if model.config.intentions.isEmpty { EmptyRow(text: "Add a few things below") }
                ForEach(model.config.intentions, id: \.self) { item in
                    HStack {
                        Image(systemName: "sparkles").foregroundStyle(.yellow)
                        Text(item)
                        Spacer()
                        RemoveButton { model.config.intentions.removeAll { $0 == item } }
                    }
                }
                HStack {
                    TextField("Add", text: $draft, prompt: Text("Anything you like, e.g. Practise guitar"))
                        .labelsHidden()
                        .onSubmit(add)
                    Button("Add", action: add).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Instead, I'd rather…")
            }
            Section("Ideas") {
                FlowLayout(spacing: 8) {
                    ForEach(Config.intentionSuggestions.filter { !model.config.intentions.contains($0) }, id: \.self) { idea in
                        Button {
                            model.config.intentions.append(idea)
                        } label: {
                            Label(idea, systemImage: "plus")
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(.quaternary, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .formStyle(.grouped)
    }

    private func add() {
        let t = draft.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, !model.config.intentions.contains(t) else { return }
        model.config.intentions.append(t)
        draft = ""
    }
}

// wraps the idea chips
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, maxX: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            row = max(row, size.height)
        }
        return CGSize(width: maxX, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += row + spacing; row = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

struct AppsPane: View {
    @EnvironmentObject var model: AppModel
    var pane: Pane
    var list: WritableKeyPath<Config, [BlockedApp]>

    var body: some View {
        Form {
            Section { PaneHeader(pane: pane) }
            Section {
                if model.config[keyPath: list].isEmpty { EmptyRow(text: "No apps blocked") }
                ForEach(model.config[keyPath: list]) { app in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                            .resizable().frame(width: 32, height: 32)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name)
                            Text(app.path).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        FocusControls(key: app.path)
                        RemoveButton { model.config[keyPath: list].removeAll { $0.id == app.id } }
                    }
                }
            } footer: {
                HStack { Spacer(); Button("Add App…", action: pick) }
            }
        }
        .formStyle(.grouped)
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !model.config[keyPath: list].contains(where: { $0.path == url.path }) {
            model.config[keyPath: list].append(BlockedApp(name: url.deletingPathExtension().lastPathComponent, path: url.path))
        }
    }
}

struct WebsitesPane: View {
    @EnvironmentObject var model: AppModel
    var pane: Pane
    var list: WritableKeyPath<Config, [String]>
    @State private var draft = ""

    var body: some View {
        Form {
            Section { PaneHeader(pane: pane) }
            Section {
                if model.config[keyPath: list].isEmpty { EmptyRow(text: "No websites blocked") }
                ForEach(model.config[keyPath: list], id: \.self) { site in
                    HStack(spacing: 10) {
                        SettingsIcon(symbol: "globe", color: pane.color, size: 28)
                            .padding(2)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(site)
                            Text(verbatim: "Also blocks www.\(site)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        FocusControls(key: site)
                        RemoveButton { model.config[keyPath: list].removeAll { $0 == site } }
                    }
                }
            }
            Section {
                HStack {
                    TextField("Website", text: $draft, prompt: Text("example.com"))
                        .labelsHidden()
                        .onSubmit(add)
                    Button("Add", action: add).disabled(Hosts.normalize(draft) == nil)
                }
            } header: {
                Text("Add a website")
            } footer: {
                Text("Paste a link or type a domain. Other subdomains, like app.example.com, need their own entry.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func add() {
        guard let host = Hosts.normalize(draft), !model.config[keyPath: list].contains(host) else { return }
        model.config[keyPath: list].append(host)
        draft = ""
    }
}

struct UnlockingPane: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            Section { PaneHeader(pane: .unlocking) }
            Section {
                TextField("Phrase", text: $model.config.unlockPhrase, axis: .vertical)
                Picker("Unlock lasts", selection: $model.config.unlockDurationMinutes) {
                    Text("15 minutes").tag(15)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                    Text("2 hours").tag(120)
                    Text("4 hours").tag(240)
                    if ![15, 30, 60, 120, 240].contains(model.config.unlockDurationMinutes) {
                        Text("\(model.config.unlockDurationMinutes) minutes").tag(model.config.unlockDurationMinutes)
                    }
                }
            } header: {
                Text("Unlocking")
            } footer: {
                Text("To unlock out of hours, you type the phrase, then get a 10-second countdown you can cancel.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("App") {
                Toggle(isOn: $model.config.enabled) {
                    Text("Boundaries")
                    Text(model.config.enabled ? "On: each boundary blocks by its own switch and hours" : "Off: nothing is blocked")
                }
                Toggle("Open Boundary at login", isOn: Binding(get: { model.opensAtLogin }, set: { model.opensAtLogin = $0 }))
            }
        }
        .formStyle(.grouped)
    }
}


struct BoundaryPane: View {
    @EnvironmentObject var model: AppModel
    let id: UUID
    @State private var siteDraft = ""
    @State private var folderDraft = ""

    static func symbol(_ w: Boundary.When) -> String {
        switch w {
        case .outsideHours: return "moon.fill"
        case .duringHours: return "sun.max.fill"
        case .always: return "shield.fill"
        }
    }

    var body: some View {
        if let i = model.config.boundaries.firstIndex(where: { $0.id == id }) {
            form($model.config.boundaries[i])
        } else {
            EmptyRow(text: "This boundary was removed.")
        }
    }

    private func form(_ b: Binding<Boundary>) -> some View {
        ScrollViewReader { proxy in
        Form {
            Section {
                VStack(spacing: 8) {
                    SettingsIcon(symbol: Self.symbol(b.wrappedValue.when), color: .brown, size: 52)
                    TextField("Name", text: b.name)
                        .font(.title2.bold())
                        .multilineTextAlignment(.center)
                        .textFieldStyle(.plain)
                    Text("Its own hours and its own list of things to block.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            }
            Section {
                Toggle(isOn: b.enabled) {
                    Text("On")
                    Text(b.wrappedValue.enabled ? "Blocking " + b.wrappedValue.when.label.lowercased() : "Off: this boundary blocks nothing")
                }
                Picker("Blocks", selection: b.when) {
                    ForEach(Boundary.When.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            } footer: {
                Text("Unlocking lifts every boundary.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if b.wrappedValue.when != .always {
                Section("Hours") {
                    ForEach(0..<7, id: \.self) { i in
                        HStack {
                            Text(Config.weekdayNames[i])
                            Spacer()
                            if b.wrappedValue.week[i].isWorking {
                                TimeRange(hours: b.week[i])
                            } else {
                                Text("None").foregroundStyle(.secondary)
                            }
                            Toggle(Config.weekdayNames[i], isOn: b.week[i].isWorking)
                                .labelsHidden()
                                .toggleStyle(.switch)
                                .controlSize(.small)
                                .padding(.leading, 8)
                        }
                    }
                }
                Section {
                    if b.wrappedValue.overrides.isEmpty { EmptyRow(text: "No special days") }
                    ForEach(b.overrides) { $o in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                DatePicker("From", selection: dayBinding($o.from), displayedComponents: .date).labelsHidden()
                                Text("to").foregroundStyle(.secondary)
                                DatePicker("To", selection: dayBinding($o.to),
                                           in: (Schedule.date(fromKey: o.from) ?? .distantPast)..., displayedComponents: .date)
                                    .labelsHidden()
                                Spacer()
                                RemoveButton { b.wrappedValue.overrides.removeAll { $0.id == o.id } }
                            }
                            HStack {
                                Picker("Type", selection: $o.hours.isWorking) {
                                    Text("No hours").tag(false)
                                    Text("Hours").tag(true)
                                }
                                .labelsHidden()
                                .fixedSize()
                                if o.hours.isWorking { TimeRange(hours: $o.hours) }
                                TextField("Note", text: $o.note, prompt: Text("Note, e.g. Annual leave")).labelsHidden()
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("Special days")
                } footer: {
                    HStack {
                        Text("Holidays or unusual days. These replace the weekly hours.")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Add Day") {
                            let today = Schedule.dayKey(Date())
                            b.wrappedValue.overrides.append(DateOverride(from: today, to: today, hours: WorkHours(isWorking: false)))
                        }
                    }
                }
            }

            Section("Apps") {
                if b.wrappedValue.apps.isEmpty { EmptyRow(text: "No apps") }
                ForEach(b.wrappedValue.apps) { app in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 24, height: 24)
                        Text(app.name)
                        Spacer()
                        RemoveButton { b.wrappedValue.apps.removeAll { $0.id == app.id } }
                    }
                }
                HStack { Spacer(); Button("Add App…") { pickApps(b, into: \.apps) } }
            }

            Section("Websites") {
                if b.wrappedValue.websites.isEmpty { EmptyRow(text: "No websites") }
                ForEach(b.wrappedValue.websites, id: \.self) { site in
                    HStack {
                        Image(systemName: "globe").foregroundStyle(.secondary)
                        Text(site)
                        Spacer()
                        RemoveButton { b.wrappedValue.websites.removeAll { $0 == site } }
                    }
                }
                HStack {
                    TextField("Website", text: $siteDraft, prompt: Text("example.com")).labelsHidden()
                        .onSubmit { addSite(b) }
                    Button("Add") { addSite(b) }.disabled(Hosts.normalize(siteDraft) == nil)
                }
            }

            Section("Folders") {
                if b.wrappedValue.folders.isEmpty { EmptyRow(text: "No folders") }
                ForEach(b.wrappedValue.folders, id: \.self) { pattern in
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.secondary)
                        Text(pattern).font(.body.monospaced())
                        Spacer()
                        RemoveButton { b.wrappedValue.folders.removeAll { $0 == pattern } }
                    }
                }
                HStack {
                    TextField("Pattern", text: $folderDraft, prompt: Text("~/Projects/client-*")).labelsHidden()
                        .font(.body.monospaced())
                        .onSubmit { addFolder(b) }
                    Button("Add") { addFolder(b) }.disabled(folderDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Choose…") { pickFolders(b) }
                }
            }

            Section {
                if b.wrappedValue.dock.isEmpty { EmptyRow(text: "Leaves your Dock alone") }
                ForEach(b.wrappedValue.dock) { app in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 24, height: 24)
                        Text(app.name)
                        Spacer()
                        RemoveButton { b.wrappedValue.dock.removeAll { $0.id == app.id } }
                    }
                }
                .onMove { b.wrappedValue.dock.move(fromOffsets: $0, toOffset: $1) }
                HStack {
                    Spacer()
                    Button("Use Current Dock") { b.wrappedValue.dock = DockSwitcher.currentApps() }
                    Button("Add App…") { pickApps(b, into: \.dock) }
                }
            } header: {
                Text("Dock").id("dock")
            } footer: {
                Text(b.wrappedValue.when == .always ? "While this boundary is on, your Dock shows just these apps. Your own Dock comes back afterwards." : "During this boundary's hours, your Dock shows just these apps. Your own Dock comes back afterwards.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Spacer()
                    Button("Delete Boundary", role: .destructive) {
                        model.config.boundaries.removeAll { $0.id == id }
                        model.pane = .insights
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            // for screenshots, BOUNDARY_SCROLL=dock
            guard let target = ProcessInfo.processInfo.environment["BOUNDARY_SCROLL"] else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { proxy.scrollTo(target, anchor: .top) }
        }
        }
    }

    private func addSite(_ b: Binding<Boundary>) {
        guard let host = Hosts.normalize(siteDraft), !b.wrappedValue.websites.contains(host) else { return }
        b.wrappedValue.websites.append(host)
        siteDraft = ""
    }

    private func addFolder(_ b: Binding<Boundary>) {
        let p = folderDraft.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty, !b.wrappedValue.folders.contains(p) else { return }
        b.wrappedValue.folders.append(p)
        folderDraft = ""
    }

    private func pickApps(_ b: Binding<Boundary>, into list: WritableKeyPath<Boundary, [BlockedApp]>) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !b.wrappedValue[keyPath: list].contains(where: { $0.path == url.path }) {
            b.wrappedValue[keyPath: list].append(BlockedApp(name: url.deletingPathExtension().lastPathComponent, path: url.path))
        }
    }

    private func pickFolders(_ b: Binding<Boundary>) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: model.home)
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            let p = Folders.toTilde(url.path, home: model.home)
            if !b.wrappedValue.folders.contains(p) { b.wrappedValue.folders.append(p) }
        }
    }
}
