import BoundaryCore
import Foundation
import Security

/// install makes a CA and has macOS trust it (ssl only), this signs the
/// cert the https block page is served with so we can read the request
enum LocalCA {
    static let name = "Boundary Local Blocker"
    static var dir: URL { Paths.systemDir.appendingPathComponent("tls") }
    private static func file(_ n: String) -> String { dir.appendingPathComponent(n).path }

    static var installed: Bool {
        FileManager.default.isReadableFile(atPath: file("ca.key")) && FileManager.default.fileExists(atPath: file("ca.pem"))
    }

    /// identity for these hosts, nil if there's no CA, minting failed or macOS doesn't trust it
    static func identity(for hosts: [String]) -> SecIdentity? {
        guard installed, #available(macOS 15, *) else { return nil }
        // SAN can't be empty, and the listener needs something to serve
        let sans = hosts.isEmpty ? ["boundary.invalid"] : hosts
        guard mintIfNeeded(sans), let identity = load(), trusted(identity, host: sans[0]) else { return nil }
        return identity
    }

    private static func mintIfNeeded(_ hosts: [String]) -> Bool {
        let fm = FileManager.default
        let key = file("leaf.key"), cert = file("leaf.pem"), stamp = file("leaf.hosts")
        let want = hosts.joined(separator: "\n")
        let age = (try? fm.attributesOfItem(atPath: cert)[.modificationDate] as? Date).map { Date().timeIntervalSince($0) } ?? .infinity
        if (try? String(contentsOfFile: stamp, encoding: .utf8)) == want, age < 300 * 86400 { return true }

        if !fm.fileExists(atPath: key) {
            guard openssl(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", key]) else { return false }
            chmod(key, 0o600)
        }
        let ext = file("leaf.ext"), csr = file("leaf.csr")
        let san = hosts.map { "DNS:" + $0 }.joined(separator: ",")
        try? """
        basicConstraints=critical,CA:FALSE
        keyUsage=critical,digitalSignature
        extendedKeyUsage=serverAuth
        subjectAltName=\(san)
        """.write(toFile: ext, atomically: true, encoding: .utf8)
        defer { try? fm.removeItem(atPath: ext); try? fm.removeItem(atPath: csr) }
        guard openssl(["req", "-new", "-key", key, "-subj", "/CN=\(hosts[0])/O=Boundary", "-out", csr]),
              openssl(["x509", "-req", "-in", csr, "-CA", file("ca.pem"), "-CAkey", file("ca.key"),
                       "-set_serial", String(UInt64.random(in: 1...UInt64(Int64.max))),
                       "-days", "397", "-sha256", "-extfile", ext, "-out", cert]),
              openssl(["pkcs12", "-export", "-inkey", key, "-in", cert, "-passout", "pass:boundary", "-out", file("leaf.p12")])
        else { return false }
        try? want.write(toFile: stamp, atomically: true, encoding: .utf8)
        return true
    }

    @available(macOS 15, *)
    private static func load() -> SecIdentity? {
        guard let data = FileManager.default.contents(atPath: file("leaf.p12")) else { return nil }
        var items: CFArray?
        let opts: [String: Any] = [kSecImportExportPassphrase as String: "boundary", kSecImportToMemoryOnly as String: true]
        guard SecPKCS12Import(data as CFData, opts as CFDictionary, &items) == errSecSuccess,
              let first = (items as? [[String: Any]])?.first,
              let id = first[kSecImportItemIdentity as String] else { return nil }
        return (id as! SecIdentity)
    }

    /// user may have said no to the trust prompt; then the browser never sends the request
    private static func trusted(_ identity: SecIdentity, host: String) -> Bool {
        var cert: SecCertificate?
        guard SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert else { return false }
        var trust: SecTrust?
        guard SecTrustCreateWithCertificates(cert, SecPolicyCreateSSL(true, host as CFString), &trust) == errSecSuccess,
              let trust else { return false }
        return SecTrustEvaluateWithError(trust, nil)
    }

    @discardableResult
    private static func openssl(_ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}
