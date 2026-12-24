import Foundation
import Darwin

/// Byte counters of the physical (en*) interfaces: what actually crosses Wi-Fi / Ethernet.
public enum InterfaceCounters {
    /// 64-bit counters from the routing sysctl; getifaddrs only has 32 bits, so there a reset looks like a wrap.
    public static func read(prefix: String = "en") -> [String: (UInt64, UInt64)] {
        var out: [String: (UInt64, UInt64)] = [:]
        var mib = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var size = 0
        guard sysctl(&mib, UInt32(mib.count), nil, &size, nil, 0) == 0 else { return out }
        size += 4096 // room for an interface that appears between the two calls
        var buf = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, UInt32(mib.count), &buf, &size, nil, 0) == 0 else { return out }
        buf.withUnsafeBytes { raw in
            var at = 0
            while at + MemoryLayout<if_msghdr>.size <= size {
                let length = Int(raw.loadUnaligned(fromByteOffset: at, as: UInt16.self)) // ifm_msglen
                guard length > 0 else { return }
                defer { at += length }
                guard raw[at + 3] == UInt8(RTM_IFINFO2), at + MemoryLayout<if_msghdr2>.size <= size else { continue }
                let m = raw.loadUnaligned(fromByteOffset: at, as: if_msghdr2.self)
                var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                guard if_indextoname(UInt32(m.ifm_index), &name) != nil else { continue }
                let n = String(cString: name)
                if n.hasPrefix(prefix) { out[n] = (m.ifm_data.ifi_ibytes, m.ifm_data.ifi_obytes) }
            }
        }
        return out
    }
}

/// Turns connection snapshots into per-app byte deltas for one tick.
///
/// - App traffic = every connection on Wi-Fi, Ethernet or a VPN tunnel.
/// - Tunnel carriers (Tailscale, WireGuard...) are dropped: their bytes are other apps' bytes on the wire.
/// - Apps can only claim bytes the wire carried, known connections before new ones, so recorded totals never exceed it.
/// - Whatever crossed the physical interfaces beyond the apps' total (headers, tunnel overhead,
///   connections that lived less than one tick) goes to `Sampler.other`, so totals and caps match the wire.
/// - It waits `holdTicks` first: a bonded tunnel buffers, so bytes cross the wire seconds before the app
///   reads them, and booking them at once would count them as Other and then again as the app.
public final class Sampler {
    public static let other = AppIdentity(id: "other", name: "Other (system & short-lived)", bundlePath: nil)

    private var tracker = ConnectionTracker()
    private var lastIf: [String: (UInt64, UInt64)] = [:]
    private var unclaimed: [(UInt64, UInt64)] = [] // wire bytes no app has claimed yet, one entry per tick, oldest first
    private let holdTicks: Int
    private let resolve: (Int32, String) -> AppIdentity

    public init(holdTicks: Int = 10, resolve: @escaping (Int32, String) -> AppIdentity) { self.holdTicks = holdTicks; self.resolve = resolve }

    /// An empty `connections` is a failed snapshot: its wire bytes are held for the next good one, or become Other.
    public func tick(connections: [ConnSample], interfaces: [String: (UInt64, UInt64)],
                     start: (Int32) -> Date? = Nettop.processStart) -> [AppIdentity: (UInt64, UInt64)] {
        var wire: (UInt64, UInt64) = (0, 0)
        for (name, cur) in interfaces {
            // Lower than before: the adapter was reset, so start again from here.
            guard let prev = lastIf[name], cur.0 >= prev.0, cur.1 >= prev.1 else { continue }
            wire.0 += cur.0 - prev.0
            wire.1 += cur.1 - prev.1
        }
        lastIf.merge(interfaces) { $1 }
        unclaimed.append(wire)

        var byApp: [AppIdentity: (UInt64, UInt64)] = [:]
        let deltas = tracker.deltas(connections, start: start)
            .map { (app: resolve($0.pid, $0.name), delta: $0) }
            .filter { !$0.app.isTunnelCarrier }
            // Known first, then smallest first, so one bogus large total cannot crowd out real traffic.
            .sorted { ($0.delta.isNew ? 1 : 0, $0.delta.bytesIn + $0.delta.bytesOut) < ($1.delta.isNew ? 1 : 0, $1.delta.bytesIn + $1.delta.bytesOut) }
        for (app, d) in deltas {
            var claimed: (UInt64, UInt64) = (0, 0)
            for i in unclaimed.indices {
                let c = (min(d.bytesIn - claimed.0, unclaimed[i].0), min(d.bytesOut - claimed.1, unclaimed[i].1))
                unclaimed[i].0 -= c.0; unclaimed[i].1 -= c.1
                claimed.0 += c.0; claimed.1 += c.1
            }
            guard claimed.0 > 0 || claimed.1 > 0 else { continue }
            byApp[app, default: (0, 0)].0 += claimed.0
            byApp[app, default: (0, 0)].1 += claimed.1
        }
        if unclaimed.count > holdTicks {
            let expired = unclaimed.removeFirst()
            if expired.0 > 0 || expired.1 > 0 { byApp[Self.other] = expired }
        }
        return byApp
    }
}
