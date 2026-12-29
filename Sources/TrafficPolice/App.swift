import SwiftUI
import TrafficCore

@main
struct TrafficPoliceApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    private let monitor = Monitor.shared

    var body: some Scene {
        MenuBarExtra {
            PopoverView().environment(monitor)
        } label: {
            Text(monitor.menuTitle).monospacedDigit()
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--show") { MainWindow.show() }
        Updater.shared.start()
    }

    func applicationWillTerminate(_ notification: Notification) { SpeedTester.shared.stop() }

    /// Launching the app again (Finder, Spotlight, `open`) shows the main window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        MainWindow.show()
        return false
    }
}

/// The main window, kept in AppKit so the menu bar, a relaunch and the popover can all open it.
@MainActor enum MainWindow {
    private static var window: NSWindow?

    static func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 720),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Traffic Police \(Updater.version)"
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: MainView().environment(Monitor.shared))
            w.center()
            w.setFrameAutosaveName("main")
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct PopoverView: View {
    @Environment(Monitor.self) private var m

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(Fmt.rate(m.rateIn), systemImage: "arrow.down")
                Spacer()
                Label(Fmt.rate(m.rateOut), systemImage: "arrow.up")
            }
            .font(.title3.monospacedDigit())
            Text("This \(m.settings.capPeriod.rawValue) · \(Fmt.bytes(m.period.total)) · \(m.network)")
                .font(.caption).foregroundStyle(.secondary)
            if m.onHotspot {
                Label("On a hotspot · \(Fmt.bytes(m.hotspot.used)) used since you connected", systemImage: "personalhotspot")
                    .font(.caption.weight(.medium)).foregroundStyle(Color.signal)
            }
            Divider()
            if m.periodApps.isEmpty {
                Text("No traffic recorded yet. Usage appears within a few seconds.")
                    .foregroundStyle(.secondary).padding(.vertical, 20)
            } else {
                ScrollView {
                    AppList(apps: Array(m.periodApps.prefix(15)), showFlow: false)
                }
                .frame(maxHeight: 340)
            }
            Divider()
            HStack {
                Button("Open Traffic Police") { MainWindow.show() }
                Spacer()
                UpdateButton()
                Button("Quit") { NSApp.terminate(nil) }
            }
        }
        .padding()
        .frame(width: 360)
    }
}
