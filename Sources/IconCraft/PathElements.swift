import CoreGraphics

/// A path's elements copied out of CoreGraphics' callback into plain values, so callers can loop over them directly.
/// (Newer compilers type-check a `switch` inside `CGPath.applyWithBlock` poorly; this keeps that closure trivial.)
struct PathElement {
    let type: CGPathElementType
    let points: [CGPoint]
}

enum PathElements {
    static func of(_ path: CGPath) -> [PathElement] {
        var out: [PathElement] = []
        path.applyWithBlock { (e: UnsafePointer<CGPathElement>) in
            let p: UnsafeMutablePointer<CGPoint> = e.pointee.points
            let t: CGPathElementType = e.pointee.type
            var pts: [CGPoint] = []
            switch t {
            case .moveToPoint, .addLineToPoint:
                pts = [p[0]]
            case .addQuadCurveToPoint:
                pts = [p[0], p[1]]
            case .addCurveToPoint:
                pts = [p[0], p[1], p[2]]
            case .closeSubpath:
                pts = []
            @unknown default:
                pts = []
            }
            out.append(PathElement(type: t, points: pts))
        }
        return out
    }
}
