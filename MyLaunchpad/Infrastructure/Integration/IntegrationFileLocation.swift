import Foundation
import SharedCore

enum IntegrationFileLocation {
    static func shortcutConfigurationURL(
        fileManager: FileManager = .default
    ) throws -> URL {
        let applicationSupport = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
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

