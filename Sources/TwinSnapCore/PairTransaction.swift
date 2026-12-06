import CoreGraphics
import Foundation

public enum PairTransaction {
    public struct Limits {
        public var leading: CGFloat
        public var trailing: CGFloat

        public init(leading: CGFloat = 0, trailing: CGFloat = 0) {
            self.leading = leading
            self.trailing = trailing
        }

        public func limitingWindow(for divider: CGFloat, in outer: CGRect, gap: CGFloat, axis: PairAxis) -> Int? {
            let span = axis.oriented(outer)
            if leading > 0, divider < span.minX + leading + gap/2 - 1 { return 0 }
            if trailing > 0, divider > span.maxX - trailing - gap/2 + 1 { return 1 }
            return nil
        }
    }

    /// AX writes are not atomic. Read back both windows, reconcile app-enforced minimums,
    /// and roll both back if either refuses to form a valid pair.
    public static func apply(outer: CGRect, divider: CGFloat, gap: CGFloat, leftMin: CGFloat, rightMin: CGFloat,
                             axis: PairAxis = .sideBySide,
                             read: (Int) -> CGRect?, write: (Int, CGRect) -> Bool) -> Bool {
        var limits = Limits()
        return apply(outer:outer,divider:divider,gap:gap,leftMin:leftMin,rightMin:rightMin,axis:axis,limits:&limits,read:read,write:write)
    }

    public static func apply(outer: CGRect, divider: CGFloat, gap: CGFloat, leftMin: CGFloat, rightMin: CGFloat,
                             axis: PairAxis, limits: inout Limits, read: (Int) -> CGRect?, write: (Int, CGRect) -> Bool,
                             shrink: ((Int, CGSize) -> Void)? = nil) -> Bool {
        let readOriented: (Int) -> CGRect? = { read($0).map(axis.oriented) }
        let writeOriented: (Int, CGRect) -> Bool = { write($0, axis.oriented($1)) }
        let shrinkOriented = shrink.map { operation in
            { (index: Int, frame: CGRect) in operation(index,axis.oriented(frame).size) }
        }
        return resize(outer: axis.oriented(outer), divider: divider, gap: gap,
                      leftMin: leftMin, rightMin: rightMin, limits:&limits,read:readOriented,write:writeOriented,shrink:shrinkOriented)
    }

    private static func resize(outer: CGRect, divider: CGFloat, gap: CGFloat, leftMin: CGFloat, rightMin: CGFloat,
                               limits: inout Limits, read: (Int) -> CGRect?, write: (Int, CGRect) -> Bool,
                               shrink: ((Int, CGRect) -> Void)?) -> Bool {
        guard let oldLeft = read(0), let oldRight = read(1) else { return false }
        let originals = [oldLeft,oldRight]
        for _ in 0..<3 {
            guard var frames = Geometry.pairFrames(outer:outer,divider:divider,gap:gap,
                                                    leftMin:max(leftMin,limits.leading),rightMin:max(rightMin,limits.trailing)) else { break }
            // Keep the position and size perpendicular to the drag for each window.
            frames.0.origin.y = oldLeft.minY
            frames.0.size.height = oldLeft.height
            frames.1.origin.y = oldRight.minY
            frames.1.size.height = oldRight.height
            let targets = [frames.0,frames.1]
            guard let left = read(0), let right = read(1) else { break }
            let current = [left,right]
            let first = targets[0].width < left.width ? 0 : 1
            let second = 1 - first
            if !Geometry.approximately(current[first],targets[first],tolerance:0.5) {
                // A size-only request lets us learn the limit before moving either edge.
                if let shrink, targets[first].width < current[first].width - 0.5 {
                    shrink(first,targets[first])
                } else if !write(first,targets[first]) { break }
                guard let actual = read(first) else { break }
                if actual.width > targets[first].width + 2 {
                    if first == 0 { limits.leading = max(limits.leading,actual.width) }
                    else { limits.trailing = max(limits.trailing,actual.width) }
                    continue
                }
                if !Geometry.approximately(actual,targets[first],tolerance:0.5), !write(first,targets[first]) { break }
            }
            if !Geometry.approximately(current[second],targets[second],tolerance:0.5), !write(second,targets[second]) { break }
            if let a = read(0), let b = read(1),
               Geometry.approximately(a,targets[0],tolerance:2), Geometry.approximately(b,targets[1],tolerance:2) { return true }
            break
        }
        for (index, original) in originals.enumerated() where read(index).map({ !Geometry.approximately($0,original,tolerance:0.5) }) ?? false {
            _ = write(index,original)
        }
        return false
    }


    public static func swap(read: (Int) -> CGRect?, write: (Int, CGRect) -> Bool) -> Bool {
        guard let first = read(0), let second = read(1) else { return false }
        return PairSwap(first: first, second: second).commit(read: read, write: write)
    }

    public static func balance(axis: PairAxis, maximumGap: CGFloat, read: (Int) -> CGRect?,
                               write: (Int, CGRect) -> Bool) -> Bool {
        guard let first = read(0), let second = read(1),
              let plan = PairBalance(first:first,second:second,axis:axis,maximumGap:maximumGap) else { return false }
        return plan.commit(read:read,write:write)
    }
}

/// Keeps the outside edges and gap from before the animation, even if an app clamps its size mid-flight.
public struct PairBalance {
    public let first: FrameTransition
    public let second: FrameTransition
    private let axis: PairAxis
    private let outer: CGRect
    private let gap: CGFloat
    private let minimum: CGFloat = 160

    public init?(first a: CGRect, second b: CGRect, axis: PairAxis, maximumGap: CGFloat) {
        guard axis.isAdjacent(a,b,maximumGap:maximumGap) else { return nil }
        self.axis = axis
        outer = a.union(b)
        let leading = axis.oriented(a), trailing = axis.oriented(b)
        gap = max(0,trailing.minX-leading.maxX)
        let span = axis.oriented(outer)
        guard var (left,right) = Geometry.pairFrames(outer:span,divider:span.midX,gap:gap,
                                                      leftMin:minimum,rightMin:minimum) else { return nil }
        left.origin.y = leading.minY
        left.size.height = leading.height
        right.origin.y = trailing.minY
        right.size.height = trailing.height
        first = FrameTransition(from:a,to:axis.oriented(left))
        second = FrameTransition(from:b,to:axis.oriented(right))
    }

    public func commit(read: (Int) -> CGRect?, write: (Int, CGRect) -> Bool) -> Bool {
        let settled = PairTransaction.apply(outer:outer,divider:axis.oriented(outer).midX,gap:gap,
                                            leftMin:minimum,rightMin:minimum,axis:axis,read:read,write:write)
        if !settled {
            _ = write(0,first.from)
            _ = write(1,second.from)
        }
        return settled
    }
}

/// Retains the original slots across intermediate animation frames and rollback.
public struct PairSwap {
    public let first: CGRect
    public let second: CGRect
    public init(first: CGRect, second: CGRect) {
        self.first = first
        self.second = second
    }

    public func frames(at progress: CGFloat) -> (CGRect, CGRect) {
        (FrameTransition(from:first,to:second,curve:.quick).frame(at:progress),
         FrameTransition(from:second,to:first,curve:.quick).frame(at:progress))
    }

    public func commit(read: (Int) -> CGRect?, write: (Int, CGRect) -> Bool) -> Bool {
        if write(0,second), write(1,first),
           let actualFirst = read(0), let actualSecond = read(1),
           Geometry.approximately(actualFirst, second, tolerance: 2),
           Geometry.approximately(actualSecond, first, tolerance: 2) { return true }
        restore(write:write)
        return false
    }

    public func restore(write: (Int, CGRect) -> Bool) {
        _ = write(0, first)
        _ = write(1, second)
    }
}

public struct FrameTransition {
    public enum Curve { case smooth, quick, continuation }
    public let from: CGRect
    public let to: CGRect
    public let curve: Curve

    public init(from: CGRect, to: CGRect, curve: Curve = .smooth) {
        self.from = from
        self.to = to
        self.curve = curve
    }

    public func frame(at progress: CGFloat) -> CGRect {
        let t = min(max(progress,0),1)
        let t2 = t*t
        let eased: CGFloat
        switch curve {
        case .smooth:
            eased = t2*t*(10+t*(-15+6*t))
        case .quick:
            // Concentrate the speed through the middle, leaving both ends flat.
            eased = t2*t2*t*(126+t*(-420+t*(540+t*(-315+70*t))))
        case .continuation:
            // The window was already moving when its target changed.
            eased = t*(2-t)
        }
        func blend(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a+(b-a)*eased }
        return CGRect(x:blend(from.minX,to.minX),y:blend(from.minY,to.minY),
                      width:blend(from.width,to.width),height:blend(from.height,to.height))
    }
}
