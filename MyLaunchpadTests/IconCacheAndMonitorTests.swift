import AppKit
import Foundation
import XCTest
import SharedCore

final class IconCacheAndMonitorTests: XCTestCase {
    func testFolderIconUsesFirstNineMembersInSlotOrderAcrossGaps() {
        let folder = UUID()
        let apps = (0..<11).map { PhaseTwoTestFixtures.app(name: "App-\($0)") }
        let slots = apps.enumerated().map { index, app in
            FolderSlot(folderID: index == 10 ? UUID() : folder, slotIndex: index * 2, appID: app.id)
        }
        var state = LaunchpadState(apps: apps, folderSlots: Array(slots.reversed()),
                                   schemaMetadata: PhaseTwoTestFixtures.metadata())
        XCTAssertEqual(FolderIconPreview.members(of: folder, in: state), Array(apps.prefix(9)))
        state.folderSlots.removeAll { $0.slotIndex < 16 }
        XCTAssertEqual(FolderIconPreview.members(of: folder, in: state), Array(apps[8...9]))
        XCTAssertTrue(FolderIconPreview.members(of: UUID(), in: state).isEmpty)
    }

    @MainActor
    func testFolderPreviewDrawsMemberIconsInRowsAndLeavesUnusedCellsEmpty() throws {
        let apps = (0..<8).map { PhaseTwoTestFixtures.app(name: "Member-\($0)") }
        let colors: [NSColor] = [.red, .green, .blue, .yellow, .magenta, .cyan, .black, .white]
        let cache = SolidColorIconCache(colors: Dictionary(uniqueKeysWithValues: zip(apps.map(\.id), colors)))
        var preview: NSImage?
        _ = FolderIconPreview.load(members: apps, side: 100, cache: cache) { preview = $0 }
        let bitmap = try XCTUnwrap(preview?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        for index in 0..<9 {
            let x = (22 + (index % 3) * 28) * bitmap.width / 100
            let y = (22 + (index / 3) * 28) * bitmap.height / 100
            let pixel = try XCTUnwrap(bitmap.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
            let sampled = try XCTUnwrap(NSBitmapImageRep(cgImage: pixel).colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
            if index == colors.count {
                XCTAssertEqual(sampled.alphaComponent, 0.22, accuracy: 0.02)
            } else {
                let expected = try XCTUnwrap(colors[index].usingColorSpace(.sRGB))
                XCTAssertEqual(sampled.redComponent > 0.5, expected.redComponent > 0.5, "Cell \(index)")
                XCTAssertEqual(sampled.greenComponent > 0.5, expected.greenComponent > 0.5, "Cell \(index)")
                XCTAssertEqual(sampled.blueComponent > 0.5, expected.blueComponent > 0.5, "Cell \(index)")
                XCTAssertEqual(sampled.alphaComponent, 1, accuracy: 0.02)
            }
        }
    }

    func testIconCacheReusesRevisionAndRegeneratesAfterRevisionOrCorruption() async throws {
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let renderer = CountingIconRenderer()
        let cache = ApplicationIconCache(rootURL: directory, renderer: renderer)
        let appID = UUID()
        let applicationURL = directory.appendingPathComponent("Fixture.app")

        let first = try await cache.data(
            for: appID,
            applicationURL: applicationURL,
            revision: "one"
        )
        let second = try await cache.data(
            for: appID,
            applicationURL: applicationURL,
            revision: "one"
        )
        XCTAssertEqual(first, second)
        XCTAssertEqual(renderer.renderCount, 1)

        _ = try await cache.data(
            for: appID,
            applicationURL: applicationURL,
            revision: "two"
        )
        XCTAssertEqual(renderer.renderCount, 2)

        let imageURL = directory.appendingPathComponent("\(appID.uuidString).png")
        try Data().write(to: imageURL, options: .atomic)
        _ = try await cache.data(
            for: appID,
            applicationURL: applicationURL,
            revision: "two"
        )
        XCTAssertEqual(renderer.renderCount, 3)
        try Data([0xff, 0x00]).write(to: imageURL, options: .atomic)
        _ = try await cache.data(for: appID, applicationURL: applicationURL, revision: "two")
        XCTAssertEqual(renderer.renderCount, 4)
    }

    @MainActor
    func testPresentationReceivesDecodableNativeIconForAvailableBundle() async throws {
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let appURL = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("My Launchpad.app")
        XCTAssertNotNil(Bundle(url: appURL)?.pathForImageResource("MyLaunchpad"))
        let cache = ApplicationIconCache(rootURL: directory)
        var image: NSImage?
        let app = PhaseTwoTestFixtures.app(path: appURL.path)
        let task = try XCTUnwrap(cache.loadIcon(for: app) { image = $0 })
        await task.value
        XCTAssertTrue(try XCTUnwrap(image).isValid)
        var missing = app
        missing.availability = .missing
        XCTAssertNil(cache.loadIcon(for: missing) { _ in XCTFail("Unexpected missing-app icon") })
    }

    @MainActor
    func testDrawerFitsNativeAppIconAboveItsLabel() async throws {
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = Bundle(for: Self.self).bundleURL.deletingLastPathComponent()
            .appendingPathComponent("My Launchpad.app")
        let app = PhaseTwoTestFixtures.app(path: url.path)
        let panel = OrganizationPanel(scope: .drawer, frame: NSRect(x: 0, y: 0, width: 470, height: 350))
        let state = LaunchpadState(apps: [app], schemaMetadata: PhaseTwoTestFixtures.metadata())
        panel.selected = 0
        panel.render(state, iconCache: ApplicationIconCache(rootURL: directory)) {}
        let button = try XCTUnwrap(panel.cells[0])
        XCTAssertFalse(button.isBordered)
        XCTAssertEqual(button.layer?.backgroundColor, NSColor.white.withAlphaComponent(0.18).cgColor)
        let placeholder = try XCTUnwrap(button.image)
        for _ in 0..<100 where button.image === placeholder {
            try await Task.sleep(for: .milliseconds(20))
        }
        let icon = try XCTUnwrap(button.image)
        XCTAssertFalse(icon === placeholder)
        XCTAssertLessThanOrEqual(icon.size.width, button.bounds.width)
        XCTAssertLessThanOrEqual(icon.size.height + button.attributedTitle.size().height, button.bounds.height)
    }

    @MainActor
    func testWarmDisplayIconIsAvailableSynchronouslyAndRevisionChangesReloadIt() async throws {
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = Bundle(for: Self.self).bundleURL.deletingLastPathComponent().appendingPathComponent("My Launchpad.app")
        var app = PhaseTwoTestFixtures.app(path: url.path)
        let cache = LauncherDisplayIcons(disk: ApplicationIconCache(rootURL: directory))
        var image: NSImage?
        let first = try XCTUnwrap(cache.loadIcon(for: app) { image = $0 })
        await first.value
        let decoded = try XCTUnwrap(image)
        image = nil
        XCTAssertNil(cache.loadIcon(for: app) { image = $0 })
        XCTAssertTrue(image === decoded)
        app.iconRevision = "new revision"
        let updated = try XCTUnwrap(cache.loadIcon(for: app) { image = $0 })
        await updated.value
        XCTAssertFalse(image === decoded)
    }

    func testInvalidatingIconDoesNotTouchOtherCacheEntries() async throws {
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let renderer = CountingIconRenderer()
        let cache = ApplicationIconCache(rootURL: directory, renderer: renderer)
        let firstID = UUID()
        let secondID = UUID()
        let applicationURL = directory.appendingPathComponent("Fixture.app")
        _ = try await cache.data(for: firstID, applicationURL: applicationURL, revision: "one")
        _ = try await cache.data(for: secondID, applicationURL: applicationURL, revision: "one")

        try await cache.invalidate(appID: firstID)
        _ = try await cache.data(for: secondID, applicationURL: applicationURL, revision: "one")

        XCTAssertEqual(renderer.renderCount, 2)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("\(firstID.uuidString).png").path
        ))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: directory.appendingPathComponent("\(secondID.uuidString).png").path
        ))
    }

    func testFSEventsMonitorCoalescesChangesFromTemporaryRoot() throws {
        let directory = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let root = ApplicationScanRoot(id: "fixture", path: directory.path)
        let monitor = FSEventsApplicationDirectoryMonitor(
            roots: [root],
            latency: 0.05,
            debounceInterval: 0.1
        )
        let eventExpectation = expectation(description: "coalesced FSEvents batch")
        let lock = NSLock()
        var fulfilled = false
        try monitor.start { batch in
            lock.lock()
            defer { lock.unlock() }
            guard !fulfilled else { return }
            fulfilled = true
            XCTAssertFalse(batch.changedPaths.isEmpty)
            eventExpectation.fulfill()
        }
        defer { monitor.stop() }

        let first = directory.appendingPathComponent("First.app", isDirectory: true)
        let second = directory.appendingPathComponent("Second.app", isDirectory: true)
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)

        wait(for: [eventExpectation], timeout: 5)
    }

    func testFSEventsMonitorObservesApprovedRootCreatedAfterStartup() throws {
        let parent = try PhaseTwoTestFixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: parent) }
        let futureRootURL = parent.appendingPathComponent("Applications", isDirectory: true)
        let monitor = FSEventsApplicationDirectoryMonitor(
            roots: [ApplicationScanRoot(id: "future", path: futureRootURL.path)],
            latency: 0.05,
            debounceInterval: 0.1
        )
        let eventExpectation = expectation(description: "future root event")
        let lock = NSLock()
        var fulfilled = false
        try monitor.start { batch in
            lock.lock()
            defer { lock.unlock() }
            guard !fulfilled else { return }
            fulfilled = true
            XCTAssertTrue(!batch.changedPaths.isEmpty || batch.requiresFullRescan)
            eventExpectation.fulfill()
        }
        defer { monitor.stop() }

        try FileManager.default.createDirectory(
            at: futureRootURL,
            withIntermediateDirectories: true
        )
        try FileManager.default.createDirectory(
            at: futureRootURL.appendingPathComponent("New.app", isDirectory: true),
            withIntermediateDirectories: true
        )

        wait(for: [eventExpectation], timeout: 5)
    }
}

private final class CountingIconRenderer: ApplicationIconRendering {
    private(set) var renderCount = 0

    func pngData(for applicationURL: URL) throws -> Data {
        renderCount += 1
        return Data("icon-\(renderCount)".utf8)
    }
}

private struct SolidColorIconCache: ApplicationIconCaching {
    let colors: [UUID: NSColor]

    @MainActor
    func loadIcon(for app: AppRecord, apply: @escaping (NSImage) -> Void) -> Task<Void, Never>? {
        guard let color = colors[app.id] else { return nil }
        apply(NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            color.setFill()
            rect.fill()
            return true
        })
        return nil
    }

    func data(for appID: UUID, applicationURL: URL, revision: String) async throws -> Data {
        throw CocoaError(.fileReadUnsupportedScheme)
    }
}
