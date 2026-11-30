import CoreGraphics
import XCTest
import SharedCore

final class LauncherInteractionEngineTests: XCTestCase {
    private let source = LauncherItemLocation(
        slotID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        pageID: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
        slotIndex: 4
    )

    func testSmallMovementRemainsClickAndDoesNotStartDrag() {
        var machine = LauncherPointerStateMachine()
        machine.pointerDown(source: source, point: .zero, time: 10)

        XCTAssertEqual(
            machine.pointerMoved(to: CGPoint(x: 3, y: 2), time: 10.2),
            []
        )
        XCTAssertEqual(
            machine.pointerUp(at: CGPoint(x: 3, y: 2)),
            [.activate(slotID: source.slotID)]
        )
        XCTAssertEqual(machine.state, .idle)
    }

    func testDirectMovementStartsDragWithoutWaitingForLongPress() {
        var machine = LauncherPointerStateMachine()
        machine.pointerDown(source: source, point: .zero, time: 20)

        XCTAssertEqual(
            machine.pointerMoved(to: CGPoint(x: 9, y: 0), time: 20.05),
            [.beginDrag(source: source, pointer: CGPoint(x: 9, y: 0))]
        )
        XCTAssertEqual(
            machine.pointerUp(at: CGPoint(x: 20, y: 10)),
            [.proposeDrop(source: source, pointer: CGPoint(x: 20, y: 10))]
        )
        XCTAssertEqual(machine.state, .committing(source: source))
    }

    func testLongPressEntersEditingAtSixTenthsOfASecond() {
        var machine = LauncherPointerStateMachine()
        machine.pointerDown(source: source, point: .zero, time: 30)

        XCTAssertEqual(machine.longPressFired(at: 30.59), [])
        XCTAssertEqual(machine.longPressFired(at: 30.60), [.enterEditing])
        XCTAssertEqual(machine.state, .editing)
        XCTAssertEqual(machine.pointerUp(at: .zero), [])
        XCTAssertEqual(machine.state, .editing)
    }

    func testCancelAndFailedCommitRestoreWithoutChangingSource() {
        var machine = LauncherPointerStateMachine()
        machine.pointerDown(source: source, point: .zero, time: 40)
        _ = machine.pointerMoved(to: CGPoint(x: 12, y: 0), time: 40.1)

        XCTAssertEqual(
            machine.cancelInnermost(),
            [.cancelDrag, .restoreSource]
        )
        XCTAssertEqual(machine.state, .editing)

        _ = machine.beginDragFromEditing(source: source, point: .zero)
        _ = machine.pointerUp(at: CGPoint(x: 50, y: 50))
        XCTAssertEqual(machine.commitFailed(), [.restoreSource])
        XCTAssertEqual(machine.state, .editing)
        XCTAssertEqual(source.slotIndex, 4)
    }

    func testPagingThresholdCompletesOrReboundsAndHonorsDirectionReversal() {
        let algorithm = PagingAlgorithm()

        XCTAssertEqual(
            algorithm.decision(
                currentIndex: 1,
                pageCount: 3,
                pageWidth: 1_000,
                offset: -180,
                velocity: -200
            ),
            .stay(index: 1)
        )
        XCTAssertEqual(
            algorithm.decision(
                currentIndex: 1,
                pageCount: 3,
                pageWidth: 1_000,
                offset: -260,
                velocity: -200
            ),
            .change(index: 2)
        )
        XCTAssertEqual(
            algorithm.decision(
                currentIndex: 1,
                pageCount: 3,
                pageWidth: 1_000,
                offset: -260,
                velocity: 800
            ),
            .change(index: 0),
            "A decisive reversed release velocity wins over stale distance"
        )
        XCTAssertEqual(
            algorithm.decision(
                currentIndex: 2,
                pageCount: 3,
                pageWidth: 1_000,
                offset: -500,
                velocity: -1_000
            ),
            .stay(index: 2),
            "The last page rebounds instead of moving beyond bounds"
        )
    }

    func testWheelGateDebouncesAndResetsOnDirectionReversal() {
        var gate = WheelPagingGate()
        XCTAssertNil(gate.update(delta: -10, time: 1, currentIndex: 0, pageCount: 4))
        XCTAssertEqual(
            gate.update(delta: -10, time: 1.02, currentIndex: 0, pageCount: 4),
            1
        )
        XCTAssertNil(gate.update(delta: -30, time: 1.10, currentIndex: 1, pageCount: 4))
        XCTAssertNil(gate.update(delta: 10, time: 1.40, currentIndex: 1, pageCount: 4))
        XCTAssertEqual(
            gate.update(delta: 10, time: 1.42, currentIndex: 1, pageCount: 4),
            0
        )
    }

    func testEdgeHoverTurnsOnePageAfterDwellAndCannotRunAway() {
        var gate = EdgePageTurnGate()
        XCTAssertNil(gate.update(
            pointerX: 995,
            viewportWidth: 1_000,
            time: 1,
            canMovePrevious: true,
            canMoveNext: true
        ))
        XCTAssertNil(gate.update(
            pointerX: 995,
            viewportWidth: 1_000,
            time: 1.54,
            canMovePrevious: true,
            canMoveNext: true
        ))
        XCTAssertEqual(gate.update(
            pointerX: 995,
            viewportWidth: 1_000,
            time: 1.55,
            canMovePrevious: true,
            canMoveNext: true
        ), .next)
        XCTAssertNil(gate.update(
            pointerX: 995,
            viewportWidth: 1_000,
            time: 1.80,
            canMovePrevious: true,
            canMoveNext: true
        ))
        XCTAssertEqual(gate.update(
            pointerX: 995,
            viewportWidth: 1_000,
            time: 2.10,
            canMovePrevious: true,
            canMoveNext: true
        ), .next)
    }

    func testHorizontalKeyboardNavigationReachesEveryVisibleItemAcrossPages() {
        let navigator = GridKeyboardNavigator()
        let pages = [[0, 3, 8, 20], [1, 7], [], [2]]
        var selection: GridSelection?
        var visited: Set<GridSelection> = []

        for _ in 0..<7 {
            selection = navigator.movedSelection(
                from: selection,
                direction: .right,
                occupiedSlotsByPage: pages,
                columns: 7
            )
            if let selection { visited.insert(selection) }
        }

        XCTAssertEqual(visited.count, 7)
        XCTAssertTrue(visited.contains(GridSelection(pageIndex: 3, slotIndex: 2)))
    }

    func testKeyboardCommandResolverSupportsHardwareCodesAndFunctionCharacters() {
        let resolver = LauncherKeyboardCommandResolver()

        XCTAssertEqual(
            resolver.command(keyCode: 124, charactersIgnoringModifiers: nil),
            .move(.right)
        )
        XCTAssertEqual(
            resolver.command(keyCode: 0, charactersIgnoringModifiers: "\u{F702}"),
            .move(.left)
        )
        XCTAssertEqual(
            resolver.command(keyCode: 0, charactersIgnoringModifiers: "\u{F700}"),
            .move(.up)
        )
        XCTAssertEqual(
            resolver.command(keyCode: 0, charactersIgnoringModifiers: "\r"),
            .activate
        )
        XCTAssertNil(resolver.command(keyCode: 0, charactersIgnoringModifiers: "a"))
    }

    func testReducedMotionKeepsFeedbackDurationButRemovesSpatialMotion() {
        let policy = LauncherMotionPolicy(animationSpeed: 2, reduceMotion: true)
        XCTAssertFalse(policy.usesSpatialMotion)
        XCTAssertEqual(policy.duration(for: 0.30), 0.08, accuracy: 0.001)
    }
}
