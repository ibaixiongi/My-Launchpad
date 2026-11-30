#if DEBUG
import Foundation

enum PhaseTwoDiagnostics {
    private static let scanApplicationsFlag = "--phase2-scan-applications"

    static func runIfRequested(arguments: [String]) -> Int32? {
        guard arguments.contains(scanApplicationsFlag) else { return nil }
        let roots = FileSystemApplicationScanner.defaultRoots()
        let result = FileSystemApplicationScanner.scanSynchronously(
            roots: roots,
            fileManager: FileManager()
        )
        let summary = "roots=\(roots.count) successful=\(result.successfulRoots.count) "
            + "candidates=\(result.candidates.count) filtered=\(result.filteredCandidateCount) "
            + "metadataFailures=\(result.metadataFailureCount) rootFailures=\(result.failures.count)\n"
        FileHandle.standardOutput.write(Data(summary.utf8))
        return result.successfulRoots.count == roots.count && result.failures.isEmpty ? 0 : 1
    }
}
#endif
