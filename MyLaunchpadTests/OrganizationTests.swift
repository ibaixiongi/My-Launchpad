import AppKit
import Foundation
import SharedCore
import XCTest

final class OrganizationTests: XCTestCase {
    private let now = PhaseTwoTestFixtures.now

    private func fixture() -> LaunchpadState {
        LaunchpadState(apps: (0..<18).map {
            PhaseTwoTestFixtures.app(path: "/Applications/\($0).app", fileIdentity: String($0), name: String($0))
        }, pages: [PageRecord(order: 0, createdAt: now)], tags: [PhaseTwoTestFixtures.hiddenTag()],
           schemaMetadata: PhaseTwoTestFixtures.metadata())
    }

    func testHoverRequiresStableTargetThroughRelease() {
        var hover = FolderHoverIntent()
        let a = UUID(), b = UUID()
        hover.update(target: a, point: .zero, time: 1)
        XCTAssertFalse(hover.isReady(for: a, point: .zero, time: 1.49))
        XCTAssertTrue(hover.isReady(for: a, point: .zero, time: 1.5))
        let moved = CGPoint(x: 15, y: 0)
        XCTAssertFalse(hover.isReady(for: a, point: moved, time: 2))
        hover.update(target: a, point: moved, time: 2)
        hover.update(target: b, point: moved, time: 2.4)
        XCTAssertFalse(hover.isReady(for: b, point: moved, time: 2.5))
        hover.update(target: nil, point: moved, time: 3)
        XCTAssertFalse(hover.isReady(for: b, point: moved, time: 4))
    }

    @MainActor
    func testFolderMovesSwapsAndReopensAcrossInternalPages() throws {
        var s = fixture()
        let ids = s.apps.map(\.id)
        let page = s.pages[0].id
        s = try s.organizing(.place(ids[0], page, 4), at: now)
        s = try s.organizing(.group(ids[1], over: ids[0]), at: now)
        let folder = try XCTUnwrap(s.pageSlots.first?.folderID)
        XCTAssertEqual(s.pageSlots.first?.slotIndex, 4)
        XCTAssertThrowsError(try s.organizing(.group(folder, over: ids[0]), at: now))
        for app in ids.dropFirst(2) { s = try s.organizing(.intoFolder(app, folder, index: nil), at: now) }
        s = try s.organizing(.intoFolder(ids[0], folder, index: 14), at: now)
        s = try s.organizing(.renameFolder(folder, "工具"), at: now)
        XCTAssertEqual(s.folderSlots.first { $0.appID == ids[14] }?.slotIndex, 0)
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("organization.store")
        do { try SwiftDataLaunchpadStore(storeURL: url).replaceState(s) }
        let reopened = try SwiftDataLaunchpadStore(storeURL: url).fetchState()
        XCTAssertEqual(reopened.folders.first?.name, "工具")
        XCTAssertEqual(reopened.folderSlots.first { $0.appID == ids[0] }?.slotIndex, 14)
        XCTAssertThrowsError(try reopened.organizing(.place(ids[0], page, 4), at: now))
        s = try reopened.organizing(.place(ids[0], page, 8), at: now)
        XCTAssertFalse(s.folderSlots.contains { $0.appID == ids[0] })
        XCTAssertEqual(s.pageSlots.first { $0.appID == ids[0] }?.slotIndex, 8)
    }

    func testMetadataEditsAndLastMemberRemovalKeepLayoutUnderUserControl() throws {
        var s = fixture()
        let app = s.apps[0].id
        let other = s.apps[1].id
        let page = s.pages[0].id
        s = try s.organizing(.place(app, page, 2), at: now)
        s = try s.organizing(.group(other, over: app), at: now)
        let folder = try XCTUnwrap(s.folders.first?.id)
        let slots = s.folderSlots
        s = try s.organizing(.displayName(app, "  别名  "), at: now)
        s = try s.organizing(.aliases(app, [" Editor ", "editor", "工具", " "]), at: now)
        XCTAssertEqual(s.apps.first?.customDisplayName, "别名")
        XCTAssertEqual(s.aliases.map(\.value), ["Editor", "工具"])
        XCTAssertEqual(s.folderSlots, slots)
        XCTAssertThrowsError(try s.organizing(.deleteEmptyFolder(folder), at: now))
        s = try s.organizing(.unorganize(other), at: now)
        s = try s.organizing(.hide(app), at: now)
        XCTAssertEqual(s.folders.first?.id, folder)
        XCTAssertEqual(s.pageSlots.first?.slotIndex, 2)
        s = try s.organizing(.deleteEmptyFolder(folder), at: now)
        XCTAssertTrue(s.folders.isEmpty)
        XCTAssertTrue(s.pageSlots.isEmpty)
        XCTAssertEqual(s.apps.count, 18)
    }

    func testTagsHideRestoreAndArrangePreservePlacedSlotsAndGaps() throws {
        var s = fixture()
        let app = s.apps[0].id
        let page = s.pages[0].id
        s = try s.organizing(.place(app, page, 5), at: now)
        s = try s.organizing(.group(s.apps[1].id, over: app), at: now)
        let originalSlots = s.pageSlots
        let folder = try XCTUnwrap(s.folders.first?.id)
        let system = s.tags[0].id
        for name in ["Work", "工具"] {
            s = try s.organizing(.saveTag(nil, name, .accent), at: now)
            let tag = try XCTUnwrap(s.tags.last?.id)
            for item in [OrganizationItem.app(app), .folder(folder)] {
                s = try s.organizing(.toggleTag(item, tag), at: now)
            }
            XCTAssertEqual(Set(s.items(for: tag)), [.app(app), .folder(folder)])
        }
        XCTAssertThrowsError(try s.organizing(.saveTag(nil, " work ", .white), at: now))
        XCTAssertThrowsError(try s.organizing(.deleteTag(system), at: now))
        let tag = s.tags[1].id
        s = try s.organizing(.saveTag(tag, "Office", .white), at: now)
        XCTAssertEqual(s.tags[1].color, .white)
        s = try s.organizing(.deleteTag(s.tags[2].id), at: now)
        s = try s.organizing(.hide(app), at: now)
        XCTAssertEqual(s.items(for: tag), [.folder(folder)])
        XCTAssertEqual(s.items(for: system), [.app(app)])
        XCTAssertFalse(s.folderSlots.contains { $0.appID == app })
        s = try s.organizing(.restore(app), at: now)
        XCTAssertEqual(s.items(for: system), [])
        XCTAssertTrue(s.unorganizedApps.contains { $0.id == app })
        XCTAssertEqual(s.pageSlots, originalSlots)
        s.settings.rows = 2
        s.settings.columns = 3
        let ids = s.unorganizedApps.map(\.id)
        XCTAssertThrowsError(try s.organizing(.arrange(Array(ids.dropLast())), at: now))
        s = try s.organizing(.arrange(ids), at: now)
        XCTAssertEqual(s.pages.count, 4)
        XCTAssertTrue(s.unorganizedApps.isEmpty)
        XCTAssertEqual(s.pageSlots.filter { $0.pageID == page }, originalSlots)
    }
}

private final class OrganizationWorkspaceSpy: OrganizationWorkspaceAccess {
    var revealedPath: String?
    func reveal(_ path: String) -> Bool { revealedPath = path; return true }
    func openLoginSettings() { XCTFail("系统设置仅在确认后打开") }
}

extension OrganizationTests {
    @MainActor
    func testNativeContextMenusDispatchAgainstCurrentOrganizationSnapshot() throws {
        _ = NSApplication.shared
        let store = try SwiftDataLaunchpadStore(inMemory: true)
        var s = fixture()
        let app = s.apps[0]
        s = try s.organizing(.place(app.id, s.pages[0].id, 3), at: now)
        s = try s.organizing(.saveTag(nil, "项目", .accent), at: now)
        try store.replaceState(s)
        let layout = try LaunchpadLayoutCoordinator(store: store)
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let workspace = OrganizationWorkspaceSpy()
        var activated: UUID?
        let controller = LauncherViewController(state: layout.state, selectedPageID: nil,
            windowBounds: frame, contentSafeFrame: frame, onBlankClick: {}, onCreatePage: { throw CancellationError() },
            onReorderPage: { _, _ in }, onRenamePage: { _, _ in }, onDeletePage: { _ in },
            onMoveSlot: { _, _, _ in }, onOrganize: layout.organize, organizationWorkspace: workspace,
            onActivateItem: { activated = $0 })
        _ = layout.observe { [weak controller] in controller?.apply(state: $0) }
        let menu = controller.contextMenu(.app(app.id))
        XCTAssertEqual(menu.items.map(\.title), ["打开", "在 Finder 中显示", "登录时打开…", "标签", "移到未整理区", "隐藏", "编辑显示名称…", "编辑搜索别名…"])
        menu.performActionForItem(at: 0)
        XCTAssertEqual(activated, app.id)
        menu.performActionForItem(at: 1)
        XCTAssertEqual(workspace.revealedPath, app.canonicalPath)
        let tags = try XCTUnwrap(menu.items[3].submenu)
        tags.performActionForItem(at: tags.indexOfItem(withTitle: "项目"))
        XCTAssertEqual(layout.state.appTagLinks.filter { $0.appID == app.id }.count, 1)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "隐藏"))
        XCTAssertFalse(layout.state.pageSlots.contains { $0.appID == app.id })
        XCTAssertEqual(layout.state.items(for: s.tags[0].id), [.app(app.id)])
        let hiddenMenu = controller.contextMenu(.app(app.id))
        hiddenMenu.performActionForItem(at: hiddenMenu.indexOfItem(withTitle: "恢复到未整理区"))
        XCTAssertTrue(layout.state.unorganizedApps.contains { $0.id == app.id })
        XCTAssertEqual(try store.fetchState().apps.first { $0.id == app.id }?.organizationState, .unorganized)
    }
}

extension OrganizationTests {
    @MainActor
    func testLargeFolderLayoutSurvivesArchiveAndSearch() async throws {
        var state = LaunchpadState(tags: [PhaseTwoTestFixtures.hiddenTag()],
                                   schemaMetadata: PhaseTwoTestFixtures.metadata())
        for index in 0..<64 {
            let page = PageRecord(order: index, createdAt: now)
            let folder = FolderRecord(name: "Folder \(index)", createdAt: now)
            state.pages.append(page)
            state.folders.append(folder)
            state.pageSlots.append(PageSlot(pageID: page.id, slotIndex: 17,
                                            contentKind: .folder, folderID: folder.id))
            for slot in 0..<32 {
                let name = index == 63 && slot == 31 ? "独有验收样本" : "工具-\(index)-\(slot)"
                let app = PhaseTwoTestFixtures.app(path: "/Applications/\(name).app",
                                                   fileIdentity: name, name: name, organization: .placed)
                state.apps.append(app)
                state.folderSlots.append(FolderSlot(folderID: folder.id, slotIndex: slot, appID: app.id))
            }
        }
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let archive = ConfigurationArchive(directory: directory)
        let record = try archive.backup(state, reason: .automatic, at: now)
        let restored = try archive.read(archive.snapshots.appendingPathComponent(record.relativePath)).state
        XCTAssertEqual(restored, state)
        let index = try await ApplicationSearchIndex.build(from: restored)
        let matches = try await index.search(query: "独有验收样本")
        XCTAssertEqual(matches.map(\.appID), [try XCTUnwrap(state.apps.last?.id)])
    }
}
