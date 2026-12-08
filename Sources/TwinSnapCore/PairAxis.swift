import CoreGraphics

/// The resize math uses X for the direction of travel. Transposition reuses it for stacked windows.
public enum PairAxis: String, CaseIterable {
    case sideBySide
    case stacked

    public func oriented(_ rect: CGRect) -> CGRect {
        switch self {
        case .sideBySide: return rect
        case .stacked: return CGRect(x: rect.minY, y: rect.minX, width: rect.height, height: rect.width)
        }
    }

    public func oriented(_ point: CGPoint) -> CGPoint {
        self == .sideBySide ? point : CGPoint(x: point.y, y: point.x)
    }

    public func position(_ point: CGPoint) -> CGFloat {
        self == .sideBySide ? point.x : point.y
    }

    public func isAdjacent(_ first: CGRect, _ second: CGRect, maximumGap: CGFloat) -> Bool {
        boundary(first, second, maximumGap: maximumGap) != nil
    }

    public func isEvenSplit(_ first: CGRect, _ second: CGRect) -> Bool {
        // An odd number of usable points gives one window an extra point.
        abs(oriented(first).width-oriented(second).width) <= 1
    }

    public func boundary(_ first: CGRect, _ second: CGRect, maximumGap: CGFloat) -> PairBoundary? {
        let a = oriented(first), b = oriented(second)
        let gap = b.minX-a.maxX
        let start = max(a.minY,b.minY), end = min(a.maxY,b.maxY)
        let shorterSide = min(a.height,b.height)
        // Mixed apps and tilers can leave small offsets. Still require two
        // nearly matching edges, so full-height and quarter windows don't link.
        let tolerance = min(32, max(6, shorterSide*0.08))
        guard a.width > 100, b.width > 100, end-start >= 70,
              abs(a.minY-b.minY) <= tolerance, abs(a.maxY-b.maxY) <= tolerance,
              gap >= -12, gap <= maximumGap else { return nil }
        let inset = max(12, 4-gap)
        return PairBoundary(axis:self, center:(start+end)/2, extent:end-start,
                            firstProbe:a.maxX-inset, secondProbe:b.minX+inset)
    }
}

public struct PairBoundary {
    private let axis: PairAxis
    public let center: CGFloat
    public let extent: CGFloat
    private let firstProbe: CGFloat
    private let secondProbe: CGFloat

    fileprivate init(axis: PairAxis, center: CGFloat, extent: CGFloat, firstProbe: CGFloat, secondProbe: CGFloat) {
        self.axis = axis
        self.center = center
        self.extent = extent
        self.firstProbe = firstProbe
        self.secondProbe = secondProbe
    }

    public static func maximumGap(configured: CGFloat) -> CGFloat { max(16,configured+4) }

    public func handleLength(preferred: CGFloat) -> CGFloat { min(preferred,extent-24) }

    /// Use the closest exposed spot to the midpoint without drawing over a covering window.
    public func handleCenter(length: CGFloat, exposed: (CGPoint, CGPoint) -> Bool) -> CGFloat? {
        let half = length/2
        let room = max(0,extent/2-half-8)
        for fraction: CGFloat in [0, -0.35, 0.35, -0.70, 0.70, -1, 1] {
            let position = center+room*fraction
            let clear = [position,position-half+2,position+half-2].allSatisfy { cross in
                exposed(axis.oriented(CGPoint(x:firstProbe,y:cross)),axis.oriented(CGPoint(x:secondProbe,y:cross)))
            }
            if clear { return position }
        }
        return nil
    }
}
