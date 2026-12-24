import Foundation

public enum PeriodKind: String, CaseIterable, Identifiable {
    case day, week, month
    public var id: Self { self }
}

public enum Period {
    /// Current billing period. `resetDay` is the day of month (1...31, clamped to the month's length)
    /// or, for weeks, the weekday (1 = Sunday ... 7 = Saturday).
    public static func bounds(_ kind: PeriodKind, resetDay: Int, now: Date, calendar cal: Calendar = .current) -> (start: Date, end: Date) {
        let today = cal.startOfDay(for: now)
        switch kind {
        case .day:
            return (today, cal.date(byAdding: .day, value: 1, to: today)!)
        case .week:
            let target = (max(resetDay, 1) - 1) % 7 + 1
            let back = (cal.component(.weekday, from: today) - target + 7) % 7
            let start = cal.date(byAdding: .day, value: -back, to: today)!
            return (start, cal.date(byAdding: .day, value: 7, to: start)!)
        case .month:
            let firstOfMonth = cal.date(from: cal.dateComponents([.year, .month], from: today))!
            func anchor(_ offset: Int) -> Date {
                let first = cal.date(byAdding: .month, value: offset, to: firstOfMonth)!
                let days = cal.range(of: .day, in: .month, for: first)!.count
                return cal.date(byAdding: .day, value: min(max(resetDay, 1), days) - 1, to: first)!
            }
            let thisMonth = anchor(0)
            return today >= thisMonth ? (thisMonth, anchor(1)) : (anchor(-1), thisMonth)
        }
    }
}
