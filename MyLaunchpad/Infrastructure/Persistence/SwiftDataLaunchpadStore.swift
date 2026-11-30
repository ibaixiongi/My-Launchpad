import Foundation
import SharedCore
import SwiftData

enum SwiftDataLaunchpadStoreError: Error, Equatable {
    case missingSingleton(String)
    case duplicateSingleton(String)
    case invalidStoredValue(entity: String, value: String)
}

@MainActor
final class SwiftDataLaunchpadStore {
    let container: ModelContainer
    private let context: ModelContext

    init(
        storeURL: URL? = nil,
        inMemory: Bool = false,
        productVersion: String = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "0.1.0",
        now: Date = Date()
    ) throws {
        let schema = Schema(versionedSchema: LaunchpadSchemaV1.self)
        var mayBootstrap = inMemory
        let configuration: ModelConfiguration
        if inMemory {
            configuration = ModelConfiguration(
                "MyLaunchpad",
                schema: schema,
                isStoredInMemoryOnly: true
            )
        } else {
            let resolvedURL = try storeURL ?? Self.defaultStoreURL()
            mayBootstrap = !FileManager.default.fileExists(atPath: resolvedURL.path)
            if !mayBootstrap, (try resolvedURL.resourceValues(forKeys: [.fileSizeKey])).fileSize == 0 {
                throw ConfigurationError.invalid
            }
            try FileManager.default.createDirectory(
                at: resolvedURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            configuration = ModelConfiguration(
                "MyLaunchpad",
                schema: schema,
                url: resolvedURL,
                allowsSave: true,
                cloudKitDatabase: .none
            )
        }
        container = try ModelContainer(
            for: schema,
            migrationPlan: LaunchpadMigrationPlan.self,
            configurations: [configuration]
        )
        context = ModelContext(container)
        context.autosaveEnabled = false
        if mayBootstrap { try bootstrapIfNeeded(productVersion: productVersion, now: now) }
    }

    static func defaultStoreURL(fileManager: FileManager = .default) throws -> URL {
        try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appendingPathComponent("My Launchpad", isDirectory: true)
        .appendingPathComponent("MyLaunchpad.store", isDirectory: false)
    }

    func fetchState() throws -> LaunchpadState {
        let storedSettings = try context.fetch(FetchDescriptor<StoredSettingsRecord>())
        guard storedSettings.count == 1, let settings = storedSettings.first else {
            throw storedSettings.isEmpty
                ? SwiftDataLaunchpadStoreError.missingSingleton("settings")
                : SwiftDataLaunchpadStoreError.duplicateSingleton("settings")
        }
        let storedMetadata = try context.fetch(FetchDescriptor<StoredSchemaMetadata>())
        guard storedMetadata.count == 1, let metadata = storedMetadata.first else {
            throw storedMetadata.isEmpty
                ? SwiftDataLaunchpadStoreError.missingSingleton("schemaMetadata")
                : SwiftDataLaunchpadStoreError.duplicateSingleton("schemaMetadata")
        }

        let apps = try context.fetch(FetchDescriptor<StoredAppRecord>())
            .map { try appRecord(from: $0) }
            .sorted { $0.id.uuidString < $1.id.uuidString }
        let aliases = try context.fetch(FetchDescriptor<StoredSearchAlias>())
            .map(alias(from:))
            .sorted { $0.id.uuidString < $1.id.uuidString }
        let pages = try context.fetch(FetchDescriptor<StoredPageRecord>())
            .map(page(from:))
            .sorted { $0.order < $1.order }
        let pageSlots = try context.fetch(FetchDescriptor<StoredPageSlot>())
            .map { try pageSlot(from: $0) }
            .sorted(by: pageSlotSort)
        let folders = try context.fetch(FetchDescriptor<StoredFolderRecord>())
            .map(folder(from:))
            .sorted { $0.id.uuidString < $1.id.uuidString }
        let folderSlots = try context.fetch(FetchDescriptor<StoredFolderSlot>())
            .map(folderSlot(from:))
            .sorted(by: folderSlotSort)
        let tags = try context.fetch(FetchDescriptor<StoredTagRecord>())
            .map { try tag(from: $0) }
            .sorted { $0.order < $1.order }
        let appTagLinks = try context.fetch(FetchDescriptor<StoredAppTagLink>())
            .map(appTagLink(from:))
            .sorted { $0.id.uuidString < $1.id.uuidString }
        let folderTagLinks = try context.fetch(FetchDescriptor<StoredFolderTagLink>())
            .map(folderTagLink(from:))
            .sorted { $0.id.uuidString < $1.id.uuidString }
        let snapshots = try context.fetch(FetchDescriptor<StoredSnapshotRecord>())
            .map { try snapshot(from: $0) }
            .sorted { $0.createdAt < $1.createdAt }

        let state = LaunchpadState(
            apps: apps,
            aliases: aliases,
            pages: pages,
            pageSlots: pageSlots,
            folders: folders,
            folderSlots: folderSlots,
            tags: tags,
            appTagLinks: appTagLinks,
            folderTagLinks: folderTagLinks,
            settings: try settingsRecord(from: settings),
            schemaMetadata: metadataRecord(from: metadata),
            snapshots: snapshots
        )
        try state.validate()
        return state
    }

    func replaceApps(_ apps: [AppRecord]) throws {
        let stored = try context.fetch(FetchDescriptor<StoredAppRecord>())
        let storedByID = Dictionary(uniqueKeysWithValues: stored.map { ($0.id, $0) })
        do {
            for app in apps {
                if let model = storedByID[app.id] {
                    update(model, from: app)
                } else {
                    context.insert(makeStoredApp(app))
                }
            }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func replaceState(_ state: LaunchpadState) throws {
        try state.validate()
        do {
            try deleteAllStoredObjects()
            state.apps.forEach { context.insert(makeStoredApp($0)) }
            state.aliases.forEach { context.insert(makeStoredAlias($0)) }
            state.pages.forEach { context.insert(makeStoredPage($0)) }
            state.pageSlots.forEach { context.insert(makeStoredPageSlot($0)) }
            state.folders.forEach { context.insert(makeStoredFolder($0)) }
            state.folderSlots.forEach { context.insert(makeStoredFolderSlot($0)) }
            state.tags.forEach { context.insert(makeStoredTag($0)) }
            state.appTagLinks.forEach { context.insert(makeStoredAppTagLink($0)) }
            state.folderTagLinks.forEach { context.insert(makeStoredFolderTagLink($0)) }
            context.insert(makeStoredSettings(state.settings))
            context.insert(makeStoredMetadata(state.schemaMetadata))
            state.snapshots.forEach { context.insert(makeStoredSnapshot($0)) }
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    func saveSnapshotCatalog(_ records: [SnapshotRecord], latest: UUID) throws {
        let metadata = try context.fetch(FetchDescriptor<StoredSchemaMetadata>())
        guard metadata.count == 1, let singleton = metadata.first else {
            throw SwiftDataLaunchpadStoreError.missingSingleton("schemaMetadata")
        }
        do {
            try deleteAll(StoredSnapshotRecord.self)
            records.forEach { context.insert(makeStoredSnapshot($0)) }
            singleton.lastSuccessfulSnapshotID = latest
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    private func bootstrapIfNeeded(productVersion: String, now: Date) throws {
        let settings = try context.fetch(FetchDescriptor<StoredSettingsRecord>())
        let metadata = try context.fetch(FetchDescriptor<StoredSchemaMetadata>())
        guard settings.isEmpty, metadata.isEmpty else {
            guard settings.count == 1, metadata.count == 1 else {
                throw SwiftDataLaunchpadStoreError.duplicateSingleton("bootstrap")
            }
            return
        }

        let hiddenTag = TagRecord(
            name: "已隐藏",
            normalizedName: "已隐藏",
            color: .accent,
            kind: .hiddenSystem,
            order: 0
        )
        context.insert(makeStoredSettings(.defaults))
        context.insert(makeStoredMetadata(SchemaMetadata(
            storeSchemaVersion: LaunchpadDataContract.storeSchemaVersion,
            portableFormatVersion: LaunchpadDataContract.portableFormatVersion,
            productVersion: productVersion,
            createdAt: now
        )))
        context.insert(makeStoredTag(hiddenTag))
        try context.save()
    }

    private func deleteAllStoredObjects() throws {
        try deleteAll(StoredAppRecord.self)
        try deleteAll(StoredSearchAlias.self)
        try deleteAll(StoredPageRecord.self)
        try deleteAll(StoredPageSlot.self)
        try deleteAll(StoredFolderRecord.self)
        try deleteAll(StoredFolderSlot.self)
        try deleteAll(StoredTagRecord.self)
        try deleteAll(StoredAppTagLink.self)
        try deleteAll(StoredFolderTagLink.self)
        try deleteAll(StoredSettingsRecord.self)
        try deleteAll(StoredSchemaMetadata.self)
        try deleteAll(StoredSnapshotRecord.self)
    }

    private func deleteAll<T: PersistentModel>(_ type: T.Type) throws {
        for model in try context.fetch(FetchDescriptor<T>()) {
            context.delete(model)
        }
    }
}

private extension SwiftDataLaunchpadStore {
    func makeStoredApp(_ app: AppRecord) -> StoredAppRecord {
        StoredAppRecord(
            id: app.id,
            bundleIdentifier: app.bundleIdentifier,
            canonicalPath: app.canonicalPath,
            volumeIdentity: app.volumeIdentity,
            fileIdentity: app.fileIdentity,
            localizedName: app.localizedName,
            bundleFilename: app.bundleFilename,
            customDisplayName: app.customDisplayName,
            kindRawValue: app.kind.rawValue,
            availabilityRawValue: app.availability.rawValue,
            organizationStateRawValue: app.organizationState.rawValue,
            firstDiscoveredAt: app.firstDiscoveredAt,
            lastResolvedAt: app.lastResolvedAt,
            missingSince: app.missingSince,
            iconRevision: app.iconRevision
        )
    }

    func update(_ model: StoredAppRecord, from app: AppRecord) {
        model.bundleIdentifier = app.bundleIdentifier
        model.canonicalPath = app.canonicalPath
        model.volumeIdentity = app.volumeIdentity
        model.fileIdentity = app.fileIdentity
        model.localizedName = app.localizedName
        model.bundleFilename = app.bundleFilename
        model.customDisplayName = app.customDisplayName
        model.kindRawValue = app.kind.rawValue
        model.availabilityRawValue = app.availability.rawValue
        model.organizationStateRawValue = app.organizationState.rawValue
        model.firstDiscoveredAt = app.firstDiscoveredAt
        model.lastResolvedAt = app.lastResolvedAt
        model.missingSince = app.missingSince
        model.iconRevision = app.iconRevision
    }

    func makeStoredAlias(_ alias: SearchAlias) -> StoredSearchAlias {
        StoredSearchAlias(
            id: alias.id,
            appID: alias.appID,
            value: alias.value,
            normalizedValue: alias.normalizedValue,
            order: alias.order
        )
    }

    func makeStoredPage(_ page: PageRecord) -> StoredPageRecord {
        StoredPageRecord(
            id: page.id,
            order: page.order,
            name: page.name,
            showsName: page.showsName,
            createdAt: page.createdAt
        )
    }

    func makeStoredPageSlot(_ slot: PageSlot) -> StoredPageSlot {
        StoredPageSlot(
            id: slot.id,
            pageID: slot.pageID,
            slotIndex: slot.slotIndex,
            contentKindRawValue: slot.contentKind.rawValue,
            appID: slot.appID,
            folderID: slot.folderID
        )
    }

    func makeStoredFolder(_ folder: FolderRecord) -> StoredFolderRecord {
        StoredFolderRecord(
            id: folder.id,
            name: folder.name,
            createdAt: folder.createdAt,
            pageCountHint: folder.pageCountHint
        )
    }

    func makeStoredFolderSlot(_ slot: FolderSlot) -> StoredFolderSlot {
        StoredFolderSlot(
            id: slot.id,
            folderID: slot.folderID,
            slotIndex: slot.slotIndex,
            appID: slot.appID
        )
    }

    func makeStoredTag(_ tag: TagRecord) -> StoredTagRecord {
        StoredTagRecord(
            id: tag.id,
            name: tag.name,
            normalizedName: tag.normalizedName,
            red: tag.color.red,
            green: tag.color.green,
            blue: tag.color.blue,
            alpha: tag.color.alpha,
            kindRawValue: tag.kind.rawValue,
            order: tag.order
        )
    }

    func makeStoredAppTagLink(_ link: AppTagLink) -> StoredAppTagLink {
        StoredAppTagLink(id: link.id, appID: link.appID, tagID: link.tagID, order: link.order)
    }

    func makeStoredFolderTagLink(_ link: FolderTagLink) -> StoredFolderTagLink {
        StoredFolderTagLink(
            id: link.id,
            folderID: link.folderID,
            tagID: link.tagID,
            order: link.order
        )
    }

    func makeStoredSettings(_ settings: LaunchpadSettings) -> StoredSettingsRecord {
        StoredSettingsRecord(
            id: settings.id,
            rows: settings.rows,
            columns: settings.columns,
            iconSize: settings.iconSize,
            horizontalSpacing: settings.horizontalSpacing,
            verticalSpacing: settings.verticalSpacing,
            labelFontSize: settings.labelFontSize,
            labelRed: settings.labelColor.red,
            labelGreen: settings.labelColor.green,
            labelBlue: settings.labelColor.blue,
            labelAlpha: settings.labelColor.alpha,
            showsLabels: settings.showsLabels,
            showsPageNames: settings.showsPageNames,
            appearanceModeRawValue: settings.appearanceMode.rawValue,
            blurIntensity: settings.blurIntensity,
            backgroundBrightness: settings.backgroundBrightness,
            tintRed: settings.backgroundTint.red,
            tintGreen: settings.backgroundTint.green,
            tintBlue: settings.backgroundTint.blue,
            tintAlpha: settings.backgroundTint.alpha,
            animationSpeed: settings.animationSpeed,
            reduceMotion: settings.reduceMotion,
            showsSettingsGear: settings.showsSettingsGear,
            shortcutProtocolVersion: settings.globalShortcut.protocolVersion,
            shortcutKeyCode: Int64(settings.globalShortcut.keyCode),
            shortcutModifiers: Int64(settings.globalShortcut.modifiers.rawValue),
            launchHelperAtLogin: settings.launchHelperAtLogin,
            onboardingVersion: settings.onboardingVersion
        )
    }

    func makeStoredMetadata(_ metadata: SchemaMetadata) -> StoredSchemaMetadata {
        StoredSchemaMetadata(
            id: metadata.id,
            storeSchemaVersion: metadata.storeSchemaVersion,
            portableFormatVersion: metadata.portableFormatVersion,
            productVersion: metadata.productVersion,
            createdAt: metadata.createdAt,
            lastMigratedAt: metadata.lastMigratedAt,
            lastSuccessfulSnapshotID: metadata.lastSuccessfulSnapshotID
        )
    }

    func makeStoredSnapshot(_ snapshot: SnapshotRecord) -> StoredSnapshotRecord {
        StoredSnapshotRecord(
            id: snapshot.id,
            createdAt: snapshot.createdAt,
            formatVersion: snapshot.formatVersion,
            productVersion: snapshot.productVersion,
            relativePath: snapshot.relativePath,
            reasonRawValue: snapshot.reason.rawValue,
            isValid: snapshot.isValid
        )
    }
}

private extension SwiftDataLaunchpadStore {
    func appRecord(from model: StoredAppRecord) throws -> AppRecord {
        guard let kind = AppKind(rawValue: model.kindRawValue),
              let availability = AppAvailability(rawValue: model.availabilityRawValue),
              let organization = AppOrganizationState(rawValue: model.organizationStateRawValue) else {
            throw SwiftDataLaunchpadStoreError.invalidStoredValue(
                entity: "app",
                value: "enum"
            )
        }
        return AppRecord(
            id: model.id,
            bundleIdentifier: model.bundleIdentifier,
            canonicalPath: model.canonicalPath,
            volumeIdentity: model.volumeIdentity,
            fileIdentity: model.fileIdentity,
            localizedName: model.localizedName,
            bundleFilename: model.bundleFilename,
            customDisplayName: model.customDisplayName,
            kind: kind,
            availability: availability,
            organizationState: organization,
            firstDiscoveredAt: model.firstDiscoveredAt,
            lastResolvedAt: model.lastResolvedAt,
            missingSince: model.missingSince,
            iconRevision: model.iconRevision
        )
    }

    func alias(from model: StoredSearchAlias) -> SearchAlias {
        SearchAlias(
            id: model.id,
            appID: model.appID,
            value: model.value,
            normalizedValue: model.normalizedValue,
            order: model.order
        )
    }

    func page(from model: StoredPageRecord) -> PageRecord {
        PageRecord(
            id: model.id,
            order: model.order,
            name: model.name,
            showsName: model.showsName,
            createdAt: model.createdAt
        )
    }

    func pageSlot(from model: StoredPageSlot) throws -> PageSlot {
        guard let kind = PageSlotContentKind(rawValue: model.contentKindRawValue) else {
            throw SwiftDataLaunchpadStoreError.invalidStoredValue(
                entity: "pageSlot",
                value: model.contentKindRawValue
            )
        }
        return PageSlot(
            id: model.id,
            pageID: model.pageID,
            slotIndex: model.slotIndex,
            contentKind: kind,
            appID: model.appID,
            folderID: model.folderID
        )
    }

    func folder(from model: StoredFolderRecord) -> FolderRecord {
        FolderRecord(
            id: model.id,
            name: model.name,
            createdAt: model.createdAt,
            pageCountHint: model.pageCountHint
        )
    }

    func folderSlot(from model: StoredFolderSlot) -> FolderSlot {
        FolderSlot(
            id: model.id,
            folderID: model.folderID,
            slotIndex: model.slotIndex,
            appID: model.appID
        )
    }

    func tag(from model: StoredTagRecord) throws -> TagRecord {
        guard let kind = TagKind(rawValue: model.kindRawValue) else {
            throw SwiftDataLaunchpadStoreError.invalidStoredValue(
                entity: "tag",
                value: model.kindRawValue
            )
        }
        return TagRecord(
            id: model.id,
            name: model.name,
            normalizedName: model.normalizedName,
            color: CodableColor(
                red: model.red,
                green: model.green,
                blue: model.blue,
                alpha: model.alpha
            ),
            kind: kind,
            order: model.order
        )
    }

    func appTagLink(from model: StoredAppTagLink) -> AppTagLink {
        AppTagLink(id: model.id, appID: model.appID, tagID: model.tagID, order: model.order)
    }

    func folderTagLink(from model: StoredFolderTagLink) -> FolderTagLink {
        FolderTagLink(
            id: model.id,
            folderID: model.folderID,
            tagID: model.tagID,
            order: model.order
        )
    }

    func settingsRecord(from model: StoredSettingsRecord) throws -> LaunchpadSettings {
        guard let appearance = AppearanceMode(rawValue: model.appearanceModeRawValue),
              let keyCode = UInt32(exactly: model.shortcutKeyCode),
              let modifiers = UInt32(exactly: model.shortcutModifiers) else {
            throw SwiftDataLaunchpadStoreError.invalidStoredValue(
                entity: "settings",
                value: "enumOrShortcut"
            )
        }
        return LaunchpadSettings(
            id: model.id,
            rows: model.rows,
            columns: model.columns,
            iconSize: model.iconSize,
            horizontalSpacing: model.horizontalSpacing,
            verticalSpacing: model.verticalSpacing,
            labelFontSize: model.labelFontSize,
            labelColor: CodableColor(
                red: model.labelRed,
                green: model.labelGreen,
                blue: model.labelBlue,
                alpha: model.labelAlpha
            ),
            showsLabels: model.showsLabels,
            showsPageNames: model.showsPageNames,
            appearanceMode: appearance,
            blurIntensity: model.blurIntensity,
            backgroundBrightness: model.backgroundBrightness,
            backgroundTint: CodableColor(
                red: model.tintRed,
                green: model.tintGreen,
                blue: model.tintBlue,
                alpha: model.tintAlpha
            ),
            animationSpeed: model.animationSpeed,
            reduceMotion: model.reduceMotion,
            showsSettingsGear: model.showsSettingsGear,
            globalShortcut: ShortcutConfiguration(
                protocolVersion: model.shortcutProtocolVersion,
                keyCode: keyCode,
                modifiers: ShortcutModifiers(rawValue: modifiers)
            ),
            launchHelperAtLogin: model.launchHelperAtLogin,
            onboardingVersion: model.onboardingVersion
        )
    }

    func metadataRecord(from model: StoredSchemaMetadata) -> SchemaMetadata {
        SchemaMetadata(
            id: model.id,
            storeSchemaVersion: model.storeSchemaVersion,
            portableFormatVersion: model.portableFormatVersion,
            productVersion: model.productVersion,
            createdAt: model.createdAt,
            lastMigratedAt: model.lastMigratedAt,
            lastSuccessfulSnapshotID: model.lastSuccessfulSnapshotID
        )
    }

    func snapshot(from model: StoredSnapshotRecord) throws -> SnapshotRecord {
        guard let reason = SnapshotReason(rawValue: model.reasonRawValue) else {
            throw SwiftDataLaunchpadStoreError.invalidStoredValue(
                entity: "snapshot",
                value: model.reasonRawValue
            )
        }
        return SnapshotRecord(
            id: model.id,
            createdAt: model.createdAt,
            formatVersion: model.formatVersion,
            productVersion: model.productVersion,
            relativePath: model.relativePath,
            reason: reason,
            isValid: model.isValid
        )
    }

    func pageSlotSort(_ lhs: PageSlot, _ rhs: PageSlot) -> Bool {
        lhs.pageID == rhs.pageID
            ? lhs.slotIndex < rhs.slotIndex
            : lhs.pageID.uuidString < rhs.pageID.uuidString
    }

    func folderSlotSort(_ lhs: FolderSlot, _ rhs: FolderSlot) -> Bool {
        lhs.folderID == rhs.folderID
            ? lhs.slotIndex < rhs.slotIndex
            : lhs.folderID.uuidString < rhs.folderID.uuidString
    }
}
