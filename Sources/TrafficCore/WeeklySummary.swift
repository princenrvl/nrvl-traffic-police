import Foundation

/// Last week's usage in two lines, for one notification a week.
public struct WeeklySummary {
    public let title, body: String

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
    }
}
