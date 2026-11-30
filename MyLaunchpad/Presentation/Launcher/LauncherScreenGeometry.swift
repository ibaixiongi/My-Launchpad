import AppKit

@MainActor
protocol LauncherScreenSelecting: AnyObject {
    func screenUnderPointer() -> NSScreen?
}

@MainActor
final class PointerScreenSelector: LauncherScreenSelecting {
    func screenUnderPointer() -> NSScreen? {
        Self.screen(
            containing: NSEvent.mouseLocation,
            from: NSScreen.screens
        ) ?? NSScreen.main ?? NSScreen.screens.first
    }

    static func screen(containing point: NSPoint, from screens: [NSScreen]) -> NSScreen? {
        guard let index = LauncherScreenGeometry.indexOfScreen(
            containing: point,
            frames: screens.map(\.frame)
        ) else {
            return nil
        }
        return screens[index]
    }
}

struct LauncherScreenGeometry: Equatable {
    let screenFrame: NSRect
    let contentSafeFrame: NSRect

    @MainActor
    init(screen: NSScreen) {
        self.init(
            screenFrame: screen.frame,
            visibleFrame: screen.visibleFrame,
            safeAreaInsets: screen.safeAreaInsets
        )
    }

    init(
        screenFrame: NSRect,
        visibleFrame: NSRect,
        safeAreaInsets: NSEdgeInsets
    ) {
        self.screenFrame = screenFrame
        contentSafeFrame = Self.contentSafeFrame(
            screenFrame: screenFrame,
            visibleFrame: visibleFrame,
            safeAreaInsets: safeAreaInsets
        )
    }

    var windowLocalContentSafeFrame: NSRect {
        contentSafeFrame.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    static func indexOfScreen(containing point: NSPoint, frames: [NSRect]) -> Int? {
        frames.firstIndex { NSMouseInRect(point, $0, false) }
    }

    static func contentSafeFrame(
        screenFrame: NSRect,
        visibleFrame: NSRect,
        safeAreaInsets: NSEdgeInsets
    ) -> NSRect {
        let screenVisibleFrame = visibleFrame.intersection(screenFrame)
        let safeAreaFrame = NSRect(
            x: screenFrame.minX + max(0, safeAreaInsets.left),
            y: screenFrame.minY + max(0, safeAreaInsets.bottom),
            width: max(
                0,
                screenFrame.width
                    - max(0, safeAreaInsets.left)
                    - max(0, safeAreaInsets.right)
            ),
            height: max(
                0,
                screenFrame.height
                    - max(0, safeAreaInsets.top)
                    - max(0, safeAreaInsets.bottom)
            )
        )
        let intersection = screenVisibleFrame.intersection(safeAreaFrame)

        if !intersection.isNull, intersection.width > 0, intersection.height > 0 {
            return intersection
        }

        return screenFrame
    }
}
