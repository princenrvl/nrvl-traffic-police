import SwiftUI
import TrafficCore
import UserNotifications
import CoreWLAN
import SystemConfiguration

struct LivePoint: Identifiable {
    let id = UUID()
    let date: Date
    let down: Double
    let up: Double
}

enum MenuBarMode: String, CaseIterable, Identifiable {
    case rate = "Live speed", today = "Today's total", quota = "Cap used %"
    var id: Self { self }
}

/// User settings, saved to UserDefaults on every change.
@Observable final class Settings {
    @ObservationIgnored private let d = UserDefaults.standard
    var menuBarMode: MenuBarMode { didSet { d.set(menuBarMode.rawValue, forKey: "menuBarMode") } }
    var capEnabled: Bool { didSet { d.set(capEnabled, forKey: "capEnabled") } }
    var capGB: Double { didSet { d.set(capGB, forKey: "capGB") } }
    var capPeriod: PeriodKind { didSet { d.set(capPeriod.rawValue, forKey: "capPeriod") } }
    var resetDay: Int { didSet { d.set(resetDay, forKey: "resetDay") } }
    var alert80: Bool { didSet { d.set(alert80, forKey: "alert80") } }
    var alert100: Bool { didSet { d.set(alert100, forKey: "alert100") } }
    var customAlert: Int { didSet { d.set(customAlert, forKey: "customAlert") } } // 0 = off
    var anomalyEnabled: Bool { didSet { d.set(anomalyEnabled, forKey: "anomalyEnabled") } }
    var anomalyMB: Double { didSet { d.set(anomalyMB, forKey: "anomalyMB") } }
    var weeklyEnabled: Bool { didSet { d.set(weeklyEnabled, forKey: "weeklyEnabled") } }
    var hotspotEnabled: Bool { didSet { d.set(hotspotEnabled, forKey: "hotspotEnabled") } }
    var hotspotMB: Double { didSet { d.set(hotspotMB, forKey: "hotspotMB") } }
    /// Networks the user marked as hotspots, for phones macOS doesn't recognise as one.
    var hotspotNetworks: [String] { didSet { d.set(hotspotNetworks, forKey: "hotspotNetworks") } }
    var phoneEnabled: Bool { didSet { d.set(phoneEnabled, forKey: "phoneEnabled") } }
    /// The ntfy topic the phone listens to. Works like a password.
    var phoneTopic: String { didSet { d.set(phoneTopic, forKey: "phoneTopic") } }
    var retentionDays: Int { didSet { d.set(retentionDays, forKey: "retentionDays") } }

    init() {
        menuBarMode = MenuBarMode(rawValue: d.string(forKey: "menuBarMode") ?? "") ?? .rate
        capEnabled = d.bool(forKey: "capEnabled")
        capGB = d.object(forKey: "capGB") as? Double ?? 100
        capPeriod = PeriodKind(rawValue: d.string(forKey: "capPeriod") ?? "") ?? .month
        resetDay = d.object(forKey: "resetDay") as? Int ?? 1
        alert80 = d.object(forKey: "alert80") as? Bool ?? true
        alert100 = d.object(forKey: "alert100") as? Bool ?? true
        customAlert = d.integer(forKey: "customAlert")
        anomalyEnabled = d.object(forKey: "anomalyEnabled") as? Bool ?? true
        anomalyMB = d.object(forKey: "anomalyMB") as? Double ?? 50
        weeklyEnabled = d.object(forKey: "weeklyEnabled") as? Bool ?? true
        hotspotEnabled = d.object(forKey: "hotspotEnabled") as? Bool ?? true
        hotspotMB = d.object(forKey: "hotspotMB") as? Double ?? 100
        hotspotNetworks = d.stringArray(forKey: "hotspotNetworks") ?? []
        phoneEnabled = d.bool(forKey: "phoneEnabled")
        phoneTopic = d.string(forKey: "phoneTopic") ?? ""
        retentionDays = min(d.object(forKey: "retentionDays") as? Int ?? 30, 90) // all history ends at three months
    }

    var capBytes: UInt64 { UInt64(max(capGB, 0) * 1_000_000_000) }
    var thresholds: [Int] { ([alert80 ? 80 : 0, alert100 ? 100 : 0, customAlert]).filter { $0 > 0 } }
}

@Observable @MainActor
final class Monitor {
    static let shared = Monitor()
    let store: Store
    let settings = Settings()
    let dbURL: URL
    /// When per-connection counting began, if older and less accurate totals exist; nil on a fresh install.
    let countingNoteDate: Date?
    var rateIn = 0.0
    var rateOut = 0.0
    var live: [LivePoint] = []
    var today = Usage()
    var period = Usage()
    var periodBounds = (start: Date(), end: Date())
    var periodApps: [AppUsage] = []
    var network = "Unknown"
    /// Bumped on every refresh so views that query the store re-render.
    var revision = 0

    @ObservationIgnored private let resolver = AppResolver()
    @ObservationIgnored private lazy var sampler = Sampler { [resolver] in resolver.resolve(pid: $0, fallbackName: $1) }
    @ObservationIgnored private var lastSample: Date?
    @ObservationIgnored private var lastRefresh = Date.distantPast
    @ObservationIgnored private var lastMinuteCheck = Date.distantPast
    @ObservationIgnored private var anomalyCooldown: [String: Date] = [:]
    private(set) var hotspot = HotspotSession()
    private let hotspotDetector = HotspotDetector()
    /// Marked by the user, or recognised by macOS.
    var onHotspot: Bool { network != "Offline" && (hotspotDetector.detected || settings.hotspotNetworks.contains(network)) }
    var hotspotDetected: Bool { hotspotDetector.detected }
    /// The outcome of the last message to the phone.
    private(set) var phoneStatus = ""
    @ObservationIgnored private var sendingReport = false
    let location = LocationAccess()
    let login = LoginItem()
    @ObservationIgnored private let canNotify = Bundle.main.bundleIdentifier != nil

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("TrafficPolice", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        dbURL = dir.appendingPathComponent("usage.sqlite")
        do { store = try Store(path: dbURL.path) } catch { fatalError("Cannot open database at \(dbURL.path): \(error)") }
        let defaults = UserDefaults.standard
        AppIdentity.extraTunnelCarriers = Set(defaults.stringArray(forKey: "tunnelCarriers") ?? [])
        let since = defaults.object(forKey: "countingSince") as? Date ?? Date()
        defaults.set(since, forKey: "countingSince")
        countingNoteDate = store.hasUsage(before: since) ? since : nil
        if canNotify { UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in } }
        hotspotDetector.onChange = { [weak self] in self?.refresh() }
        location.onChange = { [weak self] in Task { @MainActor in self?.refresh() } }
        refresh(Date())
        Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                let connections = Nettop.connections()
                let ifs = InterfaceCounters.read()
                await self?.ingest(connections: connections, interfaces: ifs, at: Date())
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    var menuTitle: String {
        switch settings.menuBarMode {
        case .rate: return "↓\(Fmt.compact(rateIn)) ↑\(Fmt.compact(rateOut))"
        case .today: return "Today \(Fmt.bytes(today.total))"
        case .quota:
            guard settings.capEnabled, settings.capBytes > 0 else { return "Today \(Fmt.bytes(today.total))" }
            return "Cap \(Int(Double(period.total) / Double(settings.capBytes) * 100))%"
        }
    }

    private func ingest(connections: [ConnSample], interfaces: [String: (UInt64, UInt64)], at now: Date) {
        let byApp = sampler.tick(connections: connections, interfaces: interfaces)
        let elapsed = max(lastSample.map { now.timeIntervalSince($0) } ?? 2, 0.5)
        lastSample = now
        store.record(at: now, network: network, rows: byApp.map { ($0.key, $0.value.0, $0.value.1) })
        if onHotspot {
            let alerts = hotspot.add(byApp.map { ($0.key, $0.value.0 + $0.value.1) }, network: network, limit: UInt64(max(settings.hotspotMB, 1) * 1_000_000))
            if settings.hotspotEnabled {
                for a in alerts { alert("\(a.name) is using your hotspot", "\(Fmt.bytes(a.bytes)) since you connected. All apps together: \(Fmt.bytes(hotspot.used)).") }
            }
        } else if network != "Offline", hotspot.network != nil {
            hotspot.leave() // a short drop in the connection keeps the count
        }
        rateIn = Double(byApp.values.reduce(0) { $0 + $1.0 }) / elapsed
        rateOut = Double(byApp.values.reduce(0) { $0 + $1.1 }) / elapsed
        live.append(LivePoint(date: now, down: rateIn, up: rateOut))
        live.removeAll { $0.date < now.addingTimeInterval(-600) }
        if now.timeIntervalSince(lastRefresh) >= 5 { refresh(now) }
    }

    func refresh(_ now: Date = Date()) {
        lastRefresh = now
        network = Self.currentNetwork()
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: now)
        today = store.total(from: dayStart, to: cal.date(byAdding: .day, value: 1, to: dayStart)!)
        periodBounds = Period.bounds(settings.capPeriod, resetDay: settings.resetDay, now: now)
        period = store.total(from: periodBounds.start, to: periodBounds.end)
        periodApps = store.apps(from: periodBounds.start, to: periodBounds.end)
        revision += 1
        checkCap()
        if now.timeIntervalSince(lastMinuteCheck) >= 60 {
            lastMinuteCheck = now
            checkAnomalies(now)
            checkWeekly(now)
            checkPhoneReport(now)
            store.pruneMinutes(keepDays: settings.retentionDays, now: now)
            store.pruneHistory(now: now)
        }
    }

    private func checkCap() {
        let s = settings
        guard s.capEnabled, s.capBytes > 0 else { return }
        let pct = Double(period.total) / Double(s.capBytes) * 100
        let key = "fired.\(Int(periodBounds.start.timeIntervalSince1970))"
        var fired = Set(UserDefaults.standard.array(forKey: key) as? [Int] ?? [])
        let crossed = s.thresholds.filter { pct >= Double($0) && !fired.contains($0) }
        guard let top = crossed.max() else { return }
        fired.formUnion(crossed)
        UserDefaults.standard.set(Array(fired), forKey: key)
        alert("Data cap \(top)% used", "\(Fmt.bytes(period.total)) of \(Fmt.bytes(s.capBytes)) used this \(s.capPeriod.rawValue).")
    }

    private func checkAnomalies(_ now: Date) {
        let s = settings
        guard s.anomalyEnabled else { return }
        let minMB = UInt64(max(s.anomalyMB, 1) * 1_000_000)
        for a in store.apps(from: now.addingTimeInterval(-60), to: now, minuteLevel: true) where a.usage.bytesOut >= minMB && a.id != SpeedTestRun.toolPath {
            if let last = anomalyCooldown[a.id], now.timeIntervalSince(last) < 3600 { continue }
            // Unusual = at least 5x this app's average per-minute upload over the last day.
            let baseline = Double(store.upload(apps: a.ids, from: now.addingTimeInterval(-86400), to: now)) / 1440
            guard Double(a.usage.bytesOut) >= 5 * baseline else { continue }
            anomalyCooldown[a.id] = now
            alert("Unusual upload: \(a.name)", "\(Fmt.bytes(a.usage.bytesOut)) sent in the last minute.")
        }
    }

    private func checkWeekly(_ now: Date) {
        let d = UserDefaults.standard, key = "weeklyReported"
        // The first run only notes where it started: the week before the app knew about summaries isn't news.
        guard let reported = d.object(forKey: key) as? Date else { return d.set(WeeklySummary.lastWeek(before: now).start, forKey: key) }
        guard let week = WeeklySummary.due(now: now, reported: reported) else { return }
        d.set(week.start, forKey: key)
        if settings.weeklyEnabled, let w = weeklySummary(week) { notify(w.title, w.body) }
    }

    func setPhone(_ on: Bool) {
        if on {
            if settings.phoneTopic.isEmpty { settings.phoneTopic = Ntfy.newTopic() }
            UserDefaults.standard.set(WeeklySummary.lastWeek(before: Date()).start, forKey: "phoneReported") // the next report is the next full week
        }
        phoneStatus = ""
        settings.phoneEnabled = on
    }

    /// Marked as sent only once ntfy has it, so a report due while offline goes out later.
    private func checkPhoneReport(_ now: Date) {
        let d = UserDefaults.standard, key = "phoneReported"
        guard settings.phoneEnabled, !sendingReport, let reported = d.object(forKey: key) as? Date,
              let week = WeeklySummary.due(now: now, reported: reported) else { return }
        guard let w = weeklySummary(week) else { return d.set(week.start, forKey: key) }
        sendingReport = true
        Task {
            if await sendToPhone(w.reportTitle, w.report, tag: "bar_chart") { d.set(week.start, forKey: key) }
            sendingReport = false
        }
    }

    @discardableResult
    func sendToPhone(_ title: String, _ message: String, tag: String, urgent: Bool = false) async -> Bool {
        do {
            try await Ntfy.send(topic: settings.phoneTopic, title: title, message: message, tag: tag, urgent: urgent)
            phoneStatus = "Last message sent \(Date().formatted(date: .abbreviated, time: .shortened))"
            return true
        } catch {
            phoneStatus = "Could not send: \(error.localizedDescription)"
            return false
        }
    }

    /// Something unusual: told on the Mac, on the phone, and in the weekly report.
    private func alert(_ title: String, _ body: String) {
        store.recordAlert(title, at: Date())
        notify(title, body)
        guard settings.phoneEnabled else { return }
        Task {
            for _ in 0..<5 {
                if await sendToPhone(title, body, tag: "warning", urgent: true) { return }
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func weeklySummary(_ week: DateInterval = WeeklySummary.lastWeek(before: Date())) -> WeeklySummary? {
        WeeklySummary(store: store, week: week, reliableSince: countingNoteDate, format: Fmt.bytes)
    }

    func notify(_ title: String, _ body: String) {
        guard canNotify else { print("[notify] \(title): \(body)"); return }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    /// Wi-Fi name when Wi-Fi is the primary interface (needs Location permission, else "Wi-Fi").
    static func currentNetwork() -> String {
        let global = SCDynamicStoreCopyValue(nil, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        guard let primary = global?["PrimaryInterface"] as? String else { return "Offline" }
        if let wifi = CWWiFiClient.shared().interface(), wifi.interfaceName == primary { return wifi.ssid() ?? "Wi-Fi" }
        return primary.hasPrefix("en") ? "Wired" : "Other"
    }
}

enum Fmt {
    private static let formatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        f.allowsNonnumericFormatting = false // "0 bytes", not "Zero KB"
        return f
    }()
    static func bytes(_ b: UInt64) -> String { formatter.string(fromByteCount: Int64(clamping: b)) }
    static func rate(_ r: Double) -> String { bytes(UInt64(max(r, 0))) + "/s" }
    /// Short form for the menu bar: 950B, 1.2K, 34M.
    static func compact(_ r: Double) -> String {
        var v = max(r, 0)
        for unit in ["B", "K", "M", "G"] {
            if v < 1000 || unit == "G" { return v < 10 && unit != "B" ? String(format: "%.1f%@", v, unit) : "\(Int(v))\(unit)" }
            v /= 1000
        }
        return ""
    }
}
