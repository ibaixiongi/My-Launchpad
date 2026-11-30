import Foundation
import SharedCore
import XCTest

@MainActor
final class ApplicationLaunchServiceTests: XCTestCase {
    func testRunningApplicationIsActivatedWithoutOpeningAnotherInstance() async throws {
        let workspace = FakeApplicationWorkspace()
        workspace.runningActivationResult = true
        let service = ApplicationLaunchService(workspace: workspace)
        let app = PhaseTwoTestFixtures.app(
            path: "/Applications/Running.app",
            name: "已运行"
        )

        let outcome = try await service.launch(app)

        XCTAssertEqual(outcome, .activatedExistingInstance)
        XCTAssertEqual(workspace.activatedURLs.map(\.path), ["/Applications/Running.app"])
        XCTAssertTrue(workspace.openedURLs.isEmpty)
    }

    func testNonRunningApplicationIsOpenedWithReuseConfiguration() async throws {
        let workspace = FakeApplicationWorkspace()
        workspace.runningActivationResult = nil
        let service = ApplicationLaunchService(workspace: workspace)
        let app = PhaseTwoTestFixtures.app(
            path: "/Applications/New.app",
            name: "未运行"
        )

        let outcome = try await service.launch(app)

        XCTAssertEqual(outcome, .openedApplication)
        XCTAssertEqual(workspace.openedURLs.map(\.path), ["/Applications/New.app"])
    }

    func testInvalidPathReturnsRecoverableErrorWithoutMutatingRecord() async {
        let workspace = FakeApplicationWorkspace()
        workspace.isLaunchable = false
        let service = ApplicationLaunchService(workspace: workspace)
        let app = PhaseTwoTestFixtures.app(
            path: "/Applications/Missing.app",
            name: "仍需保留"
        )
        let original = app

        do {
            _ = try await service.launch(app)
            XCTFail("Expected an unavailable-application error")
        } catch let error as RecoverableAppError {
            XCTAssertEqual(
                error,
                .applicationUnavailable(displayName: "仍需保留")
            )
            XCTAssertEqual(error.severity, .recoverable)
            XCTAssertFalse(error.recovery.message.isEmpty)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(app, original)
        XCTAssertTrue(workspace.openedURLs.isEmpty)
    }

    func testActivationAndOpenFailuresRemainRecoverable() async {
        let app = PhaseTwoTestFixtures.app(name: "故障应用")

        let activationWorkspace = FakeApplicationWorkspace()
        activationWorkspace.runningActivationResult = false
        let activationService = ApplicationLaunchService(workspace: activationWorkspace)
        await assertLaunchFailure(from: activationService, app: app)

        let openWorkspace = FakeApplicationWorkspace()
        openWorkspace.runningActivationResult = nil
        openWorkspace.openError = FakeApplicationWorkspace.Failure()
        let openService = ApplicationLaunchService(workspace: openWorkspace)
        await assertLaunchFailure(from: openService, app: app)
    }

    private func assertLaunchFailure(
        from service: ApplicationLaunchService,
        app: AppRecord,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        do {
            _ = try await service.launch(app)
            XCTFail("Expected launch failure", file: file, line: line)
        } catch let error as RecoverableAppError {
            XCTAssertEqual(
                error,
                .applicationLaunchFailed(displayName: "故障应用"),
                file: file,
                line: line
            )
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }
}

@MainActor
private final class FakeApplicationWorkspace: ApplicationWorkspaceAccess {
    struct Failure: Error {}

    var isLaunchable = true
    var runningActivationResult: Bool?
    var openError: Error?
    private(set) var activatedURLs: [URL] = []
    private(set) var openedURLs: [URL] = []

    func isLaunchableApplication(at applicationURL: URL) -> Bool {
        isLaunchable
    }

    func activateRunningApplication(at applicationURL: URL) -> Bool? {
        activatedURLs.append(applicationURL)
        return runningActivationResult
    }

    func openApplication(at applicationURL: URL) async throws {
        openedURLs.append(applicationURL)
        if let openError { throw openError }
    }
}
