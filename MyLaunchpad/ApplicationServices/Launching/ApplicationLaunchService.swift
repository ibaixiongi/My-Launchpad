import Foundation
import SharedCore

enum ApplicationLaunchOutcome: Equatable {
    case activatedExistingInstance
    case openedApplication
}

@MainActor
protocol ApplicationWorkspaceAccess: AnyObject {
    func isLaunchableApplication(at applicationURL: URL) -> Bool
    func activateRunningApplication(at applicationURL: URL) -> Bool?
    func openApplication(at applicationURL: URL) async throws
}

@MainActor
protocol ApplicationLaunching: AnyObject {
    func launch(_ application: AppRecord) async throws -> ApplicationLaunchOutcome
}

@MainActor
final class ApplicationLaunchService: ApplicationLaunching {
    private let workspace: ApplicationWorkspaceAccess

    init(workspace: ApplicationWorkspaceAccess) {
        self.workspace = workspace
    }

    func launch(_ application: AppRecord) async throws -> ApplicationLaunchOutcome {
        let displayName = Self.displayName(for: application)
        guard application.availability == .available,
              let canonicalPath = application.canonicalPath?.trimmingCharacters(
                  in: .whitespacesAndNewlines
              ),
              !canonicalPath.isEmpty else {
            throw RecoverableAppError.applicationUnavailable(displayName: displayName)
        }

        let applicationURL = URL(fileURLWithPath: canonicalPath, isDirectory: true)
            .standardizedFileURL
            .resolvingSymlinksInPath()
        guard workspace.isLaunchableApplication(at: applicationURL) else {
            throw RecoverableAppError.applicationUnavailable(displayName: displayName)
        }

        if let didActivate = workspace.activateRunningApplication(at: applicationURL) {
            guard didActivate else {
                throw RecoverableAppError.applicationLaunchFailed(displayName: displayName)
            }
            return .activatedExistingInstance
        }

        do {
            try await workspace.openApplication(at: applicationURL)
            return .openedApplication
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw RecoverableAppError.applicationLaunchFailed(displayName: displayName)
        }
    }

    private static func displayName(for application: AppRecord) -> String {
        for candidate in [
            application.customDisplayName,
            application.localizedName,
            application.bundleFilename,
        ] {
            let trimmed = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !trimmed.isEmpty { return trimmed }
        }
        return "未命名应用"
    }
}
