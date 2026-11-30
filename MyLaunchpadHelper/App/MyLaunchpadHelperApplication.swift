import AppKit
import Darwin
import SharedCore

@main
enum MyLaunchpadHelperApplication {
    @MainActor
    static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)

#if DEBUG
        if let diagnosticExitCode = PhaseOneHelperDiagnostics.runIfRequested(
            arguments: CommandLine.arguments,
            application: application
        ) {
            exit(diagnosticExitCode)
        }
#endif

        if CommandLine.arguments.contains("--toggle-launcher") {
            runToggleCommand(application: application)
            return
        }

        let delegate = HelperApplicationDelegate()
        application.delegate = delegate
        AppLog.helper.info("Starting the background helper")
        application.run()
    }

    @MainActor
    private static func runToggleCommand(application: NSApplication) {
        let launcher = MainApplicationLauncher()
        launcher.toggleLauncher { result in
            switch result {
            case .success:
                AppLog.ipc.info("Sent payload-free launcher toggle")
            case .failure:
                AppLog.errors.error("Failed to send launcher toggle")
            }
            application.terminate(nil)
        }
        application.run()
    }
}

