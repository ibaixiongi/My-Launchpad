import XCTest
import SharedCore

final class RecoverableAppErrorTests: XCTestCase {
    func testIntegrationVersionErrorIncludesRecoveryAdvice() {
        let error = RecoverableAppError.incompatibleIntegrationVersion(
            expected: 1,
            actual: 2
        )

        XCTAssertEqual(error.severity, .degraded)
        XCTAssertFalse(error.recovery.title.isEmpty)
        XCTAssertFalse(error.recovery.message.isEmpty)
        XCTAssertNotNil(error.errorDescription)
    }

    func testApplicationLaunchErrorIsRecoverableAndPromisesRecordPreservation() {
        let error = RecoverableAppError.applicationLaunchFailed(displayName: "测试应用")

        XCTAssertEqual(error.severity, .recoverable)
        XCTAssertTrue(error.errorDescription?.contains("测试应用") == true)
        XCTAssertTrue(error.recovery.message.contains("不会被删除"))
    }
}

