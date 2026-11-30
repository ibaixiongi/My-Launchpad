import Foundation
import SharedCore

@MainActor
protocol LaunchpadLayoutStateStoring: AnyObject {
    func fetchState() throws -> LaunchpadState
    func replaceState(_ state: LaunchpadState) throws
    func saveSnapshotCatalog(_ records: [SnapshotRecord], latest: UUID) throws
}

extension LaunchpadLayoutStateStoring {
    func saveSnapshotCatalog(_ records: [SnapshotRecord], latest: UUID) throws {
        var copy = try fetchState()
        copy.snapshots = records
        copy.schemaMetadata.lastSuccessfulSnapshotID = latest
        try replaceState(copy)
    }
}

extension SwiftDataLaunchpadStore: LaunchpadLayoutStateStoring {}

@MainActor
final class LaunchpadLayoutCoordinator {
    private let store: LaunchpadLayoutStateStoring
    private let archive: ConfigurationArchive?
    private(set) var pendingCheckpoint: Task<Void, Never>?
    private var checkpointRevision = 0
    private(set) var snapshotWarning: String?
    private let layoutService: GridLayoutService
    private let now: () -> Date
    private var observers: [UUID: (LaunchpadState) -> Void] = [:]

    private(set) var state: LaunchpadState

    init(
        store: LaunchpadLayoutStateStoring,
        archive: ConfigurationArchive? = nil,
        layoutService: GridLayoutService = GridLayoutService(),
        now: @escaping () -> Date = Date.init
    ) throws {
        self.store = store
        self.archive = archive
        self.layoutService = layoutService
        self.now = now
        state = try store.fetchState()
    }

    @discardableResult
    func observe(_ handler: @escaping (LaunchpadState) -> Void) -> UUID {
        let id = UUID()
        observers[id] = handler
        return id
    }

    func removeObserver(_ id: UUID) {
        observers.removeValue(forKey: id)
    }

    func reload() throws {
        let reloaded = try store.fetchState()
        state = reloaded
        notifyObservers()
    }

    @discardableResult
    func createPage(name: String? = nil, at index: Int? = nil) throws -> PageRecord {
        let mutation = try layoutService.createPage(
            in: state,
            name: name,
            at: index,
            createdAt: now()
        )
        try commit(mutation.state)
        return mutation.page
    }

    func reorderPage(pageID: UUID, to destinationIndex: Int) throws {
        try commit(layoutService.reorderPage(
            in: state,
            pageID: pageID,
            to: destinationIndex
        ))
    }

    func renamePage(pageID: UUID, name: String?, showsName: Bool? = nil) throws {
        try commit(layoutService.renamePage(
            in: state,
            pageID: pageID,
            name: name,
            showsName: showsName
        ))
    }

    func deleteEmptyPage(pageID: UUID) throws {
        try commit(layoutService.deleteEmptyPage(in: state, pageID: pageID))
    }

    func moveSlot(slotID: UUID, toPageID pageID: UUID, slotIndex: Int) throws {
        try commit(layoutService.moveSlot(
            in: state,
            slotID: slotID,
            toPageID: pageID,
            slotIndex: slotIndex
        ))
    }

    func updateGrid(rows: Int, columns: Int) throws {
        try commit(layoutService.updateGrid(
            in: state,
            rows: rows,
            columns: columns,
            createdAt: now()
        ))
    }

    func updateMotion(animationSpeed: Double, reduceMotion: Bool) throws {
        try commit(layoutService.updateMotion(
            in: state,
            animationSpeed: animationSpeed,
            reduceMotion: reduceMotion
        ))
    }

    func organize(_ command: OrganizationCommand) throws {
        try commit(state.organizing(command, at: now()))
    }

    func applySettings(_ settings: LaunchpadSettings) throws {
        try settings.validate()
        var candidate = try layoutService.updateGrid(in: state, rows: settings.rows, columns: settings.columns, createdAt: now())
        candidate.settings = settings
        try commit(candidate)
    }

    func export(to url: URL) async throws {
        guard let archive else { throw ConfigurationError.write }
        let current = state
        try await Task.detached { try archive.export(current, to: url) }.value
    }

    func importConfiguration(from url: URL, scanner: ApplicationScanning = FileSystemApplicationScanner()) async throws {
        guard let archive else { throw ConfigurationError.write }
        var candidate = try await Task.detached { try archive.read(url).state }.value
        let scan = await scanner.scan()
        let installed = Dictionary(grouping: scan.candidates, by: \.canonicalPath)
        for i in candidate.apps.indices {
            let app = candidate.apps[i]
            guard let path = app.canonicalPath, let local = installed[path]?.first,
                  local.bundleIdentifier == app.bundleIdentifier else {
                candidate.apps[i].availability = .missing
                candidate.apps[i].missingSince = app.missingSince ?? now()
                continue
            }
            candidate.apps[i].availability = .available
            candidate.apps[i].missingSince = nil
            candidate.apps[i].volumeIdentity = local.volumeIdentity
            candidate.apps[i].fileIdentity = local.fileIdentity
        }
        try replaceWithBackup(candidate, reason: .beforeImport)
    }

    func reset(allDefaults: Bool) throws {
        var candidate = state
        candidate.settings.rows = 5
        candidate.settings.columns = 7
        candidate.folders = []
        candidate.folderSlots = []
        candidate.folderTagLinks = []
        if allDefaults {
            candidate.settings = LaunchpadSettings(id: state.settings.id)
            candidate.aliases = []
            candidate.tags.removeAll { $0.kind == .user }
            candidate.appTagLinks = []
            for i in candidate.apps.indices {
                candidate.apps[i].customDisplayName = nil
                candidate.apps[i].organizationState = .placed
            }
        }
        let arranged = try InitialLayoutBuilder().arrange(apps: candidate.apps.filter { $0.organizationState == .placed },
                                                          rows: 5, columns: 7, createdAt: now())
        candidate.pages = arranged.pages
        candidate.pageSlots = arranged.slots
        try replaceWithBackup(candidate, reason: .beforeReset)
    }

    private func replaceWithBackup(_ proposed: LaunchpadState, reason: SnapshotReason) throws {
        guard let archive else { throw ConfigurationError.write }
        var candidate = proposed
        candidate.snapshots = state.snapshots
        candidate.schemaMetadata.lastSuccessfulSnapshotID = state.schemaMetadata.lastSuccessfulSnapshotID
        try candidate.validate()
        _ = try archive.backup(state, reason: reason, at: now())
        try commit(candidate)
    }

    func checkpoint() {
        guard let archive else { return }
        let previous = pendingCheckpoint
        let snapshot = state
        let date = now()
        checkpointRevision += 1
        let revision = checkpointRevision
        pendingCheckpoint = Task {
            await previous?.value
            do {
                let (record, records) = try await Task.detached(priority: .utility) {
                    let record = try archive.backup(snapshot, reason: .automatic, at: date)
                    return (record, try archive.rotate())
                }.value
                if revision == checkpointRevision {
                    var updated = state
                    updated.snapshots = records
                    updated.schemaMetadata.lastSuccessfulSnapshotID = record.id
                    try store.saveSnapshotCatalog(records, latest: record.id)
                    state = updated
                    snapshotWarning = nil
                }
            } catch {
                snapshotWarning = "配置已保存，但自动快照写入失败。请检查磁盘空间和目录权限。"
            }
            if revision == checkpointRevision {
                pendingCheckpoint = nil
                notifyObservers()
            }
        }
    }

    private func commit(_ proposedState: LaunchpadState) throws {
        try proposedState.validate()
        try store.replaceState(proposedState)
        state = proposedState
        checkpoint()
        notifyObservers()
    }

    private func notifyObservers() {
        for observer in observers.values {
            observer(state)
        }
    }
}
