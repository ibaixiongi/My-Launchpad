import AppKit
import Foundation
import SharedCore

@MainActor
final class AppCompositionRoot {
    let launcherCoordinator: LauncherCoordinator
    let settingsCoordinator: SettingsCoordinator

    private let launcherPresenter: LauncherWindowController
    private let settingsPresenter: SettingsWindowController
    private let errorPresenter: ErrorAlertPresenter
    private let discoveryRuntime: AppDiscoveryRuntime?

    let integration: SystemIntegrationController
    private var onboarding: OnboardingWindowController?

    let recovered: Bool
    private let layout: LaunchpadLayoutCoordinator
    var pendingCheckpoint: Task<Void, Never>? { layout.pendingCheckpoint }
    func stopDiscovery() { discoveryRuntime?.stop() }

    init(initialActiveApplication: NSRunningApplication?) throws {
        let store: SwiftDataLaunchpadStore
        let archive: ConfigurationArchive
        if Self.discoveryIsDisabledForTesting {
            let scope = ProcessInfo.processInfo.environment["MY_LAUNCHPAD_TEMP_STORE"].flatMap(UUID.init(uuidString:))
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent((scope ?? UUID()).uuidString)
            archive = ConfigurationArchive(directory: directory)
            if scope != nil {
                (store, recovered) = try archive.open(original: directory.appendingPathComponent("MyLaunchpad.store"))
            } else {
                store = try SwiftDataLaunchpadStore(inMemory: true)
                recovered = false
            }
        } else {
            let url = try SwiftDataLaunchpadStore.defaultStoreURL()
            archive = ConfigurationArchive(directory: url.deletingLastPathComponent())
            (store, recovered) = try archive.open(original: url)
        }
        let layout = try LaunchpadLayoutCoordinator(store: store, archive: archive)
        self.layout = layout
        Self.applyAppearance(layout.state.settings.appearanceMode)
        layout.observe { state in Self.applyAppearance(state.settings.appearanceMode) }
        if Self.phaseFiveFixtureIsEnabled {
            do {
                try store.replaceState(Self.makePhaseFiveFixtureState())
                try layout.reload()
            } catch {
                AppLog.errors.error("Phase 5 test fixture could not be installed")
            }
        }

        integration = SystemIntegrationController(isolated: Self.discoveryIsDisabledForTesting)
        let integration = self.integration
        integration.reconcileShortcut(layout.state.settings.globalShortcut)
        var publishedShortcut = layout.state.settings.globalShortcut
        layout.observe { state in
            if publishedShortcut != state.settings.globalShortcut {
                publishedShortcut = state.settings.globalShortcut
                integration.reconcileShortcut(publishedShortcut)
            }
        }
        let settingsPresenter = SettingsWindowController(
            layoutCoordinator: layout, integration: integration
        )
        let settingsCoordinator = SettingsCoordinator(presenter: settingsPresenter)
        let activeApplicationTracker = WorkspaceActiveApplicationTracker(
            initialApplication: initialActiveApplication
        )
        let errorPresenter = ErrorAlertPresenter()
        let applicationLauncher = ApplicationLaunchService(
            workspace: NSWorkspaceApplicationAccess()
        )
        let iconCache: ApplicationIconCache?
        if Self.discoveryIsDisabledForTesting {
            iconCache = nil
        } else {
            iconCache = try? ApplicationIconCache(rootURL: ApplicationIconCache.defaultRootURL())
        }
        let launcherPresenter = LauncherWindowController(
            iconCache: iconCache.map { LauncherDisplayIcons(disk: $0) },
            screenSelector: PointerScreenSelector(),
            wallpaperProvider: WorkspaceWallpaperProvider(
                blurIntensity: { layout.state.settings.blurIntensity },
                forceFallback: Self.wallpaperFallbackIsForcedForTesting
            ),
            activeApplicationTracker: activeApplicationTracker,
            layoutCoordinator: layout,
            applicationLauncher: applicationLauncher,
            errorPresenter: errorPresenter,
            dismissesOnFocusLoss: !Self.focusLossIsSuppressedForUITesting
        )

        self.settingsPresenter = settingsPresenter
        self.settingsCoordinator = settingsCoordinator
        self.launcherPresenter = launcherPresenter
        launcherCoordinator = LauncherCoordinator(presenter: launcherPresenter)
        self.errorPresenter = errorPresenter
        if Self.discoveryIsDisabledForTesting {
            discoveryRuntime = nil
        } else {
            do {
                discoveryRuntime = try AppDiscoveryRuntime.makeDefault(
                    store: store,
                    iconCache: iconCache,
                    onStateChange: {
                        do {
                            try layout.reload()
                            layout.checkpoint()
                        } catch {
                            AppLog.errors.error(
                                "Layout snapshot could not be refreshed after discovery"
                            )
                        }
                    }
                )
            } catch {
                discoveryRuntime = nil
                AppLog.errors.error("Persistent discovery services could not be initialized")
            }
        }
    }

    var isLauncherVisible: Bool { launcherPresenter.isLauncherVisible }

    func start() {
        let testOnboarding = ProcessInfo.processInfo.environment["MY_LAUNCHPAD_TEST_ONBOARDING"] == "1"
        if (!Self.discoveryIsDisabledForTesting || testOnboarding),
           let step = OnboardingStep(rawValue: layout.state.settings.onboardingVersion) {
            onboarding = OnboardingWindowController(step: step, layout: layout, integration: integration,
                scan: { [weak self] in
                    guard let self else { throw CancellationError() }
                    if Self.discoveryIsDisabledForTesting { return }
                    guard let runtime = self.discoveryRuntime else { throw AppDiscoveryCoordinatorError.allRootsUnavailable }
                    try await runtime.scanForOnboarding()
                }, finish: { [weak self] in
                    guard let self else { return }
                    self.startDiscovery()
                    self.launcherCoordinator.start()
                    self.onboarding?.close()
                    self.onboarding = nil
                })
            showOnboarding()
        } else {
            startDiscovery()
            launcherCoordinator.start()
        }
    }

    private func showOnboarding() {
        onboarding?.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func reopen() {
        if onboarding != nil { showOnboarding() }
        else { launcherCoordinator.toggleLauncher() }
    }

    func startDiscovery() {
        discoveryRuntime?.start()
    }

    func openSettings() {
        if onboarding != nil { showOnboarding(); return }
        launcherPresenter.dismissWithoutRestoringFocus()
        settingsCoordinator.openSettings()
    }

    private static func applyAppearance(_ mode: AppearanceMode) {
        let name: NSAppearance.Name?
        switch mode {
        case .system: name = nil
        case .light: name = .aqua
        case .dark: name = .darkAqua
        }
        if NSApp.appearance?.name != name { NSApp.appearance = name.flatMap(NSAppearance.init(named:)) }
    }

    private static var discoveryIsDisabledForTesting: Bool {
#if DEBUG
        ProcessInfo.processInfo.environment["MY_LAUNCHPAD_TEST_MODE"] == "1"
#else
        false
#endif
    }


    private static var wallpaperFallbackIsForcedForTesting: Bool {
#if DEBUG
        ProcessInfo.processInfo.environment["MY_LAUNCHPAD_FORCE_WALLPAPER_FALLBACK"] == "1"
#else
        false
#endif
    }

    private static var focusLossIsSuppressedForUITesting: Bool {
#if DEBUG
        discoveryIsDisabledForTesting
            && ProcessInfo.processInfo.environment[
                "MY_LAUNCHPAD_SUPPRESS_FOCUS_LOSS_FOR_UI_TESTING"
            ] == "1"
#else
        false
#endif
    }

    private static var phaseFiveFixtureIsEnabled: Bool {
#if DEBUG
        discoveryIsDisabledForTesting
            && ProcessInfo.processInfo.environment["MY_LAUNCHPAD_PHASE5_FIXTURE"] == "1"
#else
        false
#endif
    }

    private static func makePhaseFiveFixtureState() -> LaunchpadState {
        let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
        let pages = [
            PageRecord(order: 0, name: "第一页", createdAt: now),
            PageRecord(order: 1, name: "第二页", createdAt: now),
        ]
        let appNames = ["邮件", "日历", "地图", "音乐", "照片"]
        let apps = appNames.enumerated().map { index, name in
            AppRecord(
                bundleIdentifier: "com.example.PhaseFive\(index)",
                canonicalPath: "/Applications/PhaseFive\(index).app",
                localizedName: name,
                bundleFilename: "PhaseFive\(index)",
                organizationState: .placed,
                firstDiscoveredAt: now,
                lastResolvedAt: now
            )
        }
        let placements = [
            (page: pages[0], slot: 0),
            (page: pages[0], slot: 3),
            (page: pages[0], slot: 8),
            (page: pages[1], slot: 1),
            (page: pages[1], slot: 9),
        ]
        let slots = zip(apps, placements).map { app, placement in
            PageSlot(
                pageID: placement.page.id,
                slotIndex: placement.slot,
                contentKind: .app,
                appID: app.id
            )
        }
        let hiddenTag = TagRecord(
            name: "已隐藏",
            normalizedName: "已隐藏",
            color: .accent,
            kind: .hiddenSystem,
            order: 0
        )
        return LaunchpadState(
            apps: apps,
            pages: pages,
            pageSlots: slots,
            tags: [hiddenTag],
            schemaMetadata: SchemaMetadata(
                storeSchemaVersion: LaunchpadDataContract.storeSchemaVersion,
                portableFormatVersion: LaunchpadDataContract.portableFormatVersion,
                productVersion: "phase5-ui-fixture",
                createdAt: now
            )
        )
    }
}

