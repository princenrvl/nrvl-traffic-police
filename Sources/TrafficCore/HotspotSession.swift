import Foundation

/// Adds up what each app uses while the Mac is on one phone hotspot, and says when an app has used a lot.
public struct HotspotSession {
    public private(set) var network: String?
    public private(set) var used: UInt64 = 0
    private var byApp: [String: UInt64] = [:]
    private var nextAlert: [String: UInt64] = [:]

    public init() {}

    /// Returns apps that just reached `limit` bytes. Each app speaks up again only after doubling.
    public mutating func add(_ rows: [(app: AppIdentity, bytes: UInt64)], network: String, limit: UInt64) -> [(name: String, bytes: UInt64)] {
        if network != self.network { self = HotspotSession(); self.network = network }
        var alerts: [(name: String, bytes: UInt64)] = []
        for (app, bytes) in rows where bytes > 0 {
            used += bytes
            // "Other" names nobody, and a speed test is the user's own doing.
            if app.id == Sampler.other.id || app.id == SpeedTestRun.toolPath { continue }
            let total = byApp[app.id, default: 0] + bytes
            byApp[app.id] = total
            guard total >= nextAlert[app.id] ?? limit else { continue }
            nextAlert[app.id] = total * 2
            alerts.append((app.name, total))
        }
        return alerts
    }

    public mutating func leave() { self = HotspotSession() }
}
