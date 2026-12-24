import XCTest
@testable import TrafficCore

final class CoreTests: XCTestCase {
    func testParseConnections() {
        let text = """
            ,interface,bytes_in,bytes_out,
            mDNSResponder.496,,183359887,10040265,
            tcp4 198.18.0.1:56759<->1.1.1.1:443,utun5,1026380,326205,
            udp4 *:5353<->*:*,,100,7,
            udp4 *:5353<->*:*,,50,3,
            remoted.354,,3478,2546,
            tcp6 fe80::1%anri0.59721<->*.*,anri0,,,
            """
        func row(_ conn: String, _ ifc: String, _ i: UInt64, _ o: UInt64) -> ConnSample {
            ConnSample(pid: 496, name: "mDNSResponder", conn: conn, interface: ifc, bytesIn: i, bytesOut: o)
        }
        XCTAssertEqual(Nettop.parseConnections(text), [
            row("tcp4 198.18.0.1:56759<->1.1.1.1:443", "utun5", 1026380, 326205),
            row("udp4 *:5353<->*:*", "", 100, 7),
            row("udp4 *:5353<->*:*", "", 50, 3),
        ])
    }

    func testConnectionTracker() {
        func c(_ v: UInt64, _ ifc: String = "en0") -> ConnSample { ConnSample(pid: 1, name: "a", conn: "c", interface: ifc, bytesIn: v, bytesOut: 0) }
        let other = ConnSample(pid: 2, name: "b", conn: "x", interface: "en0", bytesIn: 0, bytesOut: 0)
        func d(_ v: UInt64, new: Bool = false) -> [ConnDelta] { [ConnDelta(pid: 1, name: "a", bytesIn: v, bytesOut: 0, isNew: new)] }
        let started = Date(timeIntervalSince1970: 0)
        func run(_ snapshots: [[ConnSample]]) -> [[ConnDelta]] {
            var t = ConnectionTracker()
            return snapshots.map { t.deltas($0) { _ in started } }
        }
        XCTAssertEqual(run([[c(100)], [c(150)]]), [[], d(50)], "up")
        XCTAssertEqual(run([[c(698)], [c(0)], [c(698)], [c(700)]]), [[], [], [], d(2)], "zero dip")
        let missing = run([[c(698)]] + Array(repeating: [other], count: 2000) + [[c(698)], [c(701)]])
        XCTAssertEqual(missing.dropLast().flatMap { $0 }, [], "missing")
        XCTAssertEqual(missing.last, d(3), "missing, then more")
        XCTAssertEqual(run([[other], [other, c(40)]]), [[], d(40, new: true)], "new connection")
        XCTAssertEqual(run([[], [c(100)], [c(130)]]), [[], [], d(30)], "empty first")
        XCTAssertEqual(run([[c(100), c(50)], [c(100)], [c(100), c(60)]]), [[], [], d(10)], "duplicates")
        XCTAssertEqual(run([[c(10)], [c(500, "lo0")], [c(510)]]), [[], [], d(10)], "label change")

        var t = ConnectionTracker()
        XCTAssertEqual(t.deltas([c(100)]) { _ in started }, [])
        XCTAssertEqual(t.deltas([c(30)]) { _ in started + 60 }, d(30, new: true), "process id reused")
    }

    func testProcessStartReadsRootProcesses() {
        XCTAssertNotNil(Nettop.processStart(pid: 1))
        XCTAssertNil(Nettop.processStart(pid: 999_999))
    }

    func testAppIdentityFoldsHelpers() {
        let a = AppIdentity(path: "/Applications/Google Chrome.app/Contents/Frameworks/X.framework/Helpers/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper", fallbackName: "Google Chrome H")
        XCTAssertEqual(a.id, "/Applications/Google Chrome.app")
        XCTAssertEqual(a.name, "Google Chrome")
        XCTAssertEqual(AppIdentity(path: "/usr/sbin/mDNSResponder", fallbackName: "x").name, "DNS & local discovery (macOS)")
        XCTAssertEqual(AppIdentity(path: nil, fallbackName: "gone").id, "gone")
    }

    let webkit = "/System/Volumes/Preboot/Cryptexes/OS/System/Library/Frameworks/WebKit.framework/Versions/A/XPCServices/com.apple.WebKit.Networking.xpc/Contents/MacOS/com.apple.WebKit.Networking"
    let duck = "/Applications/DuckDuckGo.app/Contents/MacOS/DuckDuckGo"

    func testWebKitGoesToOwner() {
        let r = AppResolver(path: { $0 == 1 ? self.webkit : self.duck }, owner: { _ in 2 }, start: { _ in nil })
        let app = r.resolve(pid: 1, fallbackName: "com.apple.WebKi")
        XCTAssertEqual(app.id, "/Applications/DuckDuckGo.app")
        XCTAssertEqual(app.name, "DuckDuckGo")
    }

    func testWebKitFallback() {
        var owner: Int32?, ownerPath: String?
        let r = AppResolver(path: { $0 == 1 ? self.webkit : ownerPath }, owner: { _ in owner }, start: { _ in nil })
        XCTAssertEqual(r.resolve(pid: 1, fallbackName: "w").name, "Web content (app unknown)")
        owner = 2 // owner known, but its path cannot be read
        XCTAssertEqual(r.resolve(pid: 1, fallbackName: "w").name, "Web content (app unknown)")
        ownerPath = duck
        XCTAssertEqual(r.resolve(pid: 1, fallbackName: "w").name, "DuckDuckGo", "a failed lookup must not be remembered")
    }

    func testOwnerNotKeptAfterPidReuse() {
        var started = Date(timeIntervalSince1970: 0), ownerPath = duck
        let r = AppResolver(path: { $0 == 1 ? self.webkit : ownerPath }, owner: { _ in 2 }, start: { _ in started })
        XCTAssertEqual(r.resolve(pid: 1, fallbackName: "w").name, "DuckDuckGo")
        started += 60; ownerPath = "/Applications/Safari.app/Contents/MacOS/Safari"
        XCTAssertEqual(r.resolve(pid: 1, fallbackName: "w").name, "Safari")
    }

    func testOnlyWebKitUsesOwner() {
        let r = AppResolver(path: { $0 == 1 ? "/usr/local/bin/node" : self.duck }, owner: { _ in 2 }, start: { _ in nil })
        XCTAssertEqual(r.resolve(pid: 1, fallbackName: "node").name, "Node.js")
    }

    func testDisplayNames() {
        let dns = AppIdentity(path: "/usr/sbin/mDNSResponder", fallbackName: "x"), down = AppIdentity(path: "/usr/libexec/nsurlsessiond", fallbackName: "x")
        XCTAssertEqual(dns.id, "/usr/sbin/mDNSResponder"); XCTAssertEqual(dns.name, "DNS & local discovery (macOS)")
        XCTAssertEqual(down.id, "/usr/libexec/nsurlsessiond"); XCTAssertEqual(down.name, "Background downloads (macOS)")
    }

    func testTunnelCarriers() {
        XCTAssertTrue(AppIdentity(path: "/usr/local/bin/tailscaled", fallbackName: "x").isTunnelCarrier)
        XCTAssertTrue(AppIdentity(path: "/Library/SystemExtensions/ABC/io.tailscale.ipn.macsys.network-extension.systemextension/Contents/MacOS/io.tailscale.ipn.macsys.network-extension", fallbackName: "x").isTunnelCarrier)
        XCTAssertFalse(AppIdentity(path: "/usr/bin/curl", fallbackName: "curl").isTunnelCarrier)
        AppIdentity.extraTunnelCarriers = ["my-bond"]
        defer { AppIdentity.extraTunnelCarriers = [] }
        XCTAssertTrue(AppIdentity(path: "/opt/my-bond", fallbackName: "x").isTunnelCarrier)
        XCTAssertFalse(AppIdentity(path: "/Applications/Safari.app/Contents/MacOS/Safari", fallbackName: "Safari").isTunnelCarrier)
    }

    /// pid 9 is a tunnel carrier; every other process is its own app.
    func sampler(holdTicks: Int = 0) -> Sampler {
        Sampler(holdTicks: holdTicks) { pid, name in
            pid == 9 ? AppIdentity(path: "/usr/local/bin/tailscaled", fallbackName: name) : AppIdentity(id: name, name: name, bundlePath: nil)
        }
    }
    func conn(_ pid: Int32, _ name: String, _ bytesIn: UInt64, _ id: String = "c", on ifc: String = "en0") -> ConnSample {
        ConnSample(pid: pid, name: name, conn: id, interface: ifc, bytesIn: bytesIn, bytesOut: 0)
    }
    func named(_ r: [AppIdentity: (UInt64, UInt64)]) -> [String: UInt64] {
        Dictionary(uniqueKeysWithValues: r.map { ($0.key.id, $0.value.0) })
    }
    let started: (Int32) -> Date? = { _ in Date(timeIntervalSince1970: 0) }

    func testSamplerDropsLoopbackAndCarriersAndFillsOther() {
        let s = sampler()
        _ = s.tick(connections: [conn(1, "safari", 0), conn(2, "node", 50), conn(2, "node", 50, "l", on: "lo0"), conn(9, "tailscaled", 0)],
                   interfaces: ["en0": (1000, 0)], start: started)
        // safari +600, node +40 external and +1000 loopback, tailscaled +630 carrying safari;
        // the wire saw 640 + 80 bytes of headers and a process that came and went.
        let r = s.tick(connections: [conn(1, "safari", 600), conn(2, "node", 90), conn(2, "node", 1050, "l", on: "lo0"), conn(9, "tailscaled", 630)],
                       interfaces: ["en0": (1720, 0)], start: started)
        XCTAssertEqual(named(r), ["safari": 600, "node": 40, "other": 80])
    }

    func testNewConnectionsShareLimit() {
        let s = sampler()
        _ = s.tick(connections: [conn(1, "known", 0)], interfaces: ["en0": (0, 0)], start: started)
        let r = s.tick(connections: [conn(1, "known", 300), conn(2, "big", 5000), conn(3, "small", 200)], interfaces: ["en0": (1000, 0)], start: started)
        XCTAssertEqual(named(r), ["known": 300, "small": 200, "big": 500])
    }

    func testCarrierDoesNotUseLimit() {
        let s = sampler()
        _ = s.tick(connections: [conn(9, "tailscaled", 0)], interfaces: ["en0": (0, 0)], start: started)
        let r = s.tick(connections: [conn(9, "tailscaled", 900), conn(1, "new", 800)], interfaces: ["en0": (1000, 0)], start: started)
        XCTAssertEqual(named(r), ["new": 800, "other": 200])
    }

    /// Runs (connections, en0 bytes in) ticks and adds everything up.
    func total(_ s: Sampler, _ ticks: [([ConnSample], UInt64)]) -> [String: UInt64] {
        ticks.reduce(into: [:]) { sum, t in
            sum.merge(named(s.tick(connections: t.0, interfaces: ["en0": (t.1, 0)], start: started)), uniquingKeysWith: +)
        }
    }

    func testFailedSnapshotLosesNothing() {
        let idle = Array(repeating: ([conn(1, "a", 900)], UInt64(1000)), count: 3)
        XCTAssertEqual(total(sampler(holdTicks: 2), [([conn(1, "a", 0)], 0), ([], 400), ([conn(1, "a", 900)], 1000)] + idle), ["a": 900, "other": 100])
    }

    func testDeadNettopStillCountsWire() {
        let s = sampler(holdTicks: 2)
        XCTAssertEqual(total(s, [([conn(1, "a", 0)], 0), ([], 100), ([], 200), ([], 300), ([], 400), ([], 500)]), ["other": 300])
        // back again: only the 200 bytes still held can go to the app, the other 300 are already booked
        XCTAssertEqual(total(s, [([conn(1, "a", 500)], 500)]), ["a": 200])
    }

    func testOnlyWireInterfacesCount() {
        let s = sampler(), ifcs = ["anri0", "awdl0", "bridge100", "lo0", "en7", "utun5", "ipsec0", ""]
        func rows(_ v: UInt64) -> [ConnSample] { ifcs.enumerated().map { conn(Int32(20 + $0.offset), "on-\($0.element)", v, on: $0.element) } }
        XCTAssertEqual(total(s, [(rows(0), 0), (rows(100), 1000)]), ["on-en7": 100, "on-utun5": 100, "on-ipsec0": 100, "on-": 100, "other": 600])
    }

    func testInterfaceCounterReset() {
        let a = [conn(1, "a", 0)]
        XCTAssertEqual(total(sampler(), [(a, 3_000_000_000), (a, 5000), (a, 6000)]), ["other": 1000])
    }

    func testUploadsAreCountedSeparately() {
        let s = sampler()
        func up(_ v: UInt64) -> [ConnSample] { [ConnSample(pid: 1, name: "a", conn: "c", interface: "en0", bytesIn: 10 * v, bytesOut: v)] }
        _ = s.tick(connections: up(0), interfaces: ["en0": (0, 0)], start: started)
        let r = s.tick(connections: up(7), interfaces: ["en0": (100, 9)], start: started)
        XCTAssertEqual(r.first { $0.key.id == "a" }?.value.0, 70); XCTAssertEqual(r.first { $0.key.id == "a" }?.value.1, 7)
        XCTAssertEqual(r[Sampler.other]?.0, 30); XCTAssertEqual(r[Sampler.other]?.1, 2)
    }

    /// A bonded tunnel buffers: bytes cross the wire seconds before the app reads them.
    func testOtherWaitsForLateApps() {
        let s = sampler(holdTicks: 2)
        func tick(_ a: UInt64, _ wire: UInt64, extra: [ConnSample] = []) -> [String: UInt64] {
            named(s.tick(connections: [conn(1, "a", a)] + extra, interfaces: ["en0": (wire, 0)], start: started))
        }
        XCTAssertEqual(tick(0, 0), [:])
        XCTAssertEqual(tick(0, 1000), [:], "unclaimed, held back")
        XCTAssertEqual(tick(600, 1000), ["a": 600], "claimed late")
        XCTAssertEqual(tick(600, 1000, extra: [conn(2, "new", 5000)]), ["new": 400], "new connections may claim held bytes, no more")
        XCTAssertEqual(tick(600, 1050), [:])
        XCTAssertEqual(tick(600, 1050), [:])
        XCTAssertEqual(tick(600, 1050), ["other": 50], "nobody claimed it in time")
        XCTAssertEqual(tick(600, 1050), [:], "reported once")
    }

    var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0) -> Date { utc.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    func testMonthPeriodClampsResetDay() {
        // Reset on the 31st: February 2026 clamps to the 28th.
        var b = Period.bounds(.month, resetDay: 31, now: date(2026, 2, 10), calendar: utc)
        XCTAssertEqual(b.start, date(2026, 1, 31)); XCTAssertEqual(b.end, date(2026, 2, 28))
        b = Period.bounds(.month, resetDay: 31, now: date(2026, 3, 15), calendar: utc)
        XCTAssertEqual(b.start, date(2026, 2, 28)); XCTAssertEqual(b.end, date(2026, 3, 31))
        b = Period.bounds(.month, resetDay: 1, now: date(2026, 12, 8, 17), calendar: utc)
        XCTAssertEqual(b.start, date(2026, 12, 1)); XCTAssertEqual(b.end, date(2027, 1, 1))
    }

    func testWeekAndDayPeriods() {
        // 2026-12-08 is a Tuesday; week resets Monday (weekday 2).
        let w = Period.bounds(.week, resetDay: 2, now: date(2026, 12, 8, 9), calendar: utc)
        XCTAssertEqual(w.start, date(2026, 12, 7)); XCTAssertEqual(w.end, date(2026, 12, 14))
        XCTAssertEqual(Period.bounds(.day, resetDay: 1, now: date(2026, 12, 8, 9), calendar: utc).start, date(2026, 12, 8))
    }

    func testHasUsageBefore() throws {
        let path = NSTemporaryDirectory() + "tp-\(UUID()).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let s = try Store(path: path, calendar: utc)
        XCTAssertFalse(s.hasUsage(before: date(2026, 12, 8, 11)))
        s.record(at: date(2026, 12, 8, 10), network: "Home", rows: [(AppIdentity(id: "a", name: "a", bundlePath: nil), 1, 1)])
        XCTAssertFalse(s.hasUsage(before: date(2026, 12, 8, 10)))
        XCTAssertTrue(s.hasUsage(before: date(2026, 12, 8, 11)))
    }

    func testLoginAgent() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("tp-\(UUID())/LaunchAgents")
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        let agent = LoginAgent(label: "test.login", directory: dir)
        XCTAssertFalse(agent.installed)
        try agent.install(app: URL(fileURLWithPath: "/Applications/Traffic Police.app"))
        XCTAssertTrue(agent.installed)
        let plist = NSDictionary(contentsOf: dir.appendingPathComponent("test.login.plist"))
        XCTAssertEqual(plist?["ProgramArguments"] as? [String], ["/usr/bin/open", "-g", "/Applications/Traffic Police.app"])
        XCTAssertEqual(plist?["RunAtLoad"] as? Bool, true)
        try agent.remove()
        XCTAssertFalse(agent.installed)
        XCTAssertNoThrow(try agent.remove())
    }

    func testFriendlyNames() {
        func name(_ path: String) -> String { AppIdentity(path: path, fallbackName: "x").name }
        XCTAssertEqual(name(webkit), "Web content (app unknown)")
        XCTAssertEqual(name("/usr/libexec/rapportd"), "Handoff & nearby devices (macOS)")
        XCTAssertEqual(name("/Users/me/.local/share/sometool/versions/2.1.346"), "sometool", "a version number is not a name")
        XCTAssertEqual(name("/opt/homebrew/Cellar/node/26.9.0/bin/node"), "Node.js")
        XCTAssertEqual(name("/Users/me/Projects/x/.venv/bin/python3.12"), "Python")
        XCTAssertEqual(name("/Users/me/.lmstudio/apps/x/.internal/utils/node"), "LM Studio (Node.js)", "a bundled copy names its owner")
        XCTAssertEqual(name("/Users/me/.sometool/bin/node"), "sometool (Node.js)")
        XCTAssertEqual(name("/Users/me/Library/Application Support/Some App/bin/node"), "Some App (Node.js)")
        XCTAssertEqual(name("/Users/me/.local/share/x/bin/python3"), "Python", "a shared folder is not an owner")
        XCTAssertEqual(name("/Users/me/.sometool/bin/helper"), "helper", "only shared runtimes need an owner")
        XCTAssertEqual(name("/Users/me/rapportd"), "rapportd", "only the real macOS service gets the macOS label")
    }

    func testPythonAppAndToolAreOneRow() throws {
        let path = NSTemporaryDirectory() + "tp-\(UUID()).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let s = try Store(path: path, calendar: utc)
        let t = date(2026, 12, 8, 10)
        s.record(at: t, network: "Home", rows: [
            (AppIdentity(path: "/opt/x/Python.app/Contents/MacOS/Python", fallbackName: "x"), 100, 0),
            (AppIdentity(path: "/opt/x/bin/python3.12", fallbackName: "x"), 5, 0),
        ])
        let apps = s.apps(from: date(2026, 12, 8), to: date(2026, 12, 9))
        XCTAssertEqual(apps.map(\.name), ["Python"])
        XCTAssertEqual(apps.first?.usage.bytesIn, 105)
    }

    func testSameNameToolsMergeAndFilter() throws {
        let path = NSTemporaryDirectory() + "tp-\(UUID()).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let s = try Store(path: path, calendar: utc)
        func tool(_ v: String) -> AppIdentity { AppIdentity(path: "/x/sometool/versions/\(v)", fallbackName: "x") }
        let safari = AppIdentity(path: "/Applications/Safari.app/Contents/MacOS/Safari", fallbackName: "x")
        let t = date(2026, 12, 8, 10)
        s.record(at: t, network: "Home", rows: [(tool("1.0"), 100, 1), (tool("1.1"), 50, 1), (safari, 120, 0)])
        s.record(at: t, network: "Cafe", rows: [(tool("1.1"), 7, 0)])
        let from = date(2026, 12, 8), to = date(2026, 12, 9)
        let apps = s.apps(from: from, to: to)
        XCTAssertEqual(apps.map(\.name), ["sometool", "Safari"])
        XCTAssertEqual(apps[0].usage, Usage(bytesIn: 157, bytesOut: 2))
        XCTAssertEqual(apps[0].ids.count, 2)
        XCTAssertEqual(s.total(from: from, to: to, apps: apps[0].ids), Usage(bytesIn: 157, bytesOut: 2))
        XCTAssertEqual(s.total(from: from, to: to, network: "Cafe", apps: apps[0].ids).bytesIn, 7)
        XCTAssertEqual(s.buckets(from: from, to: to, apps: apps[1].ids, byDay: true).map(\.usage.total), [120])
        XCTAssertEqual(s.upload(apps: apps[0].ids, from: from, to: to), 2)
        XCTAssertEqual(s.export(from: from, to: to, granularity: .day).filter { $0.app == "sometool" }.count, 3)
    }

    /// Wi-Fi names are chosen by strangers; a spreadsheet must not run one as a formula.
    func testCSVNeutralisesFormulas() {
        let csv = String(decoding: Exporter.csv([ExportRow(period: "2026", app: "@SUM(1)", network: "=HYPERLINK(\"http://x\")", bytesIn: 1, bytesOut: 2)]), as: UTF8.self)
        XCTAssertTrue(csv.contains("2026,'@SUM(1),\"'=HYPERLINK(\"\"http://x\"\")\",1,2"), csv)
    }

    func testStoreRoundTrip() throws {
        let path = NSTemporaryDirectory() + "tp-\(UUID()).sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let s = try Store(path: path, calendar: utc)
        let chrome = AppIdentity(id: "/A/Chrome.app", name: "Chrome", bundlePath: "/A/Chrome.app")
        let curl = AppIdentity(id: "/usr/bin/curl", name: "curl, \"the\" tool", bundlePath: nil)
        s.record(at: date(2026, 12, 8, 10), network: "Home", rows: [(chrome, 100, 10), (curl, 5, 5)])
        s.record(at: date(2026, 12, 8, 10) + 30, network: "Home", rows: [(chrome, 100, 10)])
        s.record(at: date(2026, 12, 9, 1), network: "Cafe", rows: [(chrome, 1000, 0)])

        XCTAssertEqual(s.total(from: date(2026, 12, 8), to: date(2026, 12, 9)), Usage(bytesIn: 205, bytesOut: 25))
        XCTAssertEqual(s.total(from: date(2026, 12, 8), to: date(2026, 12, 10), network: "Cafe").bytesIn, 1000)
        XCTAssertEqual(s.apps(from: date(2026, 12, 8), to: date(2026, 12, 10)).map(\.name), ["Chrome", "curl, \"the\" tool"])
        XCTAssertEqual(s.buckets(from: date(2026, 12, 8), to: date(2026, 12, 10), byDay: true).map(\.usage.total), [230, 1000])
        XCTAssertEqual(s.heatmap(from: date(2026, 12, 8), to: date(2026, 12, 10)).count, 2)
        XCTAssertEqual(s.networks(), ["Cafe", "Home"])

        let rows = s.export(from: date(2026, 12, 1), to: date(2027, 1, 1), granularity: .day)
        XCTAssertEqual(rows.first, ExportRow(period: "2026-12-08", app: "Chrome", network: "Home", bytesIn: 200, bytesOut: 20))
        XCTAssertEqual(rows.count, 3)
        let csv = String(decoding: Exporter.csv(rows), as: UTF8.self)
        XCTAssertTrue(csv.contains("\"curl, \"\"the\"\" tool\""), csv)
        XCTAssertEqual(s.export(from: date(2026, 12, 8), to: date(2026, 12, 9), granularity: .minute).count, 2)
    }
}
