import Foundation

public enum AppKind: String, Codable, CaseIterable, Sendable {
    case regular
    case systemUtility
}

public enum AppAvailability: String, Codable, CaseIterable, Sendable {
    case available
    case missing
}

public enum AppOrganizationState: String, Codable, CaseIterable, Sendable {
    case placed
    case unorganized
    case hidden
}

public struct AppRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var bundleIdentifier: String?
    public var canonicalPath: String?
    public var volumeIdentity: String?
    public var fileIdentity: String?
    public var localizedName: String
    public var bundleFilename: String
    public var customDisplayName: String?
    public var kind: AppKind
    public var availability: AppAvailability
    public var organizationState: AppOrganizationState
    public let firstDiscoveredAt: Date
    public var lastResolvedAt: Date?
    public var missingSince: Date?
    public var iconRevision: String?

    public init(
        id: UUID = UUID(),
        bundleIdentifier: String?,
        canonicalPath: String?,
        volumeIdentity: String? = nil,
        fileIdentity: String? = nil,
        localizedName: String,
        bundleFilename: String,
        customDisplayName: String? = nil,
        kind: AppKind = .regular,
        availability: AppAvailability = .available,
        organizationState: AppOrganizationState = .unorganized,
        firstDiscoveredAt: Date,
        lastResolvedAt: Date? = nil,
        missingSince: Date? = nil,
        iconRevision: String? = nil
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.canonicalPath = canonicalPath
        self.volumeIdentity = volumeIdentity
        self.fileIdentity = fileIdentity
        self.localizedName = localizedName
        self.bundleFilename = bundleFilename
        self.customDisplayName = customDisplayName
        self.kind = kind
        self.availability = availability
        self.organizationState = organizationState
        self.firstDiscoveredAt = firstDiscoveredAt
        self.lastResolvedAt = lastResolvedAt
        self.missingSince = missingSince
        self.iconRevision = iconRevision
    }
}

public struct SearchAlias: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let appID: UUID
    public var value: String
    public var normalizedValue: String
    public var order: Int

    public init(
        id: UUID = UUID(),
        appID: UUID,
        value: String,
        normalizedValue: String,
        order: Int
    ) {
        self.id = id
        self.appID = appID
        self.value = value
        self.normalizedValue = normalizedValue
        self.order = order
    }
}

public struct PageRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var order: Int
    public var name: String?
    public var showsName: Bool
    public let createdAt: Date

    public init(
        id: UUID = UUID(),
        order: Int,
        name: String? = nil,
        showsName: Bool = false,
        createdAt: Date
    ) {
        self.id = id
        self.order = order
        self.name = name
        self.showsName = showsName
        self.createdAt = createdAt
    }
}

public enum PageSlotContentKind: String, Codable, CaseIterable, Sendable {
    case app
    case folder
}

public struct PageSlot: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let pageID: UUID
    public var slotIndex: Int
    public var contentKind: PageSlotContentKind
    public var appID: UUID?
    public var folderID: UUID?

    public init(
        id: UUID = UUID(),
        pageID: UUID,
        slotIndex: Int,
        contentKind: PageSlotContentKind,
        appID: UUID? = nil,
        folderID: UUID? = nil
    ) {
        self.id = id
        self.pageID = pageID
        self.slotIndex = slotIndex
        self.contentKind = contentKind
        self.appID = appID
        self.folderID = folderID
    }
}

public struct FolderRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public let createdAt: Date
    public var pageCountHint: Int?

    public init(
        id: UUID = UUID(),
        name: String,
        createdAt: Date,
        pageCountHint: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.pageCountHint = pageCountHint
    }
}

public struct FolderSlot: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let folderID: UUID
    public var slotIndex: Int
    public let appID: UUID

    public init(
        id: UUID = UUID(),
        folderID: UUID,
        slotIndex: Int,
        appID: UUID
    ) {
        self.id = id
        self.folderID = folderID
        self.slotIndex = slotIndex
        self.appID = appID
    }
}

public struct CodableColor: Codable, Equatable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public static let white = CodableColor(red: 1, green: 1, blue: 1)
    public static let accent = CodableColor(red: 0.2, green: 0.48, blue: 0.95)
    public static let clear = CodableColor(red: 0, green: 0, blue: 0, alpha: 0)
}

public enum TagKind: String, Codable, CaseIterable, Sendable {
    case user
    case hiddenSystem
}

public struct TagRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var normalizedName: String
    public var color: CodableColor
    public var kind: TagKind
    public var order: Int

    public init(
        id: UUID = UUID(),
        name: String,
        normalizedName: String,
        color: CodableColor,
        kind: TagKind,
        order: Int
    ) {
        self.id = id
        self.name = name
        self.normalizedName = normalizedName
        self.color = color
        self.kind = kind
        self.order = order
    }
}

public struct AppTagLink: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let appID: UUID
    public let tagID: UUID
    public var order: Int?

    public init(id: UUID = UUID(), appID: UUID, tagID: UUID, order: Int? = nil) {
        self.id = id
        self.appID = appID
        self.tagID = tagID
        self.order = order
    }
}

public struct FolderTagLink: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let folderID: UUID
    public let tagID: UUID
    public var order: Int?

    public init(id: UUID = UUID(), folderID: UUID, tagID: UUID, order: Int? = nil) {
        self.id = id
        self.folderID = folderID
        self.tagID = tagID
        self.order = order
    }
}

public enum AppearanceMode: String, Codable, CaseIterable, Sendable {
    case system
    case light
    case dark
}

public struct LaunchpadSettings: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var rows: Int
    public var columns: Int
    public var iconSize: Double
    public var horizontalSpacing: Double
    public var verticalSpacing: Double
    public var labelFontSize: Double
    public var labelColor: CodableColor
    public var showsLabels: Bool
    public var showsPageNames: Bool
    public var appearanceMode: AppearanceMode
    public var blurIntensity: Double
    public var backgroundBrightness: Double
    public var backgroundTint: CodableColor
    public var animationSpeed: Double
    public var reduceMotion: Bool
    public var showsSettingsGear: Bool
    public var globalShortcut: ShortcutConfiguration
    public var launchHelperAtLogin: Bool
    public var onboardingVersion: Int

    public init(
        id: UUID = UUID(),
        rows: Int = 5,
        columns: Int = 7,
        iconSize: Double = 96,
        horizontalSpacing: Double = 40,
        verticalSpacing: Double = 32,
        labelFontSize: Double = 13,
        labelColor: CodableColor = .white,
        showsLabels: Bool = true,
        showsPageNames: Bool = false,
        appearanceMode: AppearanceMode = .system,
        blurIntensity: Double = 0.65,
        backgroundBrightness: Double = 0.75,
        backgroundTint: CodableColor = .clear,
        animationSpeed: Double = 1,
        reduceMotion: Bool = false,
        showsSettingsGear: Bool = true,
        globalShortcut: ShortcutConfiguration = .defaultShortcut,
        launchHelperAtLogin: Bool = false,
        onboardingVersion: Int = 0
    ) {
        self.id = id
        self.rows = rows
        self.columns = columns
        self.iconSize = iconSize
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
        self.labelFontSize = labelFontSize
        self.labelColor = labelColor
        self.showsLabels = showsLabels
        self.showsPageNames = showsPageNames
        self.appearanceMode = appearanceMode
        self.blurIntensity = blurIntensity
        self.backgroundBrightness = backgroundBrightness
        self.backgroundTint = backgroundTint
        self.animationSpeed = animationSpeed
        self.reduceMotion = reduceMotion
        self.showsSettingsGear = showsSettingsGear
        self.globalShortcut = globalShortcut
        self.launchHelperAtLogin = launchHelperAtLogin
        self.onboardingVersion = onboardingVersion
    }

    public static let defaults = LaunchpadSettings()
}

public struct SchemaMetadata: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public var storeSchemaVersion: Int
    public var portableFormatVersion: Int
    public var productVersion: String
    public let createdAt: Date
    public var lastMigratedAt: Date?
    public var lastSuccessfulSnapshotID: UUID?

    public init(
        id: UUID = UUID(),
        storeSchemaVersion: Int,
        portableFormatVersion: Int,
        productVersion: String,
        createdAt: Date,
        lastMigratedAt: Date? = nil,
        lastSuccessfulSnapshotID: UUID? = nil
    ) {
        self.id = id
        self.storeSchemaVersion = storeSchemaVersion
        self.portableFormatVersion = portableFormatVersion
        self.productVersion = productVersion
        self.createdAt = createdAt
        self.lastMigratedAt = lastMigratedAt
        self.lastSuccessfulSnapshotID = lastSuccessfulSnapshotID
    }
}

public enum SnapshotReason: String, Codable, CaseIterable, Sendable {
    case automatic
    case beforeImport
    case beforeReset
    case beforeMigration
}

public struct SnapshotRecord: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let formatVersion: Int
    public let productVersion: String
    public let relativePath: String
    public let reason: SnapshotReason
    public var isValid: Bool

    public init(
        id: UUID = UUID(),
        createdAt: Date,
        formatVersion: Int,
        productVersion: String,
        relativePath: String,
        reason: SnapshotReason,
        isValid: Bool
    ) {
        self.id = id
        self.createdAt = createdAt
        self.formatVersion = formatVersion
        self.productVersion = productVersion
        self.relativePath = relativePath
        self.reason = reason
        self.isValid = isValid
    }
}

public struct LaunchpadState: Codable, Equatable, Sendable {
    public var apps: [AppRecord]
    public var aliases: [SearchAlias]
    public var pages: [PageRecord]
    public var pageSlots: [PageSlot]
    public var folders: [FolderRecord]
    public var folderSlots: [FolderSlot]
    public var tags: [TagRecord]
    public var appTagLinks: [AppTagLink]
    public var folderTagLinks: [FolderTagLink]
    public var settings: LaunchpadSettings
    public var schemaMetadata: SchemaMetadata
    public var snapshots: [SnapshotRecord]

    public init(
        apps: [AppRecord] = [],
        aliases: [SearchAlias] = [],
        pages: [PageRecord] = [],
        pageSlots: [PageSlot] = [],
        folders: [FolderRecord] = [],
        folderSlots: [FolderSlot] = [],
        tags: [TagRecord] = [],
        appTagLinks: [AppTagLink] = [],
        folderTagLinks: [FolderTagLink] = [],
        settings: LaunchpadSettings = .defaults,
        schemaMetadata: SchemaMetadata,
        snapshots: [SnapshotRecord] = []
    ) {
        self.apps = apps
        self.aliases = aliases
        self.pages = pages
        self.pageSlots = pageSlots
        self.folders = folders
        self.folderSlots = folderSlots
        self.tags = tags
        self.appTagLinks = appTagLinks
        self.folderTagLinks = folderTagLinks
        self.settings = settings
        self.schemaMetadata = schemaMetadata
        self.snapshots = snapshots
    }
}

public enum LaunchpadDataContract {
    public static let storeSchemaVersion = 1
    public static let portableFormatVersion = 1
}

public struct SnapshotIntegrityMetadata: Codable, Equatable, Sendable {
    public let appCount: Int
    public let pageCount: Int
    public let folderCount: Int

    public init(appCount: Int, pageCount: Int, folderCount: Int) {
        self.appCount = appCount
        self.pageCount = pageCount
        self.folderCount = folderCount
    }
}

public struct LaunchpadSnapshot: Codable, Equatable, Sendable {
    public let formatVersion: Int
    public let productVersion: String
    public let exportedAt: Date
    public let state: LaunchpadState
    public let stateSHA256: String?
    public let integrity: SnapshotIntegrityMetadata

    public init(
        formatVersion: Int = LaunchpadDataContract.portableFormatVersion,
        productVersion: String,
        exportedAt: Date,
        state: LaunchpadState,
        stateSHA256: String? = nil
    ) {
        self.formatVersion = formatVersion
        self.productVersion = productVersion
        self.exportedAt = exportedAt
        self.state = state
        self.stateSHA256 = stateSHA256
        integrity = SnapshotIntegrityMetadata(
            appCount: state.apps.count,
            pageCount: state.pages.count,
            folderCount: state.folders.count
        )
    }
}
