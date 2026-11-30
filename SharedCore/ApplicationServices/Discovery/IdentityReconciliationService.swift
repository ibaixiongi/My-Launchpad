import Foundation

public struct IdentityReconciliationService: Sendable {
    public init() {}

    public func reconcile(
        existingRecords: [AppRecord],
        scan: ApplicationScanResult,
        observedAt: Date
    ) -> IdentityReconciliationResult {
        var records = existingRecords
        var matchedRecordIDs = Set<UUID>()
        var matches: [IdentityMatch] = []

        let uniqueCandidates = deduplicatedCandidates(scan.candidates)
            .sorted { $0.canonicalPath.localizedStandardCompare($1.canonicalPath) == .orderedAscending }

        for candidate in uniqueCandidates {
            let availableIndexes = records.indices.filter { !matchedRecordIDs.contains(records[$0].id) }
            let identityMatches = availableIndexes.filter {
                filesystemIdentityMatches(records[$0], candidate: candidate)
            }

            if identityMatches.count == 1, let index = identityMatches.first {
                update(&records[index], from: candidate, observedAt: observedAt)
                matchedRecordIDs.insert(records[index].id)
                matches.append(IdentityMatch(
                    appID: records[index].id,
                    canonicalPath: candidate.canonicalPath,
                    kind: .filesystemIdentity
                ))
                continue
            }

            let pathMatches = availableIndexes.filter {
                records[$0].canonicalPath == candidate.canonicalPath
                    && bundleIdentifiersAreCompatible(
                        records[$0].bundleIdentifier,
                        candidate.bundleIdentifier
                    )
            }
            if pathMatches.count == 1, let index = pathMatches.first {
                update(&records[index], from: candidate, observedAt: observedAt)
                matchedRecordIDs.insert(records[index].id)
                matches.append(IdentityMatch(
                    appID: records[index].id,
                    canonicalPath: candidate.canonicalPath,
                    kind: .canonicalPath
                ))
                continue
            }

            let missingBundleMatches = availableIndexes.filter {
                guard records[$0].availability == .missing,
                      let candidateBundleID = candidate.bundleIdentifier,
                      records[$0].bundleIdentifier == candidateBundleID else {
                    return false
                }
                return metadataIsCompatible(records[$0], candidate: candidate)
            }
            if missingBundleMatches.count == 1, let index = missingBundleMatches.first {
                update(&records[index], from: candidate, observedAt: observedAt)
                matchedRecordIDs.insert(records[index].id)
                matches.append(IdentityMatch(
                    appID: records[index].id,
                    canonicalPath: candidate.canonicalPath,
                    kind: .uniqueMissingBundle
                ))
                continue
            }

            let isAmbiguous = identityMatches.count > 1
                || pathMatches.count > 1
                || missingBundleMatches.count > 1
            let record = AppRecord(
                bundleIdentifier: candidate.bundleIdentifier,
                canonicalPath: candidate.canonicalPath,
                volumeIdentity: candidate.volumeIdentity,
                fileIdentity: candidate.fileIdentity,
                localizedName: candidate.localizedName,
                bundleFilename: candidate.bundleFilename,
                kind: candidate.kind,
                availability: .available,
                organizationState: .unorganized,
                firstDiscoveredAt: observedAt,
                lastResolvedAt: observedAt,
                iconRevision: candidate.iconRevision
            )
            records.append(record)
            matchedRecordIDs.insert(record.id)
            matches.append(IdentityMatch(
                appID: record.id,
                canonicalPath: candidate.canonicalPath,
                kind: isAmbiguous ? .ambiguousNewRecord : .newRecord
            ))
        }

        var newlyMissingIDs = Set<UUID>()
        guard scan.hasAuthoritativeCoverage else {
            return IdentityReconciliationResult(
                records: records,
                matches: matches,
                newlyMissingIDs: newlyMissingIDs
            )
        }

        for index in records.indices {
            guard !matchedRecordIDs.contains(records[index].id),
                  records[index].availability == .available,
                  let path = records[index].canonicalPath,
                  scan.successfulRoots.contains(where: { isPath(path, inside: $0.path) }) else {
                continue
            }
            records[index].availability = .missing
            records[index].missingSince = records[index].missingSince ?? observedAt
            newlyMissingIDs.insert(records[index].id)
        }

        return IdentityReconciliationResult(
            records: records,
            matches: matches,
            newlyMissingIDs: newlyMissingIDs
        )
    }

    private func update(
        _ record: inout AppRecord,
        from candidate: ApplicationDiscoveryCandidate,
        observedAt: Date
    ) {
        record.bundleIdentifier = candidate.bundleIdentifier
        record.canonicalPath = candidate.canonicalPath
        record.volumeIdentity = candidate.volumeIdentity
        record.fileIdentity = candidate.fileIdentity
        record.localizedName = candidate.localizedName
        record.bundleFilename = candidate.bundleFilename
        record.kind = candidate.kind
        record.availability = .available
        record.lastResolvedAt = observedAt
        record.missingSince = nil
        record.iconRevision = candidate.iconRevision
    }

    private func filesystemIdentityMatches(
        _ record: AppRecord,
        candidate: ApplicationDiscoveryCandidate
    ) -> Bool {
        guard let recordIdentity = record.fileIdentity,
              let candidateIdentity = candidate.fileIdentity,
              recordIdentity == candidateIdentity,
              bundleIdentifiersAreCompatible(
                record.bundleIdentifier,
                candidate.bundleIdentifier
              ) else {
            return false
        }
        if let recordVolume = record.volumeIdentity,
           let candidateVolume = candidate.volumeIdentity {
            return recordVolume == candidateVolume
        }
        return true
    }

    private func bundleIdentifiersAreCompatible(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let lhs, let rhs else { return true }
        return lhs == rhs
    }

    private func metadataIsCompatible(
        _ record: AppRecord,
        candidate: ApplicationDiscoveryCandidate
    ) -> Bool {
        normalized(record.bundleFilename) == normalized(candidate.bundleFilename)
            || normalized(record.localizedName) == normalized(candidate.localizedName)
    }

    private func normalized(_ value: String) -> String {
        value.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private func isPath(_ path: String, inside rootPath: String) -> Bool {
        let pathComponents = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        let rootComponents = URL(fileURLWithPath: rootPath).standardizedFileURL.pathComponents
        guard pathComponents.count >= rootComponents.count else { return false }
        return Array(pathComponents.prefix(rootComponents.count)) == rootComponents
    }

    private func deduplicatedCandidates(
        _ candidates: [ApplicationDiscoveryCandidate]
    ) -> [ApplicationDiscoveryCandidate] {
        var paths = Set<String>()
        return candidates.filter { paths.insert($0.canonicalPath).inserted }
    }
}
