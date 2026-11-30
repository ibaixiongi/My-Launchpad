import Foundation
import SharedCore

protocol ApplicationScanning {
    func scan() async -> ApplicationScanResult
}

struct FileSystemApplicationScanner: ApplicationScanning {
    let roots: [ApplicationScanRoot]

    init(roots: [ApplicationScanRoot] = Self.defaultRoots()) {
        self.roots = roots
    }

    func scan() async -> ApplicationScanResult {
        let roots = roots
        return await Task.detached(priority: .utility) {
            Self.scanSynchronously(roots: roots, fileManager: FileManager())
        }.value
    }

    static func defaultRoots(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [ApplicationScanRoot] {
        [
            ApplicationScanRoot(id: "applications", path: "/Applications"),
            ApplicationScanRoot(
                id: "userApplications",
                path: homeDirectory.appendingPathComponent("Applications", isDirectory: true).path
            ),
            ApplicationScanRoot(id: "systemApplications", path: "/System/Applications"),
        ]
    }

    static func scanSynchronously(
        roots: [ApplicationScanRoot],
        fileManager: FileManager
    ) -> ApplicationScanResult {
        var candidates: [ApplicationDiscoveryCandidate] = []
        var successfulRoots: [ApplicationScanRoot] = []
        var failures: [ApplicationScanFailure] = []
        var seenPaths = Set<String>()
        var filteredCandidateCount = 0
        var metadataFailureCount = 0

        for root in roots {
            let rootURL = URL(fileURLWithPath: root.path, isDirectory: true)
            var isDirectory: ObjCBool = false
            guard fileManager.fileExists(atPath: rootURL.path, isDirectory: &isDirectory) else {
                successfulRoots.append(root)
                continue
            }
            guard isDirectory.boolValue, fileManager.isReadableFile(atPath: rootURL.path) else {
                failures.append(ApplicationScanFailure(root: root, reason: "rootUnreadable"))
                continue
            }

            var enumerationFailed = false
            guard let enumerator = fileManager.enumerator(
                at: rootURL,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isPackageKey,
                    .fileResourceIdentifierKey,
                    .volumeIdentifierKey,
                    .contentModificationDateKey,
                ],
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in
                    enumerationFailed = true
                    return true
                }
            ) else {
                failures.append(ApplicationScanFailure(root: root, reason: "enumerationUnavailable"))
                continue
            }

            for case let candidateURL as URL in enumerator {
                guard candidateURL.pathExtension.caseInsensitiveCompare("app") == .orderedSame else {
                    continue
                }
                enumerator.skipDescendants()

                let canonicalURL = candidateURL.resolvingSymlinksInPath().standardizedFileURL
                guard seenPaths.insert(canonicalURL.path).inserted else {
                    continue
                }
                switch inspectCandidate(
                    at: canonicalURL,
                    root: root,
                    fileManager: fileManager
                ) {
                case let .included(candidate):
                    candidates.append(candidate)
                case .filtered:
                    filteredCandidateCount += 1
                case .invalidMetadata:
                    metadataFailureCount += 1
                }
            }

            if enumerationFailed {
                failures.append(ApplicationScanFailure(root: root, reason: "partialEnumerationFailure"))
            } else {
                successfulRoots.append(root)
            }
        }

        return ApplicationScanResult(
            candidates: candidates,
            successfulRoots: successfulRoots,
            failures: failures,
            filteredCandidateCount: filteredCandidateCount,
            metadataFailureCount: metadataFailureCount
        )
    }

    private enum CandidateInspection {
        case included(ApplicationDiscoveryCandidate)
        case filtered
        case invalidMetadata
    }

    private static func inspectCandidate(
        at url: URL,
        root: ApplicationScanRoot,
        fileManager: FileManager
    ) -> CandidateInspection {
        guard !isEmbeddedComponent(url) else {
            return .filtered
        }
        guard let bundle = Bundle(url: url),
              let info = bundle.infoDictionary,
              (info["CFBundlePackageType"] as? String) == "APPL",
              let executableURL = bundle.executableURL,
              fileManager.isExecutableFile(atPath: executableURL.path) else {
            return .invalidMetadata
        }
        guard !booleanValue(info["LSBackgroundOnly"]),
              !booleanValue(info["LSUIElement"]),
              info["NSExtension"] == nil else {
            return .filtered
        }

        let filename = url.deletingPathExtension().lastPathComponent
        let localizedName = nonEmptyString(bundle.object(forInfoDictionaryKey: "CFBundleDisplayName"))
            ?? nonEmptyString(bundle.object(forInfoDictionaryKey: "CFBundleName"))
            ?? filename
        let bundleIdentifier = nonEmptyString(bundle.bundleIdentifier)
        let resourceValues = try? url.resourceValues(forKeys: [
            .fileResourceIdentifierKey,
            .volumeIdentifierKey,
            .contentModificationDateKey,
        ])
        let isSystemUtility = url.pathComponents.contains("Utilities")
            || root.id == "systemUtilities"

        return .included(ApplicationDiscoveryCandidate(
            bundleIdentifier: bundleIdentifier,
            canonicalPath: url.path,
            volumeIdentity: stableIdentityDescription(resourceValues?.volumeIdentifier),
            fileIdentity: stableIdentityDescription(resourceValues?.fileResourceIdentifier),
            localizedName: localizedName,
            bundleFilename: filename,
            kind: isSystemUtility ? .systemUtility : .regular,
            iconRevision: iconRevision(
                bundle: bundle,
                info: info,
                bundleModificationDate: resourceValues?.contentModificationDate,
                executableURL: executableURL
            )
        ))
    }

    private static func isEmbeddedComponent(_ url: URL) -> Bool {
        let components = url.pathComponents
        guard let contentsIndex = components.firstIndex(of: "Contents") else { return false }
        return components[..<contentsIndex].contains(where: {
            $0.hasSuffix(".app")
        })
    }

    private static func booleanValue(_ value: Any?) -> Bool {
        if let value = value as? Bool { return value }
        if let value = value as? NSNumber { return value.boolValue }
        if let value = value as? String { return (value as NSString).boolValue }
        return false
    }

    private static func nonEmptyString(_ value: Any?) -> String? {
        guard let string = value as? String else { return nil }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func stableIdentityDescription(_ value: Any?) -> String? {
        switch value {
        case let data as Data:
            return "data:\(data.base64EncodedString())"
        case let number as NSNumber:
            return "number:\(number.stringValue)"
        case let string as String:
            return "string:\(string)"
        case let uuid as UUID:
            return "uuid:\(uuid.uuidString)"
        case .none:
            return nil
        case let value?:
            return "value:\(String(describing: value))"
        }
    }

    private static func iconRevision(
        bundle: Bundle,
        info: [String: Any],
        bundleModificationDate: Date?,
        executableURL: URL
    ) -> String {
        let version = nonEmptyString(info["CFBundleVersion"]) ?? "-"
        let shortVersion = nonEmptyString(info["CFBundleShortVersionString"]) ?? "-"
        let iconName = nonEmptyString(info["CFBundleIconFile"])
            ?? nonEmptyString(info["CFBundleIconName"])
            ?? "-"
        let infoURL = bundle.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Info.plist", isDirectory: false)
        let infoValues = try? infoURL.resourceValues(forKeys: [
            .contentModificationDateKey,
            .fileSizeKey,
        ])
        let executableValues = try? executableURL.resourceValues(forKeys: [
            .contentModificationDateKey,
            .fileSizeKey,
        ])
        let revisionValues = [
            version,
            shortVersion,
            iconName,
            String(format: "%.6f", bundleModificationDate?.timeIntervalSinceReferenceDate ?? 0),
            String(format: "%.6f", infoValues?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0),
            String(infoValues?.fileSize ?? 0),
            String(format: "%.6f", executableValues?.contentModificationDate?.timeIntervalSinceReferenceDate ?? 0),
            String(executableValues?.fileSize ?? 0),
        ]
        return revisionValues
            .joined(separator: "|")
    }
}
