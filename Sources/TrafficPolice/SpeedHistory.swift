import Charts
import SwiftUI
import TrafficCore

/// Past speed tests: a chart, and rows that reopen each result card.
struct SpeedHistory: View {
    private let tester = SpeedTester.shared
    @State private var hovered: Date?
    @State private var confirmClear = false
    @State private var showAll = false

    var body: some View {
        let tests = tester.history
        if !tests.isEmpty {
            Card {
                HStack(spacing: 12) {
                    Text("Speed history").font(.headline.weight(.medium))
                    Text(caption(tests)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    Button("Clear…") { confirmClear = true }
                }
                if tests.count > 1 { chart(tests) }
                VStack(spacing: 12) {
                    ForEach(showAll ? tests : Array(tests.prefix(5))) { row($0) }
                }
                if tests.count > 5 { Button(showAll ? "Show Fewer" : "Show All \(tests.count)") { showAll.toggle() } }
            }
            .confirmationDialog("Delete all saved speed tests?", isPresented: $confirmClear) {
                Button("Delete All", role: .destructive) { tester.delete(nil) }
            } message: { Text("This can't be undone.") }
        }
    }

    /// The test nearest the pointer, or the average.
    private func caption(_ tests: [SpeedRecord]) -> String {
        func pair(_ d: Double, _ u: Double) -> String { "↓ \(Fmt.speed(d).value) \(Fmt.speed(d).unit)   ↑ \(Fmt.speed(u).value) \(Fmt.speed(u).unit)" }
        if let hovered, let t = tests.min(by: { abs($0.id.timeIntervalSince(hovered)) < abs($1.id.timeIntervalSince(hovered)) }) {
            return "\(t.id.formatted(date: .abbreviated, time: .shortened))   \(pair(t.result.down, t.result.up))"
        }
        let n = Double(tests.count)
        return "Average   " + pair(tests.map(\.result.down).reduce(0, +) / n, tests.map(\.result.up).reduce(0, +) / n)
    }

    private func chart(_ tests: [SpeedRecord]) -> some View {
        Chart(tests) { t in
            ForEach([("Download", t.result.down), ("Upload", t.result.up)], id: \.0) { name, mbps in
                LineMark(x: .value("Time", t.id), y: .value("Mbps", mbps)).foregroundStyle(by: .value("Direction", name))
                PointMark(x: .value("Time", t.id), y: .value("Mbps", mbps)).foregroundStyle(by: .value("Direction", name)).symbolSize(28)
            }
        }
        .directionColors()
        .chartYAxisLabel("Mbps")
        .modifier(ChartPointer(hovered: $hovered, pick: nil))
        .frame(height: 170)
    }

    private func row(_ t: SpeedRecord) -> some View {
        Button { tester.show(t.result) } label: {
            HStack(spacing: 12) {
                Text(t.id.formatted(date: .abbreviated, time: .shortened)).frame(width: 180, alignment: .leading)
                Label(OverviewView.networkLabel(t.network), systemImage: OverviewView.networkIcon(t.network)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                Text("↓ \(Fmt.speed(t.result.down).value) \(Fmt.speed(t.result.down).unit)").frame(minWidth: 90, alignment: .trailing)
                Text("↑ \(Fmt.speed(t.result.up).value) \(Fmt.speed(t.result.up).unit)").frame(minWidth: 90, alignment: .trailing)
            }
            .monospacedDigit()
        }
        .buttonStyle(RowButton())
        .help("Show this result's card")
        .contextMenu { Button("Delete This Test") { tester.delete(t.id) } }
    }
}
