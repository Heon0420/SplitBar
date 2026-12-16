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
        old != target && (min(old.width,target.width) < floor.width-0.5 ||
                          min(old.height,target.height) < floor.height-0.5)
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
                             move: (Int,CGPoint) -> Void, settle: () -> Void) -> Outcome {
        precondition(previous.count == targets.count)
        let changed = targets.indices.filter { targets[$0] != previous[$0] }
        var actual = previous
        var touched = [Int]()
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
            for j in touched.reversed() {
                guard let now = read(j) else { continue }
                if now.size != previous[j].size { size(j,previous[j].size) }
                if read(j)?.origin != previous[j].origin { move(j,previous[j].origin) }
            }
            let restored = previous.indices.compactMap(read)
            return matches(restored,previous) ? .blocked(i,limit) : .needsRepair(i)
        }
        // Probe reductions at the original origin. A refused shrink must
        // never push the window across its neighbour's boundary.
        for i in changed {
            let old = previous[i], target = targets[i]
            let probe = CGSize(width:min(old.width,target.width),height:min(old.height,target.height))
            if probe == old.size { continue }
            touched.append(i)
            size(i,probe)
            var reply = read(i)
            if reply?.size != probe { settle(); reply = read(i) }
            guard let f = reply, abs(f.width-probe.width) <= 0.51, abs(f.height-probe.height) <= 0.51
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
            var reply = read(i)
            if reply != target { settle(); reply = read(i) }
            guard let frame = reply, Geometry.approximately(frame,target,tolerance:0.51)
                else { return rejected(i,reply) }
            actual[i] = frame
        }
        if !matches(actual,targets), let i = changed.first { return rejected(i,actual[i]) }
        return .accepted(actual)
    }
}
