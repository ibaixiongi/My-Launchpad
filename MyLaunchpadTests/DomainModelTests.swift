import XCTest
import SharedCore

final class DomainModelTests: XCTestCase {
    func testCompleteStateSatisfiesOrganizationAndReferenceInvariants() throws {
        let state = makeValidState()

        XCTAssertNoThrow(try state.validate())
        let missing = try XCTUnwrap(state.apps.first(where: { $0.availability == .missing }))
        XCTAssertEqual(missing.organizationState, .placed)
        XCTAssertTrue(state.pageSlots.contains(where: { $0.appID == missing.id }))
    }

    func testDuplicateBundleIdentifiersAreValidWhenStableIDsDiffer() throws {
        var state = makeValidState()
        state.apps[1].bundleIdentifier = state.apps[0].bundleIdentifier

        XCTAssertNoThrow(try state.validate())
        XCTAssertNotEqual(state.apps[0].id, state.apps[1].id)
    }

    func testPlacedAppWithoutContainerIsRejected() {
        var state = makeValidState()
        let appID = state.apps[0].id
        state.pageSlots.removeAll { $0.appID == appID }

        XCTAssertThrowsError(try state.validate()) { error in
            XCTAssertEqual(
                error as? LaunchpadValidationError,
                .invalidOrganizationState(appID: appID)
            )
        }
    }

    func testMissingAppKeepsItsContainerAndTags() throws {
        var state = makeValidState()
        let appID = state.apps[0].id
        state.apps[0].availability = .missing
        state.apps[0].missingSince = PhaseTwoTestFixtures.now
        let userTag = TagRecord(
            name: "工作",
            normalizedName: "工作",
            color: .accent,
            kind: .user,
            order: 1
        )
        state.tags.append(userTag)
        state.appTagLinks.append(AppTagLink(appID: appID, tagID: userTag.id))

        XCTAssertNoThrow(try state.validate())
        XCTAssertTrue(state.pageSlots.contains(where: { $0.appID == appID }))
        XCTAssertTrue(state.appTagLinks.contains(where: { $0.appID == appID }))
    }

    func testDuplicatePagePositionIsRejected() {
        var state = makeValidState()
        let firstSlot = state.pageSlots[0]
        state.pageSlots.append(PageSlot(
            pageID: firstSlot.pageID,
            slotIndex: firstSlot.slotIndex,
            contentKind: .app,
            appID: state.apps[1].id
        ))

        XCTAssertThrowsError(try state.validate()) { error in
            XCTAssertEqual(error as? LaunchpadValidationError, .duplicatePageSlot)
        }
    }

    func testHiddenStateRequiresOnlyHiddenTagAndNoContainer() {
        var state = makeValidState()
        let hiddenApp = try! XCTUnwrap(state.apps.first(where: { $0.organizationState == .hidden }))
        state.appTagLinks.removeAll { $0.appID == hiddenApp.id }

        XCTAssertThrowsError(try state.validate()) { error in
            XCTAssertEqual(
                error as? LaunchpadValidationError,
                .invalidOrganizationState(appID: hiddenApp.id)
            )
        }
    }

    func testSettingsRangesAreValidated() {
        var settings = LaunchpadSettings.defaults
        settings.rows = 1
        XCTAssertThrowsError(try settings.validate())
        settings.rows = 10
        settings.columns = 16
        XCTAssertNoThrow(try settings.validate())
        settings.columns = 17
        XCTAssertThrowsError(try settings.validate())
    }

    func testDuplicateNormalizedAliasForSameAppIsRejected() {
        var state = makeValidState()
        let appID = state.apps[0].id
        state.aliases = [
            SearchAlias(appID: appID, value: "Work", normalizedValue: "work", order: 0),
            SearchAlias(appID: appID, value: "WORK", normalizedValue: "WORK", order: 1),
        ]

        XCTAssertThrowsError(try state.validate()) { error in
            XCTAssertEqual(error as? LaunchpadValidationError, .duplicateAlias)
        }
    }

    func testPageSlotOutsideConfiguredCapacityIsRejected() {
        var state = makeValidState()
        state.pageSlots[0].slotIndex = state.settings.rows * state.settings.columns

        XCTAssertThrowsError(try state.validate()) { error in
            XCTAssertEqual(
                error as? LaunchpadValidationError,
                .danglingReference(entity: "pageSlot")
            )
        }
    }

    func testSnapshotIsVersionedAndValidatesIntegrity() throws {
        let state = makeValidState()
        let snapshot = LaunchpadSnapshot(
            productVersion: "0.1.0",
            exportedAt: PhaseTwoTestFixtures.now,
            state: state
        )

        try snapshot.validate()
        let data = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(LaunchpadSnapshot.self, from: data)

        XCTAssertEqual(decoded.formatVersion, LaunchpadDataContract.portableFormatVersion)
        XCTAssertEqual(decoded, snapshot)
    }

    func testInitialLayoutSortsRegularBeforeUtilitiesAndCreatesNoFolders() throws {
        let apps = [
            PhaseTwoTestFixtures.app(id: UUID(), name: "磁盘工具", kind: .systemUtility),
            PhaseTwoTestFixtures.app(id: UUID(), name: "Beta"),
            PhaseTwoTestFixtures.app(id: UUID(), name: "Alpha"),
        ]

        let result = try InitialLayoutBuilder().arrange(
            apps: apps,
            rows: 2,
            columns: 3,
            createdAt: PhaseTwoTestFixtures.now
        )

        XCTAssertEqual(result.apps.map(\.localizedName), ["Alpha", "Beta", "磁盘工具"])
        XCTAssertEqual(result.pages.count, 1)
        XCTAssertEqual(result.slots.map(\.slotIndex), [0, 1, 2])
        XCTAssertTrue(result.slots.allSatisfy { $0.contentKind == .app })
        XCTAssertTrue(result.apps.allSatisfy { $0.organizationState == .placed })
    }

    private func makeValidState() -> LaunchpadState {
        let hiddenTag = PhaseTwoTestFixtures.hiddenTag()
        let page = PageRecord(order: 0, createdAt: PhaseTwoTestFixtures.now)
        let pageApp = PhaseTwoTestFixtures.app(
            id: UUID(),
            bundleID: "com.example.Page",
            path: "/Applications/Page.app",
            fileIdentity: "page",
            name: "Page",
            organization: .placed
        )
        let folderApp = PhaseTwoTestFixtures.app(
            id: UUID(),
            bundleID: "com.example.Folder",
            path: "/Applications/Folder.app",
            fileIdentity: "folder",
            name: "Folder App",
            organization: .placed
        )
        let hiddenApp = PhaseTwoTestFixtures.app(
            id: UUID(),
            bundleID: "com.example.Hidden",
            path: "/Applications/Hidden.app",
            fileIdentity: "hidden",
            name: "Hidden",
            organization: .hidden
        )
        let unorganizedApp = PhaseTwoTestFixtures.app(
            id: UUID(),
            bundleID: "com.example.New",
            path: "/Applications/New.app",
            fileIdentity: "new",
            name: "New",
            organization: .unorganized
        )
        let missingApp = PhaseTwoTestFixtures.app(
            id: UUID(),
            bundleID: "com.example.Missing",
            path: "/Applications/Missing.app",
            fileIdentity: "missing",
            name: "Missing",
            availability: .missing,
            organization: .placed
        )
        let folder = FolderRecord(name: "工具", createdAt: PhaseTwoTestFixtures.now)

        return LaunchpadState(
            apps: [pageApp, folderApp, hiddenApp, unorganizedApp, missingApp],
            pages: [page],
            pageSlots: [
                PageSlot(
                    pageID: page.id,
                    slotIndex: 0,
                    contentKind: .app,
                    appID: pageApp.id
                ),
                PageSlot(
                    pageID: page.id,
                    slotIndex: 1,
                    contentKind: .folder,
                    folderID: folder.id
                ),
                PageSlot(
                    pageID: page.id,
                    slotIndex: 4,
                    contentKind: .app,
                    appID: missingApp.id
                ),
            ],
            folders: [folder],
            folderSlots: [FolderSlot(folderID: folder.id, slotIndex: 0, appID: folderApp.id)],
            tags: [hiddenTag],
            appTagLinks: [AppTagLink(appID: hiddenApp.id, tagID: hiddenTag.id)],
            settings: .defaults,
            schemaMetadata: PhaseTwoTestFixtures.metadata()
        )
    }
}
