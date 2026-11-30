import AppKit

@MainActor
protocol ActiveApplicationTracking: AnyObject {
    func captureActiveApplication() -> NSRunningApplication?
    func restore(_ application: NSRunningApplication)
}

@MainActor
final class WorkspaceActiveApplicationTracker: ActiveApplicationTracking {
    private let workspace: NSWorkspace
    private let ownProcessIdentifier: pid_t
    private var latestExternalApplication: NSRunningApplication?
    private var pendingInitialApplication: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?

    init(
        workspace: NSWorkspace = .shared,
        initialApplication: NSRunningApplication? = nil,
        ownProcessIdentifier: pid_t = ProcessInfo.processInfo.processIdentifier
    ) {
        self.workspace = workspace
        self.ownProcessIdentifier = ownProcessIdentifier
        if let initialApplication,
           initialApplication.processIdentifier != ownProcessIdentifier,
           !initialApplication.isTerminated {
            latestExternalApplication = initialApplication
            pendingInitialApplication = initialApplication
        }

        activationObserver = workspace.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                self?.recordActivation(from: notification)
            }
        }
    }

    deinit {
        if let activationObserver {
            workspace.notificationCenter.removeObserver(activationObserver)
        }
    }

    func captureActiveApplication() -> NSRunningApplication? {
        if let pendingInitialApplication,
           !pendingInitialApplication.isTerminated {
            self.pendingInitialApplication = nil
            latestExternalApplication = pendingInitialApplication
            return pendingInitialApplication
        }
        pendingInitialApplication = nil
        if let frontmostApplication = workspace.frontmostApplication,
           frontmostApplication.processIdentifier != ownProcessIdentifier,
           !frontmostApplication.isTerminated {
            latestExternalApplication = frontmostApplication
        }
        return latestExternalApplication
    }

    func restore(_ application: NSRunningApplication) {
        guard application.processIdentifier != ownProcessIdentifier,
              !application.isTerminated
        else {
            return
        }

        _ = application.activate(options: [.activateAllWindows])
    }

    private func recordActivation(from notification: Notification) {
        guard let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey]
                as? NSRunningApplication,
              application.processIdentifier != ownProcessIdentifier,
              !application.isTerminated
        else {
            return
        }
        latestExternalApplication = application
    }
}
