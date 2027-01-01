import Foundation

/// Last week's usage: two lines for a Mac notification, and a full report for the phone.
public struct WeeklySummary {
    public let title, body: String
    public let reportTitle, report: String

    /// The week to report on, or nil when there is nothing due: from 9:00 on the first day of a new week, once.
    /// `reported` is the start of the last week already covered.
    public static func due(now: Date, reported: Date, calendar cal: Calendar = .current) -> DateInterval? {
        let week = lastWeek(before: now, calendar: cal)
        guard week.start > reported, now >= cal.date(byAdding: .hour, value: 9, to: week.end)! else { return nil }
        return week
    }

    /// The last full calendar week before the one containing `now`.
    public static func lastWeek(before now: Date, calendar cal: Calendar = .current) -> DateInterval {
        let end = cal.dateInterval(of: .weekOfYear, for: now)!.start
        return DateInterval(start: cal.date(byAdding: .weekOfYear, value: -1, to: end)!, end: end)
    }

    /// nil when nothing was recorded that week. Weeks before `reliableSince`, or not recorded from their start, aren't compared with.
    public init?(store: Store, week: DateInterval, reliableSince: Date?, calendar cal: Calendar = .current, format: (UInt64) -> String) {
        let total = store.total(from: week.start, to: week.end).total
        guard total > 0 else { return nil }
        title = "Last week: \(format(total))"
        var parts: [String] = []
        let before = cal.date(byAdding: .weekOfYear, value: -1, to: week.start)!
        let previous = store.total(from: before, to: week.start).total
        if previous > 0, reliableSince.map({ before >= $0 }) ?? true, store.hasUsage(before: cal.date(byAdding: .day, value: 1, to: before)!) {
            let change = Int(((Double(total) / Double(previous) - 1) * 100).rounded())
            parts.append(abs(change) < 5 ? "About the same as the week before." : "\(abs(change))% \(change > 0 ? "more" : "less") than the week before.")
        }
        let top = store.apps(from: week.start, to: week.end).filter { $0.id != Sampler.other.id }.prefix(3)
        if !top.isEmpty { parts.append("Top apps: " + top.map { "\($0.name) \(format($0.usage.total))" }.joined(separator: ", ") + ".") }
        body = parts.joined(separator: " ")
        (reportTitle, report) = Self.fullReport(store: store, week: week, change: parts.first { !$0.hasPrefix("Top") }, calendar: cal, format: format)
    }

    /// Plain text, because the ntfy iPhone app shows no formatting. Names no networks.
    private static func fullReport(store: Store, week: DateInterval, change: String?, calendar cal: Calendar, format: (UInt64) -> String) -> (String, String) {
        func day(_ d: Date, _ pattern: String) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX"); f.calendar = cal; f.timeZone = cal.timeZone; f.dateFormat = pattern
            return f.string(from: d)
        }
        func short(_ s: String) -> String { s.count > 60 ? s.prefix(59) + "…" : s }
        let usage = store.total(from: week.start, to: week.end)
        var sections = [(["\(format(usage.total)) used", "↓ \(format(usage.bytesIn)) down, ↑ \(format(usage.bytesOut)) up"] + [change].compactMap { $0 }).joined(separator: "\n")]

        let used = Dictionary(store.buckets(from: week.start, to: week.end, byDay: true).map { (cal.startOfDay(for: $0.start), $0.usage.total) }, uniquingKeysWith: +)
        let days = (0..<7).map { cal.date(byAdding: .day, value: $0, to: week.start)! }
        let busiest = days.max { used[$0, default: 0] < used[$1, default: 0] }
        sections.append("DAY BY DAY\n" + days.map { "\(day($0, "EEE d MMM")): \(format(used[$0, default: 0]))\($0 == busiest ? " (busiest)" : "")" }.joined(separator: "\n"))

        let top = store.apps(from: week.start, to: week.end).filter { $0.id != Sampler.other.id }.prefix(5)
        if !top.isEmpty {
            sections.append("TOP APPS\n" + top.enumerated().map { i, a in
                "\(i + 1). \(short(a.name)): \(format(a.usage.total)) (\(Int((Double(a.usage.total) / Double(usage.total) * 100).rounded()))%)"
            }.joined(separator: "\n"))
        }

        let alerts = store.alerts(from: week.start, to: week.end)
        var lines = alerts.suffix(5).map { "\(day($0.date, "EEE HH:mm")) \(short($0.title))" }
        if alerts.count > 5 { lines.append("and \(alerts.count - 5) earlier") }
        sections.append("UNUSUAL ACTIVITY\n" + (lines.isEmpty ? "None" : lines.joined(separator: "\n")))

        let tests = store.speedTests().map(\.result).filter { $0.date >= week.start && $0.date < week.end }
        if !tests.isEmpty {
            func average(_ v: [Double]) -> Int { Int((v.reduce(0, +) / Double(v.count)).rounded()) }
            sections.append("INTERNET SPEED\n↓ \(average(tests.map(\.down))) Mbps, ↑ \(average(tests.map(\.up))) Mbps\n\(tests.count == 1 ? "From 1 test" : "Average of \(tests.count) tests")")
        }
        let last = cal.date(byAdding: .day, value: -1, to: week.end)!
        return ("Weekly internet report, \(day(week.start, "d MMM")) to \(day(last, "d MMM"))", sections.joined(separator: "\n\n"))
    }
}
