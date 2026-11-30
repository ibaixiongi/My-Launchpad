import Foundation
import SharedCore
import XCTest

final class ApplicationSearchServiceTests: XCTestCase {
    func testSearchCoversNamesFilenameCustomNameAliasTagChineseAndPinyin() async throws {
        let app = AppRecord(
            bundleIdentifier: "com.example.Mail",
            canonicalPath: "/Applications/MailCenter.app",
            localizedName: "邮件中心",
            bundleFilename: "MailCenter",
            customDisplayName: "我的收件箱",
            organizationState: .placed,
            firstDiscoveredAt: .distantPast
        )
        let tag = TagRecord(
            name: "工作效率",
            normalizedName: "工作效率",
            color: .accent,
            kind: .user,
            order: 0
        )
        let state = LaunchpadState(
            apps: [app],
            aliases: [SearchAlias(
                appID: app.id,
                value: "收信",
                normalizedValue: "收信",
                order: 0
            )],
            tags: [tag, PhaseTwoTestFixtures.hiddenTag()],
            appTagLinks: [AppTagLink(appID: app.id, tagID: tag.id)],
            schemaMetadata: PhaseTwoTestFixtures.metadata()
        )
        let index = try await ApplicationSearchIndex.build(from: state)

        for query in [
            "邮件中心",
            "MailCenter",
            "我的收件箱",
            "收信",
            "工作效率",
            "youjianzhongxin",
            "yjzx",
        ] {
            let result = try await index.search(query: query)
            XCTAssertEqual(result.map(\.appID), [app.id], "Expected query \(query) to match")
        }
    }

    func testOrdinarySearchExcludesHiddenAndScopeCanExplicitlyIncludeHiddenResults() async throws {
        let visible = PhaseTwoTestFixtures.app(
            bundleID: "com.example.Visible",
            path: "/Applications/Visible.app",
            name: "共享名称",
            organization: .placed
        )
        let hidden = PhaseTwoTestFixtures.app(
            bundleID: "com.example.Hidden",
            path: "/Applications/Hidden.app",
            name: "共享名称",
            organization: .hidden
        )
        let hiddenTag = PhaseTwoTestFixtures.hiddenTag()
        let state = LaunchpadState(
            apps: [visible, hidden],
            tags: [hiddenTag],
            appTagLinks: [AppTagLink(appID: hidden.id, tagID: hiddenTag.id)],
            schemaMetadata: PhaseTwoTestFixtures.metadata()
        )
        let index = try await ApplicationSearchIndex.build(from: state)

        let ordinary = try await index.search(query: "共享名称", visibility: .ordinary)
        let hiddenOnly = try await index.search(query: "共享名称", visibility: .hiddenOnly)

        XCTAssertEqual(ordinary.map(\.appID), [visible.id])
        XCTAssertEqual(hiddenOnly.map(\.appID), [hidden.id])
    }

    func testMissingApplicationIsNotReturnedAsLaunchableSearchResult() async throws {
        let missing = PhaseTwoTestFixtures.app(
            name: "暂时缺失",
            availability: .missing,
            organization: .placed
        )
        let state = LaunchpadState(
            apps: [missing],
            tags: [PhaseTwoTestFixtures.hiddenTag()],
            schemaMetadata: PhaseTwoTestFixtures.metadata()
        )

        let index = try await ApplicationSearchIndex.build(from: state)
        let results = try await index.search(query: "暂时缺失")
        XCTAssertTrue(results.isEmpty)
    }

    @MainActor
    func testNewQueryCancelsPriorWorkAndDiscardsItsStaleResult() async throws {
        let probe = SearchCancellationProbe()
        let latestResult = ApplicationSearchResult(
            appID: UUID(),
            displayName: "最新",
            organizationState: .placed
        )
        let staleResult = ApplicationSearchResult(
            appID: UUID(),
            displayName: "过期",
            organizationState: .placed
        )
        let coordinator = ApplicationSearchCoordinator { query, _ in
            await probe.markStarted(query)
            if query == "旧查询" {
                return await withTaskCancellationHandler(
                    operation: {
                        try? await Task.sleep(nanoseconds: 180_000_000)
                        return [staleResult]
                    },
                    onCancel: {
                        Task { await probe.markCancelled(query) }
                    }
                )
            }
            try? await Task.sleep(nanoseconds: 15_000_000)
            return [latestResult]
        }

        coordinator.submit(query: "旧查询")
        await Task.yield()
        coordinator.submit(query: "新查询")

        let deadline = Date().addingTimeInterval(1)
        while coordinator.state.isSearching, Date() < deadline {
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        try await Task.sleep(nanoseconds: 220_000_000)

        XCTAssertEqual(coordinator.state.query, "新查询")
        XCTAssertEqual(coordinator.state.results, [latestResult])
        let oldQueryStarted = await probe.wasStarted("旧查询")
        let oldQueryCancelled = await probe.wasCancelled("旧查询")
        XCTAssertTrue(oldQueryStarted)
        XCTAssertTrue(oldQueryCancelled)
    }
}

private actor SearchCancellationProbe {
    private var started: Set<String> = []
    private var cancelled: Set<String> = []

    func markStarted(_ query: String) {
        started.insert(query)
    }

    func markCancelled(_ query: String) {
        cancelled.insert(query)
    }

    func wasStarted(_ query: String) -> Bool {
        started.contains(query)
    }

    func wasCancelled(_ query: String) -> Bool {
        cancelled.contains(query)
    }
}
