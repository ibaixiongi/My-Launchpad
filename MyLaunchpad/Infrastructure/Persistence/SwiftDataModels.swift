import Foundation
import SwiftData

@Model
final class StoredAppRecord {
    @Attribute(.unique) var id: UUID
    var bundleIdentifier: String?
    var canonicalPath: String?
    var volumeIdentity: String?
    var fileIdentity: String?
    var localizedName: String
    var bundleFilename: String
    var customDisplayName: String?
    var kindRawValue: String
    var availabilityRawValue: String
    var organizationStateRawValue: String
    var firstDiscoveredAt: Date
    var lastResolvedAt: Date?
    var missingSince: Date?
    var iconRevision: String?

    init(
        id: UUID,
        bundleIdentifier: String?,
        canonicalPath: String?,
        volumeIdentity: String?,
        fileIdentity: String?,
        localizedName: String,
        bundleFilename: String,
        customDisplayName: String?,
        kindRawValue: String,
        availabilityRawValue: String,
        organizationStateRawValue: String,
        firstDiscoveredAt: Date,
        lastResolvedAt: Date?,
        missingSince: Date?,
        iconRevision: String?
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.canonicalPath = canonicalPath
        self.volumeIdentity = volumeIdentity
        self.fileIdentity = fileIdentity
        self.localizedName = localizedName
        self.bundleFilename = bundleFilename
        self.customDisplayName = customDisplayName
        self.kindRawValue = kindRawValue
        self.availabilityRawValue = availabilityRawValue
        self.organizationStateRawValue = organizationStateRawValue
        self.firstDiscoveredAt = firstDiscoveredAt
        self.lastResolvedAt = lastResolvedAt
        self.missingSince = missingSince
        self.iconRevision = iconRevision
    }
}

@Model
final class StoredSearchAlias {
    @Attribute(.unique) var id: UUID
    var appID: UUID
    var value: String
    var normalizedValue: String
    var order: Int

    init(id: UUID, appID: UUID, value: String, normalizedValue: String, order: Int) {
        self.id = id
        self.appID = appID
        self.value = value
        self.normalizedValue = normalizedValue
        self.order = order
    }
}

@Model
final class StoredPageRecord {
    @Attribute(.unique) var id: UUID
    var order: Int
    var name: String?
    var showsName: Bool
    var createdAt: Date

    init(id: UUID, order: Int, name: String?, showsName: Bool, createdAt: Date) {
        self.id = id
        self.order = order
        self.name = name
        self.showsName = showsName
        self.createdAt = createdAt
    }
}

@Model
final class StoredPageSlot {
    @Attribute(.unique) var id: UUID
    var pageID: UUID
    var slotIndex: Int
    var contentKindRawValue: String
    var appID: UUID?
    var folderID: UUID?

    init(
        id: UUID,
        pageID: UUID,
        slotIndex: Int,
        contentKindRawValue: String,
        appID: UUID?,
        folderID: UUID?
    ) {
        self.id = id
        self.pageID = pageID
        self.slotIndex = slotIndex
        self.contentKindRawValue = contentKindRawValue
        self.appID = appID
        self.folderID = folderID
    }
}

@Model
final class StoredFolderRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    var pageCountHint: Int?

    init(id: UUID, name: String, createdAt: Date, pageCountHint: Int?) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.pageCountHint = pageCountHint
    }
}

@Model
final class StoredFolderSlot {
    @Attribute(.unique) var id: UUID
    var folderID: UUID
    var slotIndex: Int
    var appID: UUID

    init(id: UUID, folderID: UUID, slotIndex: Int, appID: UUID) {
        self.id = id
        self.folderID = folderID
        self.slotIndex = slotIndex
        self.appID = appID
    }
}

@Model
final class StoredTagRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var normalizedName: String
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double
    var kindRawValue: String
    var order: Int

    init(
        id: UUID,
        name: String,
        normalizedName: String,
        red: Double,
        green: Double,
        blue: Double,
        alpha: Double,
        kindRawValue: String,
        order: Int
    ) {
        self.id = id
        self.name = name
        self.normalizedName = normalizedName
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
        self.kindRawValue = kindRawValue
        self.order = order
    }
}

@Model
final class StoredAppTagLink {
    @Attribute(.unique) var id: UUID
    var appID: UUID
    var tagID: UUID
    var order: Int?

    init(id: UUID, appID: UUID, tagID: UUID, order: Int?) {
        self.id = id
        self.appID = appID
        self.tagID = tagID
        self.order = order
    }
}

@Model
final class StoredFolderTagLink {
    @Attribute(.unique) var id: UUID
    var folderID: UUID
    var tagID: UUID
    var order: Int?

    init(id: UUID, folderID: UUID, tagID: UUID, order: Int?) {
        self.id = id
        self.folderID = folderID
        self.tagID = tagID
        self.order = order
    }
}

@Model
final class StoredSettingsRecord {
    @Attribute(.unique) var id: UUID
    var rows: Int
    var columns: Int
    var iconSize: Double
    var horizontalSpacing: Double
    var verticalSpacing: Double
    var labelFontSize: Double
    var labelRed: Double
    var labelGreen: Double
    var labelBlue: Double
    var labelAlpha: Double
    var showsLabels: Bool
    var showsPageNames: Bool
    var appearanceModeRawValue: String
    var blurIntensity: Double
    var backgroundBrightness: Double
    var tintRed: Double
    var tintGreen: Double
    var tintBlue: Double
    var tintAlpha: Double
    var animationSpeed: Double
    var reduceMotion: Bool
    var showsSettingsGear: Bool
    var shortcutProtocolVersion: Int
    var shortcutKeyCode: Int64
    var shortcutModifiers: Int64
    var launchHelperAtLogin: Bool
    var onboardingVersion: Int

    init(
        id: UUID,
        rows: Int,
        columns: Int,
        iconSize: Double,
        horizontalSpacing: Double,
        verticalSpacing: Double,
        labelFontSize: Double,
        labelRed: Double,
        labelGreen: Double,
        labelBlue: Double,
        labelAlpha: Double,
        showsLabels: Bool,
        showsPageNames: Bool,
        appearanceModeRawValue: String,
        blurIntensity: Double,
        backgroundBrightness: Double,
        tintRed: Double,
        tintGreen: Double,
        tintBlue: Double,
        tintAlpha: Double,
        animationSpeed: Double,
        reduceMotion: Bool,
        showsSettingsGear: Bool,
        shortcutProtocolVersion: Int,
        shortcutKeyCode: Int64,
        shortcutModifiers: Int64,
        launchHelperAtLogin: Bool,
        onboardingVersion: Int
    ) {
        self.id = id
        self.rows = rows
        self.columns = columns
        self.iconSize = iconSize
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
        self.labelFontSize = labelFontSize
        self.labelRed = labelRed
        self.labelGreen = labelGreen
        self.labelBlue = labelBlue
        self.labelAlpha = labelAlpha
        self.showsLabels = showsLabels
        self.showsPageNames = showsPageNames
        self.appearanceModeRawValue = appearanceModeRawValue
        self.blurIntensity = blurIntensity
        self.backgroundBrightness = backgroundBrightness
        self.tintRed = tintRed
        self.tintGreen = tintGreen
        self.tintBlue = tintBlue
        self.tintAlpha = tintAlpha
        self.animationSpeed = animationSpeed
        self.reduceMotion = reduceMotion
        self.showsSettingsGear = showsSettingsGear
        self.shortcutProtocolVersion = shortcutProtocolVersion
        self.shortcutKeyCode = shortcutKeyCode
        self.shortcutModifiers = shortcutModifiers
        self.launchHelperAtLogin = launchHelperAtLogin
        self.onboardingVersion = onboardingVersion
    }
}

@Model
final class StoredSchemaMetadata {
    @Attribute(.unique) var id: UUID
    var storeSchemaVersion: Int
    var portableFormatVersion: Int
    var productVersion: String
    var createdAt: Date
    var lastMigratedAt: Date?
    var lastSuccessfulSnapshotID: UUID?

    init(
        id: UUID,
        storeSchemaVersion: Int,
        portableFormatVersion: Int,
        productVersion: String,
        createdAt: Date,
        lastMigratedAt: Date?,
        lastSuccessfulSnapshotID: UUID?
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

@Model
final class StoredSnapshotRecord {
    @Attribute(.unique) var id: UUID
    var createdAt: Date
    var formatVersion: Int
    var productVersion: String
    var relativePath: String
    var reasonRawValue: String
    var isValid: Bool

    init(
        id: UUID,
        createdAt: Date,
        formatVersion: Int,
        productVersion: String,
        relativePath: String,
        reasonRawValue: String,
        isValid: Bool
    ) {
        self.id = id
        self.createdAt = createdAt
        self.formatVersion = formatVersion
        self.productVersion = productVersion
        self.relativePath = relativePath
        self.reasonRawValue = reasonRawValue
        self.isValid = isValid
    }
}

enum LaunchpadSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version {
        Schema.Version(1, 0, 0)
    }

    static var models: [any PersistentModel.Type] {
        [
            StoredAppRecord.self,
            StoredSearchAlias.self,
            StoredPageRecord.self,
            StoredPageSlot.self,
            StoredFolderRecord.self,
            StoredFolderSlot.self,
            StoredTagRecord.self,
            StoredAppTagLink.self,
            StoredFolderTagLink.self,
            StoredSettingsRecord.self,
            StoredSchemaMetadata.self,
            StoredSnapshotRecord.self,
        ]
    }
}

enum LaunchpadMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [LaunchpadSchemaV1.self]
    }

    static var stages: [MigrationStage] {
        []
    }
}
