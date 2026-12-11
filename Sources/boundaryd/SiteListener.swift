import Darwin
import Foundation
import Network
import Security

/// sits on loopback :80/:443, the Host header says which site was tried.
/// with the local CA trusted, https is served for real so a preconnect
/// (handshake, no request) or prefetch doesn't count as a visit.
/// without it, https falls back to SNI and every connection counts
final class SiteListener {
    /// host, and a lookup of the app that tried (run it before the connection closes)
    private let onAttempt: (String, () -> String?) -> Void
    private let queue = DispatchQueue(label: "boundary.sites", attributes: .concurrent)
    private let control = DispatchQueue(label: "boundary.tls")
    private let httpPort: UInt16, tlsPort: UInt16
    private var tlsListeners: [NWListener] = []
    private var tlsHosts: [String]?
    private(set) var servingTLS = false

    init(httpPort: UInt16 = 80, tlsPort: UInt16 = 443, onAttempt: @escaping (String, () -> String?) -> Void) {
        self.httpPort = httpPort
        self.tlsPort = tlsPort
        self.onAttempt = onAttempt
    }

    /// returns what wouldn't bind (local web server, usually)
    @discardableResult
    func start(hosts: [String] = []) -> [String] {
        var failed: [String] = []
        if let identity = LocalCA.identity(for: hosts) {
            servingTLS = true
            tlsHosts = hosts
            control.sync { failed += serveTLS(identity) }
        }
        let ports = servingTLS ? [httpPort] : [httpPort, tlsPort]
        for family in [AF_INET, AF_INET6] {
            for port in ports {
                guard let fd = bindLoopback(family: family, port: port) else {
                    failed.append("\(family == AF_INET ? "127.0.0.1" : "[::1]"):\(port)")
                    continue
                }
                Thread.detachNewThread { [weak self] in self?.acceptLoop(fd, tls: port == self?.tlsPort) }
            }
        }
        return failed
    }

    /// blocked sites changed: re-sign so the cert covers them
    func update(hosts: [String]) {
        guard servingTLS else { return }
        control.async { [self] in
            guard hosts != tlsHosts, let identity = LocalCA.identity(for: hosts) else { return }
            tlsHosts = hosts
            let failed = serveTLS(identity)
            if !failed.isEmpty { FileHandle.standardError.write(Data("TLS listener failed on \(failed)\n".utf8)) }
        }
    }

    // MARK: - https, served

    /// on `control`. no per-SNI cert picking in Network.framework, so a new identity means new listeners
    private func serveTLS(_ identity: SecIdentity) -> [String] {
        let old = tlsListeners
        let gone = DispatchGroup()
        for l in old {
            gone.enter()
            l.stateUpdateHandler = { if case .cancelled = $0 { gone.leave() } }
            l.cancel()
        }
        _ = gone.wait(timeout: .now() + 2)
        tlsListeners = []

        var failed: [String] = []
        for host in ["127.0.0.1", "::1"] {
            let tls = NWProtocolTLS.Options()
            guard let sid = sec_identity_create(identity) else { return ["\(host):\(tlsPort)"] }
            sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sid)
            sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")
            let params = NWParameters(tls: tls)
            params.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: tlsPort)!)
            params.allowLocalEndpointReuse = true
            let ready = DispatchSemaphore(value: 0)
            var ok = false
            guard let l = try? NWListener(using: params) else { failed.append("\(host):\(tlsPort)"); continue }
            l.stateUpdateHandler = { state in
                switch state {
                case .ready: ok = true; ready.signal()
                case .failed, .cancelled: ready.signal()
                default: break
                }
            }
            l.newConnectionHandler = { [weak self] c in self?.handleTLS(c) }
            l.start(queue: queue)
            _ = ready.wait(timeout: .now() + 2)
            if ok { tlsListeners.append(l) } else { l.cancel(); failed.append("\(host):\(tlsPort)") }
        }
        return failed
    }

    private func handleTLS(_ c: NWConnection) {
        c.start(queue: queue)
        // preconnects sit idle until the browser drops them
        queue.asyncAfter(deadline: .now() + 30) { c.cancel() }
        c.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [weak self] data, _, _, _ in
            guard let self, let data, !data.isEmpty else { c.cancel(); return }
            let port: UInt16? = if case .hostPort(_, let p) = c.endpoint { p.rawValue } else { nil }
            let response = self.respond(to: Array(data), clientPort: port, serverPort: self.tlsPort)
            c.send(content: Data(response.utf8), completion: .contentProcessed { _ in c.cancel() })
        }
    }

    /// counts the attempt only if the user did it, returns the block page
    private func respond(to data: [UInt8], clientPort: UInt16?, serverPort: UInt16) -> String {
        let req = Self.parseRequest(data)
        if let host = req.host, req.byUser { onAttempt(host, Self.source(clientPort, serverPort)) }
        let page = Self.blockPage(host: req.host ?? "This site")
        return "HTTP/1.1 403 Forbidden\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n" + page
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

        let port = Self.peerPort(fd)
        if tls {
            if let host = Self.sniHost(data) { onAttempt(host, Self.source(port, tlsPort)) }
            return
        }
        let response = respond(to: data, clientPort: port, serverPort: httpPort)
        _ = response.withCString { send(fd, $0, strlen($0), 0) }
    }

    private static func source(_ clientPort: UInt16?, _ serverPort: UInt16) -> () -> String? {
        { clientPort.flatMap { PeerProcess.name(clientPort: $0, serverPort: serverPort) } }
    }

    private static func peerPort(_ fd: Int32) -> UInt16? {
        var ss = sockaddr_storage()
        var len = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let ok = withUnsafeMutablePointer(to: &ss) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(fd, $0, &len) } }
        guard ok == 0 else { return nil }
        let family = Int32(ss.ss_family)
        return withUnsafePointer(to: &ss) { p -> UInt16? in
            switch family {
            case AF_INET: return p.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin_port) }
            case AF_INET6: return p.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin6_port) }
            default: return nil
            }
        }
    }

    /// Host, and whether the user asked for it. prefetches don't count, and an open
    /// tab polling or reloading itself has no Sec-Fetch-User, only a click or typed URL does
    static func parseRequest(_ d: [UInt8]) -> (host: String?, byUser: Bool) {
        guard let text = String(bytes: d, encoding: .utf8) else { return (nil, false) }
        var host: String?, prefetch = false, mode: String?, user = false
        for line in text.split(separator: "\r\n") {
            let l = line.lowercased()
            let v = l.split(separator: ":", maxSplits: 1).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if l.hasPrefix("host:") {
                host = String(v.split(separator: ":").first ?? Substring(v))
            } else if l.hasPrefix("sec-purpose:") || l.hasPrefix("purpose:") || l.hasPrefix("x-moz:") {
                if l.contains("prefetch") || l.contains("prerender") { prefetch = true }
            } else if l.hasPrefix("sec-fetch-mode:") {
                mode = v
            } else if l.hasPrefix("sec-fetch-user:") {
                user = v == "?1"
            }
        }
        // no Sec-Fetch at all: an old browser or another app, count it as before
        let byUser = !prefetch && (mode == nil || (mode == "navigate" && user))
        return (host, byUser)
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
