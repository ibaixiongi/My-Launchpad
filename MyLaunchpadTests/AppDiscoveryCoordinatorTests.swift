import Foundation
import XCTest
import SharedCore

final class AppDiscoveryCoordinatorTests: XCTestCase {
    @MainActor
    func testFirstAuthoritativeScanCreatesDefaultSevenByFiveLayout() async throws {
        let store = try SwiftDataLaunchpadStore(
            inMemory: true,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        let root = PhaseTwoTestFixtures.root()
        let candidates = (0..<36).map { index in
            PhaseTwoTestFixtures.candidate(
                bundleID: "com.example.Initial\(index)",
                path: "/Applications/Initial\(index).app",
                fileIdentity: "initial-\(index)",
                name: String(format: "App %02d", index)
            )
        }
        let coordinator = AppDiscoveryCoordinator(
            scanner: StaticApplicationScanner(result: ApplicationScanResult(
                candidates: candidates,
                successfulRoots: [root]
            )),
            store: store,
            now: { PhaseTwoTestFixtures.now }
        )

        _ = try await coordinator.refresh()
        let state = try store.fetchState()

        XCTAssertEqual(state.settings.columns, 7)
        XCTAssertEqual(state.settings.rows, 5)
        XCTAssertEqual(state.pages.count, 2)
        XCTAssertEqual(state.pageSlots.count, 36)
        XCTAssertEqual(state.pageSlots.filter { $0.pageID == state.pages[0].id }.count, 35)
        XCTAssertEqual(state.pageSlots.first(where: { $0.pageID == state.pages[1].id })?.slotIndex, 0)
        XCTAssertTrue(state.apps.allSatisfy { $0.organizationState == .placed })
    }

    @MainActor
    func testRefreshAddsNewAppAsUnorganizedWithoutChangingExistingSlot() async throws {
        let store = try SwiftDataLaunchpadStore(
            inMemory: true,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        let hiddenTag = try XCTUnwrap(store.fetchState().tags.first)
        let existing = PhaseTwoTestFixtures.app(organization: .placed)
        let page = PageRecord(order: 0, createdAt: PhaseTwoTestFixtures.now)
        try store.replaceState(LaunchpadState(
            apps: [existing],
            pages: [page],
            pageSlots: [PageSlot(
                pageID: page.id,
                slotIndex: 6,
                contentKind: .app,
                appID: existing.id
            )],
            tags: [hiddenTag],
            schemaMetadata: PhaseTwoTestFixtures.metadata()
        ))
        let root = PhaseTwoTestFixtures.root()
        let scanner = StaticApplicationScanner(result: ApplicationScanResult(
            candidates: [
                PhaseTwoTestFixtures.candidate(),
                PhaseTwoTestFixtures.candidate(
                    bundleID: "com.example.New",
                    path: "/Applications/New.app",
                    fileIdentity: "new-file",
                    name: "New"
                ),
            ],
            successfulRoots: [root]
        ))
        let coordinator = AppDiscoveryCoordinator(
            scanner: scanner,
            store: store,
            now: { Date(timeIntervalSinceReferenceDate: 4_000_000) }
        )

        _ = try await coordinator.refresh()
        let state = try store.fetchState()

        XCTAssertEqual(state.pageSlots.count, 1)
        XCTAssertEqual(state.pageSlots[0].slotIndex, 6)
        XCTAssertEqual(state.pageSlots[0].appID, existing.id)
        XCTAssertEqual(
            state.apps.first(where: { $0.bundleIdentifier == "com.example.New" })?.organizationState,
            .unorganized
        )
    }

    @MainActor
    func testAllRootFailurePreservesStoreAndReturnsError() async throws {
        let store = try SwiftDataLaunchpadStore(
            inMemory: true,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        let before = try store.fetchState()
        let root = PhaseTwoTestFixtures.root()
        let coordinator = AppDiscoveryCoordinator(
            scanner: StaticApplicationScanner(result: ApplicationScanResult(
                candidates: [],
                successfulRoots: [],
                failures: [ApplicationScanFailure(root: root, reason: "unreadable")]
            )),
            store: store
        )

        do {
            _ = try await coordinator.refresh()
            XCTFail("Expected all-roots failure")
        } catch AppDiscoveryCoordinatorError.allRootsUnavailable {
            XCTAssertEqual(try store.fetchState(), before)
        }
    }

    @MainActor
    func testOlderScanCannotOverwriteNewerGeneration() async throws {
        let store = try SwiftDataLaunchpadStore(
            inMemory: true,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        let queue = ControlledScanQueue()
        let coordinator = AppDiscoveryCoordinator(
            scanner: ControlledApplicationScanner(queue: queue),
            store: store,
            now: { PhaseTwoTestFixtures.now }
        )
        let root = PhaseTwoTestFixtures.root()

        let olderTask = Task { try await coordinator.refresh() }
        await waitForPendingScans(1, queue: queue)
        let newerTask = Task { try await coordinator.refresh() }
        await waitForPendingScans(2, queue: queue)

        await queue.resolve(id: 1, result: ApplicationScanResult(
            candidates: [PhaseTwoTestFixtures.candidate(
                bundleID: "com.example.Newer",
                path: "/Applications/Newer.app",
                fileIdentity: "newer",
                name: "Newer"
            )],
            successfulRoots: [root]
        ))
        let newerResult = try await newerTask.value
        XCTAssertNotNil(newerResult)

        await queue.resolve(id: 0, result: ApplicationScanResult(
            candidates: [PhaseTwoTestFixtures.candidate(
                bundleID: "com.example.Older",
                path: "/Applications/Older.app",
                fileIdentity: "older",
                name: "Older"
            )],
            successfulRoots: [root]
        ))
        let olderResult = try await olderTask.value

        XCTAssertNil(olderResult)
        let state = try store.fetchState()
        XCTAssertTrue(state.apps.contains(where: { $0.bundleIdentifier == "com.example.Newer" }))
        XCTAssertFalse(state.apps.contains(where: { $0.bundleIdentifier == "com.example.Older" }))
    }

    private func waitForPendingScans(_ count: Int, queue: ControlledScanQueue) async {
        for _ in 0..<1_000 {
            if await queue.pendingCount == count { return }
            await Task.yield()
        }
        XCTFail("Timed out waiting for pending scans")
    }
}

private struct StaticApplicationScanner: ApplicationScanning {
    let result: ApplicationScanResult

    func scan() async -> ApplicationScanResult {
        result
    }
}

private struct ControlledApplicationScanner: ApplicationScanning {
    let queue: ControlledScanQueue

    func scan() async -> ApplicationScanResult {
        await queue.next()
    }
}

private actor ControlledScanQueue {
    private var nextID = 0
    private var continuations: [Int: CheckedContinuation<ApplicationScanResult, Never>] = [:]

    var pendingCount: Int {
        continuations.count
    }

    func next() async -> ApplicationScanResult {
        let id = nextID
        nextID += 1
        return await withCheckedContinuation { continuation in
            continuations[id] = continuation
        }
    }

    func resolve(id: Int, result: ApplicationScanResult) {
        continuations.removeValue(forKey: id)?.resume(returning: result)
    }
}
