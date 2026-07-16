import Foundation

public struct HermesPaths: Sendable {
    public let settings: AppSettings

    public init(settings: AppSettings) {
        self.settings = settings
    }

    public var projectRoot: URL {
        URL(fileURLWithPath: settings.projectRootPath, isDirectory: true)
    }

    public var workspaceRoot: URL {
        URL(fileURLWithPath: settings.workspaceRootPath, isDirectory: true)
    }

    public var hermesRoot: URL {
        projectRoot.appending(path: ".hermes-home", directoryHint: .isDirectory)
    }

    public var hermesHome: URL {
        hermesRoot.appending(path: "profiles/\(settings.profileName)", directoryHint: .isDirectory)
    }

    public var configURL: URL {
        hermesHome.appending(path: "config.yaml")
    }

    public var envURL: URL {
        hermesHome.appending(path: ".env")
    }

    public var soulURL: URL {
        hermesHome.appending(path: "SOUL.md")
    }

    public var launcher: URL {
        URL(fileURLWithPath: settings.launcherPath)
    }

    public var pythonExecutable: URL {
        launcher.deletingLastPathComponent().appending(path: "python")
    }

    public var gatewayState: URL {
        hermesHome.appending(path: "gateway_state.json")
    }

    public var gatewayActions: URL {
        hermesHome.appending(path: "gateway_actions.json")
    }

    public var gatewayPID: URL {
        hermesHome.appending(path: "gateway.pid")
    }

    public var stateDB: URL {
        hermesHome.appending(path: "state.db")
    }

    public var authStore: URL {
        hermesHome.appending(path: "auth.json")
    }

    public var sessionsDir: URL {
        hermesHome.appending(path: "sessions", directoryHint: .isDirectory)
    }

    public var sessionModelOverridesURL: URL {
        sessionsDir.appending(path: "session_model_overrides.json")
    }

    public var sessionBindingsURL: URL {
        sessionsDir.appending(path: "sessions.json")
    }

    public var logsDir: URL {
        hermesHome.appending(path: "logs", directoryHint: .isDirectory)
    }

    public var cronDir: URL {
        hermesHome.appending(path: "cron", directoryHint: .isDirectory)
    }

    public var cronJobsURL: URL {
        cronDir.appending(path: "jobs.json")
    }

    public var cronOutputDir: URL {
        cronDir.appending(path: "output", directoryHint: .isDirectory)
    }

    public func cronOutputDir(for jobID: String) -> URL {
        cronOutputDir.appending(path: jobID, directoryHint: .isDirectory)
    }

    public var launchAgentLabel: String {
        "ai.hermes.gateway-\(settings.profileName)"
    }

    public var launchAgentPlist: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    public func gatewayCommand(_ args: [String]) -> [String] {
        [launcher.path, "-p", settings.profileName, "gateway"] + args
    }

    public func hermesCommand(_ args: [String]) -> [String] {
        [launcher.path, "-p", settings.profileName] + args
    }

    public func transcriptURL(for sessionID: String) -> URL {
        sessionsDir.appending(path: "session_\(sessionID).json")
    }

    public func latestRequestDumpURL() -> URL? {
        guard let contents = try? FileManager.default.contentsOfDirectory(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        return contents
            .filter { $0.lastPathComponent.hasPrefix("request_dump_") && $0.pathExtension == "json" }
            .sorted {
                let lhsDate = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rhsDate = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return lhsDate > rhsDate
            }
            .first
    }
}
