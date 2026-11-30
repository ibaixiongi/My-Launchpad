import Foundation
import SharedCore

enum PhaseTwoTestFixtures {
    static let now = Date(timeIntervalSinceReferenceDate: 1_000_000)

    static func app(
        id: UUID = UUID(),
        bundleID: String? = "com.example.App",
        path: String? = "/Applications/App.app",
        fileIdentity: String? = "file-1",
        name: String = "App",
        kind: AppKind = .regular,
        availability: AppAvailability = .available,
        organization: AppOrganizationState = .unorganized
    ) -> AppRecord {
        AppRecord(
            id: id,
            bundleIdentifier: bundleID,
            canonicalPath: path,
            volumeIdentity: "volume-1",
            fileIdentity: fileIdentity,
            localizedName: name,
            bundleFilename: name,
            kind: kind,
            availability: availability,
            organizationState: organization,
            firstDiscoveredAt: now,
            lastResolvedAt: availability == .available ? now : nil,
            missingSince: availability == .missing ? now : nil,
            iconRevision: "1"
        )
    }

    static func candidate(
        bundleID: String? = "com.example.App",
        path: String = "/Applications/App.app",
        fileIdentity: String? = "file-1",
        name: String = "App",
        kind: AppKind = .regular,
        revision: String = "2"
    ) -> ApplicationDiscoveryCandidate {
        ApplicationDiscoveryCandidate(
            bundleIdentifier: bundleID,
            canonicalPath: path,
            volumeIdentity: "volume-1",
            fileIdentity: fileIdentity,
            localizedName: name,
            bundleFilename: name,
            kind: kind,
            iconRevision: revision
        )
    }

    static func root(_ path: String = "/Applications") -> ApplicationScanRoot {
        ApplicationScanRoot(id: UUID().uuidString, path: path)
    }

    static func metadata() -> SchemaMetadata {
        SchemaMetadata(
            storeSchemaVersion: LaunchpadDataContract.storeSchemaVersion,
            portableFormatVersion: LaunchpadDataContract.portableFormatVersion,
            productVersion: "test",
            createdAt: now
        )
    }

    static func hiddenTag(id: UUID = UUID()) -> TagRecord {
        TagRecord(
            id: id,
            name: "已隐藏",
            normalizedName: "已隐藏",
            color: .accent,
            kind: .hiddenSystem,
            order: 0
        )
    }

    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("MyLaunchpadPhase2-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    static func makeApplicationBundle(
        at root: URL,
        name: String,
        bundleID: String? = "com.example.App",
        displayName: String? = nil,
        lsUIElement: Bool = false,
        backgroundOnly: Bool = false,
        includeExecutable: Bool = true,
        version: String = "1"
    ) throws -> URL {
        let applicationURL = root.appendingPathComponent("\(name).app", isDirectory: true)
        let contentsURL = applicationURL.appendingPathComponent("Contents", isDirectory: true)
        let macOSURL = contentsURL.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSURL, withIntermediateDirectories: true)

        var info: [String: Any] = [
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": name,
            "CFBundleName": name,
            "CFBundleVersion": version,
            "LSUIElement": lsUIElement,
            "LSBackgroundOnly": backgroundOnly,
        ]
        if let bundleID {
            info["CFBundleIdentifier"] = bundleID
        }
        if let displayName {
            info["CFBundleDisplayName"] = displayName
        }
        let plistData = try PropertyListSerialization.data(
            fromPropertyList: info,
            format: .xml,
            options: 0
        )
        try plistData.write(to: contentsURL.appendingPathComponent("Info.plist"), options: .atomic)

        if includeExecutable {
            let executableURL = macOSURL.appendingPathComponent(name)
            try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executableURL, options: .atomic)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755],
                ofItemAtPath: executableURL.path
            )
        }
        return applicationURL
    }
}
