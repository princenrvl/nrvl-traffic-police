import XCTest
@testable import TrafficCore

final class WeeklyAndHotspotTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 2
        return c
    }()
    private func date(_ m: Int, _ d: Int, _ h: Int = 0) -> Date { cal.date(from: DateComponents(year: 2027, month: m, day: d, hour: h))! }
    private func app(_ n: String) -> AppIdentity { AppIdentity(path: "/Applications/\(n).app/Contents/MacOS/\(n)", fallbackName: n) }
    private func mb(_ b: UInt64) -> String { "\(b / 1_000_000) MB" }

    private func withStore(_ body: (Store, String) throws -> Void) throws {
        let path = NSTemporaryDirectory() + "tp-\(UUID()).sqlite"
        defer { for s in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: path + s) } }
        try body(Store(path: path, calendar: cal), path)
    }

    // Monday 11 January 2027 starts a week.
    func testWeeklyDueOnceFromNineOnTheFirstDay() {
        let reported = date(1, 4)
        XCTAssertNil(WeeklySummary.due(now: date(1, 11, 12), reported: reported, calendar: cal), "already reported")
        let older = date(1, 4).addingTimeInterval(-7 * 86400)
        XCTAssertNil(WeeklySummary.due(now: date(1, 11, 8), reported: older, calendar: cal), "too early in the day")
        XCTAssertEqual(WeeklySummary.due(now: date(1, 11, 9), reported: older, calendar: cal), DateInterval(start: date(1, 4), end: date(1, 11)))
        XCTAssertEqual(WeeklySummary.due(now: date(1, 14, 1), reported: older, calendar: cal)?.start, date(1, 4), "Mac was off on Monday")
    }

    func testWeeklyText() throws {
        try withStore { s, _ in
            let week = DateInterval(start: date(1, 11), end: date(1, 18))
            XCTAssertNil(WeeklySummary(store: s, week: week, reliableSince: nil, calendar: cal, format: mb))
            s.record(at: date(1, 4, 10), network: "Home", rows: [(app("Safari"), 100_000_000, 0)])
            s.record(at: date(1, 12, 10), network: "Home", rows: [(app("Safari"), 90_000_000, 10_000_000), (app("Mail"), 20_000_000, 0), (Sampler.other, 30_000_000, 0)])
            s.record(at: date(1, 18, 0), network: "Home", rows: [(app("Safari"), 999_000_000, 0)]) // next week
            let w = try XCTUnwrap(WeeklySummary(store: s, week: week, reliableSince: nil, calendar: cal, format: mb))
            XCTAssertEqual(w.title, "Last week: 150 MB")
            XCTAssertEqual(w.body, "50% more than the week before. Top apps: Safari 100 MB, Mail 20 MB.")
            let unreliable = WeeklySummary(store: s, week: week, reliableSince: date(1, 6), calendar: cal, format: mb)
            XCTAssertEqual(unreliable?.body, "Top apps: Safari 100 MB, Mail 20 MB.", "no comparison with badly counted weeks")
        }
    }

    func testHistoryOlderThanThreeMonthsIsDeleted() throws {
        try withStore { s, _ in
            let now = date(5, 15, 14), old = date(2, 14, 23), kept = date(2, 15, 0)
            for d in [old, kept, now] {
                s.record(at: d, network: "Home", rows: [(app("Safari"), 100, 0)])
                s.recordSpeed(SpeedResult(date: d, down: 1, up: 1, latencyMs: nil, responsiveness: nil, rpm: nil, bytes: 0), network: "Home")
                s.recordAlert("x", at: d)
            }
            s.pruneHistory(now: now)
            s.pruneHistory(now: now)
            XCTAssertEqual(s.total(from: date(1, 1), to: date(6, 1)).total, 200)
            XCTAssertEqual(s.apps(from: date(1, 1), to: date(6, 1), minuteLevel: true).first?.usage.total, 200)
            XCTAssertEqual(s.speedTests().map(\.result.date), [now, kept])
            XCTAssertEqual(s.alerts(from: date(1, 1), to: date(6, 1)).map(\.date), [kept, now])
        }
    }

    func testFullReport() throws {
        try withStore { s, _ in
            s.record(at: date(1, 4, 10), network: "Secret Wi-Fi", rows: [(app("Safari"), 100_000_000, 0)])
            s.record(at: date(1, 12, 10), network: "Secret Wi-Fi", rows: [(app("Safari"), 90_000_000, 10_000_000), (Sampler.other, 50_000_000, 0)])
            s.record(at: date(1, 17, 23), network: "Secret Wi-Fi", rows: [(app("Mail"), 50_000_000, 0)])
            s.recordAlert("Before the week", at: date(1, 10, 23))
            s.recordAlert("Unusual upload: Safari", at: date(1, 12, 10))
            s.recordAlert("After the week", at: date(1, 18))
            for h in [1, 2] { s.recordSpeed(SpeedResult(date: date(1, 13, h), down: Double(h) * 100, up: 50, latencyMs: nil, responsiveness: nil, rpm: nil, bytes: 0), network: "Secret Wi-Fi") }
            let w = try XCTUnwrap(WeeklySummary(store: s, week: DateInterval(start: date(1, 11), end: date(1, 18)), reliableSince: nil, calendar: cal, format: mb))
            XCTAssertEqual(w.reportTitle, "Weekly internet report, 11 Jan to 17 Jan")
            XCTAssertEqual(w.report, """
                200 MB used
                ↓ 190 MB down, ↑ 10 MB up
                100% more than the week before.

                DAY BY DAY
                Mon 11 Jan: 0 MB
                Tue 12 Jan: 150 MB (busiest)
                Wed 13 Jan: 0 MB
                Thu 14 Jan: 0 MB
                Fri 15 Jan: 0 MB
                Sat 16 Jan: 0 MB
                Sun 17 Jan: 50 MB

                TOP APPS
                1. Safari: 100 MB (50%)
                2. Mail: 50 MB (25%)

                UNUSUAL ACTIVITY
                Tue 10:00 Unusual upload: Safari

                INTERNET SPEED
                ↓ 150 Mbps, ↑ 50 Mbps
                Average of 2 tests
                """)
        }
    }

    func testReportFitsOneNtfyMessage() throws {
        try withStore { s, _ in
            let long = String(repeating: "é", count: 300)
            for i in 0..<9 {
                s.record(at: date(1, 12, i), network: "Home", rows: [(app("\(i)\(long)"), 5_000_000, 0)])
                s.recordAlert(long, at: date(1, 12, i))
            }
            let w = try XCTUnwrap(WeeklySummary(store: s, week: DateInterval(start: date(1, 11), end: date(1, 18)), reliableSince: nil, calendar: cal, format: mb))
            XCTAssertLessThan(w.report.utf8.count, 4096, "ntfy turns longer messages into a file")
            XCTAssertTrue(w.report.contains("and 4 earlier"))
        }
    }

    func testNtfyTopicAndRequest() throws {
        XCTAssertTrue(Ntfy.isValid(topic: Ntfy.newTopic()))
        XCTAssertNotEqual(Ntfy.newTopic(), Ntfy.newTopic())
        for bad in ["", "has space", "a/b", String(repeating: "a", count: 65)] { XCTAssertFalse(Ntfy.isValid(topic: bad)) }
        let r = try Ntfy.request(topic: "abc", title: "Café ↑", message: "x", tag: "warning", urgent: true)
        let j = try XCTUnwrap(JSONSerialization.jsonObject(with: r.httpBody!) as? [String: Any])
        XCTAssertEqual(j["topic"] as? String, "abc"); XCTAssertEqual(j["title"] as? String, "Café ↑"); XCTAssertEqual(j["priority"] as? Int, 4)
        XCTAssertFalse(r.url!.absoluteString.contains("abc"), "the topic stays out of the address")
    }

    func testWeeklySkipsComparisonWithAPartialFirstWeek() throws {
        try withStore { s, _ in
            s.record(at: date(1, 9, 10), network: "Home", rows: [(app("Safari"), 1_000_000, 0)]) // installed on Saturday
            s.record(at: date(1, 12, 10), network: "Home", rows: [(app("Safari"), 90_000_000, 0)])
            let w = WeeklySummary(store: s, week: DateInterval(start: date(1, 11), end: date(1, 18)), reliableSince: nil, calendar: cal, format: mb)
            XCTAssertEqual(w?.body, "Top apps: Safari 90 MB.")
        }
    }

    func testHotspotAlertsOnceThenOnDoubling() {
        var h = HotspotSession()
        let safari = app("Safari")
        func add(_ b: UInt64, _ a: AppIdentity? = nil, on n: String = "Phone") -> [UInt64] { h.add([(a ?? safari, b)], network: n, limit: 100).map(\.bytes) }
        XCTAssertEqual(add(60), [])
        XCTAssertEqual(add(60), [120], "small pieces add up")
        XCTAssertEqual(add(60), [], "no repeat")
        XCTAssertEqual(add(60), [240], "again after doubling")
        XCTAssertEqual(add(500, Sampler.other), [])
        XCTAssertEqual(add(500, AppIdentity(path: SpeedTestRun.toolPath, fallbackName: "x")), [])
        XCTAssertEqual(h.used, 1240)
        XCTAssertEqual(add(100, on: "Other phone"), [100], "a new hotspot starts from zero")
        XCTAssertEqual(h.used, 100)
        h.leave()
        XCTAssertEqual(h.used, 0)
    }

    func testSpeedHistorySurvivesReopenAndDeletes() throws {
        try withStore { s, path in
            let full = SpeedResult(date: date(1, 5, 9), down: 319.046, up: 265.9, latencyMs: 91.5, responsiveness: "Low", rpm: 143, bytes: 1_302_633_000)
            let bare = SpeedResult(date: date(1, 6, 9), down: 0.9, up: 0.1, latencyMs: nil, responsiveness: nil, rpm: nil, bytes: 0)
            s.recordSpeed(full, network: "Home")
            s.recordSpeed(bare, network: "Cafe")
            let again = try Store(path: path, calendar: cal)
            XCTAssertEqual(again.speedTests().map(\.result), [bare, full], "newest first")
            XCTAssertEqual(again.speedTests().map(\.network), ["Cafe", "Home"])
            again.deleteSpeed(at: bare.date)
            XCTAssertEqual(again.speedTests().map(\.result), [full])
            again.deleteSpeed(at: nil)
            XCTAssertTrue(again.speedTests().isEmpty)
        }
    }
}
