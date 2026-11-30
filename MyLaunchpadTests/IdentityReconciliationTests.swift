import XCTest
import SharedCore

final class IdentityReconciliationTests: XCTestCase {
    private let service = IdentityReconciliationService()
    private let later = Date(timeIntervalSinceReferenceDate: 2_000_000)

    func testExactFilesystemIdentityRetainsStableRecordAndOrganization() {
        var existing = PhaseTwoTestFixtures.app(organization: .placed)
        existing.customDisplayName = "自定义"
        let candidate = PhaseTwoTestFixtures.candidate(
            path: "/Applications/Renamed.app",
            name: "Renamed"
        )

        let result = reconcile([existing], [candidate])

        XCTAssertEqual(result.records.count, 1)
        XCTAssertEqual(result.records[0].id, existing.id)
        XCTAssertEqual(result.records[0].organizationState, .placed)
        XCTAssertEqual(result.records[0].customDisplayName, "自定义")
        XCTAssertEqual(result.records[0].canonicalPath, "/Applications/Renamed.app")
        XCTAssertEqual(result.matches.first?.kind, .filesystemIdentity)
    }

    func testExactPathWithCompatibleBundleIDRetainsRecord() {
        let existing = PhaseTwoTestFixtures.app(fileIdentity: nil)
        let candidate = PhaseTwoTestFixtures.candidate(fileIdentity: nil)

        let result = reconcile([existing], [candidate])

        XCTAssertEqual(result.records.map(\.id), [existing.id])
        XCTAssertEqual(result.matches.first?.kind, .canonicalPath)
    }

    func testSingleMissingBundleMatchRestoresStableRecordAtNewPath() {
        let existing = PhaseTwoTestFixtures.app(
            path: "/Applications/Old.app",
            fileIdentity: "old-file",
            availability: .missing,
            organization: .placed
        )
        let candidate = PhaseTwoTestFixtures.candidate(
            path: "/Applications/App.app",
            fileIdentity: "new-file"
        )

        let result = reconcile([existing], [candidate])

        XCTAssertEqual(result.records.count, 1)
        XCTAssertEqual(result.records[0].id, existing.id)
        XCTAssertEqual(result.records[0].availability, .available)
        XCTAssertNil(result.records[0].missingSince)
        XCTAssertEqual(result.matches.first?.kind, .uniqueMissingBundle)
    }

    func testDuplicateBundleIDsRemainSeparate() {
        let first = PhaseTwoTestFixtures.candidate(
            path: "/Applications/First.app",
            fileIdentity: "first"
        )
        let second = PhaseTwoTestFixtures.candidate(
            path: "/Applications/Second.app",
            fileIdentity: "second"
        )

        let result = reconcile([], [first, second])

        XCTAssertEqual(result.records.count, 2)
        XCTAssertEqual(Set(result.records.compactMap(\.bundleIdentifier)), ["com.example.App"])
        XCTAssertEqual(Set(result.records.compactMap(\.canonicalPath)).count, 2)
        XCTAssertTrue(result.records.allSatisfy { $0.organizationState == .unorganized })
    }

    func testMultipleMissingBundleMatchesCreateAmbiguousSeparateRecord() {
        let first = PhaseTwoTestFixtures.app(
            id: UUID(),
            path: "/Applications/First.app",
            fileIdentity: "first",
            availability: .missing
        )
        let second = PhaseTwoTestFixtures.app(
            id: UUID(),
            path: "/Applications/Second.app",
            fileIdentity: "second",
            availability: .missing
        )

        let result = reconcile(
            [first, second],
            [PhaseTwoTestFixtures.candidate(path: "/Applications/New.app", fileIdentity: "new")]
        )

        XCTAssertEqual(result.records.count, 3)
        XCTAssertEqual(result.ambiguousMatchCount, 1)
        XCTAssertEqual(result.matches.first?.kind, .ambiguousNewRecord)
    }

    func testConflictingBundleAtSamePathDoesNotOverwriteRecord() {
        let existing = PhaseTwoTestFixtures.app(
            bundleID: "com.example.Old",
            fileIdentity: nil,
            organization: .placed
        )
        let candidate = PhaseTwoTestFixtures.candidate(
            bundleID: "com.example.New",
            fileIdentity: nil
        )

        let result = reconcile([existing], [candidate])

        XCTAssertEqual(result.records.count, 2)
        XCTAssertEqual(result.records.first(where: { $0.id == existing.id })?.availability, .missing)
        XCTAssertEqual(result.newRecordCount, 1)
    }

    func testDisappearanceMarksMissingWithoutChangingOrganization() {
        let existing = PhaseTwoTestFixtures.app(organization: .placed)

        let result = reconcile([existing], [])

        XCTAssertEqual(result.records[0].availability, .missing)
        XCTAssertEqual(result.records[0].organizationState, .placed)
        XCTAssertEqual(result.newlyMissingIDs, [existing.id])
    }

    func testFailedRootDoesNotMarkPriorRecordMissing() {
        let root = PhaseTwoTestFixtures.root()
        let scan = ApplicationScanResult(
            candidates: [],
            successfulRoots: [],
            failures: [ApplicationScanFailure(root: root, reason: "unreadable")]
        )

        let result = service.reconcile(
            existingRecords: [PhaseTwoTestFixtures.app(organization: .placed)],
            scan: scan,
            observedAt: later
        )

        XCTAssertEqual(result.records[0].availability, .available)
        XCTAssertTrue(result.newlyMissingIDs.isEmpty)
    }

    func testPartialFailureOnlyMarksRecordsUnderSuccessfulRoot() {
        let applications = ApplicationScanRoot(id: "apps", path: "/Applications")
        let userApplications = ApplicationScanRoot(id: "user", path: "/Users/test/Applications")
        let first = PhaseTwoTestFixtures.app(path: "/Applications/Old.app")
        let second = PhaseTwoTestFixtures.app(
            id: UUID(),
            path: "/Users/test/Applications/Keep.app",
            fileIdentity: "file-2"
        )
        let scan = ApplicationScanResult(
            candidates: [],
            successfulRoots: [applications],
            failures: [ApplicationScanFailure(root: userApplications, reason: "unreadable")]
        )

        let result = service.reconcile(
            existingRecords: [first, second],
            scan: scan,
            observedAt: later
        )

        XCTAssertEqual(result.records.first(where: { $0.id == first.id })?.availability, .missing)
        XCTAssertEqual(result.records.first(where: { $0.id == second.id })?.availability, .available)
    }

    private func reconcile(
        _ existing: [AppRecord],
        _ candidates: [ApplicationDiscoveryCandidate]
    ) -> IdentityReconciliationResult {
        service.reconcile(
            existingRecords: existing,
            scan: ApplicationScanResult(
                candidates: candidates,
                successfulRoots: [PhaseTwoTestFixtures.root()]
            ),
            observedAt: later
        )
    }
}
