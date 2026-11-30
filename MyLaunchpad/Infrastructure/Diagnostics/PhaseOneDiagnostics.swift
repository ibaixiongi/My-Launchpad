#if DEBUG
import Foundation
import SharedCore

enum PhaseOneDiagnostics {
    private static let writeConfigurationFlag = "--phase1-write-shortcut-configuration"

    static func runIfRequested(arguments: [String]) -> Int32? {
        guard let flagIndex = arguments.firstIndex(of: writeConfigurationFlag) else {
            return nil
        }

        let pathIndex = arguments.index(after: flagIndex)
        guard arguments.indices.contains(pathIndex) else {
            AppLog.errors.error("Phase 1 diagnostic is missing its destination")
            return 64
        }

        do {
            let writer = AtomicShortcutConfigurationWriter(
                destinationURL: URL(fileURLWithPath: arguments[pathIndex])
            )
            try writer.write(.defaultShortcut)
            return 0
        } catch {
            AppLog.errors.error("Phase 1 configuration diagnostic failed")
            return 1
        }
    }
}
#endif

