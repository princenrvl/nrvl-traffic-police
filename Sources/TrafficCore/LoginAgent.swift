import Foundation

/// Opens an app at login through a LaunchAgent file: works for apps without an Apple signature,
/// where the system Login Items call can fail with "Operation not permitted".
public struct LoginAgent {
    private let label: String
    private let file: URL

    public init(label: String, directory: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents")) {
        self.label = label
        file = directory.appendingPathComponent("\(label).plist")
    }

    public var installed: Bool { FileManager.default.fileExists(atPath: file.path) }

    public func install(app: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let plist: [String: Any] = ["Label": label, "ProgramArguments": ["/usr/bin/open", "-g", app.path], "RunAtLoad": true]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: file, options: .atomic)
    }

    public func remove() throws {
        if installed { try FileManager.default.removeItem(at: file) }
    }
}
