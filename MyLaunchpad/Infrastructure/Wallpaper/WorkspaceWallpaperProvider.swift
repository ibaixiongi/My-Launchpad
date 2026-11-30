import AppKit
import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins

@MainActor
protocol LauncherWallpaperProviding: AnyObject {
    func wallpaper(for screen: NSScreen) async -> NSImage?
}

@MainActor
final class WorkspaceWallpaperProvider: LauncherWallpaperProviding {
    private let workspace: NSWorkspace
    private let renderer: WallpaperImageRenderer
    private let blurIntensity: () -> Double
    private let forceFallback: Bool

    init(
        workspace: NSWorkspace = .shared,
        renderer: WallpaperImageRenderer = WallpaperImageRenderer(),
        blurIntensity: @escaping () -> Double = { 0.65 },
        forceFallback: Bool = false
    ) {
        self.blurIntensity = blurIntensity
        self.workspace = workspace
        self.renderer = renderer
        self.forceFallback = forceFallback
    }

    func wallpaper(for screen: NSScreen) async -> NSImage? {
        guard !forceFallback,
              let url = workspace.desktopImageURL(for: screen),
              url.isFileURL
        else {
            return nil
        }

        let pointSize = screen.frame.size
        let scale = max(1, screen.backingScaleFactor)
        let pixelSize = CGSize(
            width: max(1, pointSize.width * scale),
            height: max(1, pointSize.height * scale)
        )

        let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        let displayID = number.flatMap { CGDisplayCreateUUIDFromDisplayID($0.uint32Value)?.takeRetainedValue() }
            .flatMap { UUID(uuidString: CFUUIDCreateString(nil, $0) as String) }
        let systemDark = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?["AppleInterfaceStyle"] as? String == "Dark"
        guard let cgImage = await renderer.renderBlurredImage(
            at: url,
            targetPixelSize: pixelSize,
            blurRadius: 24 * scale * blurIntensity() / 0.65,
            displayID: displayID,
            systemDark: systemDark
        ), !Task.isCancelled else {
            return nil
        }

        return NSImage(cgImage: cgImage, size: pointSize)
    }
}

struct WallpaperImageRenderer: Sendable {
    func renderBlurredImage(
        at url: URL,
        targetPixelSize: CGSize,
        blurRadius: CGFloat,
        displayID: UUID? = nil,
        systemDark: Bool = false
    ) async -> CGImage? {
        let work = Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard !Task.isCancelled,
                  url.isFileURL,
                  targetPixelSize.width > 0,
                  targetPixelSize.height > 0 else { return nil }

            let source: CIImage
            var stretchesToFill = false
            let defaultURL = URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")
            if url.resolvingSymlinksInPath() == defaultURL.resolvingSymlinksInPath() {
                let root = URL.applicationSupportDirectory.appendingPathComponent("com.apple.wallpaper")
                guard let movie = AerialWallpaperStore(root: root).movie(
                    displayID: displayID, dark: systemDark, portrait: targetPixelSize.height > targetPixelSize.width
                ) else { return nil }
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie.url))
                generator.appliesPreferredTrackTransform = true
                guard !Task.isCancelled, let frame = try? await generator.image(at: .zero), !Task.isCancelled else { return nil }
                source = CIImage(cgImage: frame.image)
                stretchesToFill = movie.stretchesToFill
            } else {
                guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
                source = image
            }

            let sourceExtent = source.extent
            guard sourceExtent.width > 0,
                  sourceExtent.height > 0,
                  sourceExtent.width.isFinite,
                  sourceExtent.height.isFinite
            else {
                return nil
            }

            let targetRect = CGRect(origin: .zero, size: targetPixelSize)
            let aspectFillScale = max(
                targetPixelSize.width / sourceExtent.width,
                targetPixelSize.height / sourceExtent.height
            )
            let scaled = source.transformed(
                by: CGAffineTransform(
                    scaleX: stretchesToFill ? targetPixelSize.width / sourceExtent.width : aspectFillScale,
                    y: stretchesToFill ? targetPixelSize.height / sourceExtent.height : aspectFillScale
                )
            )
            let centered = scaled.transformed(
                by: CGAffineTransform(
                    translationX: targetRect.midX - scaled.extent.midX,
                    y: targetRect.midY - scaled.extent.midY
                )
            )
            let blurred = centered
                .clampedToExtent()
                .applyingFilter(
                    "CIGaussianBlur",
                    parameters: [kCIInputRadiusKey: max(0, blurRadius)]
                )
                .cropped(to: targetRect)

            guard !Task.isCancelled else {
                return nil
            }

            let context = CIContext(options: [.cacheIntermediates: false])
            return context.createCGImage(
                blurred,
                from: targetRect,
                format: .RGBA8,
                colorSpace: CGColorSpace(name: CGColorSpace.sRGB)
            )
        }
        return await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
    }
}
