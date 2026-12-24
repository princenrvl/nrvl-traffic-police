import Foundation
import Darwin

/// One connection in `nettop` output: cumulative bytes for a process and address pair.
public struct ConnSample: Equatable {
    public let pid: Int32
    public let name: String
    public let conn: String
    public let interface: String
    public let bytesIn: UInt64
    public let bytesOut: UInt64
    public init(pid: Int32, name: String, conn: String, interface: String, bytesIn: UInt64, bytesOut: UInt64) {
        self.pid = pid; self.name = name; self.conn = conn; self.interface = interface; self.bytesIn = bytesIn; self.bytesOut = bytesOut
    }
}

/// Bytes a process moved on one connection since the last snapshot.
public struct ConnDelta: Equatable {
    public let pid: Int32
    public let name: String
    public let bytesIn: UInt64
    public let bytesOut: UInt64
    /// The connection was not in any earlier snapshot, so its whole total is counted.
    public let isNew: Bool
    public init(pid: Int32, name: String, bytesIn: UInt64, bytesOut: UInt64, isNew: Bool) {
        self.pid = pid; self.name = name; self.bytesIn = bytesIn; self.bytesOut = bytesOut; self.isNew = isNew
    }
}

public enum Nettop {
    /// Parses `nettop -n -x -J interface,bytes_in,bytes_out` CSV: a "name.pid,,in,out," row, then its "a<->b,interface,in,out," rows.
    /// Rows with blank byte fields are no reading, not zero, and are skipped.
    public static func parseConnections(_ text: String) -> [ConnSample] {
        var out: [ConnSample] = []
        var process: (pid: Int32, name: String)?
        for line in text.split(whereSeparator: \.isNewline) {
            let f = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 5 else { continue }
            let id = f[0..<(f.count - 4)].joined(separator: ",")
            if id.contains("<->") {
                guard let process, let i = UInt64(f[f.count - 3]), let o = UInt64(f[f.count - 2]) else { continue }
                out.append(ConnSample(pid: process.pid, name: process.name, conn: id, interface: f[f.count - 4], bytesIn: i, bytesOut: o))
            } else if let dot = id.lastIndex(of: "."), let pid = Int32(id[id.index(after: dot)...]) {
                process = (pid, String(id[..<dot]))
            } else {
                process = nil
            }
        }
        return out
    }

    /// One snapshot of every connection. `-n` matters: without it nettop spends about 5 s on name lookups.
    public static func connections() -> [ConnSample] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        p.arguments = ["-L", "1", "-n", "-x", "-J", "interface,bytes_in,bytes_out"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return [] } // may be cut short
        return parseConnections(String(decoding: data, as: UTF8.self))
    }

    /// When a process started; nil if it is gone. Uses sysctl because proc_pidinfo returns nothing for root processes.
    public static func processStart(pid: Int32) -> Date? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, UInt32(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let t = info.kp_proc.p_starttime
        return Date(timeIntervalSince1970: TimeInterval(t.tv_sec) + TimeInterval(t.tv_usec) / 1e6)
    }
}

/// Turns cumulative per-connection counters into per-snapshot deltas.
///
/// Only bytes above a connection's highest value so far count, so one that dips or drops out of a
/// snapshot and returns is not counted twice.
/// shortcut: ended connections are remembered until their process exits, add an age limit if memory grows
public struct ConnectionTracker {
    private struct Proc {
        let name: String
        let start: Date?
        var highest: [String: (UInt64, UInt64)] = [:]
    }
    private var procs: [Int32: Proc] = [:]
    private var hasBaseline = false
    public init() {}

    /// Wi-Fi, Ethernet, VPN tunnels, and sockets nettop gives no interface for.
    /// Not loopback, AirDrop (awdl), virtual machines (bridge) or device links (anri).
    private static func crossesWire(_ interface: String) -> Bool {
        interface.isEmpty || ["en", "utun", "ipsec", "ppp"].contains { interface.hasPrefix($0) }
    }

    public mutating func deltas(_ samples: [ConnSample], start: (Int32) -> Date? = Nettop.processStart) -> [ConnDelta] {
        guard !samples.isEmpty else { return [] } // failed snapshot
        var out: [ConnDelta] = []
        for (pid, rows) in Dictionary(grouping: samples, by: \.pid).sorted(by: { $0.key < $1.key }) {
            let name = rows[0].name, started = start(pid)
            var proc = procs[pid] ?? Proc(name: name, start: started)
            if proc.name != name || (started != nil && started != proc.start) { proc = Proc(name: name, start: started) }

            // Several `*:*` rows can share one identity; add them up.
            var totals: [String: (UInt64, UInt64)] = [:]
            var external = Set<String>()
            var order: [String] = []
            for r in rows {
                if totals[r.conn] == nil { order.append(r.conn) }
                totals[r.conn, default: (0, 0)].0 += r.bytesIn
                totals[r.conn, default: (0, 0)].1 += r.bytesOut
                if Self.crossesWire(r.interface) { external.insert(r.conn) }
            }
            for conn in order {
                let now = totals[conn]!, seen = proc.highest[conn], old = seen ?? (0, 0)
                proc.highest[conn] = (max(now.0, old.0), max(now.1, old.1))
                guard hasBaseline, external.contains(conn), now.0 > old.0 || now.1 > old.1 else { continue }
                out.append(ConnDelta(pid: pid, name: name, bytesIn: now.0 - min(now.0, old.0), bytesOut: now.1 - min(now.1, old.1), isNew: seen == nil))
            }
            procs[pid] = proc
        }
        let present = Set(samples.map(\.pid))
        procs = procs.filter { present.contains($0.key) || start($0.key) != nil }
        hasBaseline = true
        return out
    }
}

/// Which app a process belongs to. Helpers inside an .app fold into the outer app.
public struct AppIdentity: Hashable {
    public let id: String
    public let name: String
    public let bundlePath: String?
    public init(id: String, name: String, bundlePath: String?) { self.id = id; self.name = name; self.bundlePath = bundlePath }

    public init(path: String?, fallbackName: String) {
        guard let path else { self.init(id: fallbackName, name: fallbackName, bundlePath: nil); return }
        if let r = path.range(of: ".app/") {
            let bundle = String(path[..<r.lowerBound]) + ".app"
            self.init(id: bundle, name: ((bundle as NSString).lastPathComponent as NSString).deletingPathExtension, bundlePath: bundle)
        } else {
            self.init(id: path, name: Self.displayNames[path] ?? (path as NSString).lastPathComponent, bundlePath: nil)
        }
    }

    private static let displayNames = [
        "/usr/libexec/nsurlsessiond": "Background downloads (macOS)",
        "/usr/sbin/mDNSResponder": "DNS & local discovery (macOS)",
    ]

    /// A VPN / bonding process that re-sends other apps' tunnel traffic over Wi-Fi or wired.
    /// Counting it as well would count that traffic twice.
    /// shortcut: name list; add others with `defaults write com.nrvl.trafficpolice tunnelCarriers -array <process name>`. Upgrade: detect utun owners.
    public var isTunnelCarrier: Bool {
        id.contains(".systemextension/")
            || ["tailscaled", "wireguard-go", "openvpn", "openconnect", "zerotier-one"].contains(name)
            || Self.extraTunnelCarriers.contains(name)
    }

    /// Process names the user added, for VPN or bonding tools not in the list. Set once at launch.
    public static var extraTunnelCarriers: Set<String> = []
}

public final class AppResolver {
    private var cache: [Int32: (name: String, start: Date?, app: AppIdentity)] = [:]
    private let path: (Int32) -> String?
    private let owner: (Int32) -> Int32?
    private let start: (Int32) -> Date?

    public init(path: @escaping (Int32) -> String? = AppResolver.systemPath,
                owner: @escaping (Int32) -> Int32? = AppResolver.responsiblePid,
                start: @escaping (Int32) -> Date? = Nettop.processStart) {
        self.path = path; self.owner = owner; self.start = start
    }

    public func resolve(pid: Int32, fallbackName: String) -> AppIdentity {
        let started = start(pid)
        // No start time means the process just exited: its cached answer is still the best one.
        if let c = cache[pid], c.name == fallbackName, started == nil || started == c.start { return c.app }
        let own = path(pid)
        var app = AppIdentity(path: own, fallbackName: fallbackName)
        // Every app's web content runs in the same WebKit helper; credit the app that owns it.
        // Only WebKit: otherwise node or curl would vanish into the app that launched them.
        if own?.contains("/WebKit.framework/") == true {
            guard let o = owner(pid), let ownerPath = path(o) else { return app } // not cached, so the next cycle tries again
            app = AppIdentity(path: ownerPath, fallbackName: fallbackName)
        }
        if cache.count > 5000 { cache.removeAll() }
        cache[pid] = (fallbackName, started, app)
        return app
    }

    public static func systemPath(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 4096)
        return proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 ? String(cString: buf) : nil
    }

    /// Undocumented macOS call, looked up at run time so the app still works if Apple removes it.
    private static let responsibility: (@convention(c) (pid_t) -> pid_t)? = {
        let rtldDefault = UnsafeMutableRawPointer(bitPattern: -2)
        guard let f = dlsym(rtldDefault, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(f, to: (@convention(c) (pid_t) -> pid_t).self)
    }()

    public static func responsiblePid(_ pid: Int32) -> Int32? {
        guard let r = responsibility?(pid), r > 0, r != pid else { return nil }
        return r
    }
}
