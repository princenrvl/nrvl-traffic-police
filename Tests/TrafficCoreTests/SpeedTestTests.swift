import XCTest
@testable import TrafficCore

final class SpeedTestTests: XCTestCase {
    func testProgressLine() {
        let down = SpeedProgress("\r\u{1B}[2K\rDownlink: capacity 130.505 Mbps, responsiveness 318 RPM (22.968 MB, 2 flows) - Uplink: capacity 0.000 Mbps, responsiveness 0 RPM (0 B, 0 flows)")
        XCTAssertEqual(down, SpeedProgress(down: 130.505, up: 0, rpm: 318, phase: .download))
        let up = SpeedProgress("Downlink: capacity 315.498 Mbps, responsiveness 310 RPM (520.497 MB, 11 flows) - Uplink: capacity 1.250 Gbps, responsiveness 274 RPM (3.733 KB, 1 flow)")
        XCTAssertEqual(up, SpeedProgress(down: 315.498, up: 1250, rpm: 274, phase: .upload))
        XCTAssertEqual(SpeedProgress("Downlink: capacity 0.000 Mbps, responsiveness 0 RPM (0 B, 0 flows) - Uplink: capacity 0.000 Mbps, responsiveness 0 RPM (0 B, 0 flows)")?.phase, .connecting)
        XCTAssertNil(SpeedProgress("==== SUMMARY ===="))
    }

    private let report = """
    ==== Verbose Results ====\r
       Uplink capacity: 179.525 Mbps\r
          Uplink bytes transferred: 354.062 MB\r
       Downlink capacity: 315.498 Mbps\r
          Downlink bytes transferred: 520.497 MB\r
       Idle Latency:\r
          392 RPM (152.878 milliseconds)\r
             HTTP loaded: 58 RPM (1.021 seconds)\r
    ==== SUMMARY ====\r
    Uplink capacity: 179.525 Mbps\r
    Downlink capacity: 315.498 Mbps\r
    Uplink Responsiveness: Low (1.021 seconds | 58 RPM)\r
    Downlink Responsiveness: Medium (193.388 milliseconds | 310 RPM)\r
    Idle Latency: 152.878 milliseconds | 392 RPM\r

    """

    func testReport() throws {
        let r = try SpeedResult(report: report, date: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(r.down, 315.498)
        XCTAssertEqual(r.up, 179.525)
        XCTAssertEqual(r.latencyMs, 152.878)
        XCTAssertEqual(r.responsiveness, "Low", "the worse direction is what you feel")
        XCTAssertEqual(r.rpm, 58)
        XCTAssertEqual(r.bytes, 874_559_000)
    }

    func testReportWithoutLatencyOrResponsiveness() throws {
        let r = try SpeedResult(report: "==== SUMMARY ====\nUplink capacity: 900.000 Kbps\nDownlink capacity: 2.000 Mbps\n")
        XCTAssertEqual(r.up, 0.9)
        XCTAssertNil(r.latencyMs)
        XCTAssertNil(r.rpm)
    }

    func testReportError() {
        let text = "==== SUMMARY ====\nError: Error Domain=NSURLErrorDomain Code=-1003 \"A server with the specified hostname could not be found.\" UserInfo={x=8, y={Error Domain=z \"(null)\"}}"
        XCTAssertThrowsError(try SpeedResult(report: text)) { XCTAssertEqual($0.localizedDescription, "A server with the specified hostname could not be found.") }
        XCTAssertThrowsError(try SpeedResult(report: "")) { XCTAssertEqual($0.localizedDescription, "The speed test stopped before it finished.") }
    }

    /// The tool only reports live when it writes to a terminal; `test -t 1` proves it gets one.
    func testRunsInATerminalAndStreams() {
        let done = expectation(description: "done")
        let line = "Downlink: capacity 5.000 Mbps, responsiveness 10 RPM (1 MB, 1 flow) - Uplink: capacity 0.000 Mbps, responsiveness 0 RPM (0 B, 0 flows)"
        let script = "test -t 1 && printf '\\r%s' '\(line)' && sleep 0.3 && printf '\\r==== SUMMARY ====\\nUplink capacity: 1.000 Mbps\\nDownlink capacity: 5.000 Mbps\\n'"
        var seen: [SpeedProgress] = []
        let run = SpeedTestRun(tool: "/bin/sh", arguments: ["-c", script])
        run.start(onProgress: { seen.append($0) }) { r in
            XCTAssertEqual((try? r.get())?.down, 5)
            done.fulfill()
        }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(seen.map(\.down), [5])
    }

    func testCancelStopsTheTool() {
        let done = expectation(description: "done")
        let run = SpeedTestRun(tool: "/bin/sleep", arguments: ["30"])
        run.start(onProgress: { _ in }) { r in
            if case .failure(let e) = r { XCTAssertTrue(e is CancellationError) } else { XCTFail("not cancelled") }
            done.fulfill()
        }
        run.cancel()
        wait(for: [done], timeout: 5)
    }

    func testName() {
        XCTAssertEqual(AppIdentity(path: SpeedTestRun.toolPath, fallbackName: "x").name, "Speed test (macOS)")
    }

    func testMeterScale() {
        XCTAssertEqual(MeterScale.position(0), 0)
        XCTAssertEqual(MeterScale.position(MeterScale.stops.last!), 1)
        XCTAssertEqual(MeterScale.position(99_999), 1)
        XCTAssertEqual(MeterScale.position(MeterScale.stops[2]), 2 / Double(MeterScale.stops.count - 1), accuracy: 1e-9)
        XCTAssertGreaterThan(MeterScale.position(30), MeterScale.position(20))
    }
}
