import AppKit

@MainActor
enum ApplicationMenuBuilder {
    static func install(target: AnyObject) {
        let mainMenu = NSMenu()
        let applicationMenuItem = NSMenuItem()
        mainMenu.addItem(applicationMenuItem)

        let applicationMenu = NSMenu()
        let settingsItem = NSMenuItem(
            title: "设置…",
            action: Selector(("openSettings:")),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = target
        applicationMenu.addItem(settingsItem)
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(
            withTitle: "退出 My Launchpad",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )

        applicationMenuItem.submenu = applicationMenu
        NSApplication.shared.mainMenu = mainMenu
    }
}

