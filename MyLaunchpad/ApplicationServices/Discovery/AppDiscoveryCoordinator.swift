import AppKit
import SharedCore

@MainActor
protocol DiscoveryStateStoring: AnyObject {
    func fetchState() throws -> LaunchpadState
    func replaceApps(_ apps: [AppRecord]) throws
    func replaceState(_ state: LaunchpadState) throws
}

extension SwiftDataLaunchpadStore: DiscoveryStateStoring {}

protocol ApplicationIconCaching {
    @MainActor
    func loadIcon(for app: AppRecord, apply: @escaping (NSImage) -> Void) -> Task<Void, Never>?
    func data(
        for appID: UUID,
        applicationURL: URL,
        revision: String
    ) async throws -> Data
}

extension ApplicationIconCache: ApplicationIconCaching {}

enum AppDiscoveryCoordinatorError: Error {
    case allRootsUnavailable
}

@MainActor
final class AppDiscoveryCoordinator {
    private let scanner: ApplicationScanning
    private let store: DiscoveryStateStoring
    private let iconCache: ApplicationIconCaching?
    private let reconciliationService: IdentityReconciliationService
    private let layoutService: GridLayoutService
    private let now: () -> Date
    private var generation = 0

    init(
        scanner: ApplicationScanning,
        store: DiscoveryStateStoring,
        iconCache: ApplicationIconCaching? = nil,
        reconciliationService: IdentityReconciliationService = IdentityReconciliationService(),
        layoutService: GridLayoutService = GridLayoutService(),
        now: @escaping () -> Date = Date.init
    ) {
        self.scanner = scanner
        self.store = store
        self.iconCache = iconCache
        self.reconciliationService = reconciliationService
        self.layoutService = layoutService
        self.now = now
    }

    @discardableResult
    func refresh() async throws -> IdentityReconciliationResult? {
        generation += 1
        let scanGeneration = generation
        let scan = await scanner.scan()
        guard !Task.isCancelled, scanGeneration == generation else {
            return nil
        }
        guard scan.hasAuthoritativeCoverage else {
            throw AppDiscoveryCoordinatorError.allRootsUnavailable
        }

        let state = try store.fetchState()
        let result = reconciliationService.reconcile(
            existingRecords: state.apps,
            scan: scan,
            observedAt: now()
        )
        guard !Task.isCancelled, scanGeneration == generation else {
            return nil
        }
        if state.pages.isEmpty {
            var initialState = state
            initialState.apps = result.records
            initialState = try layoutService.prepareInitialLayoutIfNeeded(
                in: initialState,
                createdAt: now()
            )
            try store.replaceState(initialState)
        } else {
            try store.replaceApps(result.records)
        }
        cacheResolvedIcons(from: result)
        return result
    }

    private func cacheResolvedIcons(from result: IdentityReconciliationResult) {
        guard let iconCache else { return }
        let recordsByID = Dictionary(uniqueKeysWithValues: result.records.map { ($0.id, $0) })
        for match in result.matches {
            guard let record = recordsByID[match.appID],
                  record.availability == .available,
                  let path = record.canonicalPath,
                  let revision = record.iconRevision else {
                continue
            }
            Task {
                _ = try? await iconCache.data(
                    for: record.id,
                    applicationURL: URL(fileURLWithPath: path, isDirectory: true),
                    revision: revision
                )
            }
        }
    }
}
