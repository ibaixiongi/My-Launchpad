import AppKit
import SharedCore

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    private var compositionRoot: AppCompositionRoot?
    private let activeApplicationAtProcessStart: NSRunningApplication?

    override init() {
        activeApplicationAtProcessStart = NSWorkspace.shared.frontmostApplication
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let compositionRoot: AppCompositionRoot
        do {
            compositionRoot = try AppCompositionRoot(
                initialActiveApplication: activeApplicationAtProcessStart
            )
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "配置无法打开"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        if compositionRoot.recovered {
            let alert = NSAlert()
            alert.messageText = "已从最近有效快照恢复配置"
            alert.informativeText = "损坏的原始数据库已保留。"
            alert.runModal()
        }
        self.compositionRoot = compositionRoot
        ApplicationMenuBuilder.install(target: self)
        compositionRoot.start()
        AppLog.lifecycle.info("Main application finished launching")
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        compositionRoot?.integration.refresh()
    }

    func applicationShouldHandleReopen(
        _ sender: NSApplication,
        hasVisibleWindows flag: Bool
    ) -> Bool {
        if Self.reopenIsSuppressedForUITesting {
            return false
        }
        compositionRoot?.reopen()
        AppLog.ipc.info("Handled payload-free launcher toggle")
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        compositionRoot?.stopDiscovery()
        guard let pending = compositionRoot?.pendingCheckpoint else { return .terminateNow }
        Task {
            await pending.value
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // AppKit can close a transient menu window while our floating panel is still visible.
        compositionRoot?.isLauncherVisible != true
    }

    private static var reopenIsSuppressedForUITesting: Bool {
#if DEBUG
        ProcessInfo.processInfo.environment[
            "MY_LAUNCHPAD_SUPPRESS_REOPEN_FOR_UI_TESTING"
        ] == "1"
#else
        false
#endif
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(withTitle: "设置…", action: #selector(openSettings(_:)), keyEquivalent: "").target = self
        return menu
    }

    @objc
    private func openSettings(_ sender: Any?) {
        compositionRoot?.openSettings()
    }
}

