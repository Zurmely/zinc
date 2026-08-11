import AppKit

/// Single source of truth for clip-panel default size and resize limits.
enum PanelGeometry {
    static let defaultSize = NSSize(width: 900, height: 560)
    static let minSize = NSSize(width: 560, height: 360)
    static let maxSize = NSSize(width: 1800, height: 1400)

    static let defaultListWidth: CGFloat = 320
    static let minListWidth: CGFloat = 200
    static let maxListWidth: CGFloat = 560

    static let frameAutosaveName = "ZincClipPanel"
    static let listWidthDefaultsKey = "zinc.panel.listWidth"

    /// Screen under the mouse cursor, falling back to main / first available.
    static func screenContainingMouse() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
            ?? NSScreen.main
            ?? NSScreen.screens.first!
    }

    static func centeredFrame(size: NSSize, on screen: NSScreen) -> NSRect {
        let visible = screen.visibleFrame
        let origin = NSPoint(
            x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2 + 40
        )
        return NSRect(origin: origin, size: size)
    }

    /// True when most of `frame` intersects some screen's visible area.
    static func isFrameOnScreen(_ frame: NSRect) -> Bool {
        guard frame.width > 80, frame.height > 80 else { return false }
        return NSScreen.screens.contains { screen in
            screen.visibleFrame.intersection(frame).width > frame.width * 0.4
                && screen.visibleFrame.intersection(frame).height > frame.height * 0.4
        }
    }
}
