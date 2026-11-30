import AppKit
import Darwin
import SharedCore

@main
enum MyLaunchpadApplication {
    @MainActor
    static func main() {
#if DEBUG
        if let diagnosticExitCode = PhaseOneDiagnostics.runIfRequested(
            arguments: CommandLine.arguments
        ) {
            exit(diagnosticExitCode)
        }
        if let diagnosticExitCode = PhaseTwoDiagnostics.runIfRequested(
            arguments: CommandLine.arguments
        ) {
            exit(diagnosticExitCode)
        }
#endif

        let application = NSApplication.shared
        let delegate = ApplicationDelegate()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        AppLog.lifecycle.info("Starting the main application")
        application.run()
    }
}

