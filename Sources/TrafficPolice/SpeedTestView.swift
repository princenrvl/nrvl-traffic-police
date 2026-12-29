import SwiftUI
import TrafficCore
import UniformTypeIdentifiers

/// The one speed test, kept outside the view so switching tabs doesn't stop it.
@MainActor @Observable final class SpeedTester {
    static let shared = SpeedTester()
    enum State {
        case idle, running(SpeedProgress), finished(SpeedResult, SpeedCard.Picture?), failed(String)
    }
    var state = State.idle
    private(set) var history = Monitor.shared.store.speedTests()
    private var run: SpeedTestRun?

    func start() {
        guard run == nil else { return }
        let run = SpeedTestRun()
        self.run = run
        state = .running(SpeedProgress())
        run.start(onProgress: { p in
            MainActor.assumeIsolated { if self.run != nil { self.state = .running(p) } }
        }, completion: { result in
            MainActor.assumeIsolated {
                self.run = nil
                switch result {
                case .success(let r):
                    Monitor.shared.store.recordSpeed(r, network: Monitor.shared.network)
                    self.history = Monitor.shared.store.speedTests()
                    self.show(r)
                case .failure(is CancellationError): self.state = .idle
                case .failure(let e): self.state = .failed(e.localizedDescription)
                }
            }
        })
    }

    func stop() { run?.cancel() }

    /// Shows a result's card, unless a test is running.
    func show(_ r: SpeedResult) {
        if run == nil { state = .finished(r, SpeedCard.picture(of: r)) }
    }

    /// Deletes one saved test, or all of them.
    func delete(_ date: Date?) {
        Monitor.shared.store.deleteSpeed(at: date)
        history = Monitor.shared.store.speedTests()
    }
}

struct SpeedTestView: View {
    @Environment(Monitor.self) private var m
    private let tester = SpeedTester.shared
    @State private var saveError: String?
    @State private var shareAnchor = NSView()

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                switch tester.state {
                case .idle:
                    meter(SpeedProgress(), caption: "Ready")
                    Button("Start Speed Test") { tester.start() }.buttonStyle(.borderedProminent).controlSize(.large)
                    dataNote
                case .running(let p):
                    meter(p, caption: ["Connecting…", "Download", "Upload"][p.phase == .connecting ? 0 : p.phase == .download ? 1 : 2])
                    HStack(spacing: 40) {
                        reading("Download", "\(Fmt.speed(p.down).value) \(Fmt.speed(p.down).unit)", on: p.phase == .download)
                        reading("Upload", "\(Fmt.speed(p.up).value) \(Fmt.speed(p.up).unit)", on: p.phase == .upload)
                        reading("Responsiveness", p.rpm > 0 ? "\(p.rpm) RPM" : "–", on: false)
                    }
                    Button("Stop") { tester.stop() }.controlSize(.large)
                case .finished(let r, let picture):
                    SpeedCard(result: r)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .shadow(color: .black.opacity(0.2), radius: 12, y: 4)
                    HStack(spacing: 12) {
                        if let picture {
                            Button { share(picture) } label: { Label("Share…", systemImage: "square.and.arrow.up") }
                                .background(ShareAnchor(view: shareAnchor))
                            Button { save(picture) } label: { Label("Save Image…", systemImage: "square.and.arrow.down") }
                        }
                        Button { tester.start() } label: { Label("Test Again", systemImage: "arrow.clockwise") }
                    }
                    .controlSize(.large)
                    if let saveError { Text(saveError).foregroundStyle(.red) }
                case .failed(let message):
                    meter(SpeedProgress(), caption: "No result")
                    Text(message).multilineTextAlignment(.center).frame(maxWidth: 420)
                    Button("Try Again") { tester.start() }.buttonStyle(.borderedProminent).controlSize(.large)
                }
                SpeedHistory().frame(maxWidth: 720).padding(.top, 8)
            }
            .padding(32)
            .frame(maxWidth: .infinity)
        }
    }

    private var dataNote: some View {
        Text((m.onHotspot ? "You're on a hotspot, so this uses your phone's data. " : "") + "Takes about 40 seconds. It sends and receives as much as your connection allows, which can be 1 GB or more on a fast one, and that counts toward your data cap.")
            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
    }

    private func meter(_ p: SpeedProgress, caption: String) -> some View {
        SpeedMeter(mbps: p.phase == .upload ? p.up : p.down, caption: caption)
    }

    private func reading(_ label: String, _ value: String, on: Bool) -> some View {
        VStack(spacing: 4) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.medium)).monospacedDigit().foregroundStyle(on ? Color.signal : .primary)
        }
        .frame(minWidth: 110)
        .accessibilityElement(children: .combine)
    }

    /// SwiftUI's ShareLink sends a file as a bare link, which other apps can't open; the system picker sends the image itself.
    private func share(_ picture: SpeedCard.Picture) {
        saveError = nil
        // Written again because macOS clears old temporary files.
        do { try picture.png.write(to: picture.file) } catch { return saveError = "Could not share: \(error.localizedDescription)" }
        NSSharingServicePicker(items: [picture.file as NSURL]).show(relativeTo: shareAnchor.bounds, of: shareAnchor, preferredEdge: .minY)
    }

    private func save(_ picture: SpeedCard.Picture) {
        saveError = nil
        let panel = NSSavePanel()
        panel.nameFieldStringValue = picture.file.lastPathComponent
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try picture.png.write(to: url) } catch { saveError = "Could not save: \(error.localizedDescription)" }
    }
}

/// Gives the share menu a place to open from.
private struct ShareAnchor: NSViewRepresentable {
    let view: NSView
    func makeNSView(context: Context) -> NSView { view }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// A three-quarter dial with a needle.
struct SpeedMeter: View {
    let mbps: Double
    let caption: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let sweep = 270.0

    var body: some View {
        let position = MeterScale.position(mbps), speed = Fmt.speed(mbps)
        ZStack {
            arc(1).stroke(Color.quietBar, style: StrokeStyle(lineWidth: 16, lineCap: .round))
            arc(position).stroke(Color.signal, style: StrokeStyle(lineWidth: 16, lineCap: .round)).opacity(mbps > 0 ? 1 : 0)
            ForEach(Array(MeterScale.stops.enumerated()), id: \.offset) { i, stop in
                let a = Angle.degrees(135 + sweep * Double(i) / Double(MeterScale.stops.count - 1)).radians
                Text(stop >= 1000 ? "\((stop / 1000).formatted())G" : stop.formatted())
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .offset(x: cos(a) * 112, y: sin(a) * 112)
            }
            // Needle: points left at 0 degrees, so it starts 45 degrees below that.
            Capsule().fill(Color.primary).frame(width: 74, height: 4).offset(x: -43)
                .rotationEffect(.degrees(-45 + sweep * position))
            Circle().fill(Color.primary).frame(width: 14, height: 14)
            VStack(spacing: 0) {
                Text(speed.value).font(.system(size: 40, weight: .semibold)).monospacedDigit().contentTransition(.numericText(value: mbps))
                Text(speed.unit).foregroundStyle(.secondary)
                Text(caption).font(.callout.weight(.medium)).padding(.top, 6)
            }
            .offset(y: 92)
        }
        .frame(width: 290, height: 290)
        .padding(.bottom, 12)
        .animation(reduceMotion ? nil : .spring(duration: 0.5), value: mbps)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Speed meter, \(caption)")
        .accessibilityValue("\(speed.value) \(speed.unit)")
    }

    private func arc(_ part: Double) -> some Shape {
        Circle().trim(from: 0, to: part * sweep / 360).rotation(.degrees(135))
    }
}

/// The result, drawn with fixed colors so the shared picture looks the same from every Mac.
/// It leaves out the network's name: a shared picture shouldn't tell people where you are.
struct SpeedCard: View {
    let result: SpeedResult
    private static let amber = Color(red: 0.91, green: 0.64, blue: 0.24)

    struct Picture {
        let png: Data
        let file: URL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Internet Speed").font(.title3.weight(.semibold))
                    Text(result.date.formatted(date: .long, time: .shortened)).font(.callout).foregroundStyle(.secondary)
                }
            }
            HStack(alignment: .top) {
                speed("Download", "arrow.down", result.down)
                speed("Upload", "arrow.up", result.up)
            }
            Divider()
            HStack(alignment: .top) {
                detail("Responsiveness", result.responsiveness.map { "\($0), \(result.rpm ?? 0) RPM" })
                detail("Idle latency", result.latencyMs.map { "\(Int($0.rounded())) ms" })
                detail("Data used", Fmt.bytes(result.bytes))
            }
            Text("Measured with Apple networkQuality in Traffic Police, an NRVL Apps Product")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(28)
        .frame(width: 500, alignment: .leading)
        .foregroundStyle(.white)
        .background(Color(red: 0.12, green: 0.125, blue: 0.14))
        .environment(\.colorScheme, .dark)
    }

    private func speed(_ label: String, _ icon: String, _ mbps: Double) -> some View {
        let s = Fmt.speed(mbps)
        return VStack(alignment: .leading, spacing: 4) {
            Label(label, systemImage: icon).foregroundStyle(Self.amber)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(s.value).font(.system(size: 46, weight: .semibold)).monospacedDigit()
                Text(s.unit).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func detail(_ label: String, _ value: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.callout).foregroundStyle(.secondary)
            Text(value ?? "–").fontWeight(.medium).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// The card as a 1500-pixel-wide PNG, also written to a temporary file because sharing needs one.
    @MainActor static func picture(of result: SpeedResult) -> Picture? {
        let renderer = ImageRenderer(content: SpeedCard(result: result))
        renderer.scale = 3
        guard let cg = renderer.cgImage, let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { return nil }
        let stamp = result.date.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) at \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits)", timeZone: .current, calendar: .init(identifier: .gregorian)))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Speed Test \(stamp).png")
        guard (try? png.write(to: file)) != nil else { return nil }
        return Picture(png: png, file: file)
    }
}

extension Fmt {
    /// 0.5, 8.4, 316 Mbps; 1.25 Gbps.
    static func speed(_ mbps: Double) -> (value: String, unit: String) {
        let v = mbps >= 1000 ? mbps / 1000 : mbps
        let digits = mbps >= 1000 ? 2 : mbps >= 100 || mbps == 0 ? 0 : 1
        return (v.formatted(.number.precision(.fractionLength(digits))), mbps >= 1000 ? "Gbps" : "Mbps")
    }
}
