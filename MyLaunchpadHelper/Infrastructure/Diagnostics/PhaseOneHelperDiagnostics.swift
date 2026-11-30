#if DEBUG
import AppKit
import Foundation
import SharedCore

@MainActor
enum PhaseOneHelperDiagnostics {
    private static let observeFlag = "--phase1-observe-shortcut-invalidation"

    static func runIfRequested(
        arguments: [String],
        application: NSApplication
    ) -> Int32? {
        guard let flagIndex = arguments.firstIndex(of: observeFlag) else {
            return nil
        }

        let firstValueIndex = arguments.index(after: flagIndex)
        let requiredIndices = (0..<3).map { arguments.index(firstValueIndex, offsetBy: $0) }
        guard requiredIndices.allSatisfy(arguments.indices.contains) else {
            AppLog.errors.error("Phase 1 helper diagnostic is missing arguments")
            return 64
        }

        let controller = HelperInvalidationDiagnosticController(
            application: application,
            configurationURL: URL(fileURLWithPath: arguments[requiredIndices[0]]),
            readyURL: URL(fileURLWithPath: arguments[requiredIndices[1]]),
            acknowledgementURL: URL(fileURLWithPath: arguments[requiredIndices[2]])
        )
        controller.start()
        application.run()
        return controller.exitCode
    }
}

@MainActor
private final class HelperInvalidationDiagnosticController {
    private let application: NSApplication
    private let readyURL: URL
    private let acknowledgementURL: URL
    private var observer: ShortcutConfigurationInvalidationObserver?
    private var timeoutTimer: Timer?

    private(set) var exitCode: Int32 = 1

    init(
        application: NSApplication,
        configurationURL: URL,
        readyURL: URL,
        acknowledgementURL: URL
    ) {
        self.application = application
        self.readyURL = readyURL
        self.acknowledgementURL = acknowledgementURL

        let reader = FileShortcutConfigurationReader(sourceURL: configurationURL)
        observer = ShortcutConfigurationInvalidationObserver(
            reader: reader,
            didReload: { [weak self] configuration in
                self?.acknowledge(configuration.configuration)
            }
        )
    }

    func start() {
        observer?.start()

        do {
            try Data("ready".utf8).write(to: readyURL, options: .atomic)
        } catch {
            AppLog.errors.error("Helper diagnostic could not signal readiness")
            application.terminate(nil)
            return
        }

        timeoutTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: false) {
            [weak self] _ in
            guard let self else { return }
            AppLog.errors.error("Helper invalidation diagnostic timed out")
            self.application.terminate(nil)
        }
    }

    private func acknowledge(_ configuration: ShortcutConfiguration) {
        do {
            let data = try JSONEncoder().encode(configuration)
            try data.write(to: acknowledgementURL, options: .atomic)
            exitCode = 0
        } catch {
            AppLog.errors.error("Helper diagnostic could not write acknowledgement")
            exitCode = 1
        }

        timeoutTimer?.invalidate()
        application.terminate(nil)
    }
}
#endif

