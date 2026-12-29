import AppKit
import CoreGraphics

/// The hidden custom rail owns no hit-test window. A passive cursor monitor
/// feeds this policy only on displays where the native Dock lease is active.
enum SpatialDockEdgeRevealPolicy {
    static let dwell: TimeInterval = 0.30
    static let retreat: TimeInterval = 0.24
    static let edgeDepth: CGFloat = 3

    static func fullscreenEligible(snapshot: SpatialDockSnapshot, nativeSuppressed: Bool) -> Set<CGDirectDisplayID> {
        // All that edge reveal needs is fresh native desktop topology,
        // not exact window ownership. Unified mode deliberately never
        // asserts authoritativeSpace: its double-checked topology already
        // distinguishes native type-4 fullscreen from other system Spaces.
        guard nativeSuppressed, !snapshot.provisionalSpacePreview, !snapshot.unifiedGeometryPending,
              snapshot.authoritativeSpace || snapshot.unifiedTopology else { return [] }
        return snapshot.fullscreenDisplays.intersection(snapshot.blockedDisplays).filter {
            (snapshot.activeSpaceIDs[$0] ?? 0) != 0
        }
    }

    static func touchesBottom(_ point: CGPoint, of screen: CGRect) -> Bool {
        guard screen.width > 0, screen.height > 0 else { return false }
        return point.x >= screen.minX && point.x < screen.maxX &&
            point.y >= screen.minY && point.y <= screen.minY + edgeDepth
    }

    static func retains(_ point: CGPoint, screen: CGRect, dockFrame: CGRect) -> Bool {
        if touchesBottom(point, of: screen) { return true }
        // Include the glass shadow and a small bridge to the display edge;
        // the pointer can travel naturally from the edge into the icons.
        let band = CGRect(x: dockFrame.minX - 16, y: screen.minY,
                          width: dockFrame.width + 32,
                          height: max(0, dockFrame.maxY - screen.minY + 16))
        return screen.contains(point) && band.contains(point)
    }
}
