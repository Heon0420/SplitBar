import CoreGraphics
import Foundation

/// An unchanged read can be a delayed AX reply or a rejected request. A
/// minimum needs positive evidence that the app shrank to an intermediate size.
public enum ResizeEvidence {
    public static func minimum(requested: CGFloat, before: CGFloat, actual: CGFloat) -> CGFloat? {
        guard actual > requested+2, actual < before-1 else { return nil }
        return actual
    }
}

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
                             axis: PairAxis, limits: inout Limits, previous: (CGRect, CGRect)? = nil, read: (Int) -> CGRect?, write: (Int, CGRect) -> Bool,
                             shrink: ((Int, CGSize) -> Void)? = nil) -> Bool {
        let readOriented: (Int) -> CGRect? = { read($0).map(axis.oriented) }
        let writeOriented: (Int, CGRect) -> Bool = { write($0, axis.oriented($1)) }
        let shrinkOriented = shrink.map { operation in
            { (index: Int, frame: CGRect) in operation(index,axis.oriented(frame).size) }
        }
        return resize(outer: axis.oriented(outer), divider: divider, gap: gap,
                      leftMin: leftMin, rightMin: rightMin, limits:&limits,previous:previous.map { (axis.oriented($0.0),axis.oriented($0.1)) },read:readOriented,write:writeOriented,shrink:shrinkOriented)
    }

    private static func resize(outer: CGRect, divider: CGFloat, gap: CGFloat, leftMin: CGFloat, rightMin: CGFloat,
                               limits: inout Limits, previous: (CGRect,CGRect)?, read: (Int) -> CGRect?, write: (Int, CGRect) -> Bool,
                               shrink: ((Int, CGRect) -> Void)?) -> Bool {
        guard let oldLeft = previous?.0 ?? read(0), let oldRight = previous?.1 ?? read(1) else { return false }
        let originals = [oldLeft,oldRight]
        var current = originals
        var touched = Set<Int>()
        for _ in 0..<3 {
            guard var frames = Geometry.pairFrames(outer:outer,divider:divider,gap:gap,
                                                    leftMin:max(leftMin,limits.leading),rightMin:max(rightMin,limits.trailing)) else { break }
            // Keep the position and size perpendicular to the drag for each window.
            frames.0.origin.y = oldLeft.minY
            frames.0.size.height = oldLeft.height
            frames.1.origin.y = oldRight.minY
            frames.1.size.height = oldRight.height
            let targets = [frames.0,frames.1]
            let first = targets[0].width < current[0].width ? 0 : 1
            let second = 1-first
            let target = targets[first]
            if !Geometry.approximately(current[first],target,tolerance:1) {
                let previous = current[first]
                touched.insert(first)
                let probe = target.width < previous.width-0.5 ? shrink : nil
                if let probe { probe(first,target) }
                else { _ = write(first,target) }
                guard var actual = read(first) else { break }
                if actual.width > target.width+2 {
                    let initial = ResizeEvidence.minimum(requested:target.width,before:previous.width,actual:actual.width)
                    if let probe, initial != nil { probe(first,target) }
                    else { _ = write(first,target) }
                    guard let reply = read(first) else { break }
                    actual = reply
                    current[first] = actual
                    if let initial, abs(actual.width-initial) <= 1,
                       let minimum = ResizeEvidence.minimum(requested:target.width,before:previous.width,actual:actual.width) {
                        if first == 0 { limits.leading = max(limits.leading,minimum) }
                        else { limits.trailing = max(limits.trailing,minimum) }
                        continue
                    }
                    guard abs(actual.width-target.width) <= 2 else { break }
                }
                if !Geometry.approximately(actual,target,tolerance:2) {
                    _ = write(first,target)
                    guard let positioned = read(first) else { break }
                    actual = positioned
                }
                guard Geometry.approximately(actual,target,tolerance:2) else { break }
                current[first] = actual
            }
            if !Geometry.approximately(current[second],targets[second],tolerance:1) {
                touched.insert(second)
                _ = write(second,targets[second])
                guard let actual = read(second), Geometry.approximately(actual,targets[second],tolerance:2) else { break }
                current[second] = actual
            }
            return true
        }
        for index in touched.sorted().reversed() where read(index).map({ !Geometry.approximately($0,originals[index],tolerance:1) }) ?? false {
            _ = write(index,originals[index])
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
        var limits = PairTransaction.Limits()
        let settled = PairTransaction.apply(outer:outer,divider:axis.oriented(outer).midX,gap:gap,
                                            leftMin:minimum,rightMin:minimum,axis:axis,
                                            limits:&limits,previous:(first.from,second.from),read:read,write:write)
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
    public let axis: PairAxis?

    /// Already adjacent windows are proof that these two spans fit. Keep each
    /// app's live size, including sizes that an AX size write would invalidate.
    public var positionOnlyTargets: [CGRect]? {
        guard let axis else { return nil }
        let a = axis.oriented(first), b = axis.oriented(second)
        guard a.maxX <= b.minX, abs(a.minY-b.minY) <= 2, abs(a.maxY-b.maxY) <= 2 else { return nil }
        var movedA = a, movedB = b
        movedA.origin.x = b.maxX-a.width
        movedB.origin.x = a.minX
        return [axis.oriented(movedA),axis.oriented(movedB)]
    }

    public init(first: CGRect, second: CGRect, axis: PairAxis? = nil) {
        self.first = first
        self.second = second
        self.axis = axis
    }

    public func frames(at progress: CGFloat) -> (CGRect, CGRect) {
        (FrameTransition(from:first,to:second,curve:.quick).frame(at:progress),
         FrameTransition(from:second,to:first,curve:.quick).frame(at:progress))
    }

    public func commit(read: (Int) -> CGRect?, write: (Int, CGRect) -> Bool) -> Bool {
        var targets = [second,first]
        var limits = [CGFloat(1),CGFloat(1)]
        for _ in 0..<3 {
            let writes = [write(0,targets[0]),write(1,targets[1])]
            guard let actualFirst = read(0), let actualSecond = read(1) else { break }
            let actual = [actualFirst,actualSecond]
            let overlap = actualFirst.intersects(actualSecond)
            let exact = zip(actual,targets).allSatisfy { Geometry.approximately($0,$1,tolerance:2) }
            let grid = axis != nil && zip(actual,targets).allSatisfy {
                GroupLayout.acceptsGridSnap($0,target:$1)
            }
            if (axis != nil || writes.allSatisfy({ $0 })), !overlap, exact || grid { return true }
            guard let axis else { break }
            let leading = axis.oriented(first), trailing = axis.oriented(second)
            let outer = leading.union(trailing)
            let gap = max(0,trailing.minX-leading.maxX)
            for index in actual.indices {
                let received = axis.oriented(actual[index])
                let target = axis.oriented(targets[index])
                // Use the width after the window has reached its new slot.
                let expectedEdge = index == 0 ? target.maxX : target.minX
                let receivedEdge = index == 0 ? received.maxX : received.minX
                let reachedSlot = abs(received.minX-target.minX) <= 3 || abs(receivedEdge-expectedEdge) <= 3
                if reachedSlot && received.width > target.width+0.5 {
                    limits[index] = max(limits[index],received.width)
                }
            }
            guard var (left,right) = Geometry.pairFrames(outer:outer,divider:(leading.maxX+trailing.minX)/2,gap:gap,
                                                        leftMin:limits[1],rightMin:limits[0]) else { break }
            left.origin.y = leading.minY
            left.size.height = leading.height
            right.origin.y = trailing.minY
            right.size.height = trailing.height
            let fitted = [axis.oriented(right),axis.oriented(left)]
            guard fitted != targets else { break }
            targets = fitted
        }
        restore(write:write)
        return false
    }

    public func restore(write: (Int, CGRect) -> Bool) {
        _ = write(0, first)
        _ = write(1, second)
    }
}

/// Pace size-changing AX frames to avoid saturating target app layout queues on
/// 120Hz displays while keeping position-only motion at full refresh rate.
public struct MotionPacing {
    private let resizes: Bool
    private var lastWriteStart: Double?
    private var lastWriteEnd: Double?
    private var lastWriteDuration: Double = 0

    public init(resizes: Bool) { self.resizes = resizes }

    public func shouldWrite(at now: Double) -> Bool {
        guard resizes, let start = lastWriteStart else { return true }
        // Two refreshes at 144Hz take about 13.89ms.
        if now - start < 0.013 { return false }
        if let end = lastWriteEnd, lastWriteDuration > 0.012, lastWriteDuration < 0.014 {
            let cooldown = min(0.012, lastWriteDuration * 0.35)
            if now - end < cooldown { return false }
        }
        return true
    }

    public mutating func record(start: Double, end: Double) {
        lastWriteStart = start
        lastWriteEnd = end
        lastWriteDuration = max(0, end - start)
    }
}

public struct FrameTransition {
    public enum Curve { case smooth, quick, continuation, decelerate }
    public let from: CGRect
    public let to: CGRect
    public let curve: Curve

    public init(from: CGRect, to: CGRect, curve: Curve = .smooth) {
        self.from = from
        self.to = to
        self.curve = curve
    }

    /// Quantize shared edges consistently. Rounding size separately from
    /// origin can cause a stationary edge to wobble by one point.
    public func displayFrame(at progress: CGFloat) -> CGRect {
        let f = frame(at:progress)
        // Round ties consistently on either side of the display origin.
        func point(_ value: CGFloat) -> CGFloat { (value+0.5).rounded(.down) }
        let x = point(f.minX), y = point(f.minY)
        return CGRect(x:x,y:y,width:point(f.maxX)-x,height:point(f.maxY)-y)
    }

    public func frame(at progress: CGFloat) -> CGRect {
        let t = min(max(progress,0),1)
        let t2 = t*t
        let eased: CGFloat
        switch curve {
        case .smooth:
            eased = t2*t*(10+t*(-15+6*t))
        case .quick:
            // Keep a brisk swap with less peak speed and less time at rest.
            eased = t2*t2*(35+t*(-84+t*(70-20*t)))
        case .continuation:
            // The window was already moving when its target changed.
            eased = t*(2-t)
        case .decelerate:
            let inverse = 1-t
            eased = 1-inverse*inverse*inverse
        }
        func blend(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a+(b-a)*eased }
        return CGRect(x:blend(from.minX,to.minX),y:blend(from.minY,to.minY),
                      width:blend(from.width,to.width),height:blend(from.height,to.height))
    }
}
