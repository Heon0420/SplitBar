import CoreGraphics

public struct LinkedDivider {
    public let axis: PairAxis
    public let leading: [Int]
    public let trailing: [Int]
    public let position: CGFloat
    public let cross: ClosedRange<CGFloat>
    public var members: [Int] { (leading + trailing).sorted() }

    private struct Edge {
        let leading: Int
        let trailing: Int
        let position: CGFloat
        let cross: ClosedRange<CGFloat>
    }

    /// An edge is eligible only after the caller checks visibility on both sides.
    public static func detect(in frames: [CGRect], axis: PairAxis, maximumGap: CGFloat,
                              exposed: (Int, Int, CGPoint, CGPoint) -> Bool) -> [LinkedDivider] {
        let oriented = frames.map(axis.oriented)
        let alignmentTolerance = min(8,max(4,maximumGap/2))
        var edges: [Edge] = []
        for (i, a) in oriented.enumerated() {
            for (j, b) in oriented.enumerated() where i != j {
                let gap = b.minX - a.maxX
                let start = max(a.minY,b.minY), end = min(a.maxY,b.maxY)
                guard (-6...maximumGap).contains(gap), a.width > 100, b.width > 100, end-start >= 70 else { continue }
                let center = (start+end)/2
                guard [center, start+12, end-12].contains(where: { cross in
                    exposed(i,j,axis.oriented(CGPoint(x:a.maxX-10,y:cross)),
                            axis.oriented(CGPoint(x:b.minX+10,y:cross)))
                }) else { continue }
                edges.append(Edge(leading:i,trailing:j,position:(a.maxX+b.minX)/2,cross:start...end))
            }
        }
        var output: [LinkedDivider] = []
        while let seed = edges.popLast() {
            var cluster = [seed]
            var low = seed.cross.lowerBound, high = seed.cross.upperBound
            var changed = true
            while changed {
                changed = false
                for index in edges.indices.reversed() {
                    let edge = edges[index]
                    guard abs(edge.position-seed.position) <= alignmentTolerance,
                          edge.cross.lowerBound <= high+maximumGap,
                          edge.cross.upperBound >= low-maximumGap,
                          cluster.allSatisfy({ candidate in
                              abs(oriented[edge.leading].maxX-oriented[candidate.leading].maxX) <= alignmentTolerance &&
                              abs(oriented[edge.trailing].minX-oriented[candidate.trailing].minX) <= alignmentTolerance
                          }) else { continue }
                    cluster.append(edges.remove(at:index))
                    low = min(low,edge.cross.lowerBound)
                    high = max(high,edge.cross.upperBound)
                    changed = true
                }
            }
            let leading = Set(cluster.map(\.leading)).sorted()
            let trailing = Set(cluster.map(\.trailing)).sorted()
            // Every member's edge must be covered by adjacent windows. Resizing a partial
            // edge could move a window into an untracked neighbor or an occluded tile.
            let fullyCovered = (leading+trailing).allSatisfy { index in
                let rect = oriented[index]
                let spans = cluster.filter { $0.leading == index || $0.trailing == index }
                    .map(\.cross).sorted { $0.lowerBound < $1.lowerBound }
                var end = rect.minY
                for span in spans {
                    guard span.lowerBound <= end+maximumGap else { return false }
                    end = max(end,span.upperBound)
                }
                return end >= rect.maxY-maximumGap
            }
            guard fullyCovered, leading.count+trailing.count > 2 else { continue }
            guard let center = gapCenter(leading:leading.map { frames[$0] },
                                         trailing:trailing.map { frames[$0] },axis:axis) else { continue }
            output.append(LinkedDivider(axis:axis,leading:leading,trailing:trailing,
                                        position:center,cross:low...high))
        }
        return output
    }

    /// Center the shared boundary between the nearest edges of both sides.
    /// Averaging individual seams puts it off-center when one tile is inset.
    public static func gapCenter(leading: [CGRect], trailing: [CGRect], axis: PairAxis) -> CGFloat? {
        guard let end = leading.map({ axis.oriented($0).maxX }).max(),
              let start = trailing.map({ axis.oriented($0).minX }).min() else { return nil }
        return (end + start) / 2
    }

    public func intersection(with other: LinkedDivider, tolerance: CGFloat) -> CGPoint? {
        guard axis != other.axis, !Set(members).isDisjoint(with:other.members) else { return nil }
        return Self.intersection(axis:axis,position:position,cross:cross,
                                 otherPosition:other.position,otherCross:other.cross,tolerance:tolerance)
    }

    public static func intersection(axis: PairAxis, position: CGFloat, cross: ClosedRange<CGFloat>,
                                    otherPosition: CGFloat, otherCross: ClosedRange<CGFloat>, tolerance: CGFloat) -> CGPoint? {
        guard otherPosition >= cross.lowerBound-tolerance, otherPosition <= cross.upperBound+tolerance,
              position >= otherCross.lowerBound-tolerance, position <= otherCross.upperBound+tolerance else { return nil }
        return axis.oriented(CGPoint(x:position,y:otherPosition))
    }

    /// Each arm of a shared boundary gets a handle centered in its own span.
    /// Cuts next to an endpoint (the short side of a T) reserve room for the dot.
    public static func handlePositions(in cross: ClosedRange<CGFloat>, junctions: [CGFloat],
                                       preferredLength: CGFloat, junctionClearance: CGFloat = 15,
                                       exposed: (CGFloat, CGFloat) -> Bool) -> [(center: CGFloat, length: CGFloat)] {
        let cuts = junctions.filter { cross.lowerBound < $0 && $0 < cross.upperBound }.sorted()
        let edges = [cross.lowerBound]+cuts+[cross.upperBound]
        return zip(edges,edges.dropFirst()).compactMap { start,end in
            let startJunction = junctions.filter { abs($0-start) < junctionClearance }.max()
            let endJunction = junctions.filter { abs($0-end) < junctionClearance }.min()
            let low = startJunction.map { max(start+8,$0+junctionClearance) } ?? start+8
            let high = endJunction.map { min(end-8,$0-junctionClearance) } ?? end-8
            let length = min(preferredLength,high-low)
            guard length >= 22 else { return nil }
            let first = low+length/2, last = high-length/2
            let midpoint = min(max((start+end)/2,first),last)
            let candidates = [midpoint,first,last] + [0.25,0.75,0.125,0.875].map { first+(last-first)*$0 }
            guard let center = candidates.sorted(by:{ abs($0-midpoint) < abs($1-midpoint) })
                .first(where:{ exposed($0,length) }) else { return nil }
            return (center,length)
        }
    }

    public static func percentage(_ leading: CGFloat, _ trailing: CGFloat) -> Int {
        guard leading+trailing > 0 else { return 50 }
        return Int((100*leading/(leading+trailing)).rounded())
    }

    /// Delta moves the shared edges while preserving each window's original gap and far edge.
    public static func delta(request: CGFloat, leading: [(span: CGFloat, minimum: CGFloat)],
                             trailing: [(span: CGFloat, minimum: CGFloat)]) -> CGFloat? {
        guard let low = leading.map({ $0.minimum-$0.span }).max(),
              let high = trailing.map({ $0.span-$0.minimum }).min(), low <= high else { return nil }
        return min(max(request,low),high)
    }

    public static func resized(_ frame: CGRect, along axis: PairAxis, by delta: CGFloat, leading: Bool) -> CGRect {
        var rect = axis.oriented(frame)
        if leading { rect.size.width += delta }
        else { rect.origin.x += delta; rect.size.width -= delta }
        return axis.oriented(rect)
    }

    public static func rotated(_ first: CGRect, _ second: CGRect, from axis: PairAxis,
                               minimums: (CGSize, CGSize), within bounds: CGRect? = nil) -> (CGRect, CGRect)? {
        let target: PairAxis = axis == .sideBySide ? .stacked : .sideBySide
        let a = axis.oriented(first), b = axis.oriented(second)
        let gap = max(0,b.minX-a.maxX)
        let union = first.union(second)
        let usable = bounds.map { Geometry.clamp(union,to:$0) } ?? union
        let area = target.oriented(usable)
        let fraction = a.width/(a.width+b.width)
        let minA = target.oriented(CGRect(origin:.zero,size:minimums.0))
        let minB = target.oriented(CGRect(origin:.zero,size:minimums.1))
        guard area.height >= max(minA.height,minB.height),
              let frames = Geometry.pairFrames(outer:area,divider:area.minX+(area.width-gap)*fraction+gap/2,
                                               gap:gap,leftMin:max(1,minA.width),rightMin:max(1,minB.width)) else { return nil }
        return (target.oriented(frames.0),target.oriented(frames.1))
    }
}
