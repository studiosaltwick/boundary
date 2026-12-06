import BoundaryCore
import Darwin
import Foundation

let usage = """
usage: boundaryd --user <name> [--once] [--dry-run] [--release-all]

  --user         macOS account whose folders are protected (required)
  --once         run one enforcement pass and exit
  --dry-run      log what would happen without changing anything
  --release-all  unlock every folder and clear the hosts block, then exit
"""

var user: String?
var once = false
var dryRun = false
var releaseAll = false

var it = CommandLine.arguments.dropFirst().makeIterator()
while let arg = it.next() {
    switch arg {
    case "--user": user = it.next()
    case "--once": once = true
    case "--dry-run": dryRun = true
    case "--release-all": releaseAll = true
    default:
        FileHandle.standardError.write(Data((usage + "\n").utf8))
        exit(2)
    }
}

guard let user, let pw = getpwnam(user) else {
    FileHandle.standardError.write(Data(("Unknown or missing --user\n" + usage + "\n").utf8))
    exit(2)
}

let home = String(cString: pw.pointee.pw_dir)
let enforcer = Enforcer(home: home, ownerUID: pw.pointee.pw_uid, dryRun: dryRun)

if releaseAll {
    enforcer.releaseAll()
    exit(0)
}

enforcer.prepareDirectories()
if !dryRun && !once { EventLog.append(BoundaryEvent(.started)) }

var siteListener: SiteListener?
if !dryRun && !once {
    siteListener = SiteListener { enforcer.recordSiteAttempt($0, source: $1) }
    let failed = siteListener!.start()
    if !failed.isEmpty { enforcer.log("Website attempts won't be logged on \(failed.joined(separator: ", ")) (port in use)") }
    enforcer.log(siteListener!.servingTLS
        ? "Serving https block page, preloads won't count as visits"
        : "Local CA not trusted, every https connection counts as a visit (reinstall to fix)")
    enforcer.onBlockedHosts = { [weak siteListener] in siteListener?.update(hosts: $0) }
}
enforcer.log("boundaryd started for \(user) (\(home))\(dryRun ? " [dry-run]" : "")")

// tick every 2s. apps swept every 0.5s so no window gets to show
var n = 0
repeat {
    autoreleasepool {
        if n % 4 == 0 { enforcer.tick() } else if !enforcer.blockedApps.isEmpty { enforcer.stopApps(enforcer.blockedApps) }
    }
    if once { break }
    n += 1
    Thread.sleep(forTimeInterval: 0.5)
} while true
