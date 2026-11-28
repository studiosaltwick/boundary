import Foundation

public enum Hosts {
    public static let begin = "# BEGIN BOUNDARY (managed by boundaryd - do not edit)"
    public static let end = "# END BOUNDARY"

    /// "https://www.Outlook.com/mail" -> "outlook.com"
    public static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if let slash = s.firstIndex(where: { $0 == "/" || $0 == ":" || $0 == "?" }) { s = String(s[..<slash]) }
        while s.hasPrefix("*.") { s.removeFirst(2) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard s.contains("."), !s.hasPrefix("."), !s.hasSuffix("."),
              s.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        return s
    }

    public static func expand(_ sites: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for site in sites {
            guard let d = normalize(site) else { continue }
            for h in [d, "www." + d] where seen.insert(h).inserted { out.append(h) }
        }
        return out
    }

    public static func strip(_ text: String) -> String {
        guard text.contains(begin) else { return text }
        var out: [Substring] = []
        var inside = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            if line == begin { inside = true; continue }
            if inside { if line == end { inside = false }; continue }
            out.append(line)
        }
        var s = out.joined(separator: "\n")
        while s.hasSuffix("\n") { s.removeLast() }
        return s + "\n"
    }

    public static func render(_ original: String, sites: [String]) -> String {
        let base = strip(original)
        let hosts = expand(sites)
        guard !hosts.isEmpty else { return base }
        var s = base
        while s.hasSuffix("\n") { s.removeLast() }
        var lines = ["", begin]
        // loopback, so boundaryd sees the hit
        for h in hosts { lines.append("127.0.0.1 \(h)"); lines.append("::1 \(h)") }
        lines.append(end)
        return s + "\n" + lines.joined(separator: "\n") + "\n"
    }
}

public enum Folders {
    public static func expand(_ pattern: String, home: String) -> String {
        let p = pattern.trimmingCharacters(in: .whitespaces)
        if p == "~" { return home }
        if p.hasPrefix("~/") { return home + p.dropFirst(1) }
        return p
    }

    /// real dirs inside home only, never ~/Library
    public static func isSafe(_ path: String, home: String) -> Bool {
        let p = (path as NSString).standardizingPath
        let h = (home as NSString).standardizingPath
        guard p.hasPrefix(h + "/"), p != h else { return false }
        if p == h + "/Library" || p.hasPrefix(h + "/Library/") { return false }
        return true
    }

    public static func matches(_ pattern: String, home: String) -> [String] {
        let expanded = expand(pattern, home: home)
        guard !expanded.isEmpty else { return [] }
        var g = glob_t()
        defer { globfree(&g) }
        guard glob(expanded, 0, nil, &g) == 0 else { return [] }
        var out: [String] = []
        for i in 0..<Int(g.gl_pathc) {
            guard let c = g.gl_pathv[i] else { continue }
            let path = (String(cString: c) as NSString).standardizingPath
            var st = stat()
            guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR, isSafe(path, home: home) else { continue }
            out.append(path)
        }
        return out
    }

    public static func toTilde(_ path: String, home: String) -> String {
        path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}
