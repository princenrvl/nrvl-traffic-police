import SwiftUI
import Charts
import TrafficCore
import UniformTypeIdentifiers

enum Pane: String, CaseIterable, Identifiable {
    case overview = "Overview", live = "Live", history = "History", speed = "Speed Test", settings = "Settings", about = "About"
    var id: Self { self }
    var icon: String {
        switch self {
        case .overview: "gauge.medium"
        case .live: "waveform.path.ecg"
        case .history: "calendar"
        case .speed: "speedometer"
        case .settings: "gearshape"
        case .about: "info.circle"
        }
    }
}

struct MainView: View {
    // `-pane Settings` on the command line opens that pane (launch arguments become defaults).
    @State private var pane: Pane? = Pane(rawValue: UserDefaults.standard.string(forKey: "pane") ?? "") ?? .overview

    var body: some View {
        NavigationSplitView {
            List(Pane.allCases, selection: $pane) { p in
                Label { Text(p.rawValue) } icon: { Image(systemName: p.icon).foregroundStyle(.secondary) }
            }
            .navigationSplitViewColumnWidth(170)
        } detail: {
            switch pane ?? .overview {
            case .overview: OverviewView(openSettings: { pane = .settings })
            case .live: LiveView()
            case .history: HistoryView()
            case .speed: SpeedTestView()
            case .settings: SettingsView()
            case .about: AboutView()
            }
        }
        .navigationTitle("Traffic Police \(Updater.version)")
        .navigationSubtitle((pane ?? .overview).rawValue)
        .frame(minWidth: 820, minHeight: 560)
        .tint(Color.signal)
    }
}

// MARK: shared pieces

extension Color {
    /// Signal amber, the one accent. Brighter on dark backgrounds, deeper on light ones.
    static let signal = Color(nsColor: NSColor(name: nil) { a in
        a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.91, green: 0.64, blue: 0.24, alpha: 1)
            : NSColor(srgbRed: 0.72, green: 0.45, blue: 0.07, alpha: 1)
    })
    static let hairline = Color.primary.opacity(0.08)
    static let quietBar = Color.primary.opacity(0.16)
}

/// Raised surface with a hairline; every card on every screen.
struct Card<Content: View>: View {
    let title: String?
    let content: Content
    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title { Text(title).font(.headline.weight(.medium)) }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.hairline))
    }
}

/// The signature: download and upload as a fixed-width pair.
struct Flow: View {
    let usage: Usage
    var body: some View {
        Text("↓ \(Fmt.bytes(usage.bytesIn))   ↑ \(Fmt.bytes(usage.bytesOut))")
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(.secondary)
    }
}

struct LiveRate: View {
    @Environment(Monitor.self) private var m
    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(m.rateIn + m.rateOut > 1000 ? Color.signal : Color.primary.opacity(0.25))
                .frame(width: 6, height: 6)
            Text("↓ \(Fmt.rate(m.rateIn))   ↑ \(Fmt.rate(m.rateOut))")
                .font(.system(.callout, design: .monospaced))
        }
        .help("Current speed")
    }
}

struct StatTile: View {
    let title: String
    let usage: Usage
    var body: some View {
        Card {
            Stat(label: title, value: Fmt.bytes(usage.total)) { Flow(usage: usage) }
        }
    }
}

struct Stat<Footer: View>: View {
    let label: String
    let value: String
    @ViewBuilder let footer: Footer
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(value).font(.system(size: 28, weight: .medium)).monospacedDigit()
            footer
        }
    }
}

struct AppIcon: View {
    let bundlePath: String?
    var size: CGFloat = 16
    var body: some View {
        if let bundlePath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: bundlePath)).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "terminal").font(.system(size: size * 0.75)).frame(width: size, height: size).foregroundStyle(.secondary)
        }
    }
}

/// Ranked rows with a thin bar under each; only the leader carries the accent.
struct RankedRow<Leading: View>: View {
    let name: String
    let detail: String?
    let total: UInt64
    let fraction: Double
    let leads: Bool
    @ViewBuilder let leading: Leading
    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                leading
                Text(name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 12)
                if let detail { Text(detail).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary) }
                Text(Fmt.bytes(total)).monospacedDigit().frame(minWidth: 72, alignment: .trailing)
            }
            GeometryReader { g in
                Capsule().fill(leads ? Color.signal : Color.quietBar)
                    .frame(width: max(2, g.size.width * fraction))
            }
            .frame(height: 2)
            .padding(.leading, 24)
        }
    }
}

struct AppList: View {
    let apps: [AppUsage]
    var showFlow = true
    /// When set, clicking a row opens that app's detail for these dates.
    var range: (from: Date, to: Date)?
    @State private var opened: AppUsage?
    var body: some View {
        // Real apps lead; the unattributed remainder sits quietly at the end.
        let real = apps.filter { $0.id != Sampler.other.id }
        let ordered = real + apps.filter { $0.id == Sampler.other.id }
        let top = Double(max(real.first?.usage.total ?? ordered.first?.usage.total ?? 1, 1))
        VStack(spacing: 12) {
            ForEach(Array(ordered.enumerated()), id: \.element.id) { i, a in
                let row = RankedRow(name: a.name,
                          detail: showFlow ? "↓ \(Fmt.bytes(a.usage.bytesIn))  ↑ \(Fmt.bytes(a.usage.bytesOut))" : nil,
                          total: a.usage.total, fraction: min(1, Double(a.usage.total) / top), leads: i == 0 && !real.isEmpty) {
                    AppIcon(bundlePath: a.bundlePath)
                }
                if range != nil {
                    Button { opened = a } label: { row }.buttonStyle(RowButton()).help("Show details for \(a.name)")
                } else {
                    row.help(AppDetail.about(a) ?? a.name)
                }
            }
        }
        .sheet(item: $opened) { a in
            if let range { AppDetail(app: a, from: range.from, to: range.to) }
        }
    }
}

/// A whole row as a button, lit on hover so it reads as clickable.
struct RowButton: ButtonStyle {
    var on = false
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, on: on) }

    private struct Row: View {
        let configuration: Configuration
        let on: Bool
        @State private var hovering = false
        var body: some View {
            configuration.label
                .contentShape(Rectangle())
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(on ? Color.signal.opacity(0.18) : Color.primary.opacity(configuration.isPressed ? 0.1 : hovering ? 0.05 : 0))
                    .padding(-5))
                .onHover { hovering = $0 }
        }
    }
}

extension View {
    func bytesYAxis() -> some View {
        chartYAxis {
            AxisMarks { v in
                AxisGridLine().foregroundStyle(Color.hairline)
                AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.bytes(UInt64(abs(d)))).font(.system(.caption2, design: .monospaced)) } }
            }
        }
    }

    func directionColors() -> some View {
        chartForegroundStyleScale(["Download": Color.signal, "Upload": Color.primary.opacity(0.3)])
    }
}

struct UsageBars: View {
    let buckets: [Bucket]
    let unit: Calendar.Component
    var body: some View {
        Chart(buckets) { b in
            BarMark(x: .value("Time", b.start, unit: unit), y: .value("Bytes", Double(b.usage.bytesIn)))
                .foregroundStyle(by: .value("Direction", "Download"))
            BarMark(x: .value("Time", b.start, unit: unit), y: .value("Bytes", Double(b.usage.bytesOut)))
                .foregroundStyle(by: .value("Direction", "Upload"))
        }
        .bytesYAxis()
        .directionColors()
    }
}

/// Download above the line, upload below; the selected day, or today, at full strength.
struct MirroredDays: View {
    let days: [Bucket]
    let today: Date
    var selected: Date?

    var body: some View {
        let cal = Calendar.current
        Chart {
            ForEach(days) { b in
                let strong = cal.isDate(b.start, inSameDayAs: selected ?? today)
                BarMark(x: .value("Day", b.start, unit: .day), y: .value("Bytes", Double(b.usage.bytesIn)), width: .ratio(0.6))
                    .foregroundStyle(Color.signal.opacity(strong ? 1 : 0.5))
                BarMark(x: .value("Day", b.start, unit: .day), y: .value("Bytes", -Double(b.usage.bytesOut)), width: .ratio(0.6))
                    .foregroundStyle(Color.primary.opacity(strong ? 0.45 : 0.2))
            }
            RuleMark(y: .value("Zero", 0)).foregroundStyle(Color.primary.opacity(0.2)).lineStyle(StrokeStyle(lineWidth: 1))
        }
        .bytesYAxis()
        .chartYScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: days.count > 14 ? 7 : 1)) { v in
                AxisValueLabel {
                    if let d = v.as(Date.self) {
                        Text(d, format: .dateTime.day().month(.abbreviated)).font(.system(.caption2, design: .monospaced))
                    }
                }
            }
        }
    }

    /// Fit the scale to the data: uploads are usually small, so they get only the room they need.
    private var domain: ClosedRange<Double> {
        let down = Double(days.map(\.usage.bytesIn).max() ?? 0)
        let up = Double(days.map(\.usage.bytesOut).max() ?? 0)
        let top = max(down, 1_000_000) * 1.1
        return -max(up * 1.1, top * 0.15)...top
    }

    /// One bucket per day in [from, to), zero where nothing was recorded.
    static func fill(_ buckets: [Bucket], from: Date, to: Date, calendar cal: Calendar = .current) -> [Bucket] {
        let byDay = Dictionary(buckets.map { (cal.startOfDay(for: $0.start), $0.usage) }, uniquingKeysWith: { a, _ in a })
        var out: [Bucket] = []
        var d = cal.startOfDay(for: from)
        while d < to {
            out.append(Bucket(start: d, usage: byDay[d] ?? Usage()))
            d = cal.date(byAdding: .day, value: 1, to: d)!
        }
        return out
    }
}

// MARK: Overview

struct OverviewView: View {
    @Environment(Monitor.self) private var m
    let openSettings: () -> Void
    @State private var day: Date?
    @State private var network: String?
    @State private var hovered: Date?

    var body: some View {
        let _ = m.revision
        let cal = Calendar.current
        let now = Date()
        let s = m.settings
        let (start, end) = m.periodBounds
        let todayStart = cal.startOfDay(for: now)
        let daysLeft = max(0, cal.dateComponents([.day], from: todayStart, to: end).day ?? 0)
        // A one-day period would chart a single bar, so the day view looks back two weeks.
        let chartStart = s.capPeriod == .day ? cal.date(byAdding: .day, value: -13, to: start)! : start
        let days = MirroredDays.fill(m.store.buckets(from: chartStart, to: end, byDay: true), from: chartStart, to: end)
        // Average over days actually tracked this period, not days before the app was installed.
        let trackedFrom = max(start, days.first { $0.usage.total > 0 }?.start ?? todayStart)
        let daysIn = max(1, (cal.dateComponents([.day], from: trackedFrom, to: todayStart).day ?? 0) + 1)
        // Clicking a day or a network narrows both lists.
        let from = day ?? start
        let to = day.map { cal.date(byAdding: .day, value: 1, to: $0)! } ?? end
        let networks = m.store.networks()
            .map { ($0, m.store.total(from: from, to: to, network: $0).total) }
            .filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }
        let apps = day == nil && network == nil ? m.periodApps : m.store.apps(from: from, to: to, network: network)
        let shown = (hovered ?? day).flatMap { d in days.first { cal.isDate($0.start, inSameDayAs: d) } }

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(Self.title(s.capPeriod, start: start, end: end)).font(.system(size: 26, weight: .medium))
                        Text(Self.subtitle(s.capPeriod, start: start, end: end, daysLeft: daysLeft)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    LiveRate()
                }

                HStack(alignment: .top, spacing: 16) {
                    Card { Stat(label: "This \(s.capPeriod.rawValue)", value: Fmt.bytes(m.period.total)) { Flow(usage: m.period) } }
                        .frame(minWidth: 260, maxWidth: .infinity)
                    Card { Stat(label: "Today", value: Fmt.bytes(m.today.total)) { Flow(usage: m.today) } }
                        .frame(width: 220)
                    if s.capPeriod != .day {
                        Card {
                            Stat(label: "Daily average", value: Fmt.bytes(m.period.total / UInt64(daysIn))) {
                                Text("Over \(daysIn) tracked \(daysIn == 1 ? "day" : "days")").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 200)
                    }
                    if s.capEnabled, s.capBytes > 0 { capCard(s) }
                    else {
                        Card {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Data cap").foregroundStyle(.secondary)
                                Text("Get a warning before you run out").font(.callout)
                                Button("Set a cap…", action: openSettings)
                            }
                        }
                        .frame(width: 200)
                    }
                }

                Card {
                    HStack {
                        Text("Traffic per day").font(.headline.weight(.medium))
                        if let shown {
                            Text(shown.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))).foregroundStyle(.secondary)
                            Flow(usage: shown.usage)
                        } else {
                            Text("Click a day to see what used it").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        legend("Download", Color.signal)
                        legend("Upload", Color.primary.opacity(0.3))
                    }
                    MirroredDays(days: days, today: now, selected: day)
                        .modifier(ChartPointer(hovered: $hovered) { d in
                            let clicked = cal.startOfDay(for: d)
                            day = day == clicked ? nil : clicked
                        })
                        .frame(height: 260)
                }

                if day != nil || network != nil {
                    HStack(spacing: 8) {
                        Text("Showing").foregroundStyle(.secondary)
                        if let day { chip(day.formatted(.dateTime.weekday(.wide).day().month(.wide))) { self.day = nil } }
                        if let network { chip(Self.networkLabel(network)) { self.network = nil } }
                    }
                }

                HStack(alignment: .top, spacing: 16) {
                    Card("Top apps") {
                        if apps.isEmpty { Text("No traffic recorded").foregroundStyle(.secondary) }
                        else { AppList(apps: Array(apps.prefix(8)), range: (from, to)) }
                    }
                    Card("By network") {
                        if networks.isEmpty { Text("No traffic recorded yet").foregroundStyle(.secondary) }
                        else {
                            let top = Double(max(networks[0].1, 1))
                            VStack(spacing: 12) {
                                ForEach(Array(networks.enumerated()), id: \.element.0) { i, n in
                                    Button { network = network == n.0 ? nil : n.0 } label: {
                                    RankedRow(name: Self.networkLabel(n.0), detail: nil, total: n.1, fraction: Double(n.1) / top, leads: i == 0) {
                                        Image(systemName: Self.networkIcon(n.0)).font(.system(size: 12))
                                            .frame(width: 16, height: 16).foregroundStyle(.secondary)
                                    }
                                    }
                                    .buttonStyle(RowButton(on: network == n.0))
                                    .help("Show only apps on this network")
                                }
                            }
                            if let since = m.countingNoteDate, from < since, networks.contains(where: { $0.0 == "Offline" }) {
                                Text("“No connection” was recorded while this Mac slept. Before \(since.formatted(.dateTime.day().month(.abbreviated))) it was mostly a counting error, not real usage.")
                                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(width: 300)
                }
            }
            .padding(24)
            .frame(maxWidth: 1280, alignment: .leading)
        }
    }

    private func capCard(_ s: Settings) -> some View {
        let frac = Double(m.period.total) / Double(s.capBytes)
        let left = s.capBytes > m.period.total ? s.capBytes - m.period.total : 0
        return Card {
            Stat(label: "Data cap", value: "\(Int(frac * 100))%") {
                ProgressView(value: min(frac, 1)).tint(frac >= 1 ? .red : Color.signal)
                Text("\(Fmt.bytes(left)) left of \(Fmt.bytes(s.capBytes))").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(width: 240)
    }

    private func chip(_ text: String, clear: @escaping () -> Void) -> some View {
        Button(action: clear) { Label(text, systemImage: "xmark.circle.fill").labelStyle(.titleAndIcon) }
            .help("Remove this filter")
    }

    private func legend(_ name: String, _ color: Color) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.leading, 12)
    }

    static func title(_ kind: PeriodKind, start: Date, end: Date) -> String {
        switch kind {
        case .day: return start.formatted(.dateTime.weekday(.wide).day().month(.wide))
        case .week: return "Week of \(start.formatted(.dateTime.day().month(.wide)))"
        case .month:
            return Calendar.current.component(.day, from: start) == 1
                ? start.formatted(.dateTime.month(.wide).year())
                : "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.addingTimeInterval(-1).formatted(.dateTime.day().month(.abbreviated)))"
        }
    }

    static func subtitle(_ kind: PeriodKind, start: Date, end: Date, daysLeft: Int) -> String {
        if kind == .day { return "Resets at midnight" }
        let range = "\(start.formatted(.dateTime.day().month(.abbreviated))) – \(end.addingTimeInterval(-1).formatted(.dateTime.day().month(.abbreviated)))"
        return "\(range) · \(daysLeft) \(daysLeft == 1 ? "day" : "days") left"
    }

    static func networkLabel(_ name: String) -> String { name == "Offline" ? "No connection" : name }

    static func networkIcon(_ name: String) -> String {
        switch name {
        case "Wired": "cable.connector"
        case "Offline": "wifi.slash"
        case "Other", "Unknown": "network"
        default: "wifi"
        }
    }
}

// MARK: Live

struct LiveView: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        let now = Date()
        let recent = m.store.apps(from: now.addingTimeInterval(-600), to: now, minuteLevel: true)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 24) {
                    Label(Fmt.rate(m.rateIn), systemImage: "arrow.down")
                    Label(Fmt.rate(m.rateOut), systemImage: "arrow.up")
                }
                .font(.title2.monospacedDigit())
                GroupBox("Last 10 minutes") {
                    Chart(m.live) { p in
                        LineMark(x: .value("Time", p.date), y: .value("Rate", p.down))
                            .foregroundStyle(by: .value("Direction", "Download"))
                        LineMark(x: .value("Time", p.date), y: .value("Rate", p.up))
                            .foregroundStyle(by: .value("Direction", "Upload"))
                    }
                    .chartYAxis {
                        AxisMarks { v in
                            AxisGridLine().foregroundStyle(Color.hairline)
                            AxisValueLabel { if let d = v.as(Double.self) { Text(Fmt.rate(d)).font(.system(.caption2, design: .monospaced)) } }
                        }
                    }
                    .directionColors()
                    .frame(height: 220).padding(.top, 6)
                }
                GroupBox("Apps active in the last 10 minutes") {
                    if recent.isEmpty { Text("Nothing yet.").foregroundStyle(.secondary) }
                    else { AppList(apps: Array(recent.prefix(15)), range: (Calendar.current.startOfDay(for: now), now)).padding(6) }
                }
            }
            .padding()
        }
    }
}

// MARK: History

struct HistoryView: View {
    @Environment(Monitor.self) private var m
    @State private var from = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date()))!
    @State private var to = Date()
    @State private var network: String?
    @State private var picked: Date?
    @State private var showExport = false
    @State private var hovered: Date?
    @State private var search = ""

    var body: some View {
        let _ = m.revision
        let cal = Calendar.current
        let start = cal.startOfDay(for: min(from, to))
        let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: max(from, to)))!
        let days = cal.dateComponents([.day], from: start, to: end).day ?? 1
        let byDay = days > 2
        let total = m.store.total(from: start, to: end, network: network)
        let buckets = m.store.buckets(from: start, to: end, network: network, byDay: byDay)
        let all = m.store.apps(from: start, to: end, network: network)
        let apps = search.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(search) }
        let shown = hovered.flatMap { d in buckets.last { $0.start <= d } }

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    DatePicker("From", selection: $from, displayedComponents: .date)
                    DatePicker("To", selection: $to, displayedComponents: .date)
                    Menu("Range") {
                        Button("Today") { setRange(0) }
                        Button("Last 7 days") { setRange(6) }
                        Button("Last 30 days") { setRange(29) }
                        Button("This \(m.settings.capPeriod.rawValue)") {
                            from = m.periodBounds.start
                            to = m.periodBounds.end.addingTimeInterval(-1)
                        }
                    }
                    .fixedSize()
                    Picker("Network", selection: $network) {
                        Text("All networks").tag(String?.none)
                        ForEach(m.store.networks(), id: \.self) { Text(OverviewView.networkLabel($0)).tag(String?.some($0)) }
                    }
                    .fixedSize()
                    Spacer()
                    Button("Export…") { showExport = true }
                }
                if let since = m.countingNoteDate, start < since {
                    Text("Counting improved on \(since.formatted(.dateTime.day().month(.abbreviated).year())). Earlier totals may be too high, and WebKit was not split by app.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                StatTile(title: "\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))", usage: total)
                GroupBox(byDay ? "Per day — click a bar to see that day by hour" : "Per hour") {
                    if buckets.isEmpty { Text("No traffic in this range.").foregroundStyle(.secondary).frame(height: 200) }
                    else {
                        HStack {
                            if let shown {
                                Text(shown.start.formatted(byDay ? .dateTime.weekday(.abbreviated).day().month(.abbreviated) : .dateTime.day().month(.abbreviated).hour().minute()))
                                    .font(.caption)
                                Flow(usage: shown.usage)
                            } else { Text("Point at a bar for its numbers").font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                        }
                        .padding(.top, 6)
                        UsageBars(buckets: buckets, unit: byDay ? .day : .hour)
                            .modifier(ChartPointer(hovered: $hovered) { picked = $0 })
                            .frame(height: 200)
                    }
                }
                if days <= 62 {
                    GroupBox("Hour by day") { Heatmap(cells: m.store.heatmap(from: start, to: end, network: network)).padding(.top, 6) }
                }
                GroupBox("Apps") {
                    TextField("Find an app", text: $search).textFieldStyle(.roundedBorder).padding(6)
                    if apps.isEmpty { Text(search.isEmpty ? "No apps in this range." : "No app matches “\(search)”.").foregroundStyle(.secondary).padding(6) }
                    else { AppList(apps: apps, range: (start, end)).padding(6) }
                }
            }
            .padding()
        }
        .onChange(of: picked) { _, d in
            guard let d, byDay else { return }
            from = d; to = d; picked = nil
        }
        .sheet(isPresented: $showExport) { ExportSheet(from: start, to: end) }
    }

    private func setRange(_ daysBack: Int) {
        to = Date()
        from = Calendar.current.date(byAdding: .day, value: -daysBack, to: Calendar.current.startOfDay(for: to))!
    }
}

struct Heatmap: View {
    let cells: [HeatCell]
    var body: some View {
        let rows = Set(cells.map(\.day)).count
        if cells.isEmpty { Text("No data.").foregroundStyle(.secondary) }
        else {
            Chart(cells, id: \.self) { c in
                RectangleMark(xStart: .value("Hour", c.hour), xEnd: .value("Hour", c.hour + 1),
                              y: .value("Day", c.day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))))
                    .foregroundStyle(by: .value("Bytes", Double(c.bytes)))
            }
            .chartForegroundStyleScale(range: Gradient(colors: [Color.signal.opacity(0.12), Color.signal]))
            .chartXScale(domain: 0...24)
            .chartXAxis { AxisMarks(values: Array(stride(from: 0, through: 24, by: 3))) }
            .chartLegend(.hidden)
            .frame(height: CGFloat(max(rows, 2)) * 22 + 30)
        }
    }
}

struct ExportSheet: View {
    @Environment(Monitor.self) private var m
    @Environment(\.dismiss) private var dismiss
    let from: Date
    let to: Date
    @State private var granularity: Granularity = .hour
    @State private var json = false
    @State private var error: String?

    var body: some View {
        Form {
            Text("Export \(from.formatted(date: .abbreviated, time: .omitted)) – \(to.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))")
                .font(.headline)
            Picker("Granularity", selection: $granularity) {
                ForEach(Granularity.allCases) { Text($0.rawValue.capitalized).tag($0) }
            }
            if granularity == .minute {
                Text("Minute detail covers the last \(m.settings.retentionDays) days.").font(.caption).foregroundStyle(.secondary)
            }
            Picker("Format", selection: $json) {
                Text("CSV").tag(false)
                Text("JSON").tag(true)
            }
            .pickerStyle(.segmented)
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Save…") { save() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(width: 380)
    }

    private func save() {
        let rows = m.store.export(from: from, to: to, granularity: granularity)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "traffic-\(granularity.rawValue).\(json ? "json" : "csv")"
        panel.allowedContentTypes = [json ? .json : .commaSeparatedText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try (json ? Exporter.json(rows) : Exporter.csv(rows)).write(to: url)
            dismiss()
        } catch {
            self.error = "Could not save: \(error.localizedDescription)"
        }
    }
}

// MARK: Settings

struct SettingsView: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        @Bindable var s = m.settings
        Form {
            Section("Menu bar") {
                Picker("Show", selection: $s.menuBarMode) {
                    ForEach(MenuBarMode.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            Section("Data cap") {
                Toggle("Track a data cap", isOn: $s.capEnabled)
                TextField("Cap (GB)", value: $s.capGB, format: .number)
                Picker("Period", selection: $s.capPeriod) {
                    ForEach(PeriodKind.allCases) { Text($0.rawValue.capitalized).tag($0) }
                }
                switch s.capPeriod {
                case .month:
                    Stepper("Resets on day \(s.resetDay) of the month", value: $s.resetDay, in: 1...31)
                case .week:
                    Picker("Resets on", selection: $s.resetDay) {
                        ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                    }
                case .day:
                    EmptyView()
                }
                Toggle("Notify at 80%", isOn: $s.alert80)
                Toggle("Notify at 100%", isOn: $s.alert100)
                Stepper(s.customAlert == 0 ? "Custom alert: off" : "Custom alert at \(s.customAlert)%", value: $s.customAlert, in: 0...200, step: 5)
                Text("The cap counts this Mac's traffic only").font(.caption).foregroundStyle(.secondary)
            }
            .onChange(of: s.capPeriod) { _, p in if p == .week { s.resetDay = min(s.resetDay, 7) } }
            Section("Unusual uploads") {
                Toggle("Alert when an app suddenly uploads a lot", isOn: $s.anomalyEnabled)
                Stepper("At least \(Int(s.anomalyMB)) MB in a minute", value: $s.anomalyMB, in: 5...2000, step: 5)
            }
            Section("Hotspot") {
                Toggle("Alert when an app uses a lot on a phone hotspot", isOn: $s.hotspotEnabled)
                Stepper("At \(Int(s.hotspotMB)) MB, then each time it doubles", value: $s.hotspotMB, in: 10...5000, step: 10)
                if m.hotspotDetected {
                    LabeledContent("“\(OverviewView.networkLabel(m.network))”", value: "Recognised as a hotspot")
                } else if m.network != "Offline" {
                    Toggle("Treat “\(m.network)” as a hotspot", isOn: Binding(
                        get: { s.hotspotNetworks.contains(m.network) },
                        set: { on in s.hotspotNetworks.removeAll { $0 == m.network }; if on { s.hotspotNetworks.append(m.network) } }))
                    if ["Wi-Fi", "Wired", "Other"].contains(m.network) {
                        Text("Traffic Police can't see this network's own name, so this covers every connection it shows as “\(m.network)”")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text("iPhone hotspots are recognised by themselves. Some Android ones aren't: connect to it, then turn it on here").font(.caption).foregroundStyle(.secondary)
            }
            Section("Weekly summary") {
                Toggle("Send a summary at the start of each week", isOn: $s.weeklyEnabled)
                if let w = m.weeklySummary() {
                    Text("\(w.title). \(w.body)").font(.callout).foregroundStyle(.secondary)
                    Button("Send It Now") { m.notify(w.title, w.body) }
                } else {
                    Text("Your first summary comes after a full week").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("iPhone or Android (ntfy)") {
                Toggle("Send alerts and a full weekly report to my phone", isOn: Binding(get: { s.phoneEnabled }, set: { m.setPhone($0) }))
                if s.phoneEnabled {
                    HStack {
                        TextField("Topic", text: $s.phoneTopic).autocorrectionDisabled()
                        Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s.phoneTopic, forType: .string) }
                    }
                    Text(Ntfy.isValid(topic: s.phoneTopic) ? "In the ntfy app, tap +, enter this topic and subscribe" : "Use only letters, numbers, - and _")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Send a Test") { Task { await m.sendToPhone("Traffic Police is connected", "Alerts and your weekly report will arrive here.", tag: "white_check_mark") } }
                        Button("Send Last Week's Report") {
                            if let w = m.weeklySummary() { Task { await m.sendToPhone(w.reportTitle, w.report, tag: "bar_chart") } }
                        }
                        .disabled(m.weeklySummary() == nil)
                    }
                    .disabled(!Ntfy.isValid(topic: s.phoneTopic))
                    if !m.phoneStatus.isEmpty { Text(m.phoneStatus).font(.callout).foregroundStyle(.secondary) }
                }
                Text("Messages include app names and data amounts, and pass through ntfy.sh. Anyone who knows the topic can read them, so keep it private. Network names are never sent")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { m.login.enabled }, set: { m.login.set($0) }))
                if m.login.needsApproval {
                    HStack {
                        Text("Allow Traffic Police in Login Items to finish").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items") { m.login.openSettings() }
                    }
                }
                if let e = m.login.error { Text(e).font(.caption).foregroundStyle(.red) }
            }
            Section("Wi-Fi networks") {
                LabeledContent("Current network", value: m.network)
                LabeledContent("Location access", value: m.location.summary)
                Text("macOS only reveals Wi-Fi names to apps with Location access. Without it, Wi-Fi shows as \"Wi-Fi\"")
                    .font(.caption).foregroundStyle(.secondary)
                if !m.location.granted {
                    Button(m.location.status == .notDetermined ? "Allow Location access…" : "Open Location settings…") { m.location.request() }
                }
            }
            Section("Storage") {
                Stepper("Keep minute detail for \(s.retentionDays) days", value: $s.retentionDays, in: 7...90)
                Text("History is kept on this Mac for 3 months, then deleted. To keep older records, export them from History").font(.caption).foregroundStyle(.secondary)
                Button("Show database in Finder") { NSWorkspace.shared.activateFileViewerSelecting([m.dbURL]) }
            }
        }
        .formStyle(.grouped)
        .onChange(of: s.capPeriod) { m.refresh() }
        .onChange(of: s.resetDay) { m.refresh() }
        .onChange(of: s.capGB) { m.refresh() }
    }
}

// MARK: About

struct AboutView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            Text("Traffic Police").font(.title2.weight(.semibold))
            Text("Version \(Updater.version)").font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            Text("Shows which apps on this Mac use the internet, how much, and how close you are to your data cap")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 360)
            HStack {
                UpdateButton()
                Link("View on GitHub", destination: Updater.repo).buttonStyle(.bordered)
            }
            .padding(.top, 4)
            VStack(spacing: 4) {
                Text("An NRVL Apps Product").font(.title3.weight(.semibold))
                Text("Created by NRVL in NRVL Labs").foregroundStyle(.secondary)
                Link("Free and open source under the MIT License", destination: Updater.repo.appendingPathComponent("blob/main/LICENSE"))
                    .font(.callout).padding(.top, 6)
            }
            .frame(width: 360)
            .padding(.vertical, 18)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.signal.opacity(0.1)))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.signal.opacity(0.35)))
            .padding(.vertical, 8)
            Text("Usage data stays on this Mac. The app contacts GitHub only to check for and download updates")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
