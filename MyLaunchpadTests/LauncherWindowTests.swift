import AppKit
import AVFoundation
import CoreImage
import SharedCore
import XCTest

final class LauncherScreenGeometryTests: XCTestCase {
    func testPointerSelectionSupportsNegativeExternalDisplayCoordinates() {
        let frames = [
            NSRect(x: 0, y: 0, width: 1440, height: 900),
            NSRect(x: -1920, y: -120, width: 1920, height: 1080),
        ]

        XCTAssertEqual(
            LauncherScreenGeometry.indexOfScreen(
                containing: NSPoint(x: -800, y: 400),
                frames: frames
            ),
            1
        )
        XCTAssertEqual(
            LauncherScreenGeometry.indexOfScreen(
                containing: NSPoint(x: 700, y: 400),
                frames: frames
            ),
            0
        )
    }

    func testContentSafeFrameIntersectsVisibleFrameAndSafeArea() {
        let geometry = LauncherScreenGeometry(
            screenFrame: NSRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: NSRect(x: 76, y: 0, width: 1364, height: 876),
            safeAreaInsets: NSEdgeInsets(top: 30, left: 0, bottom: 0, right: 0)
        )

        XCTAssertEqual(
            geometry.contentSafeFrame,
            NSRect(x: 76, y: 0, width: 1364, height: 870)
        )
    }

    func testContentSafeFrameConvertsToWindowLocalCoordinates() {
        let geometry = LauncherScreenGeometry(
            screenFrame: NSRect(x: -1920, y: -120, width: 1920, height: 1080),
            visibleFrame: NSRect(x: -1920, y: -80, width: 1920, height: 1016),
            safeAreaInsets: NSEdgeInsetsZero
        )

        XCTAssertEqual(
            geometry.windowLocalContentSafeFrame,
            NSRect(x: 0, y: 40, width: 1920, height: 1016)
        )
    }

    func testInvalidGeometryFallsBackToWholeScreen() {
        let geometry = LauncherScreenGeometry(
            screenFrame: NSRect(x: 0, y: 0, width: 100, height: 100),
            visibleFrame: .zero,
            safeAreaInsets: NSEdgeInsetsZero
        )

        XCTAssertEqual(geometry.contentSafeFrame, geometry.screenFrame)
    }
}

final class WallpaperImageRendererTests: XCTestCase {
    func testUnreadableWallpaperReturnsNil() async {
        let renderer = WallpaperImageRenderer()
        let result = await renderer.renderBlurredImage(
            at: URL(fileURLWithPath: "/private/tmp/my-launchpad-missing-wallpaper"),
            targetPixelSize: CGSize(width: 64, height: 64),
            blurRadius: 8
        )

        XCTAssertNil(result)
    }
}


extension LauncherScreenGeometryTests {
    @MainActor
    func testCompactHeaderLeavesGridCenteredInSafeArea() throws {
        let frame = NSRect(x: 0, y: 0, width: 1280, height: 800)
        for safe in [NSRect(x: 0, y: 64, width: 1280, height: 705),
                     NSRect(x: 64, y: 0, width: 1216, height: 769)] {
            let page = PageRecord(order: 0, createdAt: .distantPast)
            let state = LaunchpadState(pages: [page], schemaMetadata: PhaseTwoTestFixtures.metadata())
            let root = LauncherViewController(state: state, selectedPageID: page.id, windowBounds: frame,
                contentSafeFrame: safe, onBlankClick: {}, onCreatePage: { page }, onReorderPage: { _, _ in },
                onRenamePage: { _, _ in }, onDeletePage: { _ in }, onMoveSlot: { _, _, _ in },
                onOrganize: { _ in }, onActivateItem: { _ in })
            root.view.layoutSubtreeIfNeeded()
            func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
            let views = descendants(root.view)
            let search = try XCTUnwrap(views.compactMap { $0 as? NSSearchField }.first)
            let tags = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first { $0.title == "标签 ▾" })
            let grid = try XCTUnwrap(views.compactMap { $0 as? NSCollectionView }.first)
            let searchRect = search.convert(search.bounds, to: root.view)
            let tagRect = tags.convert(tags.bounds, to: root.view)
            let gridRect = grid.convert(grid.bounds, to: root.view)
            XCTAssertLessThanOrEqual(searchRect.width, 260)
            XCTAssertEqual(searchRect.height, 28)
            XCTAssertEqual(searchRect.midX, safe.midX, accuracy: 0.5)
            XCTAssertLessThanOrEqual(safe.maxY - searchRect.maxY, 14)
            XCTAssertGreaterThanOrEqual(tagRect.minY, gridRect.maxY + 4)
            XCTAssertGreaterThan(gridRect.height, 0)
            XCTAssertEqual(gridRect.midY, safe.midY, accuracy: 0.5)
        }
    }

    @MainActor
    func testPageDotAnimatesBothPagesByTheSameDistance() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, "Spatial paging disabled")
        let pages = (0..<2).map { PageRecord(order: $0, createdAt: .distantPast) }
        let app = PhaseTwoTestFixtures.app(organization: .placed)
        let slot = PageSlot(pageID: pages[1].id, slotIndex: 0, contentKind: .app, appID: app.id)
        let state = LaunchpadState(apps: [app], pages: pages, pageSlots: [slot], schemaMetadata: PhaseTwoTestFixtures.metadata())
        let frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        let root = LauncherViewController(state: state, selectedPageID: pages[0].id, windowBounds: frame,
            contentSafeFrame: frame, onBlankClick: {}, onCreatePage: { pages[0] }, onReorderPage: { _, _ in },
            onRenamePage: { _, _ in }, onDeletePage: { _ in }, onMoveSlot: { _, _, _ in },
            onOrganize: { _ in }, onActivateItem: { _ in })
        let host = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        host.contentViewController = root
        root.view.frame = frame
        root.view.layoutSubtreeIfNeeded()
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let views = descendants(root.view)
        let grid = try XCTUnwrap(views.compactMap { $0 as? NSCollectionView }.first)
        let second = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first { $0.tag == 1 && $0.superview is NSStackView })
        second.performClick(nil)
        let neighbor = try XCTUnwrap(descendants(root.view).first { $0.identifier?.rawValue == "launcher.paging.neighbor" })
        let destination = try XCTUnwrap(neighbor.subviews.compactMap { $0 as? NSCollectionView }.first)
        let originalCell = try XCTUnwrap(destination.item(at: IndexPath(item: 0, section: 0)))
        XCTAssertEqual(originalCell.view.accessibilityLabel(), app.localizedName)
        let outgoing = try XCTUnwrap(grid.superview)
        XCTAssertNil(grid.enclosingScrollView)
        XCTAssertNil(destination.enclosingScrollView)
        XCTAssertFalse(descendants(neighbor).contains { $0 is NSScroller })
        var sampledMotion = false
        var lastX = neighbor.frame.minX
        for _ in 0..<60 {
            try await Task.sleep(for: .milliseconds(12))
            let x = neighbor.frame.minX
            XCTAssertLessThanOrEqual(x, lastX + 0.5)
            if root.currentPageID == pages[1].id { break }
            XCTAssertEqual(outgoing.frame.maxX, x, accuracy: 0.5)
            sampledMotion = sampledMotion || (x > 0 && x < neighbor.bounds.width)
            lastX = x
        }
        XCTAssertTrue(sampledMotion)
        XCTAssertEqual(neighbor.frame.minX, 0, accuracy: 0.5)
        XCTAssertFalse(neighbor.isHidden)
        XCTAssertTrue(outgoing.isHidden)
        XCTAssertTrue(destination.item(at: IndexPath(item: 0, section: 0)) === originalCell)
        XCTAssertEqual(root.currentPageID, pages[1].id)
        let first = try XCTUnwrap(descendants(root.view).compactMap { $0 as? NSButton }.first { $0.tag == 0 && $0.superview is NSStackView })
        first.performClick(nil)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(root.currentPageID, pages[0].id)
        XCTAssertFalse(outgoing.isHidden)
        XCTAssertTrue(destination.item(at: IndexPath(item: 0, section: 0)) === originalCell)
    }

    @MainActor
    func testFolderEntranceHonorsReducedMotionAndAnimationSpeed() throws {
        for reduced in [false, true] {
            let panel = OrganizationPanel(scope: .folder(UUID()), frame: NSRect(x: 0, y: 0, width: 500, height: 320))
            let policy = LauncherMotionPolicy(animationSpeed: 2, reduceMotion: reduced)
            panel.animateOpening(policy: policy)
            let fade = try XCTUnwrap(panel.layer?.animation(forKey: "folder.open.opacity"))
            XCTAssertEqual(fade.duration, policy.duration(for: 0.18), accuracy: 0.001)
            XCTAssertEqual(panel.layer?.animation(forKey: "folder.open.scale") != nil, !reduced)
        }
    }

    @MainActor
    func testSelectionFillReturnsAfterFolderHoverAndClearsOnDeselection() throws {
        let item = LauncherGridCollectionItem()
        item.setKeyboardSelected(true)
        let layer = try XCTUnwrap(item.view.layer)
        let fill = NSColor.white.withAlphaComponent(0.18).cgColor
        XCTAssertEqual(layer.backgroundColor, fill)
        XCTAssertEqual(layer.borderWidth, 0)
        item.setFolderIntent(true)
        XCTAssertNotEqual(layer.backgroundColor, fill)
        item.setFolderIntent(nil)
        XCTAssertEqual(layer.backgroundColor, fill)
        item.setKeyboardSelected(false)
        XCTAssertNil(layer.backgroundColor)
    }

    @MainActor
    func testRepeatedPresentationReleasesPanelsAndContentControllers() async throws {
        _ = NSApplication.shared
        let store = try SwiftDataLaunchpadStore(inMemory: true)
        let controller = try LauncherWindowController(
            screenSelector: PointerScreenSelector(),
            wallpaperProvider: WorkspaceWallpaperProvider(forceFallback: true),
            activeApplicationTracker: WorkspaceActiveApplicationTracker(),
            layoutCoordinator: LaunchpadLayoutCoordinator(store: store),
            applicationLauncher: ApplicationLaunchService(workspace: NSWorkspaceApplicationAccess()),
            errorPresenter: ErrorAlertPresenter(),
            dismissesOnFocusLoss: false
        )
        for _ in 0..<25 {
            weak var panel: NSWindow?
            weak var content: NSViewController?
            autoreleasepool {
                controller.showLauncher()
                panel = controller.window
                if let screen = panel?.screen, let strip = controller.menuBarCover {
                    XCTAssertEqual(panel?.frame, screen.frame)
                    XCTAssertTrue(strip.isVisible)
                    XCTAssertGreaterThan(strip.level.rawValue, NSWindow.Level.statusBar.rawValue)
                    XCTAssertEqual(strip.frame.maxY, screen.frame.maxY)
                    XCTAssertEqual(strip.frame.minX, screen.frame.minX)
                    XCTAssertEqual(strip.frame.width, screen.frame.width)
                    XCTAssertLessThan(strip.frame.height, screen.frame.height)
                } else {
                    XCTFail("Expected a menu bar cover on the opening display")
                }
                content = panel?.contentViewController
                XCTAssertNotNil(content)
                XCTAssertTrue(controller.isLauncherVisible)
                // The asynchronous wallpaper request has not run on this main-actor turn.
                XCTAssertEqual(panel?.alphaValue, 1)
                controller.dismissWithoutRestoringFocus()
            }
            let deadline = ContinuousClock.now + .seconds(3)
            while autoreleasepool(invoking: { panel != nil || content != nil }) && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertNil(controller.menuBarCover)
            XCTAssertNil(panel)
            XCTAssertNil(content)
            guard panel == nil, content == nil else { return }
            XCTAssertFalse(controller.isLauncherVisible)
        }
    }
}

extension WallpaperImageRendererTests {
    func testAerialVariantsRequireUniqueLocalMatchAndUnambiguousDesktop() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["Store", "aerials/manifest", "aerials/videos"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        func plist(_ value: Any) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0)
        }
        let choice: [String: Any] = ["Provider": "com.apple.wallpaper.choice.aerials",
                                      "Configuration": try plist(["assetID": "group"])]
        let content: [String: Any] = ["Choices": [choice], "Shuffle": "$null", "EncodedOptionValues":
            try plist(["values": ["aerialVariant": ["picker": ["_0": ["id": "automatic"]]]]])]
        let shared: [String: Any] = ["Type": "linked", "Linked": ["Content": content]]
        var index: [String: Any] = ["Spaces": [:], "Displays": [:], "AllSpacesAndDisplays": shared]
        let indexURL = root.appendingPathComponent("Store/Index.plist")
        try plist(index).write(to: indexURL)
        let id = UUID().uuidString
        let asset: [String: Any] = ["id": id, "subcategories": ["group"],
                                    "variant": ["appearance": "dark", "orientation": "landscape"], "videoGravity": "resize"]
        func catalog(_ assets: [[String: Any]]) throws {
            try JSONSerialization.data(withJSONObject: ["assets": assets])
                .write(to: root.appendingPathComponent("aerials/manifest/entries.json"))
        }
        try catalog([asset])
        let store = AerialWallpaperStore(root: root)
        let display = UUID()
        func movie(_ dark: Bool = true, _ portrait: Bool = false) -> AerialWallpaperStore.Movie? {
            store.movie(displayID: display, dark: dark, portrait: portrait)
        }
        XCTAssertNil(movie())
        let file = root.appendingPathComponent("aerials/videos/" + id + ".mov")
        try Data().write(to: file)
        XCTAssertEqual(movie()?.url, file)
        XCTAssertEqual(movie()?.stretchesToFill, true)
        XCTAssertNil(movie(false))
        XCTAssertNil(movie(true, true))
        try catalog([asset, asset])
        XCTAssertNil(movie())
        try catalog([asset])
        index["Displays"] = [display.uuidString: "$null"]
        try plist(index).write(to: indexURL)
        XCTAssertNil(movie())
        index["Displays"] = [display.uuidString: shared]
        index["AllSpacesAndDisplays"] = "$null"
        try plist(index).write(to: indexURL)
        XCTAssertEqual(movie()?.url, file)
        index["Spaces"] = ["unknown": shared]
        try plist(index).write(to: indexURL)
        XCTAssertNil(movie())
    }
}


extension WallpaperImageRendererTests {
    @MainActor
    func testCurrentGoldenGateDarkLauncherPanels() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ML_VERIFY_GOLDEN_GATE"] == "1",
                          "Requires the Golden Gate dark wallpaper and two landscape displays")
        final class FixedScreen: LauncherScreenSelecting {
            let screen: NSScreen
            init(_ screen: NSScreen) { self.screen = screen }
            func screenUnderPointer() -> NSScreen? { screen }
        }
        let url = URL.applicationSupportDirectory.appendingPathComponent("com.apple.wallpaper/aerials/videos/C6AECFD2-A365-4504-9E2C-F86343F9421F.mov")
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        let reference = try await generator.image(at: .zero).image
        func samples(_ image: CGImage) -> [Int] {
            let ci = CIImage(cgImage: image)
            let small = ci.transformed(by: CGAffineTransform(scaleX: 16 / ci.extent.width, y: 10 / ci.extent.height))
            var bytes = [UInt8](repeating: 0, count: 640)
            CIContext().render(small, toBitmap: &bytes, rowBytes: 64, bounds: CGRect(x: 0,y: 0,width: 16,height: 10), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return bytes.enumerated().compactMap { $0.offset % 4 == 3 ? nil : Int($0.element) }
        }
        let expected = samples(reference)
        XCTAssertEqual(NSScreen.screens.count, 2)
        for screen in NSScreen.screens {
            let controller = try LauncherWindowController(screenSelector: FixedScreen(screen),
                wallpaperProvider: WorkspaceWallpaperProvider(), activeApplicationTracker: WorkspaceActiveApplicationTracker(),
                layoutCoordinator: LaunchpadLayoutCoordinator(store: SwiftDataLaunchpadStore(inMemory: true)),
                applicationLauncher: ApplicationLaunchService(workspace: NSWorkspaceApplicationAccess()),
                errorPresenter: ErrorAlertPresenter(), dismissesOnFocusLoss: false)
            controller.showLauncher()
            defer { controller.dismissWithoutRestoringFocus() }
            let root = try XCTUnwrap(controller.window?.contentView)
            func background(_ view: NSView) -> NSImage? {
                if view.accessibilityLabel() == "已模糊的桌面壁纸背景" {
                    return view.subviews.compactMap { ($0 as? NSImageView)?.image }.first
                }
                return view.subviews.compactMap(background).first
            }
            let deadline = ContinuousClock.now + .seconds(12)
            while background(root) == nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(40)) }
            XCTAssertTrue(controller.window?.isVisible == true)
            let image = try XCTUnwrap(background(root))
            let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let diff = zip(samples(cg),expected).map { abs($0-$1) }.reduce(0,+) / expected.count
            print("Golden Gate dark panel",screen.localizedName,"mean RGB difference",diff)
            XCTAssertLessThan(diff, 10)
        }
    }
}
