import CoreGraphics
import Foundation

public enum GroupLayout: String, CaseIterable {
    private static let inwardSnapTolerance: CGFloat = 24
    case equalHalves, equalThirds, tiledThirds

    public var title: String {
        switch self {
        case .equalHalves: return L10n.text("2분할")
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
        private let workArea: CGRect?
        private let gap: CGFloat
        private var preferredShapeRejected = false
        public private(set) var minimums: [Int: CGSize]
        private var snapMinimums: [Int:CGSize] = [:]
        private var effectiveMinimums: [Int:CGSize] {
            minimums.merging(snapMinimums) { a,b in
                CGSize(width:max(a.width,b.width),height:max(a.height,b.height))
            }
        }
        public private(set) var restrictions: [Int: CGSize] = [:]

        public init(targets: [CGRect], gap: CGFloat, knownMinimums: [Int: CGSize], workArea: CGRect? = nil) {
            self.workArea = workArea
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
            if !preferredShapeRejected, restrictions.isEmpty { return equalTargets }
            let area = equalTargets.reduce(CGRect.null) { $0.union($1) }
            let expandedArea = workArea.flatMap { workArea in
                workArea.width > area.width+1 || workArea.height > area.height+1 ? workArea : nil
            }

            if equalTargets.count == 2 {
                let fitted: [CGRect]?
                if equalTargets[0].width != equalTargets[1].width,
                   equalTargets[0].minY == equalTargets[1].minY {
                    let order = equalTargets[0].minX < equalTargets[1].minX ? [0,1] : [1,0]
                    let plan = Rotation(axis:.sideBySide,targets:order.map { equalTargets[$0] })
                    let limits = [0:effectiveMinimums[order[0]] ?? .zero,1:effectiveMinimums[order[1]] ?? .zero]
                    fitted = plan.fit(limits).map { fitted in order.map { fitted[$0] } }
                } else {
                    fitted = GroupLayout.fitTargets(equalTargets,minimumSizes:effectiveMinimums,gap:gap)
                }
                if let fitted { return fitted }
                guard let expandedArea,
                      let columns = GroupLayout.equalHalves.targets(for:equalTargets,in:expandedArea,gap:gap,margin:0)
                else { return nil }
                return GroupLayout.fitTargets(columns,minimumSizes:effectiveMinimums,gap:gap)
            }
            guard equalTargets.count == 3 else {
                return GroupLayout.fitTargets(equalTargets,minimumSizes:effectiveMinimums,gap:gap)
            }
            let prefersT = GroupLayout.isTLayout(equalTargets)
            if !preferredShapeRejected, let preferred = fit(usesT:prefersT) { return preferred }
            if let alternate = fit(usesT:!prefersT) { return alternate }
            if let rows = fitRows(in:area) { return rows }
            guard let expandedArea else { return nil }
            if let tiles = GroupLayout.tiledThirds.targets(for:equalTargets,in:expandedArea,gap:gap,margin:0),
               let fitted = GroupLayout.fitTTargets(tiles,minimumSizes:effectiveMinimums,gap:gap) { return fitted }
            if let columns = GroupLayout.equalThirds.targets(for:equalTargets,in:expandedArea,gap:gap,margin:0),
               let fitted = GroupLayout.fitTargets(columns,minimumSizes:effectiveMinimums,gap:gap) { return fitted }
            return fitRows(in:expandedArea)
        }

        private func fit(usesT: Bool) -> [CGRect]? {
            if usesT { return GroupLayout.fitTTargets(equalTargets,minimumSizes:effectiveMinimums,gap:gap) }
            let columns = GroupLayout.straightTargets(equalTargets,gap:gap)
            return GroupLayout.fitTargets(columns,minimumSizes:effectiveMinimums,gap:gap)
        }

        private func fitRows(in area: CGRect) -> [CGRect]? {
            let rows = GroupLayout.horizontalRowTargets(equalTargets,in:area,gap:gap)
            return GroupLayout.fitTargets(rows,minimumSizes:effectiveMinimums,gap:gap)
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
                let target = requested[index]
                let actual = mismatch.actual
                let observed = mismatch.minimumSize(for:target)
                let prior = minimums[index] ?? .zero
                let updated = CGSize(width:max(prior.width,observed.width),height:max(prior.height,observed.height))
                if updated != prior {
                    minimums[index] = updated
                    changed = true
                }
                // Small upward rounding applies to this placement, not every
                // future size of the window.
                var snap = snapMinimums[index] ?? .zero
                let previousSnap = snap
                if abs(actual.minX-target.minX) <= 3 && abs(actual.minY-target.minY) <= 3 {
                    if observed.width == 0 && actual.width > target.width+0.5 { snap.width = max(snap.width,actual.width) }
                    if observed.height == 0 && actual.height > target.height+0.5 { snap.height = max(snap.height,actual.height) }
                }
                if snap != previousSnap {
                    snapMinimums[index] = snap
                    changed = true
                }
                let restriction = restrictions[index] ?? .zero
                let applied = CGSize(width:max(restriction.width,observed.width,snap.width),
                                     height:max(restriction.height,observed.height,snap.height))
                if applied != .zero { restrictions[index] = applied }
            }
            return changed
        }
    }

    public static func isTLayout(_ targets: [CGRect]) -> Bool {
        targets.count == 3 && Set(targets.map(\.minX)).count == 2 && Set(targets.map(\.minY)).count == 2
    }

    private static func horizontalRowTargets(_ targets: [CGRect], in area: CGRect, gap: CGFloat) -> [CGRect] {
        let order = targets.indices.sorted {
            targets[$0].minY == targets[$1].minY ? targets[$0].minX < targets[$1].minX : targets[$0].minY < targets[$1].minY
        }
        let rows = (0..<targets.count).map {
            Geometry.fit(unit:CGRect(x:0,y:Double($0)/Double(targets.count),width:1,height:1/Double(targets.count)),
                         in:area,gap:gap,margin:0)
        }
        var result = targets
        for (index, frame) in zip(order, rows) { result[index] = frame }
        return result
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
            let spans: (CGRect) -> Bool = { $0.width >= area.width-1 || $0.height >= area.height-1 }
            if existingT, spans(targets[$0]) != spans(targets[$1]) { return spans(targets[$0]) }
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
        let required = minima.map { $0.rounded(.up) }
        let totalSpan = (end-start).rounded(.down)
        let slack = totalSpan-required.reduce(0,+)
        guard slack >= 0 else { return nil }
        let gaps = CGFloat(required.count-1)
        let gap = gaps > 0 ? min(gap,floor(slack/gaps)) : 0
        var available = totalSpan-gaps*gap
        var lengths = required
        // Give larger minima their share first, then divide the remaining space evenly.
        let largestFirst = required.indices.sorted { required[$0] > required[$1] }
        for (offset, index) in largestFirst.enumerated() {
            let fairShare = (available / CGFloat(required.count - offset)).rounded(.down)
            lengths[index] = max(required[index],fairShare)
            available -= lengths[index]
        }
        var remainder = Int(available.rounded(.down))
        if remainder > 0 {
            for index in largestFirst.reversed() where remainder > 0 {
                lengths[index] += 1
                remainder -= 1
            }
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
        var pending = mismatches(in:transitions,read:read,allowInwardSnap:recover == nil)
        if !pending.isEmpty, let recover {
            // Some applications report their former frame while applying Accessibility writes.
            settle()
            pending = mismatches(in:transitions,read:read,allowInwardSnap:false)
            if !pending.isEmpty {
                for (i, _) in pending { recover(i,transitions[i].to) }
                settle()
                pending = mismatches(in:transitions,read:read,allowInwardSnap:true)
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

    public static func acceptsGridSnap(_ frame: CGRect, target: CGRect, originTolerance: CGFloat = 3) -> Bool {
        abs(frame.minX-target.minX) <= originTolerance && abs(frame.minY-target.minY) <= originTolerance &&
            frame.width > 0 && (-3...inwardSnapTolerance).contains(target.width-frame.width) &&
            frame.height > 0 && (-3...inwardSnapTolerance).contains(target.height-frame.height)
    }

    public static func matchesSettledTargets(_ transitions: [FrameTransition], read: (Int) -> CGRect?) -> Bool {
        mismatches(in:transitions,read:read,allowInwardSnap:true).isEmpty
    }

    private static func mismatches(in transitions: [FrameTransition], read: (Int) -> CGRect?, allowInwardSnap: Bool)
        -> [(Int, CGRect?)] {
        let frames = transitions.indices.map(read)
        return transitions.indices.compactMap { i in
            guard let frame = frames[i] else { return (i,nil) }
            // Rounding tolerance must not turn an overlap into a successful split.
            let overlaps = frames.indices.contains { j in
                i != j && !transitions[i].to.intersects(transitions[j].to) &&
                    frames[j].map { frame.intersects($0) } == true
            }
            let target = transitions[i].to
            if frame == target { return nil }
            if !overlaps && (Geometry.approximately(frame,target) ||
                             (allowInwardSnap && acceptsGridSnap(frame,target:target))) { return nil }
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

extension GroupLayout {
    /// A failed pair rotation in a row of three can keep one of the two
    /// requested windows spanning the display and stack the adjacent pair.
    /// Only use the existing footprint. A floating neighbor is never eligible.
    public static func alternateRotation(frames: [CGRect], from axis: PairAxis,
                                         gap: CGFloat, minimums: [Int:CGSize]) -> [CGRect]? {
        guard frames.count == 3 else { return nil }
        if isTLayout(frames) {
            let targetAxis: PairAxis = axis == .stacked ? .sideBySide : .stacked
            let slots = frames.map(targetAxis.oriented)
            let bounds = slots.reduce(CGRect.null) { $0.union($1) }
            let minima = slots.indices.map {
                targetAxis.oriented(CGRect(origin:.zero,size:minimums[$0] ?? .zero))
            }
            let spans = minima.map { max(1,$0.width.rounded(.up)) }
            let slack = bounds.width.rounded(.down)-spans.reduce(0,+)
            guard slack >= 0, minima.allSatisfy({ $0.height <= bounds.height }) else { return nil }
            let spacing = min(gap,floor(slack/2))
            let neighborSpan = min(max(spans[2],slots[2].width.rounded(.down)),
                                   bounds.width-2*spacing-spans[0]-spans[1])
            let neighborFirst = slots[2].minX < slots[0].minX
            let start = neighborFirst ? bounds.minX+neighborSpan+spacing : bounds.minX
            let end = neighborFirst ? bounds.maxX : bounds.maxX-neighborSpan-spacing
            guard let pair = fittedSegments(minima:Array(spans.prefix(2)),start:start,end:end,gap:spacing)
            else { return nil }
            let neighborOrigin = neighborFirst ? bounds.minX : bounds.maxX-neighborSpan
            return (pair+[(origin:neighborOrigin,length:neighborSpan)]).map {
                targetAxis.oriented(CGRect(x:$0.origin,y:bounds.minY,width:$0.length,height:bounds.height))
            }
        }
        let row = frames.map(axis.oriented)
        let order = row.indices.sorted { row[$0].minX < row[$1].minX }
        guard order[1] != 2, row[0].minX < row[1].minX,
              row.allSatisfy({ abs($0.minY-row[0].minY) <= 2 && abs($0.maxY-row[0].maxY) <= 2 }),
              zip(order,order.dropFirst()).allSatisfy({ a,b in
                  (0...PairBoundary.maximumGap(configured:gap)).contains(row[b].minX-row[a].maxX)
              }) else { return nil }
        let outside = order[0] == 2 ? order[2] : order[0]
        let bounds = row.reduce(CGRect.null) { $0.union($1) }
        let wholeLeft = order[0] == 2
        let spacing = gap
        func minimum(_ i: Int) -> CGRect {
            axis.oriented(CGRect(origin:.zero,size:minimums[i] ?? .zero))
        }
        let candidates = ([outside] + order.filter { $0 != outside }).sorted {
            minimum($0).height > minimum($1).height
        }
        for whole in candidates {
            let stacked = order.filter { $0 != whole }
            let wholeMinimum = minimum(whole)
            let minWholeWidth = max(1,wholeMinimum.width.rounded(.up))
            let minStackedWidth = max(1,stacked.map { minimum($0).width.rounded(.up) }.max() ?? 0)
            let width = min(max(row[outside].width,minWholeWidth),bounds.width-spacing-minStackedWidth)
            let minTop = max(1,minimum(stacked[0]).height.rounded(.up))
            let minBottom = max(1,minimum(stacked[1]).height.rounded(.up))
            guard width >= minWholeWidth, wholeMinimum.height <= bounds.height,
                  minTop+minBottom <= bounds.height else { continue }
            let stackGap = min(gap,max(0,(bounds.height-minTop-minBottom).rounded(.down)))
            let available = bounds.height-stackGap
            let top = min(max((available/2).rounded(),minTop),available-minBottom)
            let wholeX = wholeLeft ? bounds.minX : bounds.maxX-width
            let pairX = wholeLeft ? bounds.minX+width+spacing : bounds.minX
            let splitWidth = bounds.width-width-spacing
            var result = frames
            result[whole] = axis.oriented(CGRect(x:wholeX,y:bounds.minY,width:width,height:bounds.height))
            result[stacked[0]] = axis.oriented(CGRect(x:pairX,y:bounds.minY,width:splitWidth,height:top))
            result[stacked[1]] = axis.oriented(CGRect(x:pairX,y:bounds.minY+top+stackGap,width:splitWidth,height:available-top))
            return result
        }
        return nil
    }
}
