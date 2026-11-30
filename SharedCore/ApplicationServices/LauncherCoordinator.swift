@MainActor
public protocol LauncherPresenting: AnyObject {
    var isLauncherVisible: Bool { get }

    func showLauncher()
    func dismissLauncher()
}

@MainActor
public final class LauncherCoordinator {
    private let presenter: LauncherPresenting

    public init(presenter: LauncherPresenting) {
        self.presenter = presenter
    }

    public func start() {
        presenter.showLauncher()
    }

    @discardableResult
    public func toggleLauncher() -> Bool {
        if presenter.isLauncherVisible {
            presenter.dismissLauncher()
        } else {
            presenter.showLauncher()
        }

        return presenter.isLauncherVisible
    }

    public func dismissLauncher() {
        presenter.dismissLauncher()
    }
}

