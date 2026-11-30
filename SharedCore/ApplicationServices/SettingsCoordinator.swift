@MainActor
public protocol SettingsPresenting: AnyObject {
    func showSettings()
}

@MainActor
public final class SettingsCoordinator {
    private let presenter: SettingsPresenting

    public init(presenter: SettingsPresenting) {
        self.presenter = presenter
    }

    public func openSettings() {
        presenter.showSettings()
    }
}

