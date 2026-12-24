import SwiftUI
import TrafficCore
import UserNotifications

/// Finds newer releases on GitHub, shows what changed, and replaces this app with the new one.
@Observable @MainActor
final class Updater: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Updater()
    static let repo = URL(string: "https://github.com/princenrvl/nrvl-traffic-police")!
    private static let feed = URL(string: "https://api.github.com/repos/princenrvl/nrvl-traffic-police/releases/latest")!
    nonisolated private static let notificationID = "update"

    static let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"

    private(set) var available: Update?
    private(set) var busy: String?
    @ObservationIgnored private var timer: Timer?

    /// Checks now and every 6 hours.
    func start() {
        guard Bundle.main.bundleIdentifier != nil else { return } // `swift run` has no version or notifications
        UNUserNotificationCenter.current().delegate = self
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in Task { @MainActor in await Updater.shared.check() } }
        Task { await check() }
    }

    /// `asked`: the user chose Check for Updates, so every outcome is shown.
    func check(asked: Bool = false) async {
        guard busy == nil else { return }
        if asked { busy = "Checking…" }
        defer { if asked { busy = nil } }
        var request = URLRequest(url: Self.feed, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            available = availableUpdate(in: data, current: Self.version)
        } catch {
            if asked { tell("Couldn't check for updates", error.localizedDescription) }
            return
        }
        if asked {
            available == nil ? tell("You're up to date", "Traffic Police \(Self.version) is the latest version.") : offer()
        } else if let available {
            await announce(available)
        }
    }

    /// One notification per version; the menu bar popover and About keep offering it after that.
    private func announce(_ update: Update) async {
        let d = UserDefaults.standard
        guard d.string(forKey: "notifiedVersion") != update.version else { return }
        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        d.set(update.version, forKey: "notifiedVersion")
        // Without permission to notify, the update window is the only way to say it.
        guard allowed else { return offer() }
        let c = UNMutableNotificationContent()
        c.title = "Traffic Police \(update.version) is available"
        c.body = String(Self.plain(update.notes).characters)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.notificationID, content: c, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.notification.request.identifier == Self.notificationID else { return await MainWindow.show() }
        // After a relaunch the click can arrive before the first check has finished.
        if await available == nil { await check(asked: true) } else { await offer() }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    /// Shows what changed; Update Now does the rest.
    func offer() {
        guard let update = available else { return }
        let alert = NSAlert()
        alert.messageText = "Traffic Police \(update.version) is available"
        alert.informativeText = "You have \(Self.version). The app updates itself and reopens. Your usage history is kept."
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
        let text = scroll.documentView as! NSTextView
        text.isEditable = false
        text.textContainerInset = NSSize(width: 6, height: 8)
        text.textStorage?.setAttributedString(NSAttributedString(Self.plain(update.notes)))
        text.font = .systemFont(ofSize: 12)
        text.textColor = .labelColor
        text.setAccessibilityLabel("What's new in \(update.version)")
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Update Now")
        alert.addButton(withTitle: "Later")
        present(alert) { if $0 == .alertFirstButtonReturn { self.install(update) } }
    }

    private func install(_ update: Update) {
        guard busy == nil else { return }
        busy = "Updating to \(update.version)…"
        let app = Bundle.main.bundleURL, id = Bundle.main.bundleIdentifier ?? ""
        Task {
            do {
                try await Task.detached { try await update.install(over: app, bundleID: id) }.value
                relaunch()
            } catch {
                busy = nil
                tell("Couldn't update", "\(error.localizedDescription)\n\nThe release page will open so you can download it yourself.")
                NSWorkspace.shared.open(update.page)
            }
        }
    }

    /// Opens the new version once this one has exited; opening earlier would only focus the old one.
    private func relaunch() {
        let helper = Process()
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        helper.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; exec open \"$1\" --args --show",
                            String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundlePath]
        try? helper.run()
        NSApp.terminate(nil)
    }

    private func tell(_ title: String, _ body: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = body
        present(alert) { _ in }
    }

    /// A modal alert opened from a main-actor task would block that queue, and with it traffic counting,
    /// until it is closed. Opened from the run loop, counting carries on behind it.
    private func present(_ alert: NSAlert, then: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                NSApp.activate(ignoringOtherApps: true)
                then(alert.runModal())
            }
        }
    }

    /// Release notes without their Markdown marks, keeping the line breaks.
    private static func plain(_ markdown: String) -> AttributedString {
        let bullets = markdown.replacingOccurrences(of: "(?m)^[-*] ", with: "• ", options: .regularExpression)
            .replacingOccurrences(of: "(?m)^#+ ", with: "", options: .regularExpression)
        return (try? AttributedString(markdown: bullets, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(bullets)
    }
}

/// "Check for Updates", or the update itself once one is known.
struct UpdateButton: View {
    var body: some View {
        let u = Updater.shared
        Button(u.busy ?? u.available.map { "Update to \($0.version)…" } ?? "Check for Updates") {
            if u.available != nil { u.offer() } else { Task { await u.check(asked: true) } }
        }
        .disabled(u.busy != nil)
    }
}
