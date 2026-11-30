import AppKit
import SharedCore

@MainActor
final class ErrorAlertPresenter {
    func present(_ error: RecoverableAppError, from window: NSWindow?) {
        let alert = NSAlert()
        alert.alertStyle = error.severity == .blocking ? .critical : .warning
        alert.messageText = error.errorDescription ?? "操作失败"
        alert.informativeText = error.recovery.message
        alert.addButton(withTitle: error.recovery.title)

        if let window {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }
}

