import CoreGraphics
import Foundation

public struct LauncherInteractionConfiguration: Equatable, Sendable {
    public var longPressDuration: TimeInterval
    public var dragMovementThreshold: CGFloat
    public var edgeInset: CGFloat
    public var edgeDwellDuration: TimeInterval
    public var edgeTurnCooldown: TimeInterval
    public var pageDistanceThresholdFraction: CGFloat
    public var pageVelocityThreshold: CGFloat
    public var wheelActivationDistance: CGFloat
    public var wheelCooldown: TimeInterval

    public init(
        longPressDuration: TimeInterval = 0.6,
        dragMovementThreshold: CGFloat = 7,
        edgeInset: CGFloat = 64,
        edgeDwellDuration: TimeInterval = 0.55,
        edgeTurnCooldown: TimeInterval = 0.45,
        pageDistanceThresholdFraction: CGFloat = 0.22,
        pageVelocityThreshold: CGFloat = 650,
        wheelActivationDistance: CGFloat = 18,
        wheelCooldown: TimeInterval = 0.35
    ) {
        self.longPressDuration = longPressDuration
        self.dragMovementThreshold = dragMovementThreshold
        self.edgeInset = edgeInset
        self.edgeDwellDuration = edgeDwellDuration
        self.edgeTurnCooldown = edgeTurnCooldown
        self.pageDistanceThresholdFraction = pageDistanceThresholdFraction
        self.pageVelocityThreshold = pageVelocityThreshold
        self.wheelActivationDistance = wheelActivationDistance
        self.wheelCooldown = wheelCooldown
    }

    public static let `default` = LauncherInteractionConfiguration()
}

public struct LauncherItemLocation: Equatable, Sendable {
    public let slotID: UUID
    public let pageID: UUID
    public let slotIndex: Int

    public init(slotID: UUID, pageID: UUID, slotIndex: Int) {
        self.slotID = slotID
        self.pageID = pageID
        self.slotIndex = slotIndex
    }
}

public enum LauncherPointerState: Equatable, Sendable {
    case idle
    case pressed(
        source: LauncherItemLocation,
        origin: CGPoint,
        beganAt: TimeInterval
    )
    case editing
    case dragging(source: LauncherItemLocation, pointer: CGPoint)
    case committing(source: LauncherItemLocation)
}

public enum LauncherPointerEffect: Equatable, Sendable {
    case activate(slotID: UUID)
    case enterEditing
    case beginDrag(source: LauncherItemLocation, pointer: CGPoint)
    case updateDrag(pointer: CGPoint)
    case proposeDrop(source: LauncherItemLocation, pointer: CGPoint)
    case cancelDrag
    case restoreSource
    case exitEditing
}

public struct LauncherPointerStateMachine: Sendable {
    public private(set) var state: LauncherPointerState = .idle
    public let configuration: LauncherInteractionConfiguration

    public init(configuration: LauncherInteractionConfiguration = .default) {
        self.configuration = configuration
    }

    @discardableResult
    public mutating func pointerDown(
        source: LauncherItemLocation,
        point: CGPoint,
        time: TimeInterval
    ) -> [LauncherPointerEffect] {
        state = .pressed(source: source, origin: point, beganAt: time)
        return []
    }

    @discardableResult
    public mutating func longPressFired(at time: TimeInterval) -> [LauncherPointerEffect] {
        guard case let .pressed(_, _, beganAt) = state,
              time - beganAt >= configuration.longPressDuration else {
            return []
        }
        state = .editing
        return [.enterEditing]
    }

    @discardableResult
    public mutating func pointerMoved(
        to point: CGPoint,
        time: TimeInterval
    ) -> [LauncherPointerEffect] {
        switch state {
        case let .pressed(source, origin, beganAt):
            if distance(from: origin, to: point) >= configuration.dragMovementThreshold {
                state = .dragging(source: source, pointer: point)
                return [.beginDrag(source: source, pointer: point)]
            }
            if time - beganAt >= configuration.longPressDuration {
                state = .editing
                return [.enterEditing]
            }
            return []
        case .editing:
            return []
        case let .dragging(source, _):
            state = .dragging(source: source, pointer: point)
            return [.updateDrag(pointer: point)]
        case .idle, .committing:
            return []
        }
    }

    @discardableResult
    public mutating func beginDragFromEditing(
        source: LauncherItemLocation,
        point: CGPoint
    ) -> [LauncherPointerEffect] {
        guard state == .editing else { return [] }
        state = .dragging(source: source, pointer: point)
        return [.beginDrag(source: source, pointer: point)]
    }

    @discardableResult
    public mutating func pointerUp(at point: CGPoint) -> [LauncherPointerEffect] {
        switch state {
        case let .pressed(source, _, _):
            state = .idle
            return [.activate(slotID: source.slotID)]
        case let .dragging(source, _):
            state = .committing(source: source)
            return [.proposeDrop(source: source, pointer: point)]
        case .editing, .idle, .committing:
            return []
        }
    }

    @discardableResult
    public mutating func commitSucceeded() -> [LauncherPointerEffect] {
        guard case .committing = state else { return [] }
        state = .editing
        return []
    }

    @discardableResult
    public mutating func commitFailed() -> [LauncherPointerEffect] {
        guard case .committing = state else { return [] }
        state = .editing
        return [.restoreSource]
    }

    @discardableResult
    public mutating func cancelInnermost() -> [LauncherPointerEffect] {
        switch state {
        case .dragging, .committing:
            state = .editing
            return [.cancelDrag, .restoreSource]
        case .editing:
            state = .idle
            return [.exitEditing]
        case .pressed:
            state = .idle
            return []
        case .idle:
            return []
        }
    }

    public var consumesEscape: Bool {
        state != .idle
    }

    private func distance(from first: CGPoint, to second: CGPoint) -> CGFloat {
        hypot(second.x - first.x, second.y - first.y)
    }
}

public enum PageTurnDirection: Int, Equatable, Sendable {
    case previous = -1
    case next = 1
}

public struct EdgePageTurnGate: Sendable {
    private var hoveredEdge: PageTurnDirection?
    private var enteredAt: TimeInterval?
    private var lastTurnAt: TimeInterval?
    public let configuration: LauncherInteractionConfiguration

    public init(configuration: LauncherInteractionConfiguration = .default) {
        self.configuration = configuration
    }

    public mutating func reset() {
        hoveredEdge = nil
        enteredAt = nil
    }

    public mutating func update(
        pointerX: CGFloat,
        viewportWidth: CGFloat,
        time: TimeInterval,
        canMovePrevious: Bool,
        canMoveNext: Bool
    ) -> PageTurnDirection? {
        guard viewportWidth > 0 else {
            reset()
            return nil
        }

        let candidate: PageTurnDirection?
        if pointerX <= configuration.edgeInset, canMovePrevious {
            candidate = .previous
        } else if pointerX >= viewportWidth - configuration.edgeInset, canMoveNext {
            candidate = .next
        } else {
            candidate = nil
        }

        guard let candidate else {
            reset()
            return nil
        }
        if hoveredEdge != candidate {
            hoveredEdge = candidate
            enteredAt = time
            return nil
        }
        guard let enteredAt,
              time - enteredAt >= configuration.edgeDwellDuration,
              lastTurnAt.map({ time - $0 >= configuration.edgeTurnCooldown }) ?? true else {
            return nil
        }

        lastTurnAt = time
        self.enteredAt = time
        return candidate
    }
}

public enum PageSnapDecision: Equatable, Sendable {
    case stay(index: Int)
    case change(index: Int)
}

public struct PagingAlgorithm: Sendable {
    public let configuration: LauncherInteractionConfiguration

    public init(configuration: LauncherInteractionConfiguration = .default) {
        self.configuration = configuration
    }

    public func decision(
        currentIndex: Int,
        pageCount: Int,
        pageWidth: CGFloat,
        offset: CGFloat,
        velocity: CGFloat
    ) -> PageSnapDecision {
        guard pageCount > 0,
              pageWidth > 0,
              (0..<pageCount).contains(currentIndex) else {
            return .stay(index: max(0, currentIndex))
        }

        let passesDistance = abs(offset) >= pageWidth * configuration.pageDistanceThresholdFraction
        let passesVelocity = abs(velocity) >= configuration.pageVelocityThreshold
        guard passesDistance || passesVelocity else {
            return .stay(index: currentIndex)
        }

        let signedIntent = abs(velocity) >= configuration.pageVelocityThreshold
            ? velocity
            : offset
        let direction: PageTurnDirection = signedIntent < 0 ? .next : .previous
        let destination = currentIndex + direction.rawValue
        guard (0..<pageCount).contains(destination) else {
            return .stay(index: currentIndex)
        }
        return .change(index: destination)
    }
}

public struct WheelPagingGate: Sendable {
    private var accumulatedDelta: CGFloat = 0
    private var lastTurnAt: TimeInterval?
    public let configuration: LauncherInteractionConfiguration

    public init(configuration: LauncherInteractionConfiguration = .default) {
        self.configuration = configuration
    }

    public mutating func reset() {
        accumulatedDelta = 0
    }

    public mutating func update(
        delta: CGFloat,
        time: TimeInterval,
        currentIndex: Int,
        pageCount: Int
    ) -> Int? {
        guard delta.isFinite, pageCount > 0 else { return nil }
        if accumulatedDelta != 0, delta.sign != accumulatedDelta.sign {
            accumulatedDelta = delta
        } else {
            accumulatedDelta += delta
        }
        guard abs(accumulatedDelta) >= configuration.wheelActivationDistance,
              lastTurnAt.map({ time - $0 >= configuration.wheelCooldown }) ?? true else {
            return nil
        }

        let direction: PageTurnDirection = accumulatedDelta < 0 ? .next : .previous
        accumulatedDelta = 0
        let destination = currentIndex + direction.rawValue
        guard (0..<pageCount).contains(destination) else { return nil }
        lastTurnAt = time
        return destination
    }
}

public enum GridNavigationDirection: Equatable, Sendable {
    case left
    case right
    case up
    case down
}

public enum LauncherKeyboardCommand: Equatable, Sendable {
    case move(GridNavigationDirection)
    case activate
}

public struct LauncherKeyboardCommandResolver: Sendable {
    public init() {}

    public func command(
        keyCode: UInt16,
        charactersIgnoringModifiers: String?
    ) -> LauncherKeyboardCommand? {
        switch (keyCode, charactersIgnoringModifiers) {
        case (123, _), (_, "\u{F702}"):
            return .move(.left)
        case (124, _), (_, "\u{F703}"):
            return .move(.right)
        case (125, _), (_, "\u{F701}"):
            return .move(.down)
        case (126, _), (_, "\u{F700}"):
            return .move(.up)
        case (36, _), (76, _), (_, "\r"), (_, "\u{3}"):
            return .activate
        default:
            return nil
        }
    }
}

public struct GridSelection: Hashable, Sendable {
    public let pageIndex: Int
    public let slotIndex: Int

    public init(pageIndex: Int, slotIndex: Int) {
        self.pageIndex = pageIndex
        self.slotIndex = slotIndex
    }
}

public struct GridKeyboardNavigator: Sendable {
    public init() {}

    public func movedSelection(
        from selection: GridSelection?,
        direction: GridNavigationDirection,
        occupiedSlotsByPage: [[Int]],
        columns: Int
    ) -> GridSelection? {
        guard columns > 0, !occupiedSlotsByPage.isEmpty else { return nil }
        let sorted = occupiedSlotsByPage.map { Array(Set($0)).sorted() }
        guard let selection else {
            return firstSelection(in: sorted, forward: true)
        }
        guard sorted.indices.contains(selection.pageIndex) else {
            return firstSelection(in: sorted, forward: true)
        }

        let slots = sorted[selection.pageIndex]
        switch direction {
        case .left:
            if let slot = slots.last(where: { $0 < selection.slotIndex }) {
                return GridSelection(pageIndex: selection.pageIndex, slotIndex: slot)
            }
            return firstSelection(
                in: sorted,
                startingAfter: selection.pageIndex,
                forward: false
            )
        case .right:
            if let slot = slots.first(where: { $0 > selection.slotIndex }) {
                return GridSelection(pageIndex: selection.pageIndex, slotIndex: slot)
            }
            return firstSelection(
                in: sorted,
                startingAfter: selection.pageIndex,
                forward: true
            )
        case .up, .down:
            let sourceRow = selection.slotIndex / columns
            let sourceColumn = selection.slotIndex % columns
            let candidates = slots.filter {
                let row = $0 / columns
                return direction == .up ? row < sourceRow : row > sourceRow
            }
            let ordered = candidates.sorted { first, second in
                let firstRowDistance = abs(first / columns - sourceRow)
                let secondRowDistance = abs(second / columns - sourceRow)
                if firstRowDistance != secondRowDistance {
                    return firstRowDistance < secondRowDistance
                }
                return abs(first % columns - sourceColumn)
                    < abs(second % columns - sourceColumn)
            }
            if let slot = ordered.first {
                return GridSelection(pageIndex: selection.pageIndex, slotIndex: slot)
            }
            return firstSelection(
                in: sorted,
                startingAfter: selection.pageIndex,
                forward: direction == .down
            )
        }
    }

    private func firstSelection(
        in pages: [[Int]],
        forward: Bool
    ) -> GridSelection? {
        let indices: [Int] = forward
            ? Array(pages.indices)
            : Array(pages.indices.reversed())
        for pageIndex in indices where !pages[pageIndex].isEmpty {
            return GridSelection(
                pageIndex: pageIndex,
                slotIndex: forward ? pages[pageIndex][0] : pages[pageIndex].last!
            )
        }
        return nil
    }

    private func firstSelection(
        in pages: [[Int]],
        startingAfter pageIndex: Int,
        forward: Bool
    ) -> GridSelection? {
        let indices: [Int]
        if forward {
            indices = pageIndex + 1 < pages.count
                ? Array((pageIndex + 1)..<pages.count)
                : []
        } else {
            indices = pageIndex > 0
                ? Array((0..<pageIndex).reversed())
                : []
        }
        for index in indices where !pages[index].isEmpty {
            return GridSelection(
                pageIndex: index,
                slotIndex: forward ? pages[index][0] : pages[index].last!
            )
        }
        return GridSelection(pageIndex: pageIndex, slotIndex: pages[pageIndex].first ?? 0)
    }
}

public struct LauncherMotionPolicy: Equatable, Sendable {
    public let animationSpeed: Double
    public let reduceMotion: Bool

    public init(animationSpeed: Double, reduceMotion: Bool) {
        self.animationSpeed = max(0.1, animationSpeed)
        self.reduceMotion = reduceMotion
    }

    public var usesSpatialMotion: Bool { !reduceMotion }

    public func duration(for baseDuration: TimeInterval) -> TimeInterval {
        if reduceMotion {
            return min(0.08, baseDuration / animationSpeed)
        }
        return baseDuration / animationSpeed
    }
}
