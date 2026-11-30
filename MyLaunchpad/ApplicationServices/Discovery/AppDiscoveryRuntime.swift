import Foundation
import SharedCore

@MainActor
final class AppDiscoveryRuntime {
    private let coordinator: AppDiscoveryCoordinator
    private let monitor: ApplicationDirectoryMonitoring
    private let onStateChange: () -> Void
    private var refreshTask: Task<Void, Never>?

    init(
        coordinator: AppDiscoveryCoordinator,
        monitor: ApplicationDirectoryMonitoring,
        onStateChange: @escaping () -> Void = {}
    ) {
        self.coordinator = coordinator
        self.monitor = monitor
        self.onStateChange = onStateChange
    }

    static func makeDefault(
        store: SwiftDataLaunchpadStore,
        iconCache: ApplicationIconCache?,
        onStateChange: @escaping () -> Void = {}
    ) throws -> AppDiscoveryRuntime {
        let roots = FileSystemApplicationScanner.defaultRoots()
        let coordinator = AppDiscoveryCoordinator(
            scanner: FileSystemApplicationScanner(roots: roots),
            store: store,
            iconCache: iconCache
        )
        return AppDiscoveryRuntime(
            coordinator: coordinator,
            monitor: FSEventsApplicationDirectoryMonitor(roots: roots),
            onStateChange: onStateChange
        )
    }

    func scanForOnboarding() async throws {
        guard try await coordinator.refresh() != nil else { throw CancellationError() }
        onStateChange()
    }

    func start() {
        do {
            try monitor.start { [weak self] _ in
                Task { @MainActor in
                    self?.scheduleRefresh()
                }
            }
            scheduleRefresh()
        } catch {
            AppLog.errors.error("Application directory monitoring could not start")
            scheduleRefresh()
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        monitor.stop()
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self else { return }
            do {
                if let result = try await coordinator.refresh() {
                    onStateChange()
                    AppLog.discovery.info(
                        "Application reconciliation completed: matches=\(result.matches.count, privacy: .public), new=\(result.newRecordCount, privacy: .public), missing=\(result.newlyMissingIDs.count, privacy: .public), ambiguous=\(result.ambiguousMatchCount, privacy: .public)"
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                AppLog.errors.error("Application reconciliation failed; prior state was preserved")
            }
        }
    }
}
