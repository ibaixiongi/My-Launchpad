import Foundation
import CoreGraphics

public enum GridLayoutError: Error, Equatable, Sendable {
    case pageNotFound(UUID)
    case slotNotFound(UUID)
    case invalidPageIndex(Int)
    case invalidSlotIndex(Int)
    case pageIsNotEmpty(UUID)
    case cannotDeleteOnlyPage
    case invalidViewport
    case viewportTooSmall(requiredScale: Double, minimumScale: Double)
}

public struct GridPresentationMetrics: Sendable {
    public let rows: Int
    public let columns: Int
    public let scale: Double
    public let itemSize: CGSize
    public let horizontalSpacing: CGFloat
    public let verticalSpacing: CGFloat
    public let contentSize: CGSize
    public let origin: CGPoint

    public var capacity: Int { rows * columns }

    public func frame(
        forSlotIndex slotIndex: Int,
        in viewportSize: CGSize,
        flipped: Bool = false
    ) -> CGRect? {
        guard (0..<capacity).contains(slotIndex) else { return nil }
        let row = slotIndex / columns
        let column = slotIndex % columns
        let x = origin.x + CGFloat(column) * (itemSize.width + horizontalSpacing)
        let distanceFromTop = origin.y
            + CGFloat(row) * (itemSize.height + verticalSpacing)
        let y = flipped
            ? distanceFromTop
            : viewportSize.height - distanceFromTop - itemSize.height
        return CGRect(x: x, y: y, width: itemSize.width, height: itemSize.height)
    }
}

public struct GridPresentationCalculator: Sendable {
    public static let defaultMinimumScale = 0.25

    public let minimumScale: Double

    public init(minimumScale: Double = Self.defaultMinimumScale) {
        self.minimumScale = minimumScale
    }

    public func metrics(
        settings: LaunchpadSettings,
        viewportSize: CGSize
    ) throws -> GridPresentationMetrics {
        try settings.validate()
        guard viewportSize.width.isFinite,
              viewportSize.height.isFinite,
              viewportSize.width > 0,
              viewportSize.height > 0 else {
            throw GridLayoutError.invalidViewport
        }

        let labelHeight = settings.showsLabels ? settings.labelFontSize + 8 : 0
        let unscaledItemWidth = settings.iconSize
        let unscaledItemHeight = settings.iconSize + labelHeight
        let unscaledContentWidth = Double(settings.columns) * unscaledItemWidth
            + Double(max(0, settings.columns - 1)) * settings.horizontalSpacing
        let unscaledContentHeight = Double(settings.rows) * unscaledItemHeight
            + Double(max(0, settings.rows - 1)) * settings.verticalSpacing
        let scale = min(
            1,
            Double(viewportSize.width) / unscaledContentWidth,
            Double(viewportSize.height) / unscaledContentHeight
        )
        guard scale >= minimumScale else {
            throw GridLayoutError.viewportTooSmall(
                requiredScale: scale,
                minimumScale: minimumScale
            )
        }

        let itemSize = CGSize(
            width: CGFloat(unscaledItemWidth * scale),
            height: CGFloat(unscaledItemHeight * scale)
        )
        let horizontalSpacing = CGFloat(settings.horizontalSpacing * scale)
        let verticalSpacing = CGFloat(settings.verticalSpacing * scale)
        let contentSize = CGSize(
            width: CGFloat(settings.columns) * itemSize.width
                + CGFloat(max(0, settings.columns - 1)) * horizontalSpacing,
            height: CGFloat(settings.rows) * itemSize.height
                + CGFloat(max(0, settings.rows - 1)) * verticalSpacing
        )
        let origin = CGPoint(
            x: max(0, (viewportSize.width - contentSize.width) / 2),
            y: max(0, (viewportSize.height - contentSize.height) / 2)
        )

        return GridPresentationMetrics(
            rows: settings.rows,
            columns: settings.columns,
            scale: scale,
            itemSize: itemSize,
            horizontalSpacing: horizontalSpacing,
            verticalSpacing: verticalSpacing,
            contentSize: contentSize,
            origin: origin
        )
    }
}

public struct GridLayoutService: Sendable {
    public init() {}

    public func prepareInitialLayoutIfNeeded(
        in state: LaunchpadState,
        createdAt: Date
    ) throws -> LaunchpadState {
        try state.validate()
        guard state.pages.isEmpty else { return state }

        let unorganizedApps = state.apps.filter { $0.organizationState == .unorganized }
        let arranged = try InitialLayoutBuilder().arrange(
            apps: unorganizedApps,
            rows: state.settings.rows,
            columns: state.settings.columns,
            createdAt: createdAt
        )
        let arrangedByID = Dictionary(uniqueKeysWithValues: arranged.apps.map { ($0.id, $0) })
        var result = state
        result.apps = state.apps.map { arrangedByID[$0.id] ?? $0 }
        result.pages = arranged.pages
        result.pageSlots = arranged.slots
        try result.validate()
        return result
    }

    public func createPage(
        in state: LaunchpadState,
        name: String? = nil,
        at index: Int? = nil,
        createdAt: Date
    ) throws -> (state: LaunchpadState, page: PageRecord) {
        try state.validate()
        let insertionIndex = index ?? state.pages.count
        guard (0...state.pages.count).contains(insertionIndex) else {
            throw GridLayoutError.invalidPageIndex(insertionIndex)
        }

        let page = PageRecord(
            order: insertionIndex,
            name: normalizedPageName(name),
            createdAt: createdAt
        )
        var result = state
        var pages = orderedPages(in: state)
        pages.insert(page, at: insertionIndex)
        result.pages = normalizedOrders(pages)
        try result.validate()
        return (result, result.pages[insertionIndex])
    }

    public func reorderPage(
        in state: LaunchpadState,
        pageID: UUID,
        to destinationIndex: Int
    ) throws -> LaunchpadState {
        try state.validate()
        var pages = orderedPages(in: state)
        guard let sourceIndex = pages.firstIndex(where: { $0.id == pageID }) else {
            throw GridLayoutError.pageNotFound(pageID)
        }
        guard pages.indices.contains(destinationIndex) else {
            throw GridLayoutError.invalidPageIndex(destinationIndex)
        }
        let page = pages.remove(at: sourceIndex)
        pages.insert(page, at: destinationIndex)

        var result = state
        result.pages = normalizedOrders(pages)
        try result.validate()
        return result
    }

    public func renamePage(
        in state: LaunchpadState,
        pageID: UUID,
        name: String?,
        showsName: Bool? = nil
    ) throws -> LaunchpadState {
        try state.validate()
        var result = state
        guard let index = result.pages.firstIndex(where: { $0.id == pageID }) else {
            throw GridLayoutError.pageNotFound(pageID)
        }
        result.pages[index].name = normalizedPageName(name)
        if let showsName {
            result.pages[index].showsName = showsName
        }
        try result.validate()
        return result
    }

    public func deleteEmptyPage(
        in state: LaunchpadState,
        pageID: UUID
    ) throws -> LaunchpadState {
        try state.validate()
        guard state.pages.contains(where: { $0.id == pageID }) else {
            throw GridLayoutError.pageNotFound(pageID)
        }
        guard !state.pageSlots.contains(where: { $0.pageID == pageID }) else {
            throw GridLayoutError.pageIsNotEmpty(pageID)
        }
        guard state.pages.count > 1 else {
            throw GridLayoutError.cannotDeleteOnlyPage
        }

        var result = state
        result.pages = normalizedOrders(
            orderedPages(in: state).filter { $0.id != pageID }
        )
        try result.validate()
        return result
    }

    public func moveSlot(
        in state: LaunchpadState,
        slotID: UUID,
        toPageID destinationPageID: UUID,
        slotIndex destinationSlotIndex: Int
    ) throws -> LaunchpadState {
        try state.validate()
        guard state.pages.contains(where: { $0.id == destinationPageID }) else {
            throw GridLayoutError.pageNotFound(destinationPageID)
        }
        let capacity = state.settings.rows * state.settings.columns
        guard (0..<capacity).contains(destinationSlotIndex) else {
            throw GridLayoutError.invalidSlotIndex(destinationSlotIndex)
        }
        guard let sourceIndex = state.pageSlots.firstIndex(where: { $0.id == slotID }) else {
            throw GridLayoutError.slotNotFound(slotID)
        }

        let source = state.pageSlots[sourceIndex]
        if source.pageID == destinationPageID, source.slotIndex == destinationSlotIndex {
            return state
        }

        var result = state
        if let destinationIndex = result.pageSlots.firstIndex(where: {
            $0.pageID == destinationPageID && $0.slotIndex == destinationSlotIndex
        }) {
            let destination = result.pageSlots[destinationIndex]
            result.pageSlots[sourceIndex] = positioned(
                source,
                pageID: destinationPageID,
                slotIndex: destinationSlotIndex
            )
            result.pageSlots[destinationIndex] = positioned(
                destination,
                pageID: source.pageID,
                slotIndex: source.slotIndex
            )
        } else {
            result.pageSlots[sourceIndex] = positioned(
                source,
                pageID: destinationPageID,
                slotIndex: destinationSlotIndex
            )
        }
        try result.validate()
        return result
    }

    public func updateGrid(
        in state: LaunchpadState,
        rows: Int,
        columns: Int,
        createdAt: Date
    ) throws -> LaunchpadState {
        try state.validate()
        var proposedSettings = state.settings
        proposedSettings.rows = rows
        proposedSettings.columns = columns
        try proposedSettings.validate()

        let oldCapacity = state.settings.rows * state.settings.columns
        let newCapacity = rows * columns
        var result = state
        result.settings = proposedSettings

        guard newCapacity < oldCapacity else {
            try result.validate()
            return result
        }

        let slotsByPage = Dictionary(grouping: state.pageSlots, by: \PageSlot.pageID)
        var reflowedPages: [PageRecord] = []
        var reflowedSlots: [PageSlot] = []

        for page in orderedPages(in: state) {
            let pageSlots = slotsByPage[page.id, default: []]
            let maximumChunk = pageSlots.map { $0.slotIndex / newCapacity }.max() ?? 0
            var chunkPages: [PageRecord] = [page]
            if maximumChunk > 0 {
                chunkPages.append(contentsOf: (1...maximumChunk).map { _ in
                    PageRecord(order: 0, createdAt: createdAt)
                })
            }
            reflowedPages.append(contentsOf: chunkPages)

            for slot in pageSlots {
                let chunk = slot.slotIndex / newCapacity
                reflowedSlots.append(positioned(
                    slot,
                    pageID: chunkPages[chunk].id,
                    slotIndex: slot.slotIndex % newCapacity
                ))
            }
        }

        result.pages = normalizedOrders(reflowedPages)
        result.pageSlots = reflowedSlots
        try result.validate()
        return result
    }

    public func updateMotion(
        in state: LaunchpadState,
        animationSpeed: Double,
        reduceMotion: Bool
    ) throws -> LaunchpadState {
        try state.validate()
        var result = state
        result.settings.animationSpeed = animationSpeed
        result.settings.reduceMotion = reduceMotion
        try result.validate()
        return result
    }
}

private extension GridLayoutService {
    func orderedPages(in state: LaunchpadState) -> [PageRecord] {
        state.pages.sorted {
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    func normalizedOrders(_ pages: [PageRecord]) -> [PageRecord] {
        pages.enumerated().map { index, page in
            var normalized = page
            normalized.order = index
            return normalized
        }
    }

    func normalizedPageName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    func positioned(_ slot: PageSlot, pageID: UUID, slotIndex: Int) -> PageSlot {
        PageSlot(
            id: slot.id,
            pageID: pageID,
            slotIndex: slotIndex,
            contentKind: slot.contentKind,
            appID: slot.appID,
            folderID: slot.folderID
        )
    }
}
