import CoreGraphics

/// Work in divider coordinates so the same checks cover all four inner edges.
public struct EdgeResizePlan {
    public let anchor: CGRect
    public let edge: CGPoint
    public let path: [CGPoint]

    public init?(axis: PairAxis, trailing: Bool, current: CGRect, target: CGRect, bounds: CGRect,
                 crossFraction: CGFloat = 0.65) {
        guard (0.2...0.8).contains(crossFraction) else { return nil }
        let from = axis.oriented(current), to = axis.oriented(target)
        let travel = from.width-to.width
        guard from.width.isFinite, from.height.isFinite, travel >= 3, to.width > 100,
              to.height >= 120, abs(from.height-to.height) <= 1 else { return nil }
        let start = CGRect(x:trailing ? to.maxX-from.width : to.minX,
                           y:to.minY,width:from.width,height:from.height)
        anchor = axis.oriented(start)
        let allowed = bounds.insetBy(dx:-1,dy:-1)
        guard allowed.contains(anchor), allowed.contains(target) else { return nil }
        let point = CGPoint(x:trailing ? start.minX+1 : start.maxX-1,
                            y:start.minY+(start.height*crossFraction).rounded())
        edge = axis.oriented(point)
        let sign: CGFloat = trailing ? 1 : -1
        // The first two points engage the system resize threshold.
        path = [CGFloat(2),travel*0.35+2,travel*0.75+2,travel+2,travel+2].map {
            axis.oriented(CGPoint(x:point.x+sign*$0,y:point.y))
        }
    }
}
