import AppKit
import SharedCore

@MainActor
final class LauncherWindowController: NSWindowController, LauncherPresenting {
    private enum DismissalReason: String {
        case cancel
        case focusMovedElsewhere
        case sessionBecameInactive
        case targetLaunched

        var restoresPreviousApplication: Bool {
            self == .cancel
        }
    }

    private let iconCache: ApplicationIconCaching?
    private let screenSelector: LauncherScreenSelecting
    private let wallpaperProvider: LauncherWallpaperProviding
    private let activeApplicationTracker: ActiveApplicationTracking
    private let layoutCoordinator: LaunchpadLayoutCoordinator
    private let applicationLauncher: ApplicationLaunching
    private let errorPresenter: ErrorAlertPresenter
    private let dismissesOnFocusLoss: Bool
    private let notificationCenter: NotificationCenter
    private let workspaceNotificationCenter: NotificationCenter

    private var presentationID: UUID?
    private(set) var menuBarCover: NSPanel?
    private var openingScreen: NSScreen?
    private var previousApplication: NSRunningApplication?
    private var observers: [NSObjectProtocol] = []
    private var wallpaperTask: Task<Void, Never>?
    private var focusLossTask: Task<Void, Never>?
    private var launchTask: Task<Void, Never>?
    private weak var launcherViewController: LauncherViewController?
    private var selectedPageID: UUID?
    private var isDismissing = false
    private var isLaunching = false

    var isLauncherVisible: Bool {
        presentationID != nil && window?.isVisible == true
    }

    init(
        iconCache: ApplicationIconCaching? = nil,
        screenSelector: LauncherScreenSelecting,
        wallpaperProvider: LauncherWallpaperProviding,
        activeApplicationTracker: ActiveApplicationTracking,
        layoutCoordinator: LaunchpadLayoutCoordinator,
        applicationLauncher: ApplicationLaunching,
        errorPresenter: ErrorAlertPresenter,
        dismissesOnFocusLoss: Bool = true,
        notificationCenter: NotificationCenter = .default,
        workspaceNotificationCenter: NotificationCenter = NSWorkspace.shared.notificationCenter
    ) {
        self.iconCache = iconCache
        self.screenSelector = screenSelector
        self.wallpaperProvider = wallpaperProvider
        self.activeApplicationTracker = activeApplicationTracker
        self.layoutCoordinator = layoutCoordinator
        self.applicationLauncher = applicationLauncher
        self.errorPresenter = errorPresenter
        self.dismissesOnFocusLoss = dismissesOnFocusLoss
        self.notificationCenter = notificationCenter
        self.workspaceNotificationCenter = workspaceNotificationCenter
        super.init(window: nil)
        _ = layoutCoordinator.observe { [weak self] state in
            self?.launcherViewController?.apply(state: state)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        nil
    }

    deinit {
        wallpaperTask?.cancel()
        focusLossTask?.cancel()
        launchTask?.cancel()
        observers.forEach(notificationCenter.removeObserver)
        observers.forEach(workspaceNotificationCenter.removeObserver)
    }

    func showLauncher() {
        guard !isLauncherVisible, let screen = screenSelector.screenUnderPointer() else {
            return
        }

        let applicationToRestore = activeApplicationTracker.captureActiveApplication()
        tearDownStaleWindowIfNeeded()

        let identifier = UUID()
        let geometry = LauncherScreenGeometry(screen: screen)
        do {
            try layoutCoordinator.reload()
        } catch {
            AppLog.errors.error("Persistent layout could not be reloaded; retained snapshot remains visible")
        }
        let rootViewController = LauncherViewController(
            iconCache: iconCache,
            state: layoutCoordinator.state,
            selectedPageID: selectedPageID,
            windowBounds: NSRect(origin: .zero, size: geometry.screenFrame.size),
            contentSafeFrame: geometry.windowLocalContentSafeFrame,
            onBlankClick: { [weak self] in
                self?.dismiss(reason: .cancel)
            },
            onCreatePage: { [weak self] in
                guard let self else { throw CancellationError() }
                return try self.layoutCoordinator.createPage()
            },
            onReorderPage: { [weak self] pageID, destinationIndex in
                guard let self else { throw CancellationError() }
                try self.layoutCoordinator.reorderPage(
                    pageID: pageID,
                    to: destinationIndex
                )
            },
            onRenamePage: { [weak self] pageID, name in
                guard let self else { throw CancellationError() }
                try self.layoutCoordinator.renamePage(pageID: pageID, name: name)
            },
            onDeletePage: { [weak self] pageID in
                guard let self else { throw CancellationError() }
                try self.layoutCoordinator.deleteEmptyPage(pageID: pageID)
            },
            onMoveSlot: { [weak self] slotID, pageID, slotIndex in
                guard let self else { throw CancellationError() }
                try self.layoutCoordinator.moveSlot(
                    slotID: slotID,
                    toPageID: pageID,
                    slotIndex: slotIndex
                )
            },
            onOrganize: layoutCoordinator.organize,
            onActivateItem: { [weak self] appID in
                self?.activateApplication(withID: appID)
            }
        )
        launcherViewController = rootViewController
        let panel = LauncherPanel(
            contentRect: geometry.screenFrame,
            onEscape: { [weak self, weak rootViewController] in
                guard rootViewController?.handleEscape() != true else { return }
                self?.dismiss(reason: .cancel)
            },
            onKeyDown: { [weak rootViewController] event in
                rootViewController?.handleKeyDown(event) ?? false
            },
            onPointerEvent: { [weak rootViewController] event in
                rootViewController?.handlePointerEvent(event) ?? false
            }
        )
        panel.title = "My Launchpad"
        panel.contentViewController = rootViewController
        panel.setFrame(geometry.screenFrame, display: false)

        presentationID = identifier
        openingScreen = screen
        previousApplication = applicationToRestore
        window = panel

        // Only the top strip needs to cover system chrome. Keep the grid below the Dock.
        let stripHeight = max(NSStatusBar.system.thickness, geometry.screenFrame.maxY - geometry.contentSafeFrame.maxY)
        let stripFrame = NSRect(x: geometry.screenFrame.minX, y: geometry.screenFrame.maxY - stripHeight,
                                width: geometry.screenFrame.width, height: stripHeight)
        let strip = MenuBarCoverPanel(contentRect: stripFrame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        strip.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        strip.collectionBehavior = panel.collectionBehavior
        strip.hidesOnDeactivate = false
        strip.hasShadow = false
        strip.isReleasedWhenClosed = false
        strip.contentView = rootViewController.makeMenuBarContent(screenSize: geometry.screenFrame.size,
                                                                  stripSize: stripFrame.size)
        strip.setFrame(stripFrame, display: false)
        menuBarCover = strip
        rootViewController.prepareForPresentation()
        panel.orderFrontRegardless()
        strip.orderFrontRegardless()
        panel.makeKey()
        rootViewController.animateOpening()
        installLifecycleObservers(for: panel)
        loadWallpaper(
            for: screen,
            presentationID: identifier,
            into: rootViewController
        )

        AppLog.lifecycle.info("Launcher overlay presented")
    }

    func dismissLauncher() {
        dismiss(reason: .cancel)
    }

    func dismissWithoutRestoringFocus() {
        dismiss(reason: .focusMovedElsewhere)
    }

    private func loadWallpaper(
        for screen: NSScreen,
        presentationID: UUID,
        into viewController: LauncherViewController
    ) {
        wallpaperTask?.cancel()
        wallpaperTask = Task { [weak self, weak viewController] in
            guard let self else { return }
            let image = await wallpaperProvider.wallpaper(for: screen)
            guard !Task.isCancelled,
                  self.presentationID == presentationID,
                  !self.isDismissing,
                  self.openingScreen === screen,
                  let viewController
            else {
                return
            }

            if let image {
                viewController.showWallpaper(image)
            } else {
                viewController.showFallbackGradient()
            }
        }
    }

    private func installLifecycleObservers(for panel: NSPanel) {
        removeLifecycleObservers()

        observers.append(
            notificationCenter.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: panel,
                queue: .main
            ) { [weak self, weak panel] _ in
                Task { @MainActor [weak self, weak panel] in
                    self?.scheduleFocusLossCheck(for: panel)
                }
            }
        )

        let sessionNotifications: [Notification.Name] = [
            NSWorkspace.sessionDidResignActiveNotification,
            NSWorkspace.screensDidSleepNotification,
        ]

        for name in sessionNotifications {
            observers.append(
                workspaceNotificationCenter.addObserver(
                    forName: name,
                    object: nil,
                    queue: .main
                ) { [weak self] _ in
                    Task { @MainActor [weak self] in
                        self?.dismiss(reason: .sessionBecameInactive)
                    }
                }
            )
        }
    }

    private func scheduleFocusLossCheck(for panel: NSPanel?) {
        guard dismissesOnFocusLoss, launcherViewController?.isTrackingOrganizationMenu != true else { return }
        focusLossTask?.cancel()
        focusLossTask = Task { [weak self, weak panel] in
            await Task.yield()
            guard !Task.isCancelled,
                  let self,
                  let panel,
                  panel === self.window,
                  panel.isVisible,
                  panel.attachedSheet == nil,
                  !panel.isKeyWindow,
                  !self.isLaunching
            else {
                return
            }

            // A Dock click activates this application immediately before the
            // reopen callback toggles the launcher. Let that callback own the
            // close instead of closing and reopening in the same run loop.
            guard !NSApplication.shared.isActive else {
                return
            }

            self.dismiss(reason: .focusMovedElsewhere)
        }
    }

    private func dismiss(reason: DismissalReason) {
        guard !isDismissing, presentationID != nil else {
            return
        }

        AppLog.lifecycle.info("Dismissing launcher: \(reason.rawValue, privacy: .public)")
        isDismissing = true
        let applicationToRestore = reason.restoresPreviousApplication
            ? previousApplication
            : nil
        let presentedWindow = window
        let presentedViewController = launcherViewController
        selectedPageID = launcherViewController?.currentPageID ?? selectedPageID

        wallpaperTask?.cancel()
        wallpaperTask = nil
        focusLossTask?.cancel()
        focusLossTask = nil
        launchTask?.cancel()
        launchTask = nil
        isLaunching = false
        removeLifecycleObservers()

        presentedWindow?.ignoresMouseEvents = true
        let finish = { [weak self, weak presentedWindow] in
            guard let self else { return }
            self.menuBarCover?.close()
            self.menuBarCover = nil
            self.presentationID = nil
            self.openingScreen = nil
            self.previousApplication = nil
            self.launcherViewController = nil
            self.contentViewController = nil
            self.window = nil

            presentedWindow?.orderOut(nil)
            presentedWindow?.contentViewController = nil
            presentedWindow?.close()
            self.isDismissing = false

            if let applicationToRestore {
                self.activeApplicationTracker.restore(applicationToRestore)
            }

            AppLog.lifecycle.info("Launcher overlay dismissed")
        }
        if let presentedViewController {
            presentedViewController.animateClosing(completion: finish)
        } else {
            finish()
        }
    }

    private func removeLifecycleObservers() {
        for observer in observers {
            notificationCenter.removeObserver(observer)
            workspaceNotificationCenter.removeObserver(observer)
        }
        observers.removeAll()
    }

    private func tearDownStaleWindowIfNeeded() {
        wallpaperTask?.cancel()
        focusLossTask?.cancel()
        launchTask?.cancel()
        removeLifecycleObservers()
        contentViewController = nil
        menuBarCover?.close()
        menuBarCover = nil
        window?.orderOut(nil)
        window?.contentViewController = nil
        window?.close()
        window = nil
        presentationID = nil
        openingScreen = nil
        previousApplication = nil
        launcherViewController = nil
        launchTask = nil
        isLaunching = false
    }

    private func activateApplication(withID appID: UUID) {
        guard !isLaunching,
              let application = layoutCoordinator.state.apps.first(where: { $0.id == appID }),
              let activePresentationID = presentationID else { return }

        isLaunching = true
        launchTask = Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.applicationLauncher.launch(application)
                guard !Task.isCancelled,
                      self.presentationID == activePresentationID else { return }
                self.launchTask = nil
                self.dismiss(reason: .targetLaunched)
            } catch is CancellationError {
                self.isLaunching = false
            } catch let error as RecoverableAppError {
                guard !Task.isCancelled,
                      self.presentationID == activePresentationID else { return }
                self.isLaunching = false
                self.launchTask = nil
                AppLog.errors.error("Application launch request failed recoverably")
                self.errorPresenter.present(error, from: self.window)
            } catch {
                guard !Task.isCancelled,
                      self.presentationID == activePresentationID else { return }
                self.isLaunching = false
                self.launchTask = nil
                AppLog.errors.error("Application launch request failed unexpectedly")
                self.errorPresenter.present(
                    .applicationLaunchFailed(displayName: "所选应用"),
                    from: self.window
                )
            }
        }
    }
}

@MainActor
private final class MenuBarCoverPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
private final class LauncherPanel: NSPanel {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    private let onEscape: () -> Void
    private let onKeyDown: (NSEvent) -> Bool
    private let onPointerEvent: (NSEvent) -> Bool

    init(
        contentRect: NSRect,
        onEscape: @escaping () -> Void,
        onKeyDown: @escaping (NSEvent) -> Bool,
        onPointerEvent: @escaping (NSEvent) -> Bool
    ) {
        self.onEscape = onEscape
        self.onKeyDown = onKeyDown
        self.onPointerEvent = onPointerEvent
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isFloatingPanel = true
        becomesKeyOnlyIfNeeded = false
        hidesOnDeactivate = false
        level = .floating
        collectionBehavior = [
            .canJoinAllApplications,
            .transient,
            .ignoresCycle,
            .fullScreenAuxiliary,
            .fullScreenDisallowsTiling,
        ]
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        animationBehavior = .none
        isMovable = false
        isReleasedWhenClosed = false
        isExcludedFromWindowsMenu = true
        setAccessibilityIdentifier("launcher.overlay.window")
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if isEscape(event) {
            onEscape()
            return
        }
        if event.type == .keyDown, onKeyDown(event) {
            return
        }
        if onPointerEvent(event) {
            return
        }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard !isEscape(event) else {
            onEscape()
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape()
    }

    private func isEscape(_ event: NSEvent) -> Bool {
        event.type == .keyDown
            && (event.keyCode == 53 || event.charactersIgnoringModifiers == "\u{1b}")
    }
}
