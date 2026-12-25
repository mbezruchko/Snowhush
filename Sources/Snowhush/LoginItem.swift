import Foundation
import ServiceManagement

/// Whether Snowhush opens at login. Before macOS 13 an app can't ask for that without a helper app inside it, so there a
/// launch agent opens it.
enum LoginItem {
    static var isOn: Bool {
        if #available(macOS 13, *) { return SMAppService.mainApp.status == .enabled }
        return hasAgent
    }

    static func toggle() throws {
        if #available(macOS 13, *) {
            let service = SMAppService.mainApp
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } else if hasAgent {
            try FileManager.default.removeItem(at: agent)
        } else {
            try addAgent()
        }
    }

    /// On a Mac updated since the agent was made, the system's own login item takes its place.
    static func carryOver() {
        guard #available(macOS 13, *), hasAgent else { return }
        do {
            if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
            try FileManager.default.removeItem(at: agent)
        } catch {
            NSLog("Snowhush: could not carry the login item over: \(error)")
        }
    }

    private static let identifier = Bundle.main.bundleIdentifier ?? "com.mbezruchko.Snowhush"
    private static let agent = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(identifier).plist")
    private static var hasAgent: Bool { FileManager.default.fileExists(atPath: agent.path) }

    /// Read by the system at the next login. The app is opened by its identifier, wherever it has been moved since.
    private static func addAgent() throws {
        let job: [String: Any] = ["Label": identifier, "ProgramArguments": ["/usr/bin/open", "-g", "-b", identifier], "RunAtLoad": true]
        let data = try PropertyListSerialization.data(fromPropertyList: job, format: .xml, options: 0)
        try FileManager.default.createDirectory(at: agent.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: agent, options: .atomic)
    }
}
