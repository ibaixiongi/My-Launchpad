import Foundation
import SharedCore

struct AtomicShortcutConfigurationWriter {
    let destinationURL: URL
    var fileManager: FileManager = .default

    @discardableResult
    func write(_ configuration: ShortcutConfiguration) throws -> UUID {
        let id = UUID()
        try configuration.validateCompatibility()

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(ShortcutRegistrationRequest(configuration: configuration, requestID: id))
        let directory = destinationURL.deletingLastPathComponent()

        try fileManager.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        try data.write(to: destinationURL, options: .atomic)

        DistributedNotificationCenter.default().postNotificationName(
            IntegrationContract.shortcutConfigurationDidChange,
            object: nil,
            userInfo: nil,
            deliverImmediately: true
        )
        AppLog.ipc.info("Published shortcut configuration invalidation")
        return id
    }
}

