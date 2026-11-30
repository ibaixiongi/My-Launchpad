import Foundation
import SharedCore
import Darwin
import CryptoKit

enum ConfigurationError: LocalizedError {
    case invalid, futureVersion, noRecovery, write, protectedDestination
    var errorDescription: String? {
        switch self {
        case .invalid: "配置文件不完整、版本无效或未通过完整性验证。"
        case .futureVersion: "此配置需要更新版本的 My Launchpad。"
        case .noRecovery: "无法读取现有配置，也没有可用快照。原文件已保留。请从备份恢复配置目录后重新打开。"
        case .write: "无法安全写入配置，请检查磁盘空间和目录权限。"
        case .protectedDestination: "请选择配置目录以外的导出位置。"
        }
    }
}

struct ConfigurationArchive {
    let directory: URL
    var snapshots: URL { directory.appendingPathComponent("Snapshots", isDirectory: true) }
    private let files = FileManager.default

    func encode(_ original: LaunchpadState, at date: Date) throws -> Data {
        var state = original
        state.snapshots = []
        state.schemaMetadata.lastSuccessfulSnapshotID = nil
        try state.validate()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(LaunchpadSnapshot(productVersion: state.schemaMetadata.productVersion,
                                                    exportedAt: date, state: state, stateSHA256: digest(state)))
    }

    private func digest(_ state: LaunchpadState) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return SHA256.hash(data: try encoder.encode(state)).map { String(format: "%02x", $0) }.joined()
    }

    func read(_ url: URL) throws -> LaunchpadSnapshot {
        let data = try Data(contentsOf: url)
        struct Header: Decodable { let formatVersion: Int }
        let decoder = JSONDecoder()
        let version = try decoder.decode(Header.self, from: data).formatVersion
        guard version <= LaunchpadDataContract.portableFormatVersion else { throw ConfigurationError.futureVersion }
        let document = try decoder.decode(LaunchpadSnapshot.self, from: data)
        let state = document.state
        guard state.schemaMetadata.portableFormatVersion == version,
              state.tags.contains(where: { $0.kind == .hiddenSystem }),
              document.productVersion == state.schemaMetadata.productVersion else { throw ConfigurationError.invalid }
        try document.validate()
        if let checksum = document.stateSHA256, try checksum != digest(state) { throw ConfigurationError.invalid }
        return document
    }

    func atomicWrite(_ data: Data, to url: URL) throws {
        let sibling = url.deletingLastPathComponent().appendingPathComponent(".stage-" + UUID().uuidString)
        defer { try? files.removeItem(at: sibling) }
        try data.write(to: sibling, options: .withoutOverwriting)
        let handle = try FileHandle(forWritingTo: sibling)
        try handle.synchronize()
        try handle.close()
        guard rename(sibling.path, url.path) == 0 else { throw ConfigurationError.write }
    }

    func export(_ state: LaunchpadState, to url: URL) throws {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard !path.hasPrefix(directory.standardizedFileURL.resolvingSymlinksInPath().path + "/") else {
            throw ConfigurationError.protectedDestination
        }
        try atomicWrite(encode(state, at: Date()), to: url)
    }

    func backup(_ state: LaunchpadState, reason: SnapshotReason, at date: Date = Date()) throws -> SnapshotRecord {
        try files.createDirectory(at: snapshots, withIntermediateDirectories: true)
        let id = UUID()
        let name = reason.rawValue + "-" + id.uuidString + ".json"
        let url = snapshots.appendingPathComponent(name)
        try atomicWrite(encode(state, at: date), to: url)
        _ = try read(url)
        return SnapshotRecord(id: id, createdAt: date, formatVersion: LaunchpadDataContract.portableFormatVersion,
                              productVersion: state.schemaMetadata.productVersion, relativePath: name, reason: reason, isValid: true)
    }

    func validRecords() throws -> [SnapshotRecord] {
        guard files.fileExists(atPath: snapshots.path) else { return [] }
        return try files.contentsOfDirectory(at: snapshots, includingPropertiesForKeys: nil).compactMap { url in
            let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-", maxSplits: 1)
            guard url.pathExtension == "json", parts.count == 2, let reason = SnapshotReason(rawValue: String(parts[0])),
                  let id = UUID(uuidString: String(parts[1])), let document = try? read(url) else { return nil }
            return SnapshotRecord(id: id, createdAt: document.exportedAt, formatVersion: document.formatVersion,
                                  productVersion: document.productVersion, relativePath: url.lastPathComponent,
                                  reason: reason, isValid: true)
        }.sorted { ($0.createdAt, $0.relativePath) > ($1.createdAt, $1.relativePath) }
    }

    @discardableResult
    func rotate() throws -> [SnapshotRecord] {
        let records = try validRecords()
        let expired = records.filter { $0.reason == .automatic }.dropFirst(5)
        for record in expired {
            try files.removeItem(at: snapshots.appendingPathComponent(record.relativePath))
        }
        let expiredIDs = Set(expired.map(\.id))
        return records.filter { !expiredIDs.contains($0.id) }
    }

    @MainActor
    func open(original: URL) throws -> (SwiftDataLaunchpadStore, Bool) {
        let pointer = directory.appendingPathComponent("active-store")
        var live = original
        let opened: SwiftDataLaunchpadStore
        var existing = false
        do {
            if files.fileExists(atPath: pointer.path) {
                let raw = try String(contentsOf: pointer, encoding: .utf8)
                guard let id = UUID(uuidString: raw) else { throw ConfigurationError.invalid }
                live = directory.appendingPathComponent(id.uuidString + ".store")
                guard files.fileExists(atPath: live.path) else { throw ConfigurationError.invalid }
            }
            if !files.fileExists(atPath: live.path),
               files.fileExists(atPath: snapshots.path) || ["-wal", "-shm"].contains(where: { files.fileExists(atPath: live.path + $0) }) {
                throw ConfigurationError.invalid
            }
            existing = files.fileExists(atPath: live.path)
            if existing {
                let handle = try FileHandle(forReadingFrom: live)
                defer { try? handle.close() }
                guard try handle.read(upToCount: 16) == Data("SQLite format 3\0".utf8) else {
                    throw ConfigurationError.invalid
                }
            }
            let store = try SwiftDataLaunchpadStore(storeURL: live)
            _ = try store.fetchState()
            opened = store
        } catch LaunchpadValidationError.unsupportedSchemaVersion(_) {
            throw ConfigurationError.futureVersion
        } catch {
            let catalog = try rotate()
            guard let record = catalog.first else { throw ConfigurationError.noRecovery }
            do {
                var state = try read(snapshots.appendingPathComponent(record.relativePath)).state
                state.snapshots = catalog
                state.schemaMetadata.lastSuccessfulSnapshotID = record.id
                let id = UUID()
                let destination = directory.appendingPathComponent(id.uuidString + ".store")
                let restored = try SwiftDataLaunchpadStore(storeURL: destination)
                try restored.replaceState(state)
                _ = try restored.fetchState()
                try atomicWrite(Data(id.uuidString.utf8), to: pointer)
                return (restored, true)
            }
        }
        let catalog = try rotate()
        // Adopt the file-backed snapshot catalog once for existing phase 2–7 stores.
        var current = try opened.fetchState()
        if existing, catalog.isEmpty, current.snapshots.isEmpty, current.schemaMetadata.lastSuccessfulSnapshotID == nil {
            let record = try backup(current, reason: .beforeMigration)
            current.snapshots = try validRecords()
            current.schemaMetadata.lastSuccessfulSnapshotID = record.id
            try opened.saveSnapshotCatalog(current.snapshots, latest: record.id)
        } else if let latest = catalog.first,
                  Set(current.snapshots.map(\.id)) != Set(catalog.map(\.id)) {
            try opened.saveSnapshotCatalog(catalog, latest: latest.id)
        }
        return (opened, false)
    }
}
