import CryptoKit
import Foundation

/// A newer release on GitHub.
public struct Update: Equatable {
    public let version: String
    public let notes: String
    public let page: URL
    public let download: URL
    public let sha256: String
    public init(version: String, notes: String, page: URL, download: URL, sha256: String) {
        self.version = version; self.notes = notes; self.page = page; self.download = download; self.sha256 = sha256
    }
}

public struct UpdateError: LocalizedError {
    public let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

/// The update a GitHub "latest release" reply offers, or nil when it isn't newer or has no DMG with a checksum.
public func availableUpdate(in reply: Data, current: String) -> Update? {
    struct Release: Decodable {
        struct Asset: Decodable { let name: String, digest: String?, browser_download_url: URL }
        let tag_name: String, body: String?, html_url: URL, assets: [Asset]
    }
    guard let release = try? JSONDecoder().decode(Release.self, from: reply) else { return nil }
    let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
    guard version.compare(current, options: .numeric) == .orderedDescending,
          let asset = release.assets.first(where: { $0.name.hasSuffix(".dmg") }),
          let digest = asset.digest, digest.hasPrefix("sha256:") else { return nil }
    // The changes come first; the manual install steps after them don't matter here.
    let notes = (release.body ?? "").components(separatedBy: "**Install").first!.trimmingCharacters(in: .whitespacesAndNewlines)
    return Update(version: version, notes: notes, page: release.html_url, download: asset.browser_download_url,
                  sha256: digest.dropFirst("sha256:".count).lowercased())
}

extension Update {
    /// Downloads the DMG, checks it, and swaps `app` for the version inside. `app` is untouched if anything fails.
    public func install(over app: URL, bundleID: String) async throws {
        // macOS runs a quarantined app from a hidden read-only copy, and a disk image can't be written either.
        guard !app.path.contains("/AppTranslocation/"), !app.path.hasPrefix("/Volumes/"),
              FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path) else {
            throw UpdateError("The app can't replace itself here. Move it to Applications first.")
        }
        // On the app's own disk, so the swap at the end is a rename and never leaves half an app.
        let work = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        defer { try? FileManager.default.removeItem(at: work) }

        let (data, response) = try await URLSession.shared.data(from: download)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw UpdateError("The download failed.") }
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw UpdateError("The download is damaged: its checksum doesn't match the release.")
        }
        let image = work.appendingPathComponent("update.dmg"), mount = work.appendingPathComponent("mount")
        try data.write(to: image)
        try Self.run("/usr/bin/hdiutil", "attach", "-quiet", "-nobrowse", "-readonly", "-mountpoint", mount.path, image.path)
        defer { try? Self.run("/usr/bin/hdiutil", "detach", "-quiet", "-force", mount.path) }

        let staged = work.appendingPathComponent("new.app")
        try Self.run("/usr/bin/ditto", mount.appendingPathComponent("Traffic Police.app").path, staged.path)
        try Self.run("/usr/bin/codesign", "--verify", "--strict", staged.path)
        let info = NSDictionary(contentsOf: staged.appendingPathComponent("Contents/Info.plist"))
        guard info?["CFBundleIdentifier"] as? String == bundleID, info?["CFBundleShortVersionString"] as? String == version else {
            throw UpdateError("The download isn't version \(version) of this app.")
        }
        _ = try FileManager.default.replaceItemAt(app, withItemAt: staged, options: .usingNewMetadataOnly)
    }

    private static func run(_ tool: String, _ arguments: String...) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = arguments
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw UpdateError("\(p.executableURL!.lastPathComponent) failed (\(p.terminationStatus)).")
        }
    }
}
