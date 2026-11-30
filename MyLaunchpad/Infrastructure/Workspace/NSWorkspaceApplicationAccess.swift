import AppKit

@MainActor
final class NSWorkspaceApplicationAccess: ApplicationWorkspaceAccess {
    private let workspace: NSWorkspace
    private let fileManager: FileManager

    init(
        workspace: NSWorkspace = .shared,
        fileManager: FileManager = .default
    ) {
        self.workspace = workspace
        self.fileManager = fileManager
    }

    func isLaunchableApplication(at applicationURL: URL) -> Bool {
        guard applicationURL.pathExtension.caseInsensitiveCompare("app") == .orderedSame else {
            return false
        }
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(
            atPath: applicationURL.path,
            isDirectory: &isDirectory
        ), isDirectory.boolValue else {
            return false
        }
        guard let resourceValues = try? applicationURL.resourceValues(
            forKeys: [.isApplicationKey]
        ), resourceValues.isApplication == true else {
            return false
        }
        return Bundle(url: applicationURL)?.executableURL != nil
    }

    func activateRunningApplication(at applicationURL: URL) -> Bool? {
        let targetURL = normalized(applicationURL)
        guard let runningApplication = workspace.runningApplications.first(where: {
            guard let bundleURL = $0.bundleURL else { return false }
            return normalized(bundleURL) == targetURL
        }) else {
            return nil
        }
        return runningApplication.activate(options: [.activateAllWindows])
    }

    func openApplication(at applicationURL: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.createsNewApplicationInstance = false

        try await withCheckedThrowingContinuation {
            (continuation: CheckedContinuation<Void, Error>) in
            let completion: @Sendable (NSRunningApplication?, Error?) -> Void = {
                runningApplication,
                error in
                if let error {
                    continuation.resume(throwing: error)
                } else if runningApplication != nil {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(
                        throwing: WorkspaceApplicationAccessError.noRunningApplication
                    )
                }
            }
            workspace.openApplication(
                at: applicationURL,
                configuration: configuration,
                completionHandler: completion
            )
        }
    }

    private func normalized(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }
}

private enum WorkspaceApplicationAccessError: Error {
    case noRunningApplication
}

import ServiceManagement

@MainActor
protocol OrganizationWorkspaceAccess {
    func reveal(_ path: String) -> Bool
    func openLoginSettings()
}

struct OrganizationWorkspace: OrganizationWorkspaceAccess {
    func reveal(_ path: String) -> Bool {
        NSWorkspace.shared.selectFile(path, inFileViewerRootedAtPath: "")
    }

    func openLoginSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
