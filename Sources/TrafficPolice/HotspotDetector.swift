import Network
import Observation

/// Whether macOS says the current connection is a phone hotspot (it calls these "expensive").
@Observable @MainActor final class HotspotDetector {
    private(set) var detected = false
    @ObservationIgnored private let main = NWPathMonitor()
    @ObservationIgnored private let links = [NWPathMonitor(requiredInterfaceType: .wifi), NWPathMonitor(requiredInterfaceType: .wiredEthernet)]
    var onChange: (() -> Void)?

    init() {
        for m in [main] + links {
            m.pathUpdateHandler = { [weak self] _ in MainActor.assumeIsolated { self?.update() } }
            m.start(queue: .main)
        }
    }

    private func update() {
        let path = main.currentPath
        // A VPN hides the hotspot underneath it, so look at the Wi-Fi and cable links themselves.
        let tunnel = path.availableInterfaces.first?.type == .other
        let now = path.status == .satisfied && (path.isExpensive || tunnel && links.contains { $0.currentPath.status == .satisfied && $0.currentPath.isExpensive })
        guard now != detected else { return }
        detected = now
        onChange?()
    }
}
