import Foundation
import XCTest
import SharedCore

final class GridLayoutServiceTests: XCTestCase {
    private let service = GridLayoutService()

    func testDefaultsAreSevenColumnsByFiveRows() throws {
        let settings = LaunchpadSettings.defaults
        XCTAssertEqual(settings.columns, 7)
        XCTAssertEqual(settings.rows, 5)

        let metrics = try GridPresentationCalculator().metrics(
            settings: settings,
            viewportSize: CGSize(width: 1_120, height: 560)
        )
        XCTAssertEqual(metrics.capacity, 35)
        XCTAssertGreaterThanOrEqual(
            metrics.scale,
            GridPresentationCalculator.defaultMinimumScale
        )
        XCTAssertLessThanOrEqual(metrics.scale, 1)
    }

    func testEveryLegalRowAndColumnCombinationFitsWithoutOverlap() throws {
        let viewport = CGSize(width: 1_120, height: 500)
        for rows in 2...10 {
            for columns in 3...16 {
                var settings = LaunchpadSettings.defaults
                settings.rows = rows
                settings.columns = columns
                let metrics = try GridPresentationCalculator().metrics(
                    settings: settings,
                    viewportSize: viewport
                )
                XCTAssertEqual(metrics.capacity, rows * columns)
                XCTAssertGreaterThanOrEqual(
                    metrics.scale,
                    GridPresentationCalculator.defaultMinimumScale
                )

                var frames: [CGRect] = []
                for slotIndex in 0..<metrics.capacity {
                    let frame = try XCTUnwrap(metrics.frame(
                        forSlotIndex: slotIndex,
                        in: viewport
                    ))
                    XCTAssertGreaterThanOrEqual(frame.minX, -0.001)
                    XCTAssertGreaterThanOrEqual(frame.minY, -0.001)
                    XCTAssertLessThanOrEqual(frame.maxX, viewport.width + 0.001)
                    XCTAssertLessThanOrEqual(frame.maxY, viewport.height + 0.001)
                    XCTAssertFalse(frames.contains(where: { $0.intersects(frame) }))
                    frames.append(frame)
                }
            }
        }
    }

    func testFlippedViewportPlacesSlotZeroInTopRow() throws {
        let viewport = CGSize(width: 1_120, height: 560)
        let metrics = try GridPresentationCalculator().metrics(
            settings: .defaults,
            viewportSize: viewport
        )
        let firstRow = try XCTUnwrap(metrics.frame(
            forSlotIndex: 0,
            in: viewport,
            flipped: true
        ))
        let secondRow = try XCTUnwrap(metrics.frame(
            forSlotIndex: metrics.columns,
            in: viewport,
            flipped: true
        ))

        XCTAssertLessThan(firstRow.minY, secondRow.minY)
    }

    func testDifferentDisplaysChangeOnlyPresentationMetrics() throws {
        let state = makeState(slotIndices: [0, 17, 34])
        let calculator = GridPresentationCalculator()
        let external = try calculator.metrics(
            settings: state.settings,
            viewportSize: CGSize(width: 1_100, height: 470)
        )
        let internalDisplay = try calculator.metrics(
            settings: state.settings,
            viewportSize: CGSize(width: 1_180, height: 610)
        )

        XCTAssertLessThan(external.scale, internalDisplay.scale)
        XCTAssertEqual(external.capacity, internalDisplay.capacity)
        XCTAssertEqual(state.pageSlots.map(\.slotIndex), [0, 17, 34])
        XCTAssertEqual(state.settings, .defaults)
    }

    func testShrinkingCapacityPreservesGapsWithContinuationPages() throws {
        let firstPage = PageRecord(order: 0, createdAt: PhaseTwoTestFixtures.now)
        let secondPage = PageRecord(order: 1, createdAt: PhaseTwoTestFixtures.now)
        let state = makeState(
            pages: [firstPage, secondPage],
            placements: [(firstPage, 0), (firstPage, 34), (secondPage, 2)]
        )

        let result = try service.updateGrid(
            in: state,
            rows: 2,
            columns: 3,
            createdAt: Date(timeIntervalSinceReferenceDate: 2_000_000)
        )

        XCTAssertEqual(result.settings.rows, 2)
        XCTAssertEqual(result.settings.columns, 3)
        XCTAssertEqual(result.pageSlots.count, state.pageSlots.count)
        XCTAssertEqual(result.pages.count, 7)
        XCTAssertEqual(result.pages[0].id, firstPage.id)
        XCTAssertEqual(result.pages[6].id, secondPage.id)
        XCTAssertEqual(
            result.pageSlots.first(where: { $0.id == state.pageSlots[1].id })?.pageID,
            result.pages[5].id
        )
        XCTAssertEqual(
            result.pageSlots.first(where: { $0.id == state.pageSlots[1].id })?.slotIndex,
            4
        )
        XCTAssertTrue(result.pages[1...4].allSatisfy { page in
            !result.pageSlots.contains(where: { $0.pageID == page.id })
        })
    }

    func testGrowingCapacityDoesNotCompactPagesOrEmptySlots() throws {
        var settings = LaunchpadSettings.defaults
        settings.rows = 2
        settings.columns = 3
        let firstPage = PageRecord(order: 0, createdAt: PhaseTwoTestFixtures.now)
        let emptyLastPage = PageRecord(order: 1, createdAt: PhaseTwoTestFixtures.now)
        let state = makeState(
            pages: [firstPage, emptyLastPage],
            placements: [(firstPage, 5)],
            settings: settings
        )

        let result = try service.updateGrid(
            in: state,
            rows: 5,
            columns: 7,
            createdAt: PhaseTwoTestFixtures.now
        )

        XCTAssertEqual(result.pages.map(\.id), [firstPage.id, emptyLastPage.id])
        XCTAssertEqual(result.pageSlots.map(\.slotIndex), [5])
        XCTAssertFalse(result.pageSlots.contains(where: { $0.pageID == emptyLastPage.id }))
    }

    func testPageCreateReorderRenameAndDeleteKeepStableIDs() throws {
        let original = PageRecord(order: 0, createdAt: PhaseTwoTestFixtures.now)
        var state = makeState(pages: [original], placements: [])

        let creation = try service.createPage(
            in: state,
            name: "  工作  ",
            at: 0,
            createdAt: PhaseTwoTestFixtures.now
        )
        state = creation.state
        XCTAssertEqual(creation.page.name, "工作")
        XCTAssertEqual(state.pages.map(\.id), [creation.page.id, original.id])

        state = try service.reorderPage(in: state, pageID: original.id, to: 0)
        XCTAssertEqual(state.pages.map(\.id), [original.id, creation.page.id])
        state = try service.renamePage(
            in: state,
            pageID: creation.page.id,
            name: "娱乐"
        )
        XCTAssertEqual(state.pages[1].name, "娱乐")
        state = try service.deleteEmptyPage(in: state, pageID: creation.page.id)
        XCTAssertEqual(state.pages.map(\.id), [original.id])

        XCTAssertThrowsError(try service.deleteEmptyPage(in: state, pageID: original.id)) {
            XCTAssertEqual($0 as? GridLayoutError, .cannotDeleteOnlyPage)
        }
    }

    func testDeletingNonEmptyPageIsRejectedWithoutMutation() throws {
        let state = makeState(slotIndices: [8])
        let pageID = try XCTUnwrap(state.pages.first?.id)

        XCTAssertThrowsError(try service.deleteEmptyPage(in: state, pageID: pageID)) {
            XCTAssertEqual($0 as? GridLayoutError, .pageIsNotEmpty(pageID))
        }
        XCTAssertEqual(state.pageSlots.map(\.slotIndex), [8])
    }

    func testMoveToOccupiedSlotSwapsAtomicallyWithoutDuplicates() throws {
        let state = makeState(slotIndices: [2, 9])
        let first = state.pageSlots[0]
        let second = state.pageSlots[1]
        let pageID = try XCTUnwrap(state.pages.first?.id)

        let result = try service.moveSlot(
            in: state,
            slotID: first.id,
            toPageID: pageID,
            slotIndex: second.slotIndex
        )

        XCTAssertEqual(result.pageSlots.first(where: { $0.id == first.id })?.slotIndex, 9)
        XCTAssertEqual(result.pageSlots.first(where: { $0.id == second.id })?.slotIndex, 2)
        XCTAssertEqual(Set(result.pageSlots.map(\.appID)).count, 2)
        XCTAssertNoThrow(try result.validate())
    }

    func testCrossPageMoveToEmptyAndOccupiedSlotsPreservesEveryItem() throws {
        let firstPage = PageRecord(order: 0, createdAt: PhaseTwoTestFixtures.now)
        let secondPage = PageRecord(order: 1, createdAt: PhaseTwoTestFixtures.now)
        let state = makeState(
            pages: [firstPage, secondPage],
            placements: [(firstPage, 2), (secondPage, 9)]
        )
        let first = state.pageSlots[0]
        let second = state.pageSlots[1]

        let movedToGap = try service.moveSlot(
            in: state,
            slotID: first.id,
            toPageID: secondPage.id,
            slotIndex: 4
        )
        XCTAssertEqual(
            movedToGap.pageSlots.first(where: { $0.id == first.id })?.pageID,
            secondPage.id
        )
        XCTAssertEqual(
            movedToGap.pageSlots.first(where: { $0.id == first.id })?.slotIndex,
            4
        )
        XCTAssertFalse(movedToGap.pageSlots.contains(where: {
            $0.pageID == firstPage.id && $0.slotIndex == 2
        }))

        let swapped = try service.moveSlot(
            in: state,
            slotID: first.id,
            toPageID: secondPage.id,
            slotIndex: second.slotIndex
        )
        XCTAssertEqual(
            swapped.pageSlots.first(where: { $0.id == first.id })?.pageID,
            secondPage.id
        )
        XCTAssertEqual(
            swapped.pageSlots.first(where: { $0.id == second.id })?.pageID,
            firstPage.id
        )
        XCTAssertEqual(Set(swapped.pageSlots.map(\.appID)), Set(state.pageSlots.map(\.appID)))
        XCTAssertNoThrow(try swapped.validate())
    }

    func testMotionSettingsValidateAndRemainIndependentOfLogicalLayout() throws {
        let state = makeState(slotIndices: [0, 12, 34])
        let updated = try service.updateMotion(
            in: state,
            animationSpeed: 1.75,
            reduceMotion: true
        )

        XCTAssertEqual(updated.settings.animationSpeed, 1.75)
        XCTAssertTrue(updated.settings.reduceMotion)
        XCTAssertEqual(updated.pages, state.pages)
        XCTAssertEqual(updated.pageSlots, state.pageSlots)
        XCTAssertThrowsError(try service.updateMotion(
            in: state,
            animationSpeed: 0,
            reduceMotion: false
        ))
    }

    func testInvalidGridConfigurationIsRejectedWithoutChangingState() throws {
        let state = makeState(slotIndices: [0, 34])

        XCTAssertThrowsError(try service.updateGrid(
            in: state,
            rows: 1,
            columns: 17,
            createdAt: PhaseTwoTestFixtures.now
        ))
        XCTAssertEqual(state.settings, .defaults)
        XCTAssertEqual(state.pageSlots.map(\.slotIndex), [0, 34])
    }

    @MainActor
    func testCoordinatorPersistsPagesSlotsAndGridAcrossReopen() throws {
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("Grid.store")
        var store: SwiftDataLaunchpadStore? = try SwiftDataLaunchpadStore(
            storeURL: storeURL,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        let initial = makeState(slotIndices: [0, 12, 34])
        try store?.replaceState(initial)
        let coordinator = try LaunchpadLayoutCoordinator(
            store: try XCTUnwrap(store),
            now: { Date(timeIntervalSinceReferenceDate: 5_000_000) }
        )
        let emptyPage = try coordinator.createPage(name: "空白")
        try coordinator.reorderPage(pageID: emptyPage.id, to: 0)
        try coordinator.updateGrid(rows: 3, columns: 4)
        let expected = coordinator.state
        store = nil

        let reopenedStore = try SwiftDataLaunchpadStore(
            storeURL: storeURL,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        let reopened = try reopenedStore.fetchState()
        XCTAssertEqual(reopened.settings.rows, 3)
        XCTAssertEqual(reopened.settings.columns, 4)
        XCTAssertEqual(reopened.pages.map(\.id), expected.pages.map(\.id))
        XCTAssertEqual(Set(reopened.pageSlots.map(\.id)), Set(expected.pageSlots.map(\.id)))
        XCTAssertNoThrow(try reopened.validate())
    }

    @MainActor
    func testCoordinatorPersistsCrossPageDragAcrossReopen() throws {
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let storeURL = directory.appendingPathComponent("CrossPageDrag.store")
        let firstPage = PageRecord(order: 0, createdAt: PhaseTwoTestFixtures.now)
        let secondPage = PageRecord(order: 1, createdAt: PhaseTwoTestFixtures.now)
        let initial = makeState(
            pages: [firstPage, secondPage],
            placements: [(firstPage, 0), (secondPage, 6)]
        )
        let movedSlotID = initial.pageSlots[0].id

        var store: SwiftDataLaunchpadStore? = try SwiftDataLaunchpadStore(
            storeURL: storeURL,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        try store?.replaceState(initial)
        let coordinator = try LaunchpadLayoutCoordinator(store: try XCTUnwrap(store))
        try coordinator.moveSlot(
            slotID: movedSlotID,
            toPageID: secondPage.id,
            slotIndex: 12
        )
        store = nil

        let reopenedStore = try SwiftDataLaunchpadStore(
            storeURL: storeURL,
            productVersion: "test",
            now: PhaseTwoTestFixtures.now
        )
        let reopened = try reopenedStore.fetchState()
        let moved = try XCTUnwrap(reopened.pageSlots.first(where: { $0.id == movedSlotID }))
        XCTAssertEqual(moved.pageID, secondPage.id)
        XCTAssertEqual(moved.slotIndex, 12)
        XCTAssertFalse(reopened.pageSlots.contains(where: {
            $0.pageID == firstPage.id && $0.slotIndex == 0
        }))
        XCTAssertNoThrow(try reopened.validate())
    }

    private func makeState(slotIndices: [Int]) -> LaunchpadState {
        let page = PageRecord(order: 0, createdAt: PhaseTwoTestFixtures.now)
        return makeState(
            pages: [page],
            placements: slotIndices.map { (page, $0) }
        )
    }

    private func makeState(
        pages: [PageRecord],
        placements: [(PageRecord, Int)],
        settings: LaunchpadSettings = .defaults
    ) -> LaunchpadState {
        let apps = placements.enumerated().map { index, _ in
            PhaseTwoTestFixtures.app(
                id: UUID(),
                bundleID: "com.example.Grid\(index)",
                path: "/Applications/Grid\(index).app",
                fileIdentity: "grid-\(index)",
                name: "Grid \(index)",
                organization: .placed
            )
        }
        let slots = zip(placements, apps).map { placement, app in
            PageSlot(
                pageID: placement.0.id,
                slotIndex: placement.1,
                contentKind: .app,
                appID: app.id
            )
        }
        return LaunchpadState(
            apps: apps,
            pages: pages,
            pageSlots: slots,
            tags: [PhaseTwoTestFixtures.hiddenTag()],
            settings: settings,
            schemaMetadata: PhaseTwoTestFixtures.metadata()
        )
    }
}
