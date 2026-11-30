import Foundation
import XCTest
import SharedCore

final class ApplicationScannerTests: XCTestCase {
    func testScansAllConfiguredRootsAndPreservesDuplicateBundleIDs() throws {
        let temporaryDirectory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let roots = try makeThreeRoots(in: temporaryDirectory)
        try PhaseTwoTestFixtures.makeApplicationBundle(
            at: URL(fileURLWithPath: roots[0].path),
            name: "First",
            bundleID: "com.example.Duplicate",
            displayName: "First Localized"
        )
        try PhaseTwoTestFixtures.makeApplicationBundle(
            at: URL(fileURLWithPath: roots[1].path),
            name: "Second",
            bundleID: "com.example.Duplicate"
        )
        try PhaseTwoTestFixtures.makeApplicationBundle(
            at: URL(fileURLWithPath: roots[2].path),
            name: "Third",
            bundleID: nil
        )

        let result = FileSystemApplicationScanner.scanSynchronously(
            roots: roots,
            fileManager: FileManager()
        )

        XCTAssertEqual(result.successfulRoots.count, 3)
        XCTAssertTrue(result.failures.isEmpty)
        XCTAssertEqual(result.candidates.count, 3)
        XCTAssertEqual(
            result.candidates.filter { $0.bundleIdentifier == "com.example.Duplicate" }.count,
            2
        )
        XCTAssertTrue(result.candidates.contains(where: {
            $0.localizedName == "First Localized" && $0.bundleFilename == "First"
        }))
        XCTAssertTrue(result.candidates.contains(where: { $0.bundleIdentifier == nil }))
    }

    func testFiltersAgentsHelpersCorruptBundlesAndNonExecutableComponents() throws {
        let temporaryDirectory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let rootURL = temporaryDirectory.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let root = ApplicationScanRoot(id: "apps", path: rootURL.path)

        try PhaseTwoTestFixtures.makeApplicationBundle(at: rootURL, name: "Normal")
        try PhaseTwoTestFixtures.makeApplicationBundle(
            at: rootURL,
            name: "UIAgent",
            bundleID: "com.example.Agent",
            lsUIElement: true
        )
        try PhaseTwoTestFixtures.makeApplicationBundle(
            at: rootURL,
            name: "Background",
            bundleID: "com.example.Background",
            backgroundOnly: true
        )
        try PhaseTwoTestFixtures.makeApplicationBundle(
            at: rootURL,
            name: "NoExecutable",
            bundleID: "com.example.NoExecutable",
            includeExecutable: false
        )
        try FileManager.default.createDirectory(
            at: rootURL.appendingPathComponent("Corrupt.app"),
            withIntermediateDirectories: true
        )

        let result = FileSystemApplicationScanner.scanSynchronously(
            roots: [root],
            fileManager: FileManager()
        )

        XCTAssertEqual(result.candidates.map(\.bundleFilename), ["Normal"])
        XCTAssertEqual(result.successfulRoots, [root])
        XCTAssertEqual(result.filteredCandidateCount, 2)
        XCTAssertEqual(result.metadataFailureCount, 2)
    }

    func testUtilitiesFolderProducesSystemUtilityKind() throws {
        let temporaryDirectory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let rootURL = temporaryDirectory.appendingPathComponent("Applications", isDirectory: true)
        let utilitiesURL = rootURL.appendingPathComponent("Utilities", isDirectory: true)
        try FileManager.default.createDirectory(at: utilitiesURL, withIntermediateDirectories: true)
        let root = ApplicationScanRoot(id: "apps", path: rootURL.path)
        try PhaseTwoTestFixtures.makeApplicationBundle(at: utilitiesURL, name: "Utility")

        let result = FileSystemApplicationScanner.scanSynchronously(
            roots: [root],
            fileManager: FileManager()
        )

        XCTAssertEqual(result.candidates.first?.kind, .systemUtility)
    }

    func testMoveWithinVolumeKeepsPublicFileIdentity() throws {
        let temporaryDirectory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let rootURL = temporaryDirectory.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let root = ApplicationScanRoot(id: "apps", path: rootURL.path)
        let originalURL = try PhaseTwoTestFixtures.makeApplicationBundle(at: rootURL, name: "Movable")
        let first = FileSystemApplicationScanner.scanSynchronously(
            roots: [root],
            fileManager: FileManager()
        )
        let movedURL = rootURL.appendingPathComponent("Moved.app", isDirectory: true)
        try FileManager.default.moveItem(at: originalURL, to: movedURL)

        let second = FileSystemApplicationScanner.scanSynchronously(
            roots: [root],
            fileManager: FileManager()
        )

        XCTAssertNotNil(first.candidates.first?.fileIdentity)
        XCTAssertEqual(first.candidates.first?.fileIdentity, second.candidates.first?.fileIdentity)
        XCTAssertNotEqual(first.candidates.first?.canonicalPath, second.candidates.first?.canonicalPath)
    }

    func testSamePathUpdateChangesIconRevision() throws {
        let temporaryDirectory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let rootURL = temporaryDirectory.appendingPathComponent("Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let root = ApplicationScanRoot(id: "apps", path: rootURL.path)
        let applicationURL = try PhaseTwoTestFixtures.makeApplicationBundle(
            at: rootURL,
            name: "Updatable"
        )
        let first = FileSystemApplicationScanner.scanSynchronously(
            roots: [root],
            fileManager: FileManager()
        )
        let executableURL = applicationURL
            .appendingPathComponent("Contents/MacOS/Updatable")
        let handle = try FileHandle(forWritingTo: executableURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("# update\n".utf8))
        try handle.close()

        let second = FileSystemApplicationScanner.scanSynchronously(
            roots: [root],
            fileManager: FileManager()
        )

        XCTAssertEqual(first.candidates.first?.canonicalPath, second.candidates.first?.canonicalPath)
        XCTAssertNotEqual(first.candidates.first?.iconRevision, second.candidates.first?.iconRevision)
    }

    func testUnreadableOrInvalidRootIsReportedWithoutInvalidatingOtherRoot() throws {
        let temporaryDirectory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: temporaryDirectory) }
        let goodRootURL = temporaryDirectory.appendingPathComponent("Good", isDirectory: true)
        try FileManager.default.createDirectory(at: goodRootURL, withIntermediateDirectories: true)
        try PhaseTwoTestFixtures.makeApplicationBundle(at: goodRootURL, name: "Normal")
        let invalidRootURL = temporaryDirectory.appendingPathComponent("NotADirectory")
        try Data("not a directory".utf8).write(to: invalidRootURL)
        let goodRoot = ApplicationScanRoot(id: "good", path: goodRootURL.path)
        let badRoot = ApplicationScanRoot(id: "bad", path: invalidRootURL.path)

        let result = FileSystemApplicationScanner.scanSynchronously(
            roots: [goodRoot, badRoot],
            fileManager: FileManager()
        )

        XCTAssertEqual(result.candidates.count, 1)
        XCTAssertEqual(result.successfulRoots, [goodRoot])
        XCTAssertEqual(result.failures.map(\.root), [badRoot])
    }

    private func makeThreeRoots(in directory: URL) throws -> [ApplicationScanRoot] {
        let definitions = [
            ("applications", "Applications"),
            ("userApplications", "UserApplications"),
            ("systemApplications", "SystemApplications"),
        ]
        return try definitions.map { id, name in
            let url = directory.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return ApplicationScanRoot(id: id, path: url.path)
        }
    }
}
