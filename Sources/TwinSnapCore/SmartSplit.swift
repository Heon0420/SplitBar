import Foundation

/// Indices and targets are always in left-to-right order.
public struct SmartSplit {
    public let indices: [Int]
    public let targets: [CGRect]

    public init?(frames: [CGRect], focused: Int?, screen: CGRect, gap: CGFloat, margin: CGFloat) {
        let area = screen.insetBy(dx:margin,dy:margin)
        guard frames.count >= 2, area.width > gap+2, area.height > 0 else { return nil }
        let tolerance: CGFloat = 12
        func anchoredLeft(_ rect: CGRect) -> Bool? {
            let left = min(abs(rect.minX-screen.minX),abs(rect.minX-area.minX)) <= tolerance
            let right = min(abs(rect.maxX-screen.maxX),abs(rect.maxX-area.maxX)) <= tolerance
            guard left != right, rect.width > 0, rect.width < area.width-gap-1,
                  rect.intersection(area).height >= area.height * 0.65,
                  rect.minY >= screen.minY-tolerance, rect.maxY <= screen.maxY+tolerance else { return nil }
            return left
        }
        let anchors = frames.indices.filter { anchoredLeft(frames[$0]) != nil }
        guard anchors.count == 1, let anchor = anchors.first, let left = anchoredLeft(frames[anchor]) else { return nil }
        let other: Int
        if frames.count == 2 { other = 1-anchor }
        else if let focused, frames.indices.contains(focused), focused != anchor { other = focused }
        else {
            let full = frames.indices.filter { $0 != anchor && frames[$0].intersection(area).width >= area.width-tolerance &&
                frames[$0].intersection(area).height >= area.height-tolerance }
            guard focused == anchor, full.count == 1, let index = full.first else { return nil }
            other = index
        }
        indices = left ? [anchor,other] : [other,anchor]
        let width = frames[anchor].width
        let first = left ? width : area.width-gap-width
        targets = [CGRect(x:area.minX,y:area.minY,width:first,height:area.height),
                   CGRect(x:area.minX+first+gap,y:area.minY,width:area.width-first-gap,height:area.height)]
    }
}

/// Use a wider exit region to avoid flicker when the pointer skims the seam.
public struct DividerVisibility {
    private var lastNear: TimeInterval?
    public init() {}
    public mutating func visible(pointer: CGPoint, boundary: CGRect, now: TimeInterval,
                                 presented: Bool, interacting: Bool) -> Bool {
        let distance: CGFloat = presented ? 36 : 20
        if interacting || boundary.insetBy(dx:-distance,dy:-distance).contains(pointer) {
            lastNear = now
            return true
        }
        return presented && lastNear.map { now-$0 < 0.32 } == true
    }
}
