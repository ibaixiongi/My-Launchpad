import XCTest
import SharedCore

final class LauncherCoordinatorTests: XCTestCase {
    @MainActor
    func testStartShowsLauncher() {
        let presenter = LauncherPresenterSpy()
        let coordinator = LauncherCoordinator(presenter: presenter)

        coordinator.start()

        XCTAssertTrue(presenter.isLauncherVisible)
        XCTAssertEqual(presenter.showCount, 1)
    }

    @MainActor
    func testToggleAlternatesVisibility() {
        let presenter = LauncherPresenterSpy()
        let coordinator = LauncherCoordinator(presenter: presenter)

        XCTAssertTrue(coordinator.toggleLauncher())
        XCTAssertFalse(coordinator.toggleLauncher())
        XCTAssertEqual(presenter.showCount, 1)
        XCTAssertEqual(presenter.dismissCount, 1)
    }
}

@MainActor
private final class LauncherPresenterSpy: LauncherPresenting {
    private(set) var isLauncherVisible = false
    private(set) var showCount = 0
    private(set) var dismissCount = 0

    func showLauncher() {
        showCount += 1
        isLauncherVisible = true
    }

    func dismissLauncher() {
        dismissCount += 1
        isLauncherVisible = false
    }
}

