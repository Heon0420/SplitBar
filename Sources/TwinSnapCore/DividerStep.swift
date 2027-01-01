import CoreGraphics

/// A drag advances only when all windows accept the same pointer sample.
/// Keep the previous split as the recovery point until the last readback.
public enum DividerStep {
    public enum Outcome: Equatable {
        case accepted([CGRect])
        case blocked(Int, CGSize)
        case needsRepair(Int)
    }

    /// AX may expand the perpendicular dimension even when only the width
    /// was requested. Both the shrink probe and the final size must be safe.
    public static func requiresEdge(from old: CGSize, to target: CGSize, floor: CGSize) -> Bool {
        guard old != target else { return false }
        // Growth writes only the destination. A mixed resize also writes a shrink probe.
        let shrinks = target.width < old.width || target.height < old.height
        let first = shrinks ? CGSize(width:min(old.width,target.width),height:min(old.height,target.height)) : target
        return first.width < floor.width-0.5 || first.height < floor.height-0.5
    }

    public static func matches(_ actual: [CGRect], _ expected: [CGRect]) -> Bool {
        guard actual.count == expected.count else { return false }
        return actual.indices.allSatisfy { i in
            Geometry.approximately(actual[i],expected[i],tolerance:0.51) &&
                actual.indices.allSatisfy { j in
                    j <= i || expected[i].intersects(expected[j]) || !actual[i].intersects(actual[j])
                }
        }
    }

    public static func apply(previous: [CGRect], targets: [CGRect],
                             read: (Int) -> CGRect?, size: (Int,CGSize) -> Void,
                             move: (Int,CGPoint) -> Void, settle: () -> Void,
                             edgeRepair: ((Int,CGRect) -> CGRect?)? = nil) -> Outcome {
        precondition(previous.count == targets.count)
        let changed = targets.indices.filter { targets[$0] != previous[$0] }
        var actual = previous
        var expected = targets
        var touched = [Int]()
        func axisFits(_ oldMin: CGFloat, _ oldMax: CGFloat,
                      _ reqMin: CGFloat, _ reqMax: CGFloat,
                      _ gotMin: CGFloat, _ gotMax: CGFloat) -> Bool {
            let oldSpan = oldMax - oldMin
            let reqSpan = reqMax - reqMin
            let gotSpan = gotMax - gotMin
            if abs(gotMin - reqMin) <= 0.51 && abs(gotSpan - reqSpan) <= 0.51 { return true }
            if abs(reqSpan-oldSpan) <= 0.51, abs(gotMin-reqMin) <= 2.01,
               abs(gotMax-reqMax) <= 2.01 { return true }
            guard reqSpan > oldSpan, gotSpan > oldSpan, gotSpan < reqSpan, reqSpan - gotSpan <= 1.01 else {
                return false
            }
            if abs(oldMax - reqMax) <= 0.51 && abs(gotMin - reqMin) <= 0.51 &&
                gotMax <= reqMax && reqMax - gotMax <= 1.01 { return true }
            if abs(oldMin - reqMin) <= 0.51 && abs(gotMax - reqMax) <= 0.51 &&
                gotMin >= reqMin && gotMin - reqMin <= 1.01 { return true }
            return false
        }
        func fits(_ frame: CGRect, target: CGRect, index i: Int, probing: Bool = false) -> Bool {
            let old = previous[i]
            if probing {
                if abs(target.width-old.width) > 0.51 && abs(frame.width-target.width) > 0.51 { return false }
                if abs(target.height-old.height) > 0.51 && abs(frame.height-target.height) > 0.51 { return false }
            }
            return axisFits(old.minX,old.maxX,target.minX,target.maxX,frame.minX,frame.maxX) &&
                axisFits(old.minY,old.maxY,target.minY,target.maxY,frame.minY,frame.maxY) &&
                !expected.indices.contains { j in
                    j != i && !(probing && previous[i].intersects(previous[j])) &&
                        (probing ? previous[j] : expected[j]).intersects(frame.insetBy(dx:0.5,dy:0.5))
                }
        }
        func readSettled(_ i: Int, fits: (CGRect) -> Bool) -> CGRect? {
            let old = previous[i]
            var reply = read(i)
            if let reply, fits(reply) { return reply }
            for _ in 0..<4 {
                settle()
                let next = read(i)
                if let next {
                    if fits(next) { return next }
                    if let last = reply, !Geometry.approximately(next,old,tolerance:0.51),
                       Geometry.approximately(next,last,tolerance:0.01) { return next }
                }
                reply = next
            }
            return reply
        }
        func repair(_ frame: CGRect?, index i: Int, target: CGRect) -> CGRect? {
            guard let frame, let edgeRepair else { return frame }
            let old = previous[i]
            let canRepair = PairAxis.allCases.contains { axis in
                let wanted = axis.oriented(target).width
                let excess = axis.oriented(frame).width-wanted
                return (1...48).contains(excess) && axis.oriented(old).width-wanted <= 48
            }
            return canRepair ? edgeRepair(i,target) ?? frame : frame
        }
        func restore(_ j: Int) {
            guard let now = read(j) else { return }
            let prev = previous[j]
            let shrink = CGSize(width:min(now.width,prev.width),height:min(now.height,prev.height))
            if shrink != now.size { size(j,shrink) }
            if now.origin != prev.origin { move(j,prev.origin) }
            if shrink != prev.size { size(j,prev.size) }
        }
        func rejected(_ i: Int, _ reply: CGRect?) -> Outcome {
            let old = previous[i], target = targets[i]
            var limit = CGSize.zero
            if let reply {
                // These limits last only for this gesture. A window already at
                // its minimum may report exactly its old size, or even grow.
                if reply.width > target.width+0.51 && target.width < old.width {
                    limit.width = min(old.width,reply.width)
                }
                if reply.height > target.height+0.51 && target.height < old.height {
                    limit.height = min(old.height,reply.height)
                }
            }
            touched.reversed().forEach(restore)
            if matches(previous.indices.compactMap(read),previous) { return .blocked(i,limit) }
            for poll in 1...3 {
                settle()
                if matches(previous.indices.compactMap(read),previous) { return .blocked(i,limit) }
                if poll == 2 {
                    for j in touched.reversed() where read(j).map({
                        !Geometry.approximately($0,previous[j],tolerance:0.51)
                    }) ?? true { restore(j) }
                    if matches(previous.indices.compactMap(read),previous) { return .blocked(i,limit) }
                }
            }
            return .needsRepair(i)
        }
        // Probe reductions at the original origin. A refused shrink must
        // never push the window across its neighbour's boundary.
        for i in changed {
            let old = previous[i], target = targets[i]
            let probe = CGSize(width:min(old.width,target.width),height:min(old.height,target.height))
            if probe == old.size { continue }
            touched.append(i)
            size(i,probe)
            let probeFrame = CGRect(origin:old.origin,size:probe)
            var reply = readSettled(i) { fits($0,target:probeFrame,index:i,probing:true) }
            if reply.map({ !fits($0,target:probeFrame,index:i,probing:true) }) == true {
                reply = repair(reply,index:i,target:probeFrame)
            }
            guard let f = reply, fits(f,target:probeFrame,index:i,probing:true)
                else { return rejected(i,reply) }
            actual[i] = f
        }
        // Move shrunken windows out of the way before growing their peers.
        let order = changed.filter { actual[$0].size == targets[$0].size } +
                    changed.filter { actual[$0].size != targets[$0].size }
        for i in order {
            let target = targets[i]
            if actual[i] == target { continue }
            if !touched.contains(i) { touched.append(i) }
            if actual[i].origin != target.origin { move(i,target.origin) }
            if actual[i].size != target.size { size(i,target.size) }
            var reply = readSettled(i) { fits($0,target:target,index:i) }
            if reply.map({ !fits($0,target:target,index:i) }) == true {
                reply = repair(reply,index:i,target:target)
            }
            guard let frame = reply, fits(frame,target:target,index:i) else { return rejected(i,reply) }
            expected[i] = frame
            actual[i] = frame
        }
        let introducedOverlap = actual.indices.contains { i in
            actual.indices.dropFirst(i+1).contains { j in
                !targets[i].intersects(targets[j]) && actual[i].intersects(actual[j])
            }
        }
        if !matches(actual,expected) || introducedOverlap, let i = changed.first {
            return rejected(i,actual[i])
        }
        return .accepted(actual)
    }
}

extension DividerStep {
    /// Move a seam through a contiguous row, spending the nearest donor's
    /// available size before moving on to the next window.
    public static func resizeChain(_ frames: [CGRect], axis: PairAxis, seamAfter: Int,
                                   delta: CGFloat, minimums: [CGFloat]) -> (frames: [CGRect], limit: Int?) {
        guard frames.count == minimums.count, frames.indices.dropLast().contains(seamAfter) else {
            return (frames,nil)
        }
        let row = frames.map(axis.oriented)
        let growing = delta >= 0 ? seamAfter : seamAfter+1
        let donors = delta >= 0 ? Array((seamAfter+1)..<frames.count) : Array((0...seamAfter).reversed())
        var widths = row.map(\.width)
        var remaining = abs(delta.rounded(.towardZero))
        var limit: Int?
        for i in donors where remaining > 0 {
            let taken = min(remaining,max(0,(widths[i]-minimums[i]).rounded(.down)))
            widths[i] -= taken
            widths[growing] += taken
            remaining -= taken
            limit = i
        }
        var offset: CGFloat = 0
        let targets = row.indices.map { i in
            var rect = row[i]
            rect.origin.x += offset
            rect.size.width = widths[i]
            offset += widths[i]-row[i].width
            return axis.oriented(rect)
        }
        return (targets,remaining > 0 ? limit : nil)
    }

    /// Keep the last accepted coordinate on one axis while the other continues.
    public static func keeping(_ axis: PairAxis, from previous: [CGRect], in targets: [CGRect]) -> [CGRect] {
        zip(previous,targets).map { old, next in
            let fixed = axis.oriented(old), moving = axis.oriented(next)
            return axis.oriented(CGRect(x:fixed.minX,y:moving.minY,width:fixed.width,height:moving.height))
        }
    }

    /// After an AX rollback, only reconcile an isolated expansion of one tile
    /// in a T. Never write against a moved window or a stale group snapshot.
    public static func reconcileT(previous: [CGRect], live: [CGRect], expanded i: Int,
                                  along axis: PairAxis) -> (frames:[CGRect], neighbor:Int)? {
        guard previous.count == 3, live.count == 3, previous.indices.contains(i),
              previous.indices.allSatisfy({ $0 == i || Geometry.approximately(previous[$0],live[$0],tolerance:0.51) })
              else { return nil }
        let old = axis.oriented(previous[i]), now = axis.oriented(live[i])
        guard now.width > old.width+0.51, abs(now.height-old.height) <= 0.51,
              abs(now.minY-old.minY) <= 0.51,
              abs(now.minX-old.minX) <= 1 || abs(now.maxX-old.maxX) <= 1 else { return nil }
        for j in previous.indices where j != i {
            let neighbor = axis.oriented(previous[j])
            guard abs(old.minY-neighbor.minY) <= 1, abs(old.maxY-neighbor.maxY) <= 1 else { continue }
            let order = old.minX < neighbor.minX ? [i,j] : [j,i]
            let slots = order.map { previous[$0] }
            guard axis.isAdjacent(slots[0],slots[1],maximumGap:44), !slots[0].intersects(slots[1]) else { continue }
            let plan = Rotation(axis:axis,targets:slots)
            let index = order[0] == i ? 0 : 1
            guard let adjusted = plan.fit([index:live[i].size]),
                  axis.oriented(adjusted[1-index]).width >= 101,
                  abs(adjusted[index].width-live[i].width) <= 1.01,
                  abs(adjusted[index].height-live[i].height) <= 1.01 else { continue }
            var result = previous
            for k in order.indices { result[order[k]] = adjusted[k] }
            guard result.indices.allSatisfy({ a in result.indices.allSatisfy { b in
                a == b || !result[a].intersects(result[b])
            } }) else { continue }
            return (result,j)
        }
        return nil
    }
}

extension DividerStep {
    /// A tile can grow across the seam even after restoring its old AX size.
    /// Only defer when its partner still shares that seam and the other
    /// windows haven't moved independently.
    public static func expandedAxis(previous: [CGRect], live: [CGRect], index i: Int) -> PairAxis? {
        guard previous.count == 3, live.count == previous.count, previous.indices.contains(i),
              previous.indices.allSatisfy({ $0 == i || Geometry.approximately(previous[$0],live[$0],tolerance:0.51) })
        else { return nil }
        return PairAxis.allCases.first { axis in
            let old = axis.oriented(previous[i]), now = axis.oriented(live[i])
            guard now.width >= old.width+3, abs(now.height-old.height) <= 1,
                  abs(now.minY-old.minY) <= 1,
                  abs(now.minX-old.minX) <= 2 || abs(now.maxX-old.maxX) <= 2 else { return false }
            return previous.indices.contains { j in
                j != i && !previous[i].intersects(previous[j]) &&
                (axis.isAdjacent(previous[i],previous[j],maximumGap:44) ||
                 axis.isAdjacent(previous[j],previous[i],maximumGap:44))
            }
        }
    }
}
