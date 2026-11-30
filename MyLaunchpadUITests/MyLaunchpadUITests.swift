import AppKit
import XCTest

final class MyLaunchpadUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        let application = XCUIApplication()
        if application.state != .notRunning {
            application.terminate()
        }
    }

    func testOnboardingResumesAndFinishesInTemporaryStore() {
        let app = makeApplication()
        app.launchEnvironment["MY_LAUNCHPAD_TEST_ONBOARDING"] = "1"
        app.launchEnvironment["MY_LAUNCHPAD_TEMP_STORE"] = UUID().uuidString
        app.launch()
        XCTAssertTrue(app.staticTexts["从 Dock 打开启动台"].waitForExistence(timeout: 5))
        app.buttons["继续"].click()
        XCTAssertTrue(app.staticTexts["选择全局快捷键"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["选择全局快捷键"].waitForExistence(timeout: 5))
        app.buttons["重新开始"].click()
        XCTAssertTrue(app.staticTexts["从 Dock 打开启动台"].exists)
        app.buttons["继续"].click()
        app.buttons["稍后设置"].click()
        app.buttons["稍后设置"].click()
        app.buttons["继续"].click()
        app.buttons["开始扫描"].click()
        app.buttons["使用当前或推荐布局"].click()
        XCTAssertTrue(app.dialogs["launcher.overlay.window"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        XCTAssertTrue(app.dialogs["launcher.overlay.window"].waitForExistence(timeout: 5))
    }

    func testLauncherShellAndSettingsEntry() {
        let application = makeApplication()
        application.launch()

        let launcherWindow = application.dialogs["launcher.overlay.window"]
        let searchPlaceholder = application.searchFields["launcher.search-placeholder"]
        XCTAssertTrue(launcherWindow.waitForExistence(timeout: 5))
        XCTAssertTrue(searchPlaceholder.waitForExistence(timeout: 5))
        XCTAssertTrue(application.collectionViews["launcher.grid-placeholder"].exists)
        XCTAssertTrue(application.groups["launcher.pagination-placeholder"].exists)

        application.typeKey(",", modifierFlags: .command)

        let settingsWindow = application.windows["My Launchpad 设置"]
        XCTAssertTrue(settingsWindow.waitForExistence(timeout: 5))
        XCTAssertTrue(application.staticTexts["settings.title"].exists)
        XCTAssertTrue(searchPlaceholder.waitForNonExistence(timeout: 5))
    }

    func testEscapeDestroysOverlayWindow() {
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        XCTAssertTrue(waitForFrontmostApplication(bundleIdentifier: "com.apple.finder"))

        let application = makeApplication()
        application.launch()

        let launcherWindow = application.dialogs["launcher.overlay.window"]
        let searchPlaceholder = application.searchFields["launcher.search-placeholder"]
        XCTAssertTrue(launcherWindow.waitForExistence(timeout: 5))
        XCTAssertTrue(searchPlaceholder.waitForExistence(timeout: 5))

        application.typeKey(.escape, modifierFlags: [])

        XCTAssertTrue(searchPlaceholder.waitForNonExistence(timeout: 5))
        XCTAssertTrue(launcherWindow.waitForNonExistence(timeout: 5))
    }

    func testBlankClickDestroysOverlayWindow() {
        let application = makeApplication()
        application.launch()

        let launcherWindow = application.dialogs["launcher.overlay.window"]
        let background = application.groups["launcher.background"]
        XCTAssertTrue(launcherWindow.waitForExistence(timeout: 5))
        XCTAssertTrue(background.waitForExistence(timeout: 5))

        let viewport = application.groups["launcher.grid.viewport"]
        XCTAssertTrue(viewport.waitForExistence(timeout: 3))
        viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.50)).click()

        XCTAssertTrue(background.waitForNonExistence(timeout: 5))
        XCTAssertTrue(launcherWindow.waitForNonExistence(timeout: 5))
    }

    func testFocusChangeDestroysOverlayWindow() {
        let application = makeApplication()
        application.launch()

        let launcherWindow = application.dialogs["launcher.overlay.window"]
        XCTAssertTrue(launcherWindow.waitForExistence(timeout: 5))

        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()

        XCTAssertTrue(launcherWindow.waitForNonExistence(timeout: 5))
        XCTAssertTrue(waitForFrontmostApplication(bundleIdentifier: "com.apple.finder"))
    }

    func testPointerSelectsDisplayAndOverlayStaysOnOpeningDisplay() throws {
        let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
        try XCTSkipUnless(screens.count >= 2, "Requires an internal and external display")
        guard let firstScreen = screens.first,
              let secondScreen = screens.first(where: {
                  abs($0.frame.minX - firstScreen.frame.minX) > 1
              })
        else {
            throw XCTSkip("Requires two displays at different horizontal positions")
        }

        let originalPointerLocation = NSEvent.mouseLocation
        defer {
            _ = movePointer(toAppKitPoint: originalPointerLocation)
        }

        XCTAssertTrue(movePointer(to: firstScreen))
        let application = makeApplication()
        application.launch()

        var launcherWindow = application.dialogs["launcher.overlay.window"]
        XCTAssertTrue(launcherWindow.waitForExistence(timeout: 5))
        XCTAssertEqual(launcherWindow.frame.minX, firstScreen.frame.minX, accuracy: 2)
        XCTAssertEqual(launcherWindow.frame.width, firstScreen.frame.width, accuracy: 2)

        XCTAssertTrue(movePointer(to: secondScreen))
        XCTAssertEqual(launcherWindow.frame.minX, firstScreen.frame.minX, accuracy: 2)

        application.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(launcherWindow.waitForNonExistence(timeout: 5))

        application.launch()
        launcherWindow = application.dialogs["launcher.overlay.window"]
        XCTAssertTrue(launcherWindow.waitForExistence(timeout: 5))
        XCTAssertEqual(launcherWindow.frame.minX, secondScreen.frame.minX, accuracy: 2)
        XCTAssertEqual(launcherWindow.frame.width, secondScreen.frame.width, accuracy: 2)
    }

    func testWallpaperFailureUsesLocalFallback() {
        let application = makeApplication(
            additionalEnvironment: ["MY_LAUNCHPAD_FORCE_WALLPAPER_FALLBACK": "1"]
        )
        application.launch()

        let launcherWindow = application.dialogs["launcher.overlay.window"]
        XCTAssertTrue(launcherWindow.waitForExistence(timeout: 5))
        let background = application.groups["launcher.background"]
        XCTAssertTrue(background.waitForExistence(timeout: 5))
        XCTAssertEqual(background.label, "本地渐变背景")
    }

    func testDefaultLogicalGridIsSharedAcrossConnectedDisplays() throws {
        let screens = NSScreen.screens.sorted { $0.frame.minX < $1.frame.minX }
        try XCTSkipUnless(screens.count >= 2, "Requires an internal and external display")
        guard let firstScreen = screens.first,
              let secondScreen = screens.first(where: {
                  abs($0.frame.minX - firstScreen.frame.minX) > 1
              }) else {
            throw XCTSkip("Requires two displays at different horizontal positions")
        }

        let originalPointerLocation = NSEvent.mouseLocation
        defer { _ = movePointer(toAppKitPoint: originalPointerLocation) }
        let application = makeApplication()

        XCTAssertTrue(movePointer(to: firstScreen))
        application.launch()
        XCTAssertTrue(
            application.collectionViews["launcher.grid-placeholder"].waitForExistence(timeout: 5)
        )
        assertDefaultLogicalGridIsVisible(in: application)
        XCTAssertTrue(application.buttons["launcher.page.add"].exists)
        application.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(
            application.dialogs["launcher.overlay.window"].waitForNonExistence(timeout: 5)
        )

        XCTAssertTrue(movePointer(to: secondScreen))
        application.launch()
        XCTAssertTrue(
            application.collectionViews["launcher.grid-placeholder"].waitForExistence(timeout: 5)
        )
        assertDefaultLogicalGridIsVisible(in: application)
        XCTAssertTrue(application.buttons["launcher.page.add"].exists)
    }

    func testLongPressEntersEditingAndEscapeUnwindsBeforeClosing() {
        // XCTest reactivates the app before typing. Keep that synthetic reopen from
        // toggling the panel before the second Escape reaches it.
        let application = makeApplication(additionalEnvironment: [
            "MY_LAUNCHPAD_PHASE5_FIXTURE": "1",
            "MY_LAUNCHPAD_SUPPRESS_REOPEN_FOR_UI_TESTING": "1",
        ])
        application.launch()

        let launcherWindow = application.dialogs["launcher.overlay.window"]
        let firstApp = slot(0, in: application)
        let status = application.staticTexts["launcher.interaction.status"]
        XCTAssertTrue(launcherWindow.waitForExistence(timeout: 5))
        XCTAssertTrue(firstApp.waitForExistence(timeout: 5))

        XCTAssertTrue(pressMouse(on: firstApp, duration: 0.7))
        XCTAssertTrue(waitForLabel("整理模式", on: status))

        application.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(launcherWindow.exists, "First Escape exits editing without closing")
        XCTAssertNotEqual(status.label, "整理模式")

        application.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(launcherWindow.waitForNonExistence(timeout: 5))
    }

    func testPageDotJumpsToSecondPage() {
        let application = makePhaseFiveApplication()
        application.launch()
        XCTAssertTrue(
            application.collectionViews["launcher.grid-placeholder"].waitForExistence(timeout: 5)
        )

        let secondPage = application.buttons["第二页"]
        XCTAssertTrue(secondPage.waitForExistence(timeout: 5))
        secondPage.click()
        XCTAssertTrue(
            waitForLabel("音乐", on: slot(1, in: application)),
            "Clicking the second page dot should reveal its items"
        )
    }

    func testHideRestoreAndArrangeThroughLauncherMenus() {
        let app = makeOrganizationApplication()
        app.launch()
        let first = slot(0, in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.rightClick()
        app.menuItems["隐藏"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(waitForLabel("空槽 1", on: first))
        app.descendants(matching: .any)["launcher.tag.hidden"].click()
        let hidden = app.buttons["邮件"]
        XCTAssertTrue(hidden.waitForExistence(timeout: 3))
        hidden.rightClick()
        app.menuItems["恢复到未整理区"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertFalse(hidden.exists)
        app.typeKey(.escape, modifierFlags: [])
        let drawer = app.buttons["未整理 (1)"]
        drawer.click()
        let heading = app.staticTexts["未整理"]
        XCTAssertTrue(heading.waitForExistence(timeout: 3))
        let window = app.dialogs["launcher.overlay.window"]
        XCTAssertLessThan(heading.frame.minX, window.frame.midX)
        XCTAssertGreaterThan(app.buttons["全部自动排列"].frame.midX, window.frame.midX)
        XCTAssertTrue(app.buttons["邮件"].waitForExistence(timeout: 3))
        app.buttons["全部自动排列"].click()
        app.buttons["排列"].click()
        XCTAssertTrue(app.staticTexts["没有应用"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["未整理 (0)"].exists)
        XCTAssertFalse(app.buttons["未整理"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(waitForLabel("空槽 1", on: first))
        XCTAssertEqual(slot(3, in: app).label, "日历")
    }

    func testStableHoverCreatesFolderAndEscapeClosesItsOverlay() {
        let app = makeOrganizationApplication()
        app.launch()
        let source = slot(0, in: app)
        let target = slot(3, in: app)
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        let iconCenter = CGVector(dx: 0.5, dy: 0.4)
        let start = source.coordinate(withNormalizedOffset: iconCenter)
        let end = target.coordinate(withNormalizedOffset: iconCenter)
        start.click(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0.8)
        XCTAssertTrue(waitForLabel("新建文件夹", on: target))
        app.typeKey(.escape, modifierFlags: [])
        target.click()
        XCTAssertTrue(app.buttons["重命名"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["邮件"].exists)
        XCTAssertTrue(app.buttons["日历"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(app.buttons["重命名"].exists)
        XCTAssertTrue(target.exists)

        target.rightClick()
        app.menuItems["重命名…"].click()
        let field = app.sheets.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        XCTAssertGreaterThanOrEqual(field.frame.width, 250)
        XCTAssertEqual(field.value as? String, "新建文件夹")
        app.buttons["保存"].click()
        XCTAssertTrue(waitForLabel("新建文件夹", on: target))
    }

    func testDirectDragMovesItemIntoEmptySlot() {
        let application = makePhaseFiveApplication()
        application.launch()

        let source = slot(0, in: application)
        let destination = slot(4, in: application)
        XCTAssertTrue(source.waitForExistence(timeout: 5))
        XCTAssertTrue(destination.waitForExistence(timeout: 5))
        XCTAssertEqual(source.label, "邮件")

        XCTAssertTrue(dragMouse(from: source, to: destination))

        XCTAssertTrue(waitForLabel("邮件", on: destination))
        XCTAssertEqual(source.label, "空槽 1")
    }

    func testPinyinSearchAndClearingRestoresPriorPage() throws {
        try XCTSkipIf(
            !NSRunningApplication.runningApplications(
                withBundleIdentifier: "com.openai.codex"
            ).isEmpty,
            "Codex owns a visible nonactivating window in this hosted test session and "
                + "XCTest treats it as an interrupting element while typing into the launcher panel"
        )
        let application = makeApplication(
            additionalEnvironment: [
                "MY_LAUNCHPAD_PHASE5_FIXTURE": "1",
                "MY_LAUNCHPAD_SUPPRESS_FOCUS_LOSS_FOR_UI_TESTING": "1",
                "MY_LAUNCHPAD_SUPPRESS_REOPEN_FOR_UI_TESTING": "1",
            ]
        )
        application.launch()
        XCTAssertTrue(
            application.collectionViews["launcher.grid-placeholder"].waitForExistence(timeout: 5)
        )
        let originalSelection = slot(0, in: application)
        XCTAssertTrue(waitForLabel("邮件", on: originalSelection))
        application.typeKey(.rightArrow, modifierFlags: [])
        XCTAssertEqual(originalSelection.value as? String, "已选择")

        let searchField = application.searchFields["launcher.search-placeholder"]
        application.typeText("yj")
        XCTAssertEqual(searchField.value as? String, "yj")
        let result = application.groups.matching(
            NSPredicate(
                format: "identifier BEGINSWITH 'launcher.search.result.' AND label == '邮件'"
            )
        ).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 5))

        application.typeKey("a", modifierFlags: .command)
        application.typeKey(.delete, modifierFlags: [])
        XCTAssertTrue(result.waitForNonExistence(timeout: 5))
        XCTAssertTrue(
            waitForLabel("邮件", on: originalSelection),
            "Clearing search should restore the page that was visible before searching"
        )
        XCTAssertEqual(
            originalSelection.value as? String,
            "已选择",
            "Clearing search should restore the keyboard selection"
        )

        application.typeText("yj")
        XCTAssertTrue(result.waitForExistence(timeout: 5))
        application.typeKey(.return, modifierFlags: [])
        let recoverableFailure = application.staticTexts[
            "找不到“邮件”的可启动副本。"
        ]
        XCTAssertTrue(recoverableFailure.waitForExistence(timeout: 5))
        XCTAssertTrue(application.dialogs["launcher.overlay.window"].exists)
    }

    private func makeApplication(
        additionalEnvironment: [String: String] = [:]
    ) -> XCUIApplication {
        let application = XCUIApplication()
        application.launchArguments = ["-ApplePersistenceIgnoreState", "YES"]
        application.launchEnvironment = ["MY_LAUNCHPAD_TEST_MODE": "1"]
            .merging(additionalEnvironment) { _, latest in latest }
        return application
    }

    private func makeOrganizationApplication() -> XCUIApplication {
        makeApplication(additionalEnvironment: [
            "MY_LAUNCHPAD_PHASE5_FIXTURE": "1",
            "MY_LAUNCHPAD_SUPPRESS_FOCUS_LOSS_FOR_UI_TESTING": "1",
            "MY_LAUNCHPAD_SUPPRESS_REOPEN_FOR_UI_TESTING": "1",
        ])
    }

    private func makePhaseFiveApplication() -> XCUIApplication {
        makeApplication(additionalEnvironment: ["MY_LAUNCHPAD_PHASE5_FIXTURE": "1"])
    }

    private func slot(_ index: Int, in application: XCUIApplication) -> XCUIElement {
        application.groups
            .matching(identifier: "launcher.grid.slot.\(index)")
            .matching(NSPredicate(format: "label != ''"))
            .firstMatch
    }

    private func waitForLabel(
        _ label: String,
        on element: XCUIElement,
        timeout: TimeInterval = 5
    ) -> Bool {
        XCTWaiter.wait(
            for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", label),
                object: element
            )],
            timeout: timeout
        ) == .completed
    }

    private func waitForFrontmostApplication(
        bundleIdentifier: String,
        timeout: TimeInterval = 5
    ) -> Bool {
        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleIdentifier
            },
            object: nil
        )
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    private func pressMouse(on element: XCUIElement, duration: TimeInterval) -> Bool {
        guard element.exists, element.isHittable else { return false }
        let coordinate = element.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
        )
        coordinate.click(forDuration: duration, thenDragTo: coordinate)
        return true
    }

    private func dragMouse(
        from source: XCUIElement,
        to destination: XCUIElement
    ) -> Bool {
        guard source.exists, source.isHittable,
              destination.exists, destination.isHittable else { return false }
        let start = source.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
        )
        let end = destination.coordinate(
            withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)
        )
        start.click(forDuration: 0.05, thenDragTo: end)
        return true
    }

    private func assertDefaultLogicalGridIsVisible(in application: XCUIApplication) {
        let slots = application.groups.matching(
            NSPredicate(
                format: "identifier BEGINSWITH 'launcher.grid.slot.' AND label != ''"
            )
        )
        XCTAssertEqual(slots.count, 35)

        let windowFrame = application.dialogs["launcher.overlay.window"].frame
        let viewportFrame = application.groups["launcher.grid.viewport"].frame
        let collectionFrame = application.collectionViews["launcher.grid-placeholder"].frame
        for index in 0..<slots.count {
            let slotFrame = slots.element(boundBy: index).frame
            XCTAssertTrue(
                windowFrame.contains(slotFrame),
                "Logical slot \(index) is outside the launcher window: \(slotFrame); "
                    + "viewport=\(viewportFrame), collection=\(collectionFrame)"
            )
        }
    }

    private func movePointer(toAppKitPoint point: NSPoint) -> Bool {
        guard let mainScreenFrame = NSScreen.screens.first?.frame else {
            return false
        }
        let quartzPoint = CGPoint(
            x: point.x,
            y: mainScreenFrame.maxY - point.y
        )
        guard CGWarpMouseCursorPosition(quartzPoint) == .success else {
            return false
        }

        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                let current = NSEvent.mouseLocation
                return abs(current.x - point.x) <= 2 && abs(current.y - point.y) <= 2
            },
            object: nil
        )
        return XCTWaiter.wait(for: [expectation], timeout: 2) == .completed
    }

    private func movePointer(to screen: NSScreen) -> Bool {
        let destination = screen.frame.center
        guard let mainScreenFrame = NSScreen.screens.first?.frame else {
            return false
        }
        let quartzPoint = CGPoint(
            x: destination.x,
            y: mainScreenFrame.maxY - destination.y
        )
        guard CGWarpMouseCursorPosition(quartzPoint) == .success else {
            return false
        }

        let expectation = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                screen.frame.contains(NSEvent.mouseLocation)
            },
            object: nil
        )
        return XCTWaiter.wait(for: [expectation], timeout: 2) == .completed
    }
}

private extension NSRect {
    var center: NSPoint {
        NSPoint(x: midX, y: midY)
    }
}


extension MyLaunchpadUITests {
    func testGearOpensSettingsAndAppliedLabelsSurviveRelaunch() throws {
        let id = UUID()
        let config = FileManager.default.temporaryDirectory.appendingPathComponent(id.uuidString)
        defer { try? FileManager.default.removeItem(at: config) }
        let app = makeApplication(additionalEnvironment: [
            "MY_LAUNCHPAD_TEMP_STORE": id.uuidString, "MY_LAUNCHPAD_SUPPRESS_FOCUS_LOSS_FOR_UI_TESTING": "1"
        ])
        for launch in 0..<2 {
            app.launch()
            defer { app.terminate() }
            let gear = app.buttons["launcher.settings"]
            XCTAssertTrue(gear.waitForExistence(timeout: 6))
            gear.click()
            let labels = app.descendants(matching: .any).matching(identifier: "settings.labels").firstMatch
            XCTAssertTrue(labels.waitForExistence(timeout: 5))
            XCTAssertEqual((labels.value as? NSNumber)?.boolValue ?? ((labels.value as? String) == "1"), launch == 0)
            if launch == 0 {
                labels.click()
                app.buttons["应用设置"].click()
                XCTAssertTrue(app.staticTexts["设置已保存。"].waitForExistence(timeout: 5))
            }
        }
    }
}
