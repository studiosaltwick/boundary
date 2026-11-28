import Darwin
import Foundation

/// sits on loopback :80/:443, Host header or SNI says which site was tried
/// no cert, so https just gets closed
final class SiteListener {
    private let onAttempt: (String) -> Void
    private let queue = DispatchQueue(label: "boundary.sites", attributes: .concurrent)

    init(onAttempt: @escaping (String) -> Void) {
        self.onAttempt = onAttempt
    }

    /// returns what wouldn't bind (local web server, usually)
    @discardableResult
    func start() -> [String] {
        var failed: [String] = []
        for (family, port) in [(AF_INET, 80), (AF_INET, 443), (AF_INET6, 80), (AF_INET6, 443)] {
            guard let fd = bindLoopback(family: family, port: UInt16(port)) else {
                failed.append("\(family == AF_INET ? "127.0.0.1" : "[::1]"):\(port)")
                continue
            }
            Thread.detachNewThread { [weak self] in self?.acceptLoop(fd, tls: port == 443) }
        }
        return failed
    }

    private func bindLoopback(family: Int32, port: UInt16) -> Int32? {
        let fd = socket(family, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var ok: Int32
        if family == AF_INET {
            var a = sockaddr_in()
            a.sin_family = sa_family_t(AF_INET)
            a.sin_port = port.bigEndian
            a.sin_addr.s_addr = inet_addr("127.0.0.1")
            ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        } else {
            setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &yes, socklen_t(MemoryLayout<Int32>.size))
            var a = sockaddr_in6()
            a.sin6_family = sa_family_t(AF_INET6)
            a.sin6_port = port.bigEndian
            a.sin6_addr = in6addr_loopback
            ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size)) } }
        }
        guard ok == 0, listen(fd, 32) == 0 else { close(fd); return nil }
        return fd
    }

    private func acceptLoop(_ fd: Int32, tls: Bool) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { if errno == EINTR { continue }; return }
            queue.async { [weak self] in self?.handle(client, tls: tls) }
        }
    }

    private func handle(_ fd: Int32, tls: Bool) {
        defer { close(fd) }
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var buf = [UInt8](repeating: 0, count: 8192)
        let n = recv(fd, &buf, buf.count, 0)
        guard n > 0 else { return }
        let data = Array(buf[0..<n])

        if tls {
            if let host = Self.sniHost(data) { onAttempt(host) }
            return
        }
        let host = Self.httpHost(data)
        if let host { onAttempt(host) }
        let page = Self.blockPage(host: host ?? "This site")
        let response = "HTTP/1.1 403 Forbidden\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n" + page
        _ = response.withCString { send(fd, $0, strlen($0), 0) }
    }

    static func httpHost(_ d: [UInt8]) -> String? {
        guard let text = String(bytes: d, encoding: .utf8) else { return nil }
        for line in text.split(separator: "\r\n") where line.lowercased().hasPrefix("host:") {
            let v = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            return String(v.split(separator: ":").first ?? Substring(v)).lowercased()
        }
        return nil
    }

    /// SNI out of a ClientHello
    static func sniHost(_ d: [UInt8]) -> String? {
        func u16(_ i: Int) -> Int? { i + 1 < d.count ? Int(d[i]) << 8 | Int(d[i + 1]) : nil }
        guard d.count > 43, d[0] == 0x16, d[5] == 0x01 else { return nil }
        var i = 5 + 4 + 2 + 32                   // headers, version, random
        guard i < d.count else { return nil }
        i += 1 + Int(d[i])                       // session id
        guard let cs = u16(i) else { return nil }
        i += 2 + cs
        guard i < d.count else { return nil }
        i += 1 + Int(d[i])                       // compression
        guard let extLen = u16(i) else { return nil }
        i += 2
        let end = min(d.count, i + extLen)
        while i + 4 <= end {
            guard let type = u16(i), let len = u16(i + 2) else { return nil }
            let body = i + 4
            if type == 0, let nameLen = u16(body + 3), body + 5 + nameLen <= d.count, d[body + 2] == 0 {
                return String(bytes: d[(body + 5)..<(body + 5 + nameLen)], encoding: .utf8)?.lowercased()
            }
            i = body + len
        }
        return nil
    }

    static func blockPage(host: String) -> String {
        let safe = host.replacingOccurrences(of: "<", with: "").replacingOccurrences(of: ">", with: "")
        return """
        <!doctype html><html><head><meta charset="utf-8"><title>Blocked by Boundary</title>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        body{margin:0;height:100vh;display:grid;place-items:center;font:16px -apple-system,system-ui,sans-serif;
        background:#13262b;color:#e9f1ef}
        main{text-align:center;max-width:28rem;padding:2rem}
        h1{font-size:1.5rem;margin:.5rem 0}
        p{color:#a9bfbb;line-height:1.5}
        .lock{font-size:3rem}
        </style></head><body><main>
        <div class="lock">🔒</div>
        <h1>\(safe) is blocked</h1>
        <p>Boundary is blocking this right now. If you really need it, use the Boundary icon in the menu bar.</p>
        </main></body></html>
        """
    }
}
