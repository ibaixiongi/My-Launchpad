import AppKit
import Foundation

@MainActor
final class MainApplicationLauncher {
    enum LaunchError: Error {
        case mainApplicationNotFound
    }

    func toggleLauncher(completion: @escaping (Result<Void, Error>) -> Void) {
        guard let applicationURL = MainApplicationURLResolver.resolve() else {
            completion(.failure(LaunchError.mainApplicationNotFound))
            return
        }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.createsNewApplicationInstance = false
#if DEBUG
        if ProcessInfo.processInfo.environment["MY_LAUNCHPAD_TEST_MODE"] == "1" {
            configuration.environment = ["MY_LAUNCHPAD_TEST_MODE": "1"]
        }
#endif
        NSWorkspace.shared.openApplication(
            at: applicationURL,
            configuration: configuration
        ) { _, error in
            let result: Result<Void, Error>
            if let error {
                result = .failure(error)
            } else {
                result = .success(())
            }

            DispatchQueue.main.async {
                completion(result)
            }
        }
    }
}

private enum MainApplicationURLResolver {
    static func resolve(fileManager: FileManager = .default) -> URL? {
        let helperBundleURL = Bundle.main.bundleURL

        let nestedCandidate = helperBundleURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        if nestedCandidate.lastPathComponent == "My Launchpad.app",
           fileManager.fileExists(atPath: nestedCandidate.path) {
            return nestedCandidate
        }

        let siblingCandidate = helperBundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("My Launchpad.app", isDirectory: true)
        if fileManager.fileExists(atPath: siblingCandidate.path) {
            return siblingCandidate
        }

        return nil
    }
}

