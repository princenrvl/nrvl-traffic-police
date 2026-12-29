import Darwin
import Foundation

/// One live update from `networkQuality`. Speeds are in Mbps.
public struct SpeedProgress: Equatable {
    public enum Phase { case connecting, download, upload }
    public var down = 0.0, up = 0.0, rpm = 0
    public var phase = Phase.connecting

    public init() {}
    init(down: Double, up: Double, rpm: Int, phase: Phase) { (self.down, self.up, self.rpm, self.phase) = (down, up, rpm, phase) }

    /// Reads "Downlink: capacity 1.7 Mbps, responsiveness 0 RPM (96.000 KB, 1 flow) - Uplink: capacity ...".
    init?(_ line: String) {
        let halves = line.components(separatedBy: " - Uplink: ")
        guard halves.count == 2, halves[0].contains("Downlink: "),
              let down = SpeedText.mbps(after: "capacity ", in: halves[0]), let up = SpeedText.mbps(after: "capacity ", in: halves[1]) else { return nil }
        func rpm(_ s: String) -> Int { SpeedText.quantity(after: "responsiveness ", in: s).map { Int($0.value) } ?? 0 }
        let uploading = !halves[1].contains("(0 B"), downloading = !halves[0].contains("(0 B")
        self.init(down: down, up: up, rpm: rpm(uploading ? halves[1] : halves[0]), phase: uploading ? .upload : downloading ? .download : .connecting)
    }
}

/// The final report of a finished test.
public struct SpeedResult: Equatable {
    public let date: Date
    /// Mbps.
    public let down, up: Double
    public let latencyMs: Double?
    /// Apple's rating of the worse direction ("Low", "Medium", "High") and its round trips per minute.
    public let responsiveness: String?
    public let rpm: Int?
    /// Data the test itself used.
    public let bytes: UInt64

    public init(date: Date, down: Double, up: Double, latencyMs: Double?, responsiveness: String?, rpm: Int?, bytes: UInt64) {
        (self.date, self.down, self.up, self.latencyMs, self.responsiveness, self.rpm, self.bytes) = (date, down, up, latencyMs, responsiveness, rpm, bytes)
    }

    init(report: String, date: Date = Date()) throws {
        let parts = report.components(separatedBy: "==== SUMMARY ====")
        let summary = parts.count > 1 ? parts[1] : ""
        if let error = summary.range(of: "Error: ") {
            let quoted = summary[error.upperBound...].components(separatedBy: "\"")
            throw SpeedTestError(message: quoted.count > 2 ? quoted[1] : "The speed test failed.")
        }
        guard let down = SpeedText.mbps(after: "Downlink capacity: ", in: summary), let up = SpeedText.mbps(after: "Uplink capacity: ", in: summary) else {
            throw SpeedTestError(message: "The speed test stopped before it finished.")
        }
        // "Uplink Responsiveness: Low (1.021 seconds | 58 RPM)"
        let ratings: [(String, Int)] = ["Uplink", "Downlink"].compactMap { side in
            guard let line = summary.split(whereSeparator: \.isNewline).first(where: { $0.hasPrefix("\(side) Responsiveness: ") }),
                  let rpm = SpeedText.quantity(after: "| ", in: String(line)) else { return nil }
            return (String(line.dropFirst(side.count + 17).prefix { $0 != " " }), Int(rpm.value))
        }
        let worst = ratings.min { $0.1 < $1.1 }
        let bytes = ["Downlink", "Uplink"].compactMap { SpeedText.bytes(after: "\($0) bytes transferred: ", in: parts[0]) }.reduce(0, +)
        self.init(date: date, down: down, up: up, latencyMs: SpeedText.milliseconds(after: "Idle Latency: ", in: summary),
                  responsiveness: worst?.0, rpm: worst?.1, bytes: bytes)
    }
}

/// A saved test and the network it ran on.
public struct SpeedRecord: Identifiable, Equatable {
    public var id: Date { result.date }
    public let result: SpeedResult
    public let network: String
}

public struct SpeedTestError: LocalizedError {
    let message: String
    public var errorDescription: String? { message }
}

/// Number-and-unit readers for the tool's text, which is always English with a decimal point.
private enum SpeedText {
    static func quantity(after label: String, in text: String) -> (value: Double, unit: String)? {
        guard let start = text.range(of: label)?.upperBound else { return nil }
        let words = text[start...].prefix { !$0.isNewline }.split(separator: " ", maxSplits: 2)
        guard words.count >= 2, let value = Double(words[0]), value.isFinite, value >= 0, value < 1e12 else { return nil }
        return (value, words[1].trimmingCharacters(in: .punctuationCharacters))
    }
    private static func scaled(_ label: String, _ text: String, _ units: [String: Double]) -> Double? {
        quantity(after: label, in: text).flatMap { q in units[q.unit].map { q.value * $0 } }
    }
    static func mbps(after label: String, in text: String) -> Double? { scaled(label, text, ["bps": 1e-6, "Kbps": 1e-3, "Mbps": 1, "Gbps": 1000]) }
    static func milliseconds(after label: String, in text: String) -> Double? { scaled(label, text, ["milliseconds": 1, "seconds": 1000]) }
    static func bytes(after label: String, in text: String) -> UInt64? {
        scaled(label, text, ["B": 1, "bytes": 1, "KB": 1e3, "MB": 1e6, "GB": 1e9]).map { UInt64($0.rounded()) }
    }
}

/// Runs Apple's `networkQuality -v -s` once. Callbacks arrive on the main queue.
public final class SpeedTestRun {
    public static let toolPath = "/usr/bin/networkQuality"
    private let process = Process()
    private var cancelled = false

    /// `-M 60` ends a test that can't settle on a poor connection.
    public init(tool: String = toolPath, arguments: [String] = ["-v", "-s", "-M", "60"]) {
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
    }

    public func start(onProgress: @escaping (SpeedProgress) -> Void, completion: @escaping (Result<SpeedResult, Error>) -> Void) {
        // The tool only prints live numbers to a terminal, so give it one instead of a pipe.
        var master: Int32 = -1, slave: Int32 = -1
        guard openpty(&master, &slave, nil, nil, nil) == 0 else { return completion(.failure(SpeedTestError(message: "The speed test couldn't start."))) }
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)
        let terminal = FileHandle(fileDescriptor: slave, closeOnDealloc: false)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = terminal
        process.standardError = terminal
        do { try process.run() } catch {
            close(master); close(slave)
            return completion(.failure(error))
        }
        close(slave)
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            var text = Data(), buffer = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = read(master, &buffer, buffer.count)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { break } // a closed terminal reads as an error, not as end of file
                text.append(contentsOf: buffer[0..<n])
                if let p = String(decoding: buffer[0..<n], as: UTF8.self).components(separatedBy: "\r").lazy.reversed().compactMap(SpeedProgress.init).first {
                    DispatchQueue.main.async { onProgress(p) }
                }
            }
            close(master)
            process.waitUntilExit()
            let report = String(decoding: text, as: UTF8.self)
            DispatchQueue.main.async { completion(self.cancelled ? .failure(CancellationError()) : Result { try SpeedResult(report: report) }) }
        }
    }

    /// Call on the main queue.
    public func cancel() {
        cancelled = true
        if process.isRunning { process.terminate() }
    }
}

/// Dial positions: even steps between round speeds, so slow and fast lines are both readable.
public enum MeterScale {
    public static let stops: [Double] = [0, 5, 10, 50, 100, 250, 500, 1000, 2500]
    /// 0...1 along the dial.
    public static func position(_ mbps: Double) -> Double {
        guard let hi = stops.firstIndex(where: { $0 >= mbps }) else { return 1 }
        guard hi > 0 else { return 0 }
        return (Double(hi - 1) + (mbps - stops[hi - 1]) / (stops[hi] - stops[hi - 1])) / Double(stops.count - 1)
    }
}
