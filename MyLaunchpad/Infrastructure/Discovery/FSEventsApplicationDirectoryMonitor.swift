import CoreServices
import Foundation
import SharedCore

protocol ApplicationDirectoryMonitoring: AnyObject {
    func start(handler: @escaping (DirectoryChangeBatch) -> Void) throws
    func stop()
}

enum ApplicationDirectoryMonitorError: Error {
    case streamCreationFailed
    case streamStartFailed
}

final class FSEventsApplicationDirectoryMonitor: ApplicationDirectoryMonitoring {
    private let roots: [ApplicationScanRoot]
    private let watchedPaths: [String]
    private let latency: TimeInterval
    private let debounceInterval: TimeInterval
    private let queue: DispatchQueue
    private var stream: FSEventStreamRef?
    private var pendingPaths = Set<String>()
    private var pendingFullRescan = false
    private var debounceWorkItem: DispatchWorkItem?
    private var handler: ((DirectoryChangeBatch) -> Void)?

    init(
        roots: [ApplicationScanRoot],
        latency: TimeInterval = 0.1,
        debounceInterval: TimeInterval = 0.5,
        queue: DispatchQueue = DispatchQueue(
            label: "org.mylaunchpad.MyLaunchpad.application-directory-monitor",
            qos: .utility
        )
    ) {
        self.roots = roots
        watchedPaths = Array(Set(roots.map {
            Self.nearestExistingAncestor(of: $0.path)
        })).sorted()
        self.latency = latency
        self.debounceInterval = debounceInterval
        self.queue = queue
    }

    deinit {
        stop()
    }

    func start(handler: @escaping (DirectoryChangeBatch) -> Void) throws {
        stop()
        self.handler = handler
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagWatchRoot
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagUseCFTypes
        )
        guard let stream = FSEventStreamCreate(
            nil,
            { _, info, eventCount, eventPaths, eventFlags, _ in
                guard let info else { return }
                let monitor = Unmanaged<FSEventsApplicationDirectoryMonitor>
                    .fromOpaque(info)
                    .takeUnretainedValue()
                monitor.receive(
                    eventCount: eventCount,
                    eventPaths: eventPaths,
                    eventFlags: eventFlags
                )
            },
            &context,
            watchedPaths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            latency,
            flags
        ) else {
            throw ApplicationDirectoryMonitorError.streamCreationFailed
        }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
            throw ApplicationDirectoryMonitorError.streamStartFailed
        }
    }

    func stop() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        pendingPaths.removeAll()
        pendingFullRescan = false
        handler = nil
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
        }
    }

    private func receive(
        eventCount: Int,
        eventPaths: UnsafeMutableRawPointer,
        eventFlags: UnsafePointer<FSEventStreamEventFlags>
    ) {
        let paths = unsafeBitCast(eventPaths, to: NSArray.self) as? [String] ?? []
        for index in 0..<eventCount {
            let flags = eventFlags[index]
            if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs) != 0
                || flags & FSEventStreamEventFlags(kFSEventStreamEventFlagUserDropped) != 0
                || flags & FSEventStreamEventFlags(kFSEventStreamEventFlagKernelDropped) != 0
                || flags & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged) != 0 {
                pendingFullRescan = true
            }
            if paths.indices.contains(index), isRelevant(paths[index]) {
                pendingPaths.insert(paths[index])
            }
        }

        debounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.flush()
        }
        debounceWorkItem = workItem
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: workItem)
    }

    private func flush() {
        guard !pendingPaths.isEmpty || pendingFullRescan else { return }
        let batch = DirectoryChangeBatch(
            changedPaths: pendingPaths,
            requiresFullRescan: pendingFullRescan
        )
        pendingPaths.removeAll()
        pendingFullRescan = false
        handler?(batch)
    }

    private func isRelevant(_ eventPath: String) -> Bool {
        let eventComponents = URL(fileURLWithPath: eventPath).standardizedFileURL.pathComponents
        return roots.contains { root in
            let rootComponents = URL(fileURLWithPath: root.path).standardizedFileURL.pathComponents
            return eventComponents.starts(with: rootComponents)
                || rootComponents.starts(with: eventComponents)
        }
    }

    private static func nearestExistingAncestor(of path: String) -> String {
        var url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
        var isDirectory: ObjCBool = false
        while !FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            || !isDirectory.boolValue {
            let parent = url.deletingLastPathComponent()
            guard parent.path != url.path else { return "/" }
            url = parent
        }
        return url.path
    }
}
