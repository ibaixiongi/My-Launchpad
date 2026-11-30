import Foundation

public enum LaunchpadValidationError: Error, Equatable, Sendable {
    case duplicateIdentifier(entity: String)
    case duplicatePageOrder
    case duplicatePageSlot
    case duplicateFolderSlot
    case duplicateTagName
    case duplicateAlias
    case duplicateTagLink
    case danglingReference(entity: String)
    case invalidPageSlot
    case invalidFolderName
    case invalidTag
    case invalidAlias
    case invalidSettings(field: String)
    case invalidOrganizationState(appID: UUID)
    case multipleContainers(appID: UUID)
    case hiddenTagInvariant
    case unsupportedSchemaVersion(Int)
}

public extension LaunchpadSettings {
    func validate() throws {
        guard (2...10).contains(rows) else {
            throw LaunchpadValidationError.invalidSettings(field: "rows")
        }
        guard (3...16).contains(columns) else {
            throw LaunchpadValidationError.invalidSettings(field: "columns")
        }
        guard (16...192).contains(iconSize) else {
            throw LaunchpadValidationError.invalidSettings(field: "iconSize")
        }
        guard (0...128).contains(horizontalSpacing), (0...128).contains(verticalSpacing) else {
            throw LaunchpadValidationError.invalidSettings(field: "spacing")
        }
        guard (8...36).contains(labelFontSize) else {
            throw LaunchpadValidationError.invalidSettings(field: "labelFontSize")
        }
        guard (0...1).contains(blurIntensity) else {
            throw LaunchpadValidationError.invalidSettings(field: "blurIntensity")
        }
        guard (0...1).contains(backgroundBrightness) else {
            throw LaunchpadValidationError.invalidSettings(field: "backgroundBrightness")
        }
        guard (0.5...2).contains(animationSpeed) else {
            throw LaunchpadValidationError.invalidSettings(field: "animationSpeed")
        }
        guard globalShortcut.keyCode < 128, globalShortcut.modifiers.rawValue > 0,
              globalShortcut.modifiers.rawValue <= 15, onboardingVersion >= 0 else {
            throw LaunchpadValidationError.invalidSettings(field: "shortcut or onboarding")
        }
        try globalShortcut.validateCompatibility()
        try labelColor.validate()
        try backgroundTint.validate()
    }
}

public extension CodableColor {
    func validate() throws {
        let values = [red, green, blue, alpha]
        guard values.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else {
            throw LaunchpadValidationError.invalidSettings(field: "color")
        }
    }
}

public extension LaunchpadState {
    func validate() throws {
        guard schemaMetadata.storeSchemaVersion == LaunchpadDataContract.storeSchemaVersion else {
            throw LaunchpadValidationError.unsupportedSchemaVersion(
                schemaMetadata.storeSchemaVersion
            )
        }
        try settings.validate()

        try requireUniqueIDs(apps.map(\.id), entity: "app")
        try requireUniqueIDs(aliases.map(\.id), entity: "alias")
        try requireUniqueIDs(pages.map(\.id), entity: "page")
        try requireUniqueIDs(pageSlots.map(\.id), entity: "pageSlot")
        try requireUniqueIDs(folders.map(\.id), entity: "folder")
        try requireUniqueIDs(folderSlots.map(\.id), entity: "folderSlot")
        try requireUniqueIDs(tags.map(\.id), entity: "tag")
        try requireUniqueIDs(appTagLinks.map(\.id), entity: "appTagLink")
        try requireUniqueIDs(folderTagLinks.map(\.id), entity: "folderTagLink")
        try requireUniqueIDs(snapshots.map(\.id), entity: "snapshot")

        guard Set(pages.map(\.order)) == Set(0..<pages.count) else {
            throw LaunchpadValidationError.duplicatePageOrder
        }
        guard Set(pageSlots.map { "\($0.pageID.uuidString):\($0.slotIndex)" }).count == pageSlots.count else {
            throw LaunchpadValidationError.duplicatePageSlot
        }
        guard Set(folderSlots.map { "\($0.folderID.uuidString):\($0.slotIndex)" }).count == folderSlots.count else {
            throw LaunchpadValidationError.duplicateFolderSlot
        }

        let appIDs = Set(apps.map(\.id))
        let pageIDs = Set(pages.map(\.id))
        let folderIDs = Set(folders.map(\.id))
        let tagIDs = Set(tags.map(\.id))

        for alias in aliases {
            guard appIDs.contains(alias.appID) else {
                throw LaunchpadValidationError.danglingReference(entity: "alias")
            }
            guard !alias.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !alias.normalizedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LaunchpadValidationError.invalidAlias
            }
        }
        let aliasPairs = aliases.map {
            let normalized = $0.normalizedValue.folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: Locale(identifier: "en_US_POSIX")
            )
            return "\($0.appID.uuidString):\(normalized)"
        }
        guard Set(aliasPairs).count == aliasPairs.count else {
            throw LaunchpadValidationError.duplicateAlias
        }

        for slot in pageSlots {
            guard slot.slotIndex >= 0,
                  slot.slotIndex < settings.rows * settings.columns,
                  pageIDs.contains(slot.pageID) else {
                throw LaunchpadValidationError.danglingReference(entity: "pageSlot")
            }
            switch slot.contentKind {
            case .app:
                guard let appID = slot.appID,
                      appIDs.contains(appID),
                      slot.folderID == nil else {
                    throw LaunchpadValidationError.invalidPageSlot
                }
            case .folder:
                guard let folderID = slot.folderID,
                      folderIDs.contains(folderID),
                      slot.appID == nil else {
                    throw LaunchpadValidationError.invalidPageSlot
                }
            }
        }

        for folder in folders where folder.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw LaunchpadValidationError.invalidFolderName
        }
        for slot in folderSlots where slot.slotIndex < 0 || slot.slotIndex > Int.max / 2 || !folderIDs.contains(slot.folderID) || !appIDs.contains(slot.appID) {
            throw LaunchpadValidationError.danglingReference(entity: "folderSlot")
        }

        let normalizedNames = tags.map { $0.normalizedName.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current) }
        guard Set(normalizedNames).count == normalizedNames.count else {
            throw LaunchpadValidationError.duplicateTagName
        }
        for tag in tags {
            guard (0..<Int.max / 2).contains(tag.order), !tag.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !tag.normalizedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw LaunchpadValidationError.invalidTag
            }
            try tag.color.validate()
        }

        let appTagPairs = appTagLinks.map { "\($0.appID.uuidString):\($0.tagID.uuidString)" }
        let folderTagPairs = folderTagLinks.map { "\($0.folderID.uuidString):\($0.tagID.uuidString)" }
        guard Set(appTagPairs).count == appTagPairs.count,
              Set(folderTagPairs).count == folderTagPairs.count else {
            throw LaunchpadValidationError.duplicateTagLink
        }
        for link in appTagLinks where !appIDs.contains(link.appID) || !tagIDs.contains(link.tagID) {
            throw LaunchpadValidationError.danglingReference(entity: "appTagLink")
        }
        for link in folderTagLinks where !folderIDs.contains(link.folderID) || !tagIDs.contains(link.tagID) {
            throw LaunchpadValidationError.danglingReference(entity: "folderTagLink")
        }

        let hiddenTags = tags.filter { $0.kind == .hiddenSystem }
        if !apps.isEmpty || !tags.isEmpty {
            guard hiddenTags.count == 1 else {
                throw LaunchpadValidationError.hiddenTagInvariant
            }
        }
        let hiddenTagID = hiddenTags.first?.id

        for app in apps {
            let pageMemberships = pageSlots.filter { $0.appID == app.id }.count
            let folderMemberships = folderSlots.filter { $0.appID == app.id }.count
            let hiddenLinks = appTagLinks.filter { $0.appID == app.id && $0.tagID == hiddenTagID }.count
            guard pageMemberships <= 1, folderMemberships <= 1, pageMemberships + folderMemberships <= 1 else {
                throw LaunchpadValidationError.multipleContainers(appID: app.id)
            }

            switch app.organizationState {
            case .placed:
                guard pageMemberships + folderMemberships == 1, hiddenLinks == 0 else {
                    throw LaunchpadValidationError.invalidOrganizationState(appID: app.id)
                }
            case .unorganized:
                guard pageMemberships == 0, folderMemberships == 0, hiddenLinks == 0 else {
                    throw LaunchpadValidationError.invalidOrganizationState(appID: app.id)
                }
            case .hidden:
                guard pageMemberships == 0, folderMemberships == 0, hiddenLinks == 1 else {
                    throw LaunchpadValidationError.invalidOrganizationState(appID: app.id)
                }
            }
        }

        for folderID in folderIDs {
            guard pageSlots.filter({ $0.folderID == folderID }).count == 1 else {
                throw LaunchpadValidationError.danglingReference(entity: "folderPlacement")
            }
        }
    }

    private func requireUniqueIDs(_ ids: [UUID], entity: String) throws {
        guard Set(ids).count == ids.count else {
            throw LaunchpadValidationError.duplicateIdentifier(entity: entity)
        }
    }
}

public extension LaunchpadSnapshot {
    func validate() throws {
        guard formatVersion == LaunchpadDataContract.portableFormatVersion else {
            throw LaunchpadValidationError.unsupportedSchemaVersion(formatVersion)
        }
        try state.validate()
        guard integrity == SnapshotIntegrityMetadata(
            appCount: state.apps.count,
            pageCount: state.pages.count,
            folderCount: state.folders.count
        ) else {
            throw LaunchpadValidationError.danglingReference(entity: "snapshotIntegrity")
        }
    }
}
