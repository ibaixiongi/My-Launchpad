import XCTest
import SharedCore

final class IntegrationContractTests: XCTestCase {
    func testFreshEmbeddedLoginItemCanRegisterWithoutBypassingDenial() {
        XCTAssertEqual(LoginItemAvailability(status: .notFound, hasBundledExecutable: true), .unregistered)
        XCTAssertEqual(LoginItemAvailability(status: .notRegistered, hasBundledExecutable: true), .unregistered)
        XCTAssertEqual(LoginItemAvailability(status: .requiresApproval, hasBundledExecutable: true), .awaitingApproval)
        XCTAssertEqual(LoginItemAvailability(status: .enabled, hasBundledExecutable: true), .managed)
        XCTAssertEqual(LoginItemAvailability(status: .notFound, hasBundledExecutable: false), .unavailable)
    }

    func testDefaultShortcutRoundTripsThroughJSON() throws {
        let encoded = try JSONEncoder().encode(ShortcutConfiguration.defaultShortcut)
        let decoded = try JSONDecoder().decode(
            ShortcutConfiguration.self,
            from: encoded
        )

        XCTAssertEqual(decoded, .defaultShortcut)
        XCTAssertNoThrow(try decoded.validateCompatibility())
    }

    func testFutureProtocolVersionIsRejected() {
        let configuration = ShortcutConfiguration(
            protocolVersion: IntegrationContract.protocolVersion + 1,
            keyCode: 49,
            modifiers: [.control, .option]
        )

        XCTAssertThrowsError(try configuration.validateCompatibility()) { error in
            XCTAssertEqual(
                error as? RecoverableAppError,
                .incompatibleIntegrationVersion(
                    expected: IntegrationContract.protocolVersion,
                    actual: IntegrationContract.protocolVersion + 1
                )
            )
        }
    }
}

