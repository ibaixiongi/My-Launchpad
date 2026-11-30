import Foundation
import SharedCore

enum HelperIntegrationFileLocation {
    static func shortcutConfigurationURL(
        fileManager: FileManager = .default
    ) throws -> URL {
#if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["MY_LAUNCHPAD_TEST_MODE"] == "1",
           let scope = environment["MY_LAUNCHPAD_TEMP_STORE"].flatMap(UUID.init(uuidString:)) {
            return fileManager.temporaryDirectory.appendingPathComponent(scope.uuidString)
                .appendingPathComponent(IntegrationContract.shortcutConfigurationFileName)
        }
#endif
        let applicationSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        )

        return applicationSupport
            .appendingPathComponent("My Launchpad", isDirectory: true)
            .appendingPathComponent("Integration", isDirectory: true)
            .appendingPathComponent(
                IntegrationContract.shortcutConfigurationFileName,
                isDirectory: false
            )
    }
}

