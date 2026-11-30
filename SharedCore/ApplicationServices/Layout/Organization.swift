import Foundation

public enum OrganizationItem: Hashable {
    case app(UUID), folder(UUID)
}

public enum OrganizationCommand {
    case group(UUID, over: UUID)
    case intoFolder(UUID, UUID, index: Int?)
    case place(UUID, UUID, Int)
    case unorganize(UUID), hide(UUID), restore(UUID)
    case renameFolder(UUID, String), deleteEmptyFolder(UUID)
    case saveTag(UUID?, String, CodableColor), deleteTag(UUID)
    case toggleTag(OrganizationItem, UUID)
    case displayName(UUID, String), aliases(UUID, [String])
    case arrange([UUID])
}

public enum OrganizationError: LocalizedError {
    case stale, invalidName, occupied, protectedTag
    public var errorDescription: String? {
        switch self {
        case .stale: return "项目已更改，请重新选择。"
        case .invalidName: return "请输入非空且不重复的名称。"
        case .occupied: return "请选择空槽或应用文件夹。"
        case .protectedTag: return "系统标签只能通过隐藏或恢复操作设置。"
        }
    }
}

public extension LaunchpadState {
    var unorganizedApps: [AppRecord] {
        apps.filter { $0.organizationState == .unorganized && $0.availability == .available }
            .sorted {
                let order = ($0.customDisplayName ?? $0.localizedName)
                    .localizedStandardCompare($1.customDisplayName ?? $1.localizedName)
                return order == .orderedSame ? $0.id.uuidString < $1.id.uuidString : order == .orderedAscending
            }
    }

    func items(for tagID: UUID) -> [OrganizationItem] {
        guard let tag = tags.first(where: { $0.id == tagID }) else { return [] }
        if tag.kind == .hiddenSystem {
            return apps.filter { $0.organizationState == .hidden }.map { .app($0.id) }
        }
        let linked = Set(appTagLinks.filter { $0.tagID == tagID }.map(\.appID))
        return apps.filter { linked.contains($0.id) && $0.organizationState != .hidden && $0.availability == .available }
            .map { .app($0.id) } + folderTagLinks.filter { $0.tagID == tagID }.map { .folder($0.folderID) }
    }

    func organizing(_ command: OrganizationCommand, at date: Date) throws -> Self {
        var result = self
        try result.applyOrganization(command, at: date)
        try result.validate()
        return result
    }

    private mutating func detach(_ id: UUID, as destination: AppOrganizationState) throws {
        guard let i = apps.firstIndex(where: { $0.id == id }),
              apps[i].organizationState != .hidden else { throw OrganizationError.stale }
        pageSlots.removeAll { $0.appID == id }
        folderSlots.removeAll { $0.appID == id }
        apps[i].organizationState = destination
    }

    private mutating func applyOrganization(_ command: OrganizationCommand, at date: Date) throws {
        switch command {
        case let .group(source, target):
            guard source != target, let location = pageSlots.first(where: { $0.appID == target }),
                  apps.contains(where: { $0.id == target && $0.availability == .available }) else { throw OrganizationError.stale }
            try detach(source, as: .placed)
            try detach(target, as: .placed)
            let folder = FolderRecord(name: "新建文件夹", createdAt: date)
            folders.append(folder)
            pageSlots.append(PageSlot(id: location.id, pageID: location.pageID, slotIndex: location.slotIndex,
                                      contentKind: .folder, folderID: folder.id))
            folderSlots.append(FolderSlot(folderID: folder.id, slotIndex: 0, appID: target))
            folderSlots.append(FolderSlot(folderID: folder.id, slotIndex: 1, appID: source))
        case let .intoFolder(app, folder, index):
            guard folders.contains(where: { $0.id == folder }) else { throw OrganizationError.stale }
            let old = folderSlots.first { $0.appID == app }
            let destination = index ?? ((folderSlots.filter { $0.folderID == folder }.map(\.slotIndex).max() ?? -1) + 1)
            try detach(app, as: .placed)
            if let i = folderSlots.firstIndex(where: { $0.folderID == folder && $0.slotIndex == destination }) {
                guard let old, old.folderID == folder else { throw OrganizationError.occupied }
                folderSlots[i].slotIndex = old.slotIndex
            }
            folderSlots.append(FolderSlot(id: old?.id ?? UUID(), folderID: folder, slotIndex: destination, appID: app))
        case let .place(app, page, index):
            try detach(app, as: .placed)
            guard !pageSlots.contains(where: { $0.pageID == page && $0.slotIndex == index }) else { throw OrganizationError.occupied }
            pageSlots.append(PageSlot(pageID: page, slotIndex: index, contentKind: .app, appID: app))
        case let .hide(app):
            guard let tag = tags.first(where: { $0.kind == .hiddenSystem }) else { throw OrganizationError.stale }
            try detach(app, as: .hidden)
            appTagLinks.append(AppTagLink(appID: app, tagID: tag.id))
        case let .restore(app):
            guard let i = apps.firstIndex(where: { $0.id == app && $0.organizationState == .hidden }),
                  let tag = tags.first(where: { $0.kind == .hiddenSystem }) else { throw OrganizationError.stale }
            appTagLinks.removeAll { $0.appID == app && $0.tagID == tag.id }
            apps[i].organizationState = .unorganized
        case let .unorganize(app):
            try detach(app, as: .unorganized)
        case let .renameFolder(id, name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw OrganizationError.invalidName }
            guard let i = folders.firstIndex(where: { $0.id == id }) else { throw OrganizationError.stale }
            folders[i].name = trimmed
        case let .deleteEmptyFolder(id):
            guard !folderSlots.contains(where: { $0.folderID == id }) else { throw OrganizationError.occupied }
            folders.removeAll { $0.id == id }
            pageSlots.removeAll { $0.folderID == id }
            folderTagLinks.removeAll { $0.folderID == id }
        case let .saveTag(id, name, color):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let normalized = trimmed.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            guard !trimmed.isEmpty, !tags.contains(where: { $0.id != id && $0.normalizedName.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) == normalized }) else { throw OrganizationError.invalidName }
            if let id {
                guard let i = tags.firstIndex(where: { $0.id == id && $0.kind == .user }) else { throw OrganizationError.protectedTag }
                tags[i].name = trimmed
                tags[i].normalizedName = normalized
                tags[i].color = color
            } else {
                tags.append(TagRecord(name: trimmed, normalizedName: normalized, color: color, kind: .user, order: (tags.map(\.order).max() ?? -1) + 1))
            }
        case let .deleteTag(id):
            guard tags.contains(where: { $0.id == id && $0.kind == .user }) else { throw OrganizationError.protectedTag }
            tags.removeAll { $0.id == id }
            appTagLinks.removeAll { $0.tagID == id }
            folderTagLinks.removeAll { $0.tagID == id }
        case let .toggleTag(item, tag):
            guard tags.contains(where: { $0.id == tag && $0.kind == .user }) else { throw OrganizationError.protectedTag }
            switch item {
            case let .app(id):
                if let i = appTagLinks.firstIndex(where: { $0.appID == id && $0.tagID == tag }) { appTagLinks.remove(at: i) }
                else { appTagLinks.append(AppTagLink(appID: id, tagID: tag)) }
            case let .folder(id):
                if let i = folderTagLinks.firstIndex(where: { $0.folderID == id && $0.tagID == tag }) { folderTagLinks.remove(at: i) }
                else { folderTagLinks.append(FolderTagLink(folderID: id, tagID: tag)) }
            }
        case let .displayName(id, name):
            guard let i = apps.firstIndex(where: { $0.id == id }) else { throw OrganizationError.stale }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            apps[i].customDisplayName = trimmed.isEmpty ? nil : trimmed
        case let .aliases(id, names):
            guard apps.contains(where: { $0.id == id }) else { throw OrganizationError.stale }
            aliases.removeAll { $0.appID == id }
            for name in names {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
                if !value.isEmpty && !aliases.contains(where: { $0.appID == id && $0.normalizedValue == key }) {
                    aliases.append(SearchAlias(appID: id, value: value, normalizedValue: key, order: aliases.filter { $0.appID == id }.count))
                }
            }
        case let .arrange(ids):
            guard ids == unorganizedApps.map(\.id) else { throw OrganizationError.stale }
            let capacity = settings.rows * settings.columns
            let selected = Set(ids)
            for i in apps.indices where selected.contains(apps[i].id) { apps[i].organizationState = .placed }
            for (offset, app) in ids.enumerated() {
                if offset.isMultiple(of: capacity) {
                    pages.append(PageRecord(order: (pages.map(\.order).max() ?? -1) + 1, createdAt: date))
                }
                pageSlots.append(PageSlot(pageID: pages[pages.count - 1].id, slotIndex: offset % capacity, contentKind: .app, appID: app))
            }
        }
    }
}

public struct FolderHoverIntent {
    private var target: UUID?
    private var anchor = CGPoint.zero
    private var started: TimeInterval = 0

    public init() {}

    public mutating func update(target: UUID?, point: CGPoint, time: TimeInterval) {
        if self.target != target || hypot(point.x - anchor.x, point.y - anchor.y) > 6 {
            self.target = target
            anchor = point
            started = time
        }
    }

    public func isReady(for id: UUID, point: CGPoint, time: TimeInterval) -> Bool {
        target == id && time - started >= 0.5 && hypot(point.x - anchor.x, point.y - anchor.y) <= 6
    }
}
