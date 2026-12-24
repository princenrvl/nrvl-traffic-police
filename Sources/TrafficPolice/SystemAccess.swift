import AppKit
import CoreLocation
import ServiceManagement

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

/// Open at login through the system Login Items list.
@Observable final class LoginItem {
    var enabled = SMAppService.mainApp.status == .enabled
    var needsApproval = SMAppService.mainApp.status == .requiresApproval
    var error: String?

    func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
        enabled = SMAppService.mainApp.status == .enabled
        needsApproval = SMAppService.mainApp.status == .requiresApproval
    }

    func openSettings() { SMAppService.openSystemSettingsLoginItems() }
}
