import AppKit
import BoundaryCore
import Foundation

/// swaps the Dock's apps for the first boundary in its hours that has a Dock,
/// and puts your own Dock back when none does
@MainActor
final class DockSwitcher {
    private struct State: Codable {
        /// your Dock from before we changed it, as a plist
        var normal: Data?
        /// paths of the Dock we last put up
        var applied: [String]?
    }

    private static let domain = "com.apple.dock" as CFString
    private static let key = "persistent-apps" as CFString
    private let stateURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Boundary/dock.json")
    private lazy var state = Store.read(State.self, from: stateURL) ?? State()

    /// `active`: boundaries in their hours now, in settings order
    func update(active: [Boundary]) {
        // a sandbox (demo, screenshots) mustn't touch the real Dock
        guard ProcessInfo.processInfo.environment["BOUNDARY_ROOT"] == nil else { return }
        let want = active.first { !$0.dock.isEmpty }?.dock.map { Self.clean($0.path) }
        if let want {
            guard want != state.applied else { return }
            if state.applied == nil {
                state.normal = try? PropertyListSerialization.data(fromPropertyList: Self.current(), format: .binary, options: 0)
            }
            write(want.map { tile(for: $0) })
            state.applied = want
            save()
        } else if state.applied != nil {
            let normal = state.normal.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [[String: Any]] }
            if let normal { write(normal) }
            state = State()
            save()
        }
    }

    /// the apps in the Dock now
    static func currentApps() -> [BlockedApp] {
        current().compactMap(path).map { BlockedApp(name: (($0 as NSString).lastPathComponent as NSString).deletingPathExtension, path: $0) }
    }

    private static func current() -> [[String: Any]] {
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key, domain) as? [[String: Any]] ?? []
    }

    private static func path(_ tile: [String: Any]) -> String? {
        guard let data = tile["tile-data"] as? [String: Any],
              let file = data["file-data"] as? [String: Any],
              let s = file["_CFURLString"] as? String
        else { return nil }
        return clean(URL(string: s)?.path ?? s)
    }

    private static func clean(_ p: String) -> String { (p as NSString).standardizingPath }

    /// keep the Dock's own entry where there is one, it carries more than we'd write
    private func tile(for p: String) -> [String: Any] {
        let saved = state.normal.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [[String: Any]] } ?? []
        if let t = (Self.current() + saved).first(where: { Self.path($0) == p }) { return t }
        let url = URL(fileURLWithPath: p, isDirectory: true)
        return [
            "tile-type": "file-tile",
            "tile-data": [
                "file-label": url.deletingPathExtension().lastPathComponent,
                "file-data": ["_CFURLString": url.absoluteString, "_CFURLStringType": 15],
            ],
        ]
    }

    private func write(_ tiles: [[String: Any]]) {
        CFPreferencesSetAppValue(Self.key, tiles as CFArray, Self.domain)
        CFPreferencesAppSynchronize(Self.domain)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["Dock"]
        try? p.run()
    }

    private func save() {
        try? FileManager.default.createDirectory(at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Store.write(state, to: stateURL)
    }
}
