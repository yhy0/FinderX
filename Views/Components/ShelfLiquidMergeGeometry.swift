import CoreGraphics
import Foundation

/// Vector geometry for a single water-drop/surface silhouette. All coordinates are in the
/// supplied display space; no NSWindow, pasteboard or file-system side effects.
enum ShelfLiquidMergeGeometry {
    enum Edge: CaseIterable {
        case left, right, bottom, top
        var outward: CGVector {
            switch self {
            case .left: return CGVector(dx: -1, dy: 0)
            case .right: return CGVector(dx: 1, dy: 0)
            case .bottom: return CGVector(dx: 0, dy: -1)
            case .top: return CGVector(dx: 0, dy: 1)
            }
        }
    }

    struct Contact {
        let edge: Edge
        let anchor: CGPoint
        let radius: CGFloat

        func point(outward x: CGFloat, tangent y: CGFloat = 0) -> CGPoint {
            let n = edge.outward
            return CGPoint(x: anchor.x + n.dx * x - n.dy * y,
                           y: anchor.y + n.dy * x + n.dx * y)
        }
    }

    struct Contour {
        let fill: CGPath
        let openOutline: CGPath
        let bellyCenter: CGPoint
        let bellyRadius: CGFloat
        let neckWidth: CGFloat
    }

    /// Choose the nearest usable side, avoiding rounded corners and insufficient screen space.
    /// When the shelf hugs a display edge, prefer another edge rather than clip the droplet.
    static func contact(shelf: CGRect, display: CGRect, origin: CGPoint,
                        preferred: Edge? = nil, radius requestedRadius: CGFloat = 27) -> Contact? {
        guard !shelf.isEmpty, !display.isEmpty, requestedRadius > 0 else { return nil }
        let candidates: [(Contact, CGFloat)] = Edge.allCases.compactMap { edge in
            let vertical = edge == .left || edge == .right
            let sideLength = vertical ? shelf.height : shelf.width
            let free: CGFloat
            switch edge {
            case .left: free = shelf.minX - display.minX
            case .right: free = display.maxX - shelf.maxX
            case .bottom: free = shelf.minY - display.minY
            case .top: free = display.maxY - shelf.maxY
            }
            // 2 radii of exterior extent and room for the bridge's tangential shoulder.
            let radius = min(requestedRadius, max(0, (free - 2) / 2), sideLength * 0.22)
            guard radius >= 8 else { return nil }
            let cornerInset = min(sideLength / 2, max(16, radius + 6))
            let low = max((vertical ? shelf.minY : shelf.minX) + cornerInset,
                          (vertical ? display.minY : display.minX) + radius + 2)
            let high = min((vertical ? shelf.maxY : shelf.maxX) - cornerInset,
                           (vertical ? display.maxY : display.maxX) - radius - 2)
            guard low <= high else { return nil }
            let coordinate = min(max(vertical ? origin.y : origin.x, low), high)
            let anchor: CGPoint
            switch edge {
            case .left: anchor = CGPoint(x: shelf.minX, y: coordinate)
            case .right: anchor = CGPoint(x: shelf.maxX, y: coordinate)
            case .bottom: anchor = CGPoint(x: coordinate, y: shelf.minY)
            case .top: anchor = CGPoint(x: coordinate, y: shelf.maxY)
            }
            let distance = hypot(anchor.x - origin.x, anchor.y - origin.y)
            let penalty = (requestedRadius - radius) * 4
            let score = distance + penalty + (preferred == nil || preferred == edge ? 0 : 1_000)
            return (Contact(edge: edge, anchor: anchor, radius: radius), score)
        }
        return candidates.min { $0.1 < $1.1 }?.0
    }

    /// At first contact the drop has an almost circular belly and a narrow liquid neck; the
    /// neck broadens as the belly gives up volume and both contract back to the surface.
    /// The open outline deliberately omits the closing edge inside the panel (no seam).
    static func contour(contact: Contact, progress: CGFloat) -> Contour {
        let p = min(1, max(0, progress))
        let rest = 1 - p
        let eased = p * p * (3 - 2 * p)
        let radius = contact.radius
        let belly = radius * pow(rest, 0.8)
        let center = max(0, radius * (1 - eased) - (radius - belly) * 0.3)
        let neck = radius * (0.035 + 0.56 * sin(.pi * p)) * pow(rest, 0.7)
        let shoulder = belly * 0.5522847498
        let seamInset: CGFloat = 1.5 * rest
        let point = contact.point(outward:tangent:)
        let outline = CGMutablePath()
        outline.move(to: point(-seamInset, neck))
        outline.addCurve(to: point(center, belly),
                         control1: point(-seamInset, neck + belly * 0.36),
                         control2: point(max(0, center - belly * 0.96), belly))
        outline.addCurve(to: point(center + belly, 0),
                         control1: point(center + shoulder, belly),
                         control2: point(center + belly, shoulder))
        outline.addCurve(to: point(center, -belly),
                         control1: point(center + belly, -shoulder),
                         control2: point(center + shoulder, -belly))
        outline.addCurve(to: point(-seamInset, -neck),
                         control1: point(max(0, center - belly * 0.96), -belly),
                         control2: point(-seamInset, -neck - belly * 0.36))
        let fill = CGMutablePath()
        fill.addPath(outline)
        fill.closeSubpath()
        return Contour(fill: fill, openOutline: outline, bellyCenter: point(center, 0),
                       bellyRadius: belly, neckWidth: neck)
    }
}
