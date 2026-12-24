import AppKit
import CoreLocation
import ServiceManagement
import TrafficCore

/// Location permission, needed only so macOS reveals the Wi-Fi network name.
@Observable final class LocationAccess: NSObject, CLLocationManagerDelegate {
    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored var onChange: (() -> Void)?
    var status: CLAuthorizationStatus

    override init() {
        status = manager.authorizationStatus
        super.init()
        manager.delegate = self
    }

    var granted: Bool { ![.notDetermined, .denied, .restricted].contains(status) }
    var summary: String {
        switch status {
        case .notDetermined: "Not requested"
        case .denied: CLLocationManager.locationServicesEnabled() ? "Denied" : "Location Services are off"
        case .restricted: "Restricted on this Mac"
        default: "Allowed"
        }
    }

    func request() {
        NSApp.activate(ignoringOtherApps: true)
        guard status == .notDetermined else { return openSettings() }
        manager.requestWhenInUseAuthorization()
        // On macOS the prompt reliably appears only once location is actually requested.
        manager.startUpdatingLocation()
    }

    func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        status = m.authorizationStatus
        if status != .notDetermined { m.stopUpdatingLocation() }
        onChange?()
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) { m.stopUpdatingLocation() }
    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}

/// Open at login: the system Login Items list, or a LaunchAgent when macOS refuses this app there.
@Observable final class LoginItem {
    private static let agent = LoginAgent(label: "com.nrvl.trafficpolice.login")
    var enabled = SMAppService.mainApp.status == .enabled || agent.installed
    var needsApproval = SMAppService.mainApp.status == .requiresApproval
    var error: String?

    func set(_ on: Bool) {
        error = nil
        do { on ? try turnOn() : try turnOff() } catch { self.error = error.localizedDescription }
        needsApproval = on && SMAppService.mainApp.status == .requiresApproval && !Self.agent.installed
        enabled = SMAppService.mainApp.status == .enabled || Self.agent.installed
    }

    private func turnOn() throws {
        let app = Bundle.main.bundleURL
        guard !app.path.hasPrefix("/Volumes/"), !app.path.contains("/AppTranslocation/") else {
            throw CocoaError(.fileWriteVolumeReadOnly, userInfo: [NSLocalizedDescriptionKey: "Move Traffic Police to Applications first."])
        }
        do {
            try SMAppService.mainApp.register()
            try Self.agent.remove() // never both, or the app opens twice
        } catch {
            // Turned off by the user in System Settings: that choice stands until they change it there.
            guard SMAppService.mainApp.status != .requiresApproval else { return }
            // macOS answers "Operation not permitted" to some apps without an Apple signature.
            try Self.agent.install(app: app)
        }
    }

    private func turnOff() throws {
        try Self.agent.remove()
        if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
    }

    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
