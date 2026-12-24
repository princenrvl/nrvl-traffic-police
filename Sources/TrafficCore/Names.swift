import Foundation

extension AppIdentity {
    /// A name people recognise. `id` (the path) stays the saved identity, so this also applies to old history.
    public static func displayName(id: String, name: String) -> String {
        // Every app's web pages load in this shared macOS helper; seen only when its owner can't be found.
        if id.contains("/WebKit.framework/") { return "Web content (app unknown)" }
        if id.hasPrefix("/usr/libexec/") || id.hasPrefix("/usr/sbin/") || id.hasPrefix("/System/"), let s = services[name] { return "\(s) (macOS)" }
        // Some tools name their program after the version ("2.1.346"): use the folder it lives in instead.
        if isVersion(name) {
            let skip: Set = ["versions", "releases", "bin", "current", "/"]
            if let folder = (id as NSString).pathComponents.dropLast().last(where: { !skip.contains($0) && !isVersion($0) }) { return folder }
        }
        return name
    }

    private static func isVersion(_ s: String) -> Bool { s.range(of: #"^v?\d+(\.\d+)+$"#, options: .regularExpression) != nil }

    private static let services = [
        "nsurlsessiond": "Background downloads",
        "mDNSResponder": "DNS & local discovery",
        "rapportd": "Handoff & nearby devices",
        "sharingd": "AirDrop & sharing",
        "appstoreagent": "App Store downloads",
        "softwareupdated": "Software updates",
        "mobileassetd": "macOS component downloads",
        "cloudd": "iCloud sync",
        "bird": "iCloud Drive",
        "apsd": "Push notifications",
        "helpd": "Help downloads",
        "dataaccessd": "Calendar & contacts sync",
        "accountsd": "Internet accounts",
        "syspolicyd": "App security checks",
        "trustd": "Certificate checks",
        "com.apple.geod": "Maps data",
        "parsecd": "Search suggestions",
        "networkserviceproxy": "iCloud Private Relay",
        "PasswordBreachAgent": "Password breach checks",
        "AirPlayXPCHelper": "AirPlay",
    ]
}
