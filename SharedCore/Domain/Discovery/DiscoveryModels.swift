import Foundation

public struct ApplicationScanRoot: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let path: String

    public init(id: String, path: String) {
        self.id = id
        self.path = URL(fileURLWithPath: path, isDirectory: true)
            .standardizedFileURL.path
    }
}

public struct ApplicationDiscoveryCandidate: Codable, Equatable, Sendable {
    public let bundleIdentifier: String?
    public let canonicalPath: String
    public let volumeIdentity: String?
    public let fileIdentity: String?
    public let localizedName: String
    public let bundleFilename: String
    public let kind: AppKind
    public let iconRevision: String?

    public init(
        bundleIdentifier: String?,
        canonicalPath: String,
        volumeIdentity: String? = nil,
        fileIdentity: String? = nil,
        localizedName: String,
        bundleFilename: String,
        kind: AppKind = .regular,
        iconRevision: String? = nil
    ) {
        let trimmedBundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bundleIdentifier = trimmedBundleID?.isEmpty == true ? nil : trimmedBundleID
        self.canonicalPath = URL(fileURLWithPath: canonicalPath, isDirectory: true)
            .standardizedFileURL.path
        self.volumeIdentity = volumeIdentity
        self.fileIdentity = fileIdentity
        self.localizedName = localizedName
        self.bundleFilename = bundleFilename
        self.kind = kind
        self.iconRevision = iconRevision
    }
}

public struct ApplicationScanFailure: Codable, Equatable, Sendable {
    public let root: ApplicationScanRoot
    public let reason: String

    public init(root: ApplicationScanRoot, reason: String) {
        self.root = root
        self.reason = reason
    }
}

public struct ApplicationScanResult: Codable, Equatable, Sendable {
    public let candidates: [ApplicationDiscoveryCandidate]
    public let successfulRoots: [ApplicationScanRoot]
    public let failures: [ApplicationScanFailure]
    public let filteredCandidateCount: Int
    public let metadataFailureCount: Int

    public init(
        candidates: [ApplicationDiscoveryCandidate],
        successfulRoots: [ApplicationScanRoot],
        failures: [ApplicationScanFailure] = [],
        filteredCandidateCount: Int = 0,
        metadataFailureCount: Int = 0
    ) {
        self.candidates = candidates
        self.successfulRoots = successfulRoots
        self.failures = failures
        self.filteredCandidateCount = filteredCandidateCount
        self.metadataFailureCount = metadataFailureCount
    }

    public var hasAuthoritativeCoverage: Bool {
        !successfulRoots.isEmpty
    }
}

public enum IdentityMatchKind: String, Codable, Equatable, Sendable {
    case filesystemIdentity
    case canonicalPath
    case uniqueMissingBundle
    case newRecord
    case ambiguousNewRecord
}

public struct IdentityMatch: Codable, Equatable, Sendable {
    public let appID: UUID
    public let canonicalPath: String
    public let kind: IdentityMatchKind

    public init(appID: UUID, canonicalPath: String, kind: IdentityMatchKind) {
        self.appID = appID
        self.canonicalPath = canonicalPath
        self.kind = kind
    }
}

public struct IdentityReconciliationResult: Codable, Equatable, Sendable {
    public let records: [AppRecord]
    public let matches: [IdentityMatch]
    public let newlyMissingIDs: Set<UUID>

    public init(
        records: [AppRecord],
        matches: [IdentityMatch],
        newlyMissingIDs: Set<UUID>
    ) {
        self.records = records
        self.matches = matches
        self.newlyMissingIDs = newlyMissingIDs
    }

    public var newRecordCount: Int {
        matches.filter { $0.kind == .newRecord || $0.kind == .ambiguousNewRecord }.count
    }

    public var ambiguousMatchCount: Int {
        matches.filter { $0.kind == .ambiguousNewRecord }.count
    }
}

public struct DirectoryChangeBatch: Equatable, Sendable {
    public let changedPaths: Set<String>
    public let requiresFullRescan: Bool

    public init(changedPaths: Set<String>, requiresFullRescan: Bool) {
        self.changedPaths = changedPaths
        self.requiresFullRescan = requiresFullRescan
    }
}
