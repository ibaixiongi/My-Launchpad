import Foundation

public struct InitialLayoutBuilder: Sendable {
    public init() {}

    public func arrange(
        apps: [AppRecord],
        rows: Int,
        columns: Int,
        createdAt: Date
    ) throws -> (apps: [AppRecord], pages: [PageRecord], slots: [PageSlot]) {
        guard (2...10).contains(rows) else {
            throw LaunchpadValidationError.invalidSettings(field: "rows")
        }
        guard (3...16).contains(columns) else {
            throw LaunchpadValidationError.invalidSettings(field: "columns")
        }

        let sortedApps = apps.sorted {
            if $0.kind != $1.kind {
                return $0.kind == .regular
            }
            let nameComparison = $0.localizedName.localizedStandardCompare($1.localizedName)
            if nameComparison != .orderedSame {
                return nameComparison == .orderedAscending
            }
            return $0.id.uuidString < $1.id.uuidString
        }
        let capacity = rows * columns
        let pageCount = max(1, Int(ceil(Double(sortedApps.count) / Double(capacity))))
        let pages = (0..<pageCount).map {
            PageRecord(order: $0, createdAt: createdAt)
        }
        var arrangedApps = sortedApps
        var slots: [PageSlot] = []
        for index in arrangedApps.indices {
            arrangedApps[index].organizationState = .placed
            let pageIndex = index / capacity
            slots.append(PageSlot(
                pageID: pages[pageIndex].id,
                slotIndex: index % capacity,
                contentKind: .app,
                appID: arrangedApps[index].id
            ))
        }
        return (arrangedApps, pages, slots)
    }
}
