import Darwin
import Foundation

/// which app is on the other end of a loopback tcp connection.
/// the daemon runs as root so it can read every process's sockets.
/// call while the connection is still open: once the client closes, it's gone
enum PeerProcess {
    /// `clientPort` is the peer's port as the server sees it, `serverPort` ours (80/443)
    static func name(clientPort: UInt16, serverPort: UInt16) -> String? {
        pid(clientPort: clientPort, serverPort: serverPort).flatMap(displayName)
    }

    static func pid(clientPort: UInt16, serverPort: UInt16) -> pid_t? {
        let me = getpid()
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return nil }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard n > 0 else { return nil }
        for pid in pids.prefix(Int(n)) where pid > 0 && pid != me {
            if owns(pid, clientPort: clientPort, serverPort: serverPort) { return pid }
        }
        return nil
    }

    private static func owns(_ pid: pid_t, clientPort: UInt16, serverPort: UInt16) -> Bool {
        let size = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard size > 0 else { return false }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(size) / stride + 16)
        let got = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, Int32(fds.count * stride))
        guard got > 0 else { return false }
        for fd in fds.prefix(Int(got) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var info = socket_fdinfo()
            let r = proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &info, Int32(MemoryLayout<socket_fdinfo>.size))
            guard r == Int32(MemoryLayout<socket_fdinfo>.size), info.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let ini = info.psi.soi_proto.pri_tcp.tcpsi_ini
            // ports are stored in network byte order in the low 16 bits
            let lport = UInt16(bigEndian: UInt16(truncatingIfNeeded: ini.insi_lport))
            let fport = UInt16(bigEndian: UInt16(truncatingIfNeeded: ini.insi_fport))
            if lport == clientPort && fport == serverPort { return true }
        }
        return false
    }

    /// outermost .app's name (Chrome's network helper -> "Google Chrome"), else the binary name
    static func displayName(_ pid: pid_t) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        let path = String(cString: buf)
        if let app = path.split(separator: "/").first(where: { $0.hasSuffix(".app") }) {
            return String(app.dropLast(4))
        }
        return (path as NSString).lastPathComponent
    }
}
