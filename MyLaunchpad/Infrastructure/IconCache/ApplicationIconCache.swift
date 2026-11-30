import AppKit
import CryptoKit
import ImageIO
import Foundation
import SharedCore

protocol ApplicationIconRendering {
    func pngData(for applicationURL: URL) throws -> Data
}

enum ApplicationIconCacheError: Error {
    case iconUnavailable
    case encodingFailed
}

struct WorkspaceApplicationIconRenderer: ApplicationIconRendering {
    func pngData(for applicationURL: URL) throws -> Data {
        let icon = NSWorkspace.shared.icon(forFile: applicationURL.path)
        guard let tiffData = icon.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let data = bitmap.representation(using: .png, properties: [:]) else {
            throw ApplicationIconCacheError.encodingFailed
        }
        return data
    }
}

private struct IconCacheMetadata: Codable, Equatable {
    let revision: String
    let checksum: Data
}

actor ApplicationIconCache {
    private let rootURL: URL
    private let renderer: ApplicationIconRendering
    private let fileManager: FileManager

    init(
        rootURL: URL,
        renderer: ApplicationIconRendering = WorkspaceApplicationIconRenderer(),
        fileManager: FileManager = .default
    ) {
        self.rootURL = rootURL
        self.renderer = renderer
        self.fileManager = fileManager
    }

    static func defaultRootURL(fileManager: FileManager = .default) throws -> URL {
        try fileManager.url(
            for: .cachesDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        .appendingPathComponent("My Launchpad", isDirectory: true)
        .appendingPathComponent("Icons", isDirectory: true)
    }

    func data(
        for appID: UUID,
        applicationURL: URL,
        revision: String
    ) throws -> Data {
        try fileManager.createDirectory(at: rootURL, withIntermediateDirectories: true)
        let imageURL = rootURL.appendingPathComponent("\(appID.uuidString).png")
        let metadataURL = rootURL.appendingPathComponent("\(appID.uuidString).json")

        if let metadataData = try? Data(contentsOf: metadataURL),
           let metadata = try? JSONDecoder().decode(IconCacheMetadata.self, from: metadataData),
           metadata.revision == revision,
           let cachedData = try? Data(contentsOf: imageURL),
           !cachedData.isEmpty, metadata.checksum == Data(SHA256.hash(data: cachedData)) {
            return cachedData
        }

        let renderedData = try renderer.pngData(for: applicationURL)
        guard !renderedData.isEmpty else {
            throw ApplicationIconCacheError.iconUnavailable
        }
        let metadataData = try JSONEncoder().encode(IconCacheMetadata(revision: revision, checksum: Data(SHA256.hash(data: renderedData))))
        try renderedData.write(to: imageURL, options: .atomic)
        do {
            try metadataData.write(to: metadataURL, options: .atomic)
        } catch {
            try? fileManager.removeItem(at: imageURL)
            throw error
        }
        return renderedData
    }

    func invalidate(appID: UUID) throws {
        let imageURL = rootURL.appendingPathComponent("\(appID.uuidString).png")
        let metadataURL = rootURL.appendingPathComponent("\(appID.uuidString).json")
        if fileManager.fileExists(atPath: imageURL.path) {
            try fileManager.removeItem(at: imageURL)
        }
        if fileManager.fileExists(atPath: metadataURL.path) {
            try fileManager.removeItem(at: metadataURL)
        }
    }
}

extension ApplicationIconCaching {
    @MainActor
    func loadIcon(for app: AppRecord, apply: @escaping (NSImage) -> Void) -> Task<Void, Never>? {
        guard app.availability == .available, let path = app.canonicalPath else { return nil }
        return Task {
            guard !Task.isCancelled,
                  let bytes = try? await data(for: app.id, applicationURL: URL(fileURLWithPath: path),
                                              revision: app.iconRevision ?? ""),
                  !Task.isCancelled, let image = NSImage(data: bytes) else { return }
            apply(image)
        }
    }
}

/// Retained by the presenter across window lifetimes. Disk storage remains revision-checked.
@MainActor
final class LauncherDisplayIcons: ApplicationIconCaching {
    private let disk: ApplicationIconCache
    private let images = NSCache<NSString, NSImage>()
    private var pending: [String: Task<NSImage?, Never>] = [:]

    init(disk: ApplicationIconCache) {
        self.disk = disk
        images.totalCostLimit = 96 * 1024 * 1024
    }

    func data(for appID: UUID, applicationURL: URL, revision: String) async throws -> Data {
        try await disk.data(for: appID, applicationURL: applicationURL, revision: revision)
    }

    func loadIcon(for app: AppRecord, apply: @escaping (NSImage) -> Void) -> Task<Void, Never>? {
        guard app.availability == .available, let path = app.canonicalPath else { return nil }
        let revision = app.iconRevision ?? ""
        let key = "\(app.id)/\(revision)/\(path)"
        if let image = images.object(forKey: key as NSString) {
            apply(image)
            return nil
        }
        let task: Task<NSImage?, Never>
        if let existing = pending[key] {
            task = existing
        } else {
            task = Task {
                defer { pending[key] = nil }
                guard let cg = await disk.thumbnail(for: app.id, path: path, revision: revision) else { return nil }
                let image = NSImage(cgImage: cg, size: .zero)
                images.setObject(image, forKey: key as NSString, cost: cg.bytesPerRow * cg.height)
                return image
            }
            pending[key] = task
        }
        return Task {
            if let image = await task.value, !Task.isCancelled { apply(image) }
        }
    }
}

private extension ApplicationIconCache {
    func thumbnail(for id: UUID, path: String, revision: String) -> CGImage? {
        guard let bytes = try? data(for: id, applicationURL: URL(fileURLWithPath: path), revision: revision),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 384,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary)
    }
}
