import CoreGraphics
import Foundation

public enum GroupLayout: String, CaseIterable {
    case equalHalves, equalThirds, tiledThirds

    public var title: String {
        switch self {
        case .equalHalves: return L10n.text("창 2개 균등 배치")
        case .equalThirds: return L10n.text("창 3개 균등 배치")
        case .tiledThirds: return L10n.text("T자 3분할")
        }
    }

    public var windowCount: Int { slotNames.count }

    public var slotNames: [String] {
        switch self {
        case .equalHalves: return [L10n.text("왼쪽"), L10n.text("오른쪽")]
        case .equalThirds: return [L10n.text("왼쪽"), L10n.text("가운데"), L10n.text("오른쪽")]
        case .tiledThirds: return [L10n.text("왼쪽 큰 창"),L10n.text("오른쪽 위"),L10n.text("오른쪽 아래")]
        }
    }

    public var unitRects: [CGRect] {
        if self == .tiledThirds {
            return [CGRect(x:0,y:0,width:0.5,height:1),
                    CGRect(x:0.5,y:0,width:0.5,height:0.5),
                    CGRect(x:0.5,y:0.5,width:0.5,height:0.5)]
        }
        return (0..<windowCount).map {
            CGRect(x:Double($0)/Double(windowCount),y:0,width:1/Double(windowCount),height:1)
        }
    }

    public func slotFrames(in screen: CGRect, gap: CGFloat, margin: CGFloat) -> [CGRect] {
        unitRects.map { Geometry.fit(unit:$0,in:screen,gap:gap,margin:margin) }
    }

    public func targets(for frames: [CGRect], in screen: CGRect, gap: CGFloat, margin: CGFloat) -> [CGRect]? {
        guard frames.count == windowCount else { return nil }
        var order = frames.indices.sorted {
            frames[$0].midX == frames[$1].midX ? $0 < $1 : frames[$0].midX < frames[$1].midX
        }
        if self == .tiledThirds {
            order = [order[0]] + order.dropFirst().sorted {
                frames[$0].midY == frames[$1].midY ? $0 < $1 : frames[$0].midY < frames[$1].midY
            }
        }
        var targets = frames
        for (index,target) in zip(order,slotFrames(in:screen,gap:gap,margin:margin)) {
            targets[index] = target
        }
        return targets
    }

    public enum Outcome: Equatable {
        case placed
        case failed(windows: [Mismatch])
    }

    public struct Mismatch: Equatable {
        public let index: Int
        public let actual: CGRect
        public init(index: Int, actual: CGRect) { self.index = index; self.actual = actual }

        public func minimumSize(for target: CGRect) -> CGSize {
            CGSize(width: actual.width - target.width > 3 ? actual.width : 0,
                   height: actual.height - target.height > 3 ? actual.height : 0)
        }
    }

    public struct Fitting {
        private let equalTargets: [CGRect]
        private let gap: CGFloat
        private var preferredShapeRejected = false
        public private(set) var minimums: [Int: CGSize]
        public private(set) var restrictions: [Int: CGSize] = [:]

        public init(targets: [CGRect], gap: CGFloat, knownMinimums: [Int: CGSize]) {
            equalTargets = targets
            self.gap = gap
            minimums = knownMinimums
            for (index, target) in targets.enumerated() {
                guard let known = knownMinimums[index] else { continue }
                let blocked = CGSize(width: known.width > target.width + 1 ? known.width : 0,
                                     height: known.height > target.height + 1 ? known.height : 0)
                if blocked != .zero { restrictions[index] = blocked }
            }
        }

        public var targets: [CGRect]? {
            guard equalTargets.count == 3 else {
                return restrictions.isEmpty ? equalTargets
                    : GroupLayout.fitTargets(equalTargets,minimumSizes:minimums,gap:gap)
            }
            let prefersT = GroupLayout.isTLayout(equalTargets)
            if !preferredShapeRejected, restrictions.isEmpty { return equalTargets }
            if !preferredShapeRejected, let preferred = fit(usesT:prefersT) { return preferred }
            return fit(usesT:!prefersT)
        }

        private func fit(usesT: Bool) -> [CGRect]? {
            if usesT { return GroupLayout.fitTTargets(equalTargets,minimumSizes:minimums,gap:gap) }
            let columns = GroupLayout.straightTargets(equalTargets,gap:gap)
            return GroupLayout.fitTargets(columns,minimumSizes:minimums,gap:gap)
        }

        public mutating func retry(after rejected: [Mismatch], requested: [CGRect]) -> [CGRect]? {
            if learn(from:rejected,requested:requested), let next = targets, next != requested { return next }
            guard equalTargets.count == 3, !preferredShapeRejected,
                  GroupLayout.isTLayout(equalTargets) == GroupLayout.isTLayout(requested) else { return nil }
            // An app may reject a frame without reporting a measurable minimum.
            preferredShapeRejected = true
            return targets
        }

        public mutating func learn(from rejected: [Mismatch], requested: [CGRect]) -> Bool {
            var changed = false
            for mismatch in rejected {
                let index = mismatch.index
                let observed = mismatch.minimumSize(for:requested[index])
                let prior = minimums[index] ?? .zero
                let updated = CGSize(width:max(prior.width,observed.width),height:max(prior.height,observed.height))
                guard updated != prior else { continue }
                minimums[index] = updated
                let restriction = restrictions[index] ?? .zero
                restrictions[index] = CGSize(width:max(restriction.width,observed.width),height:max(restriction.height,observed.height))
                changed = true
            }
            return changed
        }
    }

    public static func isTLayout(_ targets: [CGRect]) -> Bool {
        targets.count == 3 && Set(targets.map(\.minX)).count == 2 && Set(targets.map(\.minY)).count == 2
    }

    private static func straightTargets(_ targets: [CGRect], gap: CGFloat) -> [CGRect] {
        guard isTLayout(targets) else { return targets }
        let area = targets.reduce(CGRect.null) { $0.union($1) }
        let order = targets.indices.sorted {
            targets[$0].minX == targets[$1].minX ? targets[$0].minY < targets[$1].minY : targets[$0].minX < targets[$1].minX
        }
        var straight = targets
        for (index,frame) in zip(order,GroupLayout.equalThirds.slotFrames(in:area,gap:gap,margin:0)) {
            straight[index] = frame
        }
        return straight
    }

    /// Try the spanning window and both split axes while retaining every window.
    private static func fitTTargets(_ targets: [CGRect], minimumSizes: [Int:CGSize], gap: CGFloat) -> [CGRect]? {
        guard targets.count == 3 else { return nil }
        let area = targets.reduce(CGRect.null) { $0.union($1) }
        let existingT = isTLayout(targets)
        let order = targets.indices.sorted {
            let a = existingT ? targets[$0].width*targets[$0].height : minimumSizes[$0]?.width ?? 0
            let b = existingT ? targets[$1].width*targets[$1].height : minimumSizes[$1]?.width ?? 0
            return a == b ? $0 < $1 : a > b
        }
        let preferredAxis: PairAxis = existingT && targets[order[0]].width >= area.width-1 ? .stacked : .sideBySide
        let axes: [PairAxis] = preferredAxis == .sideBySide ? [.sideBySide,.stacked] : [.stacked,.sideBySide]
        for whole in order {
            for axis in axes {
                let others = targets.indices.filter { $0 != whole }.sorted {
                    let a = axis.oriented(targets[$0]), b = axis.oriented(targets[$1])
                    if a.midY != b.midY { return a.midY < b.midY }
                    return a.midX == b.midX ? $0 < $1 : a.midX < b.midX
                }
                let bounds = axis.oriented(area)
                let minimums = targets.indices.map {
                    axis.oriented(CGRect(origin:.zero,size:minimumSizes[$0] ?? .zero)).size
                }
                let wide = max(minimums[others[0]].width,minimums[others[1]].width)
                guard minimums[whole].height <= bounds.height,
                      let columns = fittedSegments(minima:[max(1,minimums[whole].width),max(1,wide)],
                                                   start:bounds.minX,end:bounds.maxX,gap:gap),
                      let rows = fittedSegments(minima:others.map { max(1,minimums[$0].height) },
                                                start:bounds.minY,end:bounds.maxY,gap:gap) else { continue }
                let reverse = existingT && axis.oriented(targets[whole]).minX > bounds.minX+1
                let wholeX = reverse ? bounds.maxX-columns[0].length : bounds.minX
                let pairX = reverse ? bounds.minX : columns[1].origin
                var result = targets
                result[whole] = axis.oriented(CGRect(x:wholeX,y:bounds.minY,
                                                     width:columns[0].length,height:bounds.height))
                for (index,row) in zip(others,rows) {
                    result[index] = axis.oriented(CGRect(x:pairX,y:row.origin,width:columns[1].length,height:row.length))
                }
                return result
            }
        }
        return nil
    }

    public static func fitTargets(_ equalTargets: [CGRect], minimumSizes: [Int: CGSize], gap: CGFloat) -> [CGRect]? {
        let columns = Array(Set(equalTargets.map(\.minX))).sorted()
        let rows = Array(Set(equalTargets.map(\.minY))).sorted()
        guard let left = columns.first, let top = rows.first,
              let right = equalTargets.map(\.maxX).max(), let bottom = equalTargets.map(\.maxY).max() else { return nil }
        let slots = equalTargets.map { target in
            (column: columns.firstIndex(of:target.minX)!, row: rows.firstIndex(of:target.minY)!)
        }
        var widths = Array(repeating:CGFloat(1),count:columns.count)
        var heights = Array(repeating:CGFloat(1),count:rows.count)
        for (index, slot) in slots.enumerated() {
            guard let minimum = minimumSizes[index] else { continue }
            widths[slot.column] = max(widths[slot.column],minimum.width)
            heights[slot.row] = max(heights[slot.row],minimum.height)
        }
        guard let horizontal = fittedSegments(minima:widths, start:left, end:right, gap:gap),
              let vertical = fittedSegments(minima:heights, start:top, end:bottom, gap:gap) else { return nil }
        return slots.map { slot in
            let x = horizontal[slot.column], y = vertical[slot.row]
            return CGRect(x:x.origin,y:y.origin,width:x.length,height:y.length)
        }
    }

    private static func fittedSegments(minima: [CGFloat], start: CGFloat, end: CGFloat, gap: CGFloat)
        -> [(origin: CGFloat, length: CGFloat)]? {
        let slack = end-start-minima.reduce(0,+)
        guard slack >= 0 else { return nil }
        let gaps = CGFloat(minima.count-1)
        let gap = gaps > 0 ? min(gap,floor(slack/gaps)) : 0
        var available = end-start-gaps*gap
        var lengths = minima
        // Give larger minima their share first, then divide the remaining space evenly.
        let largestFirst = minima.indices.sorted { minima[$0] > minima[$1] }
        for (offset, index) in largestFirst.enumerated() {
            let fairShare = available / CGFloat(minima.count - offset)
            lengths[index] = max(minima[index],fairShare)
            available -= lengths[index]
        }
        var origin = start
        return lengths.indices.map { index in
            let length = index == lengths.count-1 ? end-origin : lengths[index]
            defer { origin += length + gap }
            return (origin,length)
        }
    }

    public static func reducedLayout(targets: [CGRect], excluding rejected: [Int])
        -> (layout: GroupLayout, indices: [Int])? {
        let rejected = Set(rejected)
        let kept = targets.indices.filter { !rejected.contains($0) }
        guard kept.count < targets.count, let layout = allCases.first(where:{ $0.windowCount == kept.count }) else { return nil }
        let ordered = kept.sorted {
            let a = targets[$0], b = targets[$1]
            return a.minY == b.minY ? a.minX < b.minX : a.minY < b.minY
        }
        return (layout,ordered)
    }

    public static func commit(_ transitions: [FrameTransition], read: (Int) -> CGRect?,
                              write: (Int, CGRect) -> Bool, settle: () -> Void = {},
                              recover: ((Int, CGRect) -> Void)? = nil, restoreOnFailure: Bool = true) -> Outcome {
        for (i, transition) in transitions.enumerated() where read(i).map({ !Geometry.approximately($0,transition.to,tolerance:1) }) ?? true {
            _ = write(i, transition.to)
        }
        var pending = mismatches(in:transitions,read:read)
        if !pending.isEmpty, let recover {
            // Some applications report their former frame while applying Accessibility writes.
            settle()
            pending = mismatches(in:transitions,read:read)
            if !pending.isEmpty {
                for (i, _) in pending { recover(i,transitions[i].to) }
                settle()
                pending = mismatches(in:transitions,read:read)
            }
        }
        guard !pending.isEmpty else { return .placed }
        if restoreOnFailure { restore(transitions.map(\.from),read:read,write:write,recover:recover) }
        return .failed(windows:pending.compactMap { i, frame in frame.map { Mismatch(index:i,actual:$0) } })
    }

    public static func restore(_ frames: [CGRect], read: (Int) -> CGRect?, write: (Int, CGRect) -> Bool,
                               recover: ((Int, CGRect) -> Void)? = nil) {
        for (i, frame) in frames.enumerated() where read(i).map({ !Geometry.approximately($0,frame,tolerance:1) }) ?? true {
            _ = write(i,frame)
            if let recover, let actual = read(i), !Geometry.approximately(actual,frame) {
                recover(i,frame)
            }
        }
    }

    private static func mismatches(in transitions: [FrameTransition], read: (Int) -> CGRect?)
        -> [(Int, CGRect?)] {
        let frames = transitions.indices.map(read)
        return transitions.indices.compactMap { i in
            guard let frame = frames[i] else { return (i,nil) }
            if frame == transitions[i].to { return nil }
            // Rounding tolerance must not turn an overlap into a successful split.
            let overlaps = frames.indices.contains { j in
                i != j && !transitions[i].to.intersects(transitions[j].to) &&
                    frames[j].map { frame.intersects($0) } == true
            }
            if !overlaps && Geometry.approximately(frame,transitions[i].to) { return nil }
            return (i,frame)
        }
    }
}

public struct GroupSelection {
    public private(set) var slots: [UUID?]
    public private(set) var activeSlot = 0
    public var ready: Bool { !slots.contains(nil) }

    public init(layout: GroupLayout) {
        slots = Array(repeating:nil,count:layout.windowCount)
    }

    public mutating func activate(_ index: Int) { activeSlot = index }

    public mutating func assign(_ id: UUID) {
        if let prior = slots.firstIndex(of:id), prior != activeSlot {
            slots[prior] = slots[activeSlot]
        }
        slots[activeSlot] = id
        if let next = slots.firstIndex(of:nil) { activeSlot = next }
    }
}
