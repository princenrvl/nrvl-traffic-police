import Foundation
import SQLite3

public struct Usage: Hashable {
    public var bytesIn: UInt64 = 0
    public var bytesOut: UInt64 = 0
    public var total: UInt64 { bytesIn + bytesOut }
    public init(bytesIn: UInt64 = 0, bytesOut: UInt64 = 0) { self.bytesIn = bytesIn; self.bytesOut = bytesOut }
}

public struct AppUsage: Identifiable, Hashable {
    public let id: String
    public let name: String
    public let bundlePath: String?
    public let usage: Usage
}

public struct Bucket: Identifiable, Hashable {
    public var id: Date { start }
    public let start: Date
    public let usage: Usage
    public init(start: Date, usage: Usage) { self.start = start; self.usage = usage }
}

public struct HeatCell: Hashable {
    public let day: Date
    public let hour: Int
    public let bytes: UInt64
}

public enum Granularity: String, CaseIterable, Identifiable {
    case minute, hour, day, month
    public var id: Self { self }
}

public struct ExportRow: Codable, Equatable {
    public let period: String
    public let app: String
    public let network: String
    public let bytesIn: UInt64
    public let bytesOut: UInt64
}

public enum StoreError: Error { case open(String), sql(String) }

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Usage history in SQLite. Two tables: per-minute rows (pruned after N days) and per-hour rows (kept).
/// Hour keys are local wall-clock YYYYMMDDHH, so day and month boundaries line up in any time zone
/// (including half-hour ones like IST).
public final class Store {
    private var db: OpaquePointer?
    private let cal: Calendar
    private var knownApps = Set<String>()

    public init(path: String, calendar: Calendar = .current) throws {
        cal = calendar
        guard sqlite3_open(path, &db) == SQLITE_OK else { throw StoreError.open(path) }
        try exec("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE IF NOT EXISTS apps(id TEXT PRIMARY KEY, name TEXT NOT NULL, bundle_path TEXT);
            CREATE TABLE IF NOT EXISTS minute_usage(minute INTEGER, app TEXT, ssid TEXT, bytes_in INTEGER, bytes_out INTEGER,
                PRIMARY KEY(minute, app, ssid)) WITHOUT ROWID;
            CREATE TABLE IF NOT EXISTS hour_usage(hour INTEGER, app TEXT, ssid TEXT, bytes_in INTEGER, bytes_out INTEGER,
                PRIMARY KEY(hour, app, ssid)) WITHOUT ROWID;
            """)
    }

    deinit { sqlite3_close(db) }

    // MARK: writing

    public func record(at date: Date, network: String, rows: [(AppIdentity, UInt64, UInt64)]) {
        guard !rows.isEmpty else { return }
        let minute = Int64(date.timeIntervalSince1970 / 60), hour = hourKey(date)
        try? exec("BEGIN")
        for (app, i, o) in rows {
            if !knownApps.contains(app.id) {
                run("INSERT INTO apps(id,name,bundle_path) VALUES(?1,?2,?3) ON CONFLICT(id) DO UPDATE SET name=excluded.name, bundle_path=excluded.bundle_path",
                    [app.id, app.name, app.bundlePath])
                knownApps.insert(app.id)
            }
            for (table, key) in [("minute_usage(minute", minute), ("hour_usage(hour", hour)] {
                run("INSERT INTO \(table),app,ssid,bytes_in,bytes_out) VALUES(?1,?2,?3,?4,?5) ON CONFLICT DO UPDATE SET bytes_in=bytes_in+excluded.bytes_in, bytes_out=bytes_out+excluded.bytes_out",
                    [key, app.id, network, i, o])
            }
        }
        try? exec("COMMIT")
    }

    public func pruneMinutes(keepDays: Int, now: Date = Date()) {
        run("DELETE FROM minute_usage WHERE minute < ?1", [Int64(now.timeIntervalSince1970 / 60) - Int64(keepDays) * 1440])
    }

    // MARK: reading. Ranges are [from, to).

    public func total(from: Date, to: Date, network: String? = nil) -> Usage {
        var u = Usage()
        run("SELECT COALESCE(SUM(bytes_in),0), COALESCE(SUM(bytes_out),0) FROM hour_usage WHERE hour BETWEEN ?1 AND ?2 AND (?3 IS NULL OR ssid=?3)",
            hourRange(from, to) + [network]) { st in u = Usage(bytesIn: Self.u64(st, 0), bytesOut: Self.u64(st, 1)) }
        return u
    }

    /// Whether anything was recorded in an hour before the one containing `date`.
    public func hasUsage(before date: Date) -> Bool {
        var found = false
        run("SELECT 1 FROM hour_usage WHERE hour < ?1 LIMIT 1", [hourKey(date)]) { _ in found = true }
        return found
    }

    /// Per-app totals, biggest first. `minuteLevel` reads the minute table (for windows shorter than an hour).
    public func apps(from: Date, to: Date, network: String? = nil, minuteLevel: Bool = false) -> [AppUsage] {
        let (table, col, range): (String, String, [Any?]) = minuteLevel
            ? ("minute_usage", "minute", [Int64(from.timeIntervalSince1970 / 60), Int64(to.timeIntervalSince1970 / 60)])
            : ("hour_usage", "hour", hourRange(from, to))
        var out: [AppUsage] = []
        run("""
            SELECT a.id, a.name, a.bundle_path, SUM(u.bytes_in), SUM(u.bytes_out) FROM \(table) u JOIN apps a ON a.id=u.app
            WHERE u.\(col) BETWEEN ?1 AND ?2 AND (?3 IS NULL OR u.ssid=?3)
            GROUP BY a.id ORDER BY SUM(u.bytes_in+u.bytes_out) DESC
            """, range + [network]) { st in
            out.append(AppUsage(id: Self.text(st, 0) ?? "", name: Self.text(st, 1) ?? "", bundlePath: Self.text(st, 2),
                                usage: Usage(bytesIn: Self.u64(st, 3), bytesOut: Self.u64(st, 4))))
        }
        return out
    }

    public func buckets(from: Date, to: Date, network: String? = nil, byDay: Bool) -> [Bucket] {
        var out: [Bucket] = []
        run("SELECT \(byDay ? "hour/100" : "hour"), SUM(bytes_in), SUM(bytes_out) FROM hour_usage WHERE hour BETWEEN ?1 AND ?2 AND (?3 IS NULL OR ssid=?3) GROUP BY 1 ORDER BY 1",
            hourRange(from, to) + [network]) { st in
            let k = sqlite3_column_int64(st, 0)
            if let d = self.date(fromKey: byDay ? k * 100 : k) {
                out.append(Bucket(start: d, usage: Usage(bytesIn: Self.u64(st, 1), bytesOut: Self.u64(st, 2))))
            }
        }
        return out
    }

    public func heatmap(from: Date, to: Date, network: String? = nil) -> [HeatCell] {
        var out: [HeatCell] = []
        run("SELECT hour, SUM(bytes_in+bytes_out) FROM hour_usage WHERE hour BETWEEN ?1 AND ?2 AND (?3 IS NULL OR ssid=?3) GROUP BY hour",
            hourRange(from, to) + [network]) { st in
            let k = sqlite3_column_int64(st, 0)
            if let day = self.date(fromKey: k / 100 * 100) {
                out.append(HeatCell(day: day, hour: Int(k % 100), bytes: Self.u64(st, 1)))
            }
        }
        return out
    }

    public func networks() -> [String] {
        var out: [String] = []
        run("SELECT DISTINCT ssid FROM hour_usage ORDER BY 1") { st in if let s = Self.text(st, 0) { out.append(s) } }
        return out
    }

    public func upload(app: String, from: Date, to: Date) -> UInt64 {
        var v: UInt64 = 0
        run("SELECT COALESCE(SUM(bytes_out),0) FROM hour_usage WHERE app=?1 AND hour BETWEEN ?2 AND ?3",
            [app] + hourRange(from, to)) { st in v = Self.u64(st, 0) }
        return v
    }

    /// Minute granularity only covers what the minute table still holds (see pruneMinutes).
    public func export(from: Date, to: Date, granularity: Granularity) -> [ExportRow] {
        let period: String
        switch granularity {
        case .minute: period = "strftime('%Y-%m-%d %H:%M', u.minute*60, 'unixepoch', 'localtime')"
        case .hour: period = "printf('%04d-%02d-%02d %02d:00', u.hour/1000000, u.hour/10000%100, u.hour/100%100, u.hour%100)"
        case .day: period = "printf('%04d-%02d-%02d', u.hour/1000000, u.hour/10000%100, u.hour/100%100)"
        case .month: period = "printf('%04d-%02d', u.hour/1000000, u.hour/10000%100)"
        }
        let minute = granularity == .minute
        let args: [Any?] = minute
            ? [Int64(from.timeIntervalSince1970 / 60), Int64(to.timeIntervalSince1970 / 60) - 1]
            : hourRange(from, to)
        let sql = """
            SELECT \(period), a.name, u.ssid, SUM(u.bytes_in), SUM(u.bytes_out)
            FROM \(minute ? "minute_usage" : "hour_usage") u JOIN apps a ON a.id=u.app
            WHERE u.\(minute ? "minute" : "hour") BETWEEN ?1 AND ?2
            GROUP BY 1, u.app, u.ssid ORDER BY 1, SUM(u.bytes_in+u.bytes_out) DESC
            """
        var out: [ExportRow] = []
        run(sql, args) { st in
            out.append(ExportRow(period: Self.text(st, 0) ?? "", app: Self.text(st, 1) ?? "", network: Self.text(st, 2) ?? "",
                                 bytesIn: Self.u64(st, 3), bytesOut: Self.u64(st, 4)))
        }
        return out
    }

    // MARK: keys

    public func hourKey(_ d: Date) -> Int64 {
        let c = cal.dateComponents([.year, .month, .day, .hour], from: d)
        return Int64(c.year!) * 1_000_000 + Int64(c.month!) * 10_000 + Int64(c.day!) * 100 + Int64(c.hour!)
    }

    private func hourRange(_ from: Date, _ to: Date) -> [Any?] { [hourKey(from), hourKey(to.addingTimeInterval(-1))] }

    private func date(fromKey k: Int64) -> Date? {
        cal.date(from: DateComponents(year: Int(k / 1_000_000), month: Int(k / 10_000 % 100), day: Int(k / 100 % 100), hour: Int(k % 100)))
    }

    // MARK: sqlite plumbing

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw StoreError.sql(String(cString: sqlite3_errmsg(db))) }
    }

    @discardableResult
    private func run(_ sql: String, _ args: [Any?] = [], row: ((OpaquePointer) -> Void)? = nil) -> Bool {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK, let st else {
            assertionFailure("SQL error: \(String(cString: sqlite3_errmsg(db))) in \(sql)")
            return false
        }
        defer { sqlite3_finalize(st) }
        for (i, a) in args.enumerated() {
            let idx = Int32(i + 1)
            switch a {
            case let v as Int64: sqlite3_bind_int64(st, idx, v)
            case let v as UInt64: sqlite3_bind_int64(st, idx, Int64(clamping: v))
            case let v as Int: sqlite3_bind_int64(st, idx, Int64(v))
            case let v as String: sqlite3_bind_text(st, idx, v, -1, SQLITE_TRANSIENT)
            default: sqlite3_bind_null(st, idx)
            }
        }
        while true {
            let rc = sqlite3_step(st)
            guard rc == SQLITE_ROW else { return rc == SQLITE_DONE }
            row?(st)
        }
    }

    private static func u64(_ st: OpaquePointer, _ i: Int32) -> UInt64 { UInt64(max(0, sqlite3_column_int64(st, i))) }
    private static func text(_ st: OpaquePointer, _ i: Int32) -> String? { sqlite3_column_text(st, i).map { String(cString: $0) } }
}

public enum Exporter {
    public static func csv(_ rows: [ExportRow]) -> Data {
        func esc(_ s: String) -> String { s.contains(where: { ",\"\n".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        let lines = ["period,app,network,bytes_in,bytes_out"]
            + rows.map { [esc($0.period), esc($0.app), esc($0.network), String($0.bytesIn), String($0.bytesOut)].joined(separator: ",") }
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    public static func json(_ rows: [ExportRow]) -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.keyEncodingStrategy = .convertToSnakeCase
        return (try? enc.encode(rows)) ?? Data("[]".utf8)
    }
}
