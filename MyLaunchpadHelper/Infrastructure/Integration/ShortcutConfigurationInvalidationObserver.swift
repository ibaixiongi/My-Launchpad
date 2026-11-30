import Foundation
import SharedCore

final class ShortcutConfigurationInvalidationObserver: NSObject {
    private let reader: FileShortcutConfigurationReader
    private let didReload: ((ShortcutRegistrationRequest) -> Void)?

    var didInvalidate: (() -> Void)?

    init(
        reader: FileShortcutConfigurationReader,
        didReload: ((ShortcutRegistrationRequest) -> Void)? = nil
    ) {
        self.reader = reader
        self.didReload = didReload
        super.init()
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    func start() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(configurationDidChange(_:)),
            name: IntegrationContract.shortcutConfigurationDidChange,
            object: nil
        )
    }

    func reloadAfterStartup() {
        reloadConfiguration(logMissingFileAsError: false)
    }

    @objc
    private func configurationDidChange(_ notification: Notification) {
        reloadConfiguration(logMissingFileAsError: true)
    }

    private func reloadConfiguration(logMissingFileAsError: Bool) {
        do {
            let configuration = try reader.read()
            didReload?(configuration)
            AppLog.ipc.info("Reloaded shortcut configuration")
        } catch let error as CocoaError
            where error.code == .fileReadNoSuchFile && !logMissingFileAsError {
            AppLog.helper.info("No shortcut configuration exists yet")
        } catch let error as RecoverableAppError {
            didInvalidate?()
            AppLog.errors.error("Rejected incompatible shortcut configuration: \(error.localizedDescription, privacy: .public)")
        } catch {
            didInvalidate?()
            AppLog.errors.error("Could not reload shortcut configuration")
        }
    }
}

