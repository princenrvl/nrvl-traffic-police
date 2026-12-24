import Charts
import SwiftUI
import TrafficCore

/// Everything known about one app in a date range. Opened by clicking its row.
struct AppDetail: View {
    @Environment(Monitor.self) private var m
    @Environment(\.dismiss) private var dismiss
    let app: AppUsage
    let from: Date
    let to: Date

    var body: some View {
        let byDay = to.timeIntervalSince(from) > 2 * 86400
        let total = m.store.total(from: from, to: to, apps: app.ids)
        let networks = m.store.networks()
            .map { ($0, m.store.total(from: from, to: to, network: $0, apps: app.ids).total) }
            .filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }

        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                AppIcon(bundlePath: app.bundlePath, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).font(.title3.weight(.medium))
                    Text("\(from.formatted(date: .abbreviated, time: .omitted)) – \(to.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(Fmt.bytes(total.total)).font(.title3.weight(.medium)).monospacedDigit()
                    Flow(usage: total)
                }
            }
            if let about = Self.about(app) { Text(about).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            UsageBars(buckets: m.store.buckets(from: from, to: to, apps: app.ids, byDay: byDay), unit: byDay ? .day : .hour)
                .frame(height: 180)
            if !networks.isEmpty {
                VStack(spacing: 8) {
                    ForEach(networks, id: \.0) { n in
                        HStack {
                            Label(OverviewView.networkLabel(n.0), systemImage: OverviewView.networkIcon(n.0))
                            Spacer()
                            Text(Fmt.bytes(n.1)).monospacedDigit()
                        }
                    }
                }
                .font(.callout)
            }
            HStack {
                if app.id.hasPrefix("/") {
                    let file = URL(fileURLWithPath: app.bundlePath ?? app.id)
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                        .disabled(!FileManager.default.fileExists(atPath: file.path))
                        .help(app.ids.joined(separator: "\n"))
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    /// Plain words for rows that aren't an app the user installed.
    static func about(_ app: AppUsage) -> String? {
        if app.id == Sampler.other.id { return "Traffic that crossed the network but couldn't be matched to an app: connections too short to catch, and the overhead of sending data." }
        if app.id.contains("/WebKit.framework/") { return "macOS loads web pages for Safari, Mail, Outlook and others in one shared helper, com.apple.WebKit.Networking. This traffic was recorded before Traffic Police could tell which app it was for, or its owner couldn't be found." }
        if app.name.hasSuffix("(macOS)") { return "Part of macOS. Its real name is \((app.id as NSString).lastPathComponent)." }
        if app.name.hasSuffix("(Node.js)") || app.name.hasSuffix("(Python)") { return "This app does some of its work through its own copy of \(app.name.hasSuffix("(Python)") ? "Python" : "Node.js")." }
        if app.name == "Node.js" || app.name == "Python" { return "Runs scripts for other tools. Traffic Police can't tell which script used this data." }
        return nil
    }
}

/// Reads the date under the pointer on a time chart: hovering reports it, clicking picks it.
struct ChartPointer: ViewModifier {
    @Binding var hovered: Date?
    let pick: ((Date) -> Void)?

    func body(content: Content) -> some View {
        content.chartOverlay { proxy in
            GeometryReader { g in
                let date = { (p: CGPoint) -> Date? in
                    guard let frame = proxy.plotFrame.map({ g[$0] }), frame.contains(p) else { return nil }
                    return proxy.value(atX: p.x - frame.minX)
                }
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        if case .active(let p) = phase { hovered = date(p) } else { hovered = nil }
                    }
                    .onTapGesture { p in if let d = date(p) { pick?(d) } }
            }
        }
    }
}
