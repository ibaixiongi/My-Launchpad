import AppKit
import Foundation
import XCTest
import SharedCore

final class SwiftDataPersistenceTests: XCTestCase {
    @MainActor
    func testDisposableStoreRoundTripsEveryAuthoritativeEntityAndReopens() throws {
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("Launchpad.store")
        let expected = makeCompleteState()

        var firstStore: SwiftDataLaunchpadStore? = try SwiftDataLaunchpadStore(
            storeURL: storeURL,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        try firstStore?.replaceState(expected)
        XCTAssertEqual(try firstStore?.fetchState(), canonical(expected))
        firstStore = nil

        let reopenedStore = try SwiftDataLaunchpadStore(
            storeURL: storeURL,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        let reopened = try reopenedStore.fetchState()

        XCTAssertEqual(reopened, canonical(expected))
        XCTAssertEqual(reopened.schemaMetadata.storeSchemaVersion, 1)
        XCTAssertEqual(reopened.snapshots.count, 1)
    }

    @MainActor
    func testInvalidReplacementLeavesPriorStoreUsable() throws {
        let store = try SwiftDataLaunchpadStore(
            inMemory: true,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        let valid = makeCompleteState()
        try store.replaceState(valid)
        var invalid = valid
        invalid.settings.rows = 1

        XCTAssertThrowsError(try store.replaceState(invalid))
        XCTAssertEqual(try store.fetchState(), canonical(valid))
    }

    @MainActor
    func testIncrementalAppReplacementPreservesSlotsTagsAndSettings() throws {
        let store = try SwiftDataLaunchpadStore(
            inMemory: true,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        let original = makeCompleteState()
        try store.replaceState(original)
        var updatedApps = original.apps
        updatedApps[0].availability = .missing
        updatedApps[0].missingSince = Date(timeIntervalSinceReferenceDate: 3_000_000)
        let newApp = PhaseTwoTestFixtures.app(
            id: UUID(),
            bundleID: "com.example.NewlyInstalled",
            path: "/Applications/NewlyInstalled.app",
            fileIdentity: "newly-installed",
            name: "Newly Installed"
        )
        updatedApps.append(newApp)

        try store.replaceApps(updatedApps)
        let result = try store.fetchState()

        XCTAssertEqual(result.pageSlots, canonical(original).pageSlots)
        XCTAssertEqual(result.tags, original.tags.sorted { $0.order < $1.order })
        XCTAssertEqual(result.settings, original.settings)
        XCTAssertEqual(result.apps.first(where: { $0.id == original.apps[0].id })?.availability, .missing)
        XCTAssertEqual(result.apps.first(where: { $0.id == newApp.id })?.organizationState, .unorganized)
    }

    func testMigrationPlanExposesVersionOneEntryPoint() {
        XCTAssertEqual(LaunchpadMigrationPlan.schemas.count, 1)
        XCTAssertEqual(LaunchpadSchemaV1.versionIdentifier, .init(1, 0, 0))
        XCTAssertTrue(LaunchpadMigrationPlan.stages.isEmpty)
    }

    private func makeCompleteState() -> LaunchpadState {
        let hiddenTag = PhaseTwoTestFixtures.hiddenTag()
        let userTag = TagRecord(
            name: "工作",
            normalizedName: "工作",
            color: CodableColor(red: 0.8, green: 0.2, blue: 0.2),
            kind: .user,
            order: 1
        )
        let page = PageRecord(order: 0, name: "第一页", createdAt: PhaseTwoTestFixtures.now)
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
            bundleID: "com.example.FolderApp",
            path: "/Applications/FolderApp.app",
            fileIdentity: "folder-app",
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
        let folder = FolderRecord(name: "工具", createdAt: PhaseTwoTestFixtures.now)
        let settings = LaunchpadSettings(
            rows: 6,
            columns: 8,
            iconSize: 88,
            horizontalSpacing: 36,
            verticalSpacing: 28,
            labelFontSize: 12,
            appearanceMode: .dark,
            reduceMotion: true
        )
        let snapshot = SnapshotRecord(
            createdAt: PhaseTwoTestFixtures.now,
            formatVersion: LaunchpadDataContract.portableFormatVersion,
            productVersion: "test",
            relativePath: "Snapshots/one.json",
            reason: .automatic,
            isValid: true
        )
        let metadata = SchemaMetadata(
            storeSchemaVersion: LaunchpadDataContract.storeSchemaVersion,
            portableFormatVersion: LaunchpadDataContract.portableFormatVersion,
            productVersion: "test",
            createdAt: PhaseTwoTestFixtures.now,
            lastSuccessfulSnapshotID: snapshot.id
        )

        return LaunchpadState(
            apps: [pageApp, folderApp, hiddenApp],
            aliases: [SearchAlias(
                appID: pageApp.id,
                value: "work",
                normalizedValue: "work",
                order: 0
            )],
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
                    slotIndex: 3,
                    contentKind: .folder,
                    folderID: folder.id
                ),
            ],
            folders: [folder],
            folderSlots: [FolderSlot(folderID: folder.id, slotIndex: 0, appID: folderApp.id)],
            tags: [hiddenTag, userTag],
            appTagLinks: [
                AppTagLink(appID: pageApp.id, tagID: userTag.id),
                AppTagLink(appID: hiddenApp.id, tagID: hiddenTag.id),
            ],
            folderTagLinks: [FolderTagLink(folderID: folder.id, tagID: userTag.id)],
            settings: settings,
            schemaMetadata: metadata,
            snapshots: [snapshot]
        )
    }

    private func canonical(_ state: LaunchpadState) -> LaunchpadState {
        var result = state
        result.apps.sort { $0.id.uuidString < $1.id.uuidString }
        result.aliases.sort { $0.id.uuidString < $1.id.uuidString }
        result.pages.sort { $0.order < $1.order }
        result.pageSlots.sort {
            $0.pageID == $1.pageID
                ? $0.slotIndex < $1.slotIndex
                : $0.pageID.uuidString < $1.pageID.uuidString
        }
        result.folders.sort { $0.id.uuidString < $1.id.uuidString }
        result.folderSlots.sort {
            $0.folderID == $1.folderID
                ? $0.slotIndex < $1.slotIndex
                : $0.folderID.uuidString < $1.folderID.uuidString
        }
        result.tags.sort { $0.order < $1.order }
        result.appTagLinks.sort { $0.id.uuidString < $1.id.uuidString }
        result.folderTagLinks.sort { $0.id.uuidString < $1.id.uuidString }
        result.snapshots.sort { $0.createdAt < $1.createdAt }
        return result
    }
}

extension SwiftDataPersistenceTests {
    @MainActor
    func testImportExportAndResetsProtectOriginalState() async throws {
        let root = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = ConfigurationArchive(directory: root.appendingPathComponent("Configuration"))
        let live = try SwiftDataLaunchpadStore(storeURL: archive.directory.appendingPathComponent("MyLaunchpad.store"))
        let coordinator = try LaunchpadLayoutCoordinator(store: live, archive: archive)
        let source = makeCompleteState()
        let url = root.appendingPathComponent("portable.json")
        try archive.export(source, to: url)
        let previous = coordinator.state
        let scanner = ExportedInventory(apps: source.apps)
        try await coordinator.importConfiguration(from: url, scanner: scanner)
        await coordinator.pendingCheckpoint?.value
        let imported = try live.fetchState()
        var expected = source
        expected.snapshots = imported.snapshots
        expected.schemaMetadata.lastSuccessfulSnapshotID = imported.schemaMetadata.lastSuccessfulSnapshotID
        XCTAssertEqual(imported, canonical(expected))
        let backup = try XCTUnwrap(imported.snapshots.first { $0.reason == .beforeImport })
        XCTAssertEqual(try archive.read(archive.snapshots.appendingPathComponent(backup.relativePath)).state, previous)

        try Data(#"{"formatVersion":99}"#.utf8).write(to: url)
        do {
            try await coordinator.importConfiguration(from: url, scanner: scanner)
            XCTFail("Future document accepted")
        } catch { XCTAssertEqual(try live.fetchState(), imported) }

        try coordinator.reset(allDefaults: false)
        let reset = coordinator.state
        XCTAssertEqual(reset.settings.columns, 7)
        XCTAssertEqual(reset.settings.appearanceMode, source.settings.appearanceMode)
        XCTAssertEqual(reset.aliases, source.aliases)
        XCTAssertEqual(reset.apps.filter { $0.organizationState == .hidden }.count, 1)
        XCTAssertTrue(reset.folders.isEmpty)
        try coordinator.reset(allDefaults: true)
        await coordinator.pendingCheckpoint?.value
        XCTAssertTrue(coordinator.state.aliases.isEmpty)
        XCTAssertEqual(coordinator.state.settings, LaunchpadSettings(id: reset.settings.id))
        XCTAssertTrue(coordinator.state.apps.allSatisfy { $0.organizationState == .placed })
        XCTAssertEqual(coordinator.state.snapshots.filter { $0.reason == .beforeReset }.count, 2)
    }

    @MainActor
    func testCatalogMigrationIsBackedUpAndIdempotentAcrossReopen() throws {
        let root = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("MyLaunchpad.store")
        let archive = ConfigurationArchive(directory: root)
        var state = makeCompleteState()
        state.snapshots = []
        state.schemaMetadata.lastSuccessfulSnapshotID = nil
        do {
            let old = try SwiftDataLaunchpadStore(storeURL: url)
            try old.replaceState(state)
        }
        for _ in 0..<2 {
            let (store, recovered) = try archive.open(original: url)
            XCTAssertFalse(recovered)
            let loaded = try store.fetchState()
            XCTAssertEqual(loaded.settings, state.settings)
            XCTAssertEqual(loaded.snapshots.count, 1)
            let record = try XCTUnwrap(loaded.snapshots.first)
            XCTAssertEqual(record.reason, .beforeMigration)
            XCTAssertEqual(try archive.read(archive.snapshots.appendingPathComponent(record.relativePath)).state, canonical(state))
        }
    }

    @MainActor
    func testCorruptStoreAndInvalidNewestSnapshotRecoverWithoutReplacingDamagedBytes() throws {
        let root = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = ConfigurationArchive(directory: root)
        let url = root.appendingPathComponent("MyLaunchpad.store")
        let damaged = Data("damaged database".utf8)
        try damaged.write(to: url)
        XCTAssertThrowsError(try archive.open(original: url))
        XCTAssertEqual(try Data(contentsOf: url), damaged)
        var state = makeCompleteState()
        var records: [SnapshotRecord] = []
        for i in 0..<7 {
            state.settings.iconSize = Double(90 + i)
            records.append(try archive.backup(state, reason: .automatic, at: Date(timeIntervalSince1970: Double(i))))
        }
        try damaged.write(to: archive.snapshots.appendingPathComponent(records[6].relativePath))
        try archive.rotate()
        XCTAssertEqual(try archive.validRecords().map(\.id), records[1...5].reversed().map(\.id))
        let (restored, recovered) = try archive.open(original: url)
        XCTAssertTrue(recovered)
        XCTAssertEqual(try restored.fetchState().settings.iconSize, 95)
        XCTAssertEqual(try Data(contentsOf: url), damaged)
        XCTAssertFalse(try archive.open(original: url).1)
    }
}

private struct ExportedInventory: ApplicationScanning {
    let apps: [AppRecord]
    func scan() async -> ApplicationScanResult {
        ApplicationScanResult(candidates: apps.compactMap { app in
            guard let path = app.canonicalPath else { return nil }
            return ApplicationDiscoveryCandidate(bundleIdentifier: app.bundleIdentifier, canonicalPath: path,
                       volumeIdentity: app.volumeIdentity, fileIdentity: app.fileIdentity, localizedName: app.localizedName,
                       bundleFilename: app.bundleFilename, kind: app.kind, iconRevision: app.iconRevision)
        }, successfulRoots: [])
    }
}

extension SwiftDataPersistenceTests {
    @MainActor
    func testFailedImportAfterVerifiedBackupPreservesLiveStore() async throws {
        let root = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = ConfigurationArchive(directory: root.appendingPathComponent("Configuration"))
        let live = try SwiftDataLaunchpadStore(storeURL: archive.directory.appendingPathComponent("MyLaunchpad.store"))
        let original = try live.fetchState()
        let coordinator = try LaunchpadLayoutCoordinator(store: RejectingReplacementStore(live: live), archive: archive)
        let source = makeCompleteState()
        let url = root.appendingPathComponent("import.json")
        try archive.export(source, to: url)
        do {
            try await coordinator.importConfiguration(from: url, scanner: ExportedInventory(apps: source.apps))
            XCTFail("Injected save failure should propagate")
        } catch {
            XCTAssertEqual(try live.fetchState(), original)
            XCTAssertEqual(coordinator.state, original)
        }
        let records = try archive.validRecords()
        XCTAssertEqual(records.map(\.reason), [.beforeImport])
        XCTAssertEqual(try archive.read(archive.snapshots.appendingPathComponent(records[0].relativePath)).state, original)
    }

    func testMalformedRelationshipsChecksumAndInterruptedWrite() throws {
        let root = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = ConfigurationArchive(directory: root)
        let url = root.appendingPathComponent("fixture.json")
        var state = makeCompleteState()
        let data = try archive.encode(state, at: Date())
        let tampered = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"iconSize\" : 88", with: "\"iconSize\" : 89")
        XCTAssertNotEqual(Data(tampered.utf8), data)
        try Data(tampered.utf8).write(to: url)
        XCTAssertThrowsError(try archive.read(url))

        state.aliases[0] = SearchAlias(appID: UUID(), value: "x", normalizedValue: "x", order: 0)
        let invalid = LaunchpadSnapshot(productVersion: state.schemaMetadata.productVersion, exportedAt: Date(), state: state)
        try JSONEncoder().encode(invalid).write(to: url)
        XCTAssertThrowsError(try archive.read(url))

        let source = makeCompleteState()
        let record = try archive.backup(source, reason: .automatic)
        try Data("interrupted".utf8).write(to: archive.snapshots.appendingPathComponent(".stage-interrupted"))
        XCTAssertEqual(try archive.validRecords().map(\.id), [record.id])
    }
}

private struct RejectingReplacementError: Error {}

@MainActor
private final class RejectingReplacementStore: LaunchpadLayoutStateStoring {
    let live: SwiftDataLaunchpadStore
    init(live: SwiftDataLaunchpadStore) { self.live = live }
    func fetchState() throws -> LaunchpadState { try live.fetchState() }
    func replaceState(_ state: LaunchpadState) throws { throw RejectingReplacementError() }
}

extension SwiftDataPersistenceTests {
    @MainActor
    func testCompleteSettingsDraftSurvivesReopenAndInvalidDraftLeavesSlotsIntact() async throws {
        let root = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = ConfigurationArchive(directory: root)
        let url = root.appendingPathComponent("MyLaunchpad.store")
        let source = makeCompleteState()
        var draft = source.settings
        draft.rows = 2
        draft.columns = 3
        draft.iconSize = 133
        draft.horizontalSpacing = 12
        draft.verticalSpacing = 4
        draft.labelFontSize = 18
        draft.labelColor = .accent
        draft.showsLabels = false
        draft.showsPageNames = true
        draft.appearanceMode = .light
        draft.blurIntensity = 0.2
        draft.backgroundBrightness = 0.9
        draft.backgroundTint = CodableColor(red: 0.3, green: 0.6, blue: 0.7, alpha: 0.25)
        draft.animationSpeed = 1.75
        draft.reduceMotion = false
        draft.showsSettingsGear = false
        draft.globalShortcut = ShortcutConfiguration(keyCode: 42, modifiers: [.option, .shift])
        draft.launchHelperAtLogin = true

        do {
            let store = try SwiftDataLaunchpadStore(storeURL: url)
            try store.replaceState(source)
            let coordinator = try LaunchpadLayoutCoordinator(store: store, archive: archive)
            try coordinator.applySettings(draft)
            await coordinator.pendingCheckpoint?.value
            let prior = try store.fetchState()
            for badValue in [-1.0, .infinity, .nan] {
                var invalid = draft
                invalid.horizontalSpacing = badValue
                XCTAssertThrowsError(try coordinator.applySettings(invalid))
                XCTAssertEqual(try store.fetchState(), prior)
            }
        }
        let reopened = try archive.open(original: url).0.fetchState()
        XCTAssertEqual(reopened.settings, draft)
        XCTAssertEqual(Set(reopened.apps.map(\.id)), Set(source.apps.map(\.id)))
        XCTAssertEqual(Set(reopened.pageSlots.map(\.id)), Set(source.pageSlots.map(\.id)))
        XCTAssertEqual(reopened.folderSlots, source.folderSlots)
    }
}

extension SwiftDataPersistenceTests {
    @MainActor
    func testSignedAppLoadsDisposableConfigurationAfterOverwriteAndReinstall() async throws {
        let files = FileManager.default
        let products = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
        let source = products.appendingPathComponent("My Launchpad.app")
        let installation = try PhaseTwoTestFixtures.temporaryDirectory()
        let scope = UUID()
        let configuration = files.temporaryDirectory.appendingPathComponent(scope.uuidString)
        let live = configuration.appendingPathComponent("MyLaunchpad.store")
        defer {
            try? files.removeItem(at: installation)
            try? files.removeItem(at: configuration)
        }

        var fixture = makeCompleteState()
        fixture.snapshots = []
        fixture.schemaMetadata.lastSuccessfulSnapshotID = nil
        try SwiftDataLaunchpadStore(storeURL: live).replaceState(fixture)
        let destination = installation.appendingPathComponent("My Launchpad.app")
        try files.copyItem(at: source, to: destination)
        var prior: LaunchpadState?
        for install in 0..<3 {
            if install == 1 {
                let update = installation.appendingPathComponent("Replacement.app")
                try files.copyItem(at: source, to: update)
                _ = try files.replaceItemAt(destination, withItemAt: update)
            } else if install == 2 {
                try files.removeItem(at: destination)
                try files.copyItem(at: source, to: destination)
            }
            let process = Process()
            process.executableURL = destination.appendingPathComponent("Contents/MacOS/My Launchpad")
            process.environment = ProcessInfo.processInfo.environment.merging([
                "MY_LAUNCHPAD_TEST_MODE": "1", "MY_LAUNCHPAD_TEMP_STORE": scope.uuidString,
                "MY_LAUNCHPAD_SUPPRESS_FOCUS_LOSS_FOR_UI_TESTING": "1"
            ]) { _, new in new }
            try process.run()
            defer {
                if process.isRunning { process.terminate(); process.waitUntilExit() }
            }
            var launched = false
            for _ in 0..<100 where !launched && process.isRunning {
                launched = NSRunningApplication(processIdentifier: process.processIdentifier)?.isFinishedLaunching == true
                if !launched { try await Task.sleep(for: .milliseconds(50)) }
            }
            XCTAssertTrue(launched, "The copied app did not finish its normal startup")
            // Launch Services can report a ready process before the app delegate commits catalog adoption.
            var loaded = try SwiftDataLaunchpadStore(storeURL: live).fetchState()
            for _ in 0..<100 where loaded.snapshots.isEmpty && process.isRunning {
                try await Task.sleep(for: .milliseconds(50))
                loaded = try SwiftDataLaunchpadStore(storeURL: live).fetchState()
            }
            XCTAssertEqual(loaded.snapshots.map(\.reason), [.beforeMigration])
            if let prior { XCTAssertEqual(loaded, prior) }
            var expected = fixture
            expected.snapshots = loaded.snapshots
            expected.schemaMetadata.lastSuccessfulSnapshotID = loaded.schemaMetadata.lastSuccessfulSnapshotID
            XCTAssertEqual(loaded, canonical(expected))
            prior = loaded
            if install == 0 {
                XCTAssertEqual(kill(process.processIdentifier, SIGKILL), 0)
                process.waitUntilExit()
                XCTAssertEqual(process.terminationReason, .uncaughtSignal)
            }
        }
    }
}
