import CoreGraphics
import Foundation

public enum GroupLayout: String, CaseIterable {
    case equalHalves, equalThirds, equalQuadrants

    public var title: String {
        switch self {
        case .equalHalves: return L10n.text("창 2개 균등 배치")
        case .equalThirds: return L10n.text("창 3개 균등 배치")
        case .equalQuadrants: return L10n.text("창 4개 균등 배치")
        }
    }

    public var windowCount: Int { slotNames.count }

    public var slotNames: [String] {
        switch self {
        case .equalHalves: return [L10n.text("왼쪽"), L10n.text("오른쪽")]
        case .equalThirds: return [L10n.text("왼쪽"), L10n.text("가운데"), L10n.text("오른쪽")]
        case .equalQuadrants: return [L10n.text("왼쪽 위"), L10n.text("오른쪽 위"), L10n.text("왼쪽 아래"), L10n.text("오른쪽 아래")]
        }
    }

    public func slotFrames(in screen: CGRect, gap: CGFloat, margin: CGFloat) -> [CGRect] {
        let columns = self == .equalQuadrants ? 2 : windowCount
        let rows = self == .equalQuadrants ? 2 : 1
        return (0..<windowCount).map { index in
            let unit = CGRect(x: Double(index % columns) / Double(columns),
                              y: Double(index / columns) / Double(rows),
                              width: 1 / Double(columns), height: 1 / Double(rows))
            return Geometry.fit(unit: unit, in: screen, gap: gap, margin: margin)
        }
    }

    public func targets(for frames: [CGRect], in screen: CGRect, gap: CGFloat, margin: CGFloat) -> [CGRect]? {
        guard frames.count == windowCount else { return nil }
        func horizontalOrder(_ a: Int, _ b: Int) -> Bool {
            frames[a].midX == frames[b].midX ? a < b : frames[a].midX < frames[b].midX
        }
        let order: [Int]
        if self != .equalQuadrants {
            order = frames.indices.sorted(by: horizontalOrder)
        } else {
            let rows = frames.indices.sorted {
                frames[$0].midY == frames[$1].midY ? horizontalOrder($0, $1) : frames[$0].midY < frames[$1].midY
            }
            order = rows.prefix(2).sorted(by: horizontalOrder) + rows.suffix(2).sorted(by: horizontalOrder)
        }
        var targets = frames
        for (index, target) in zip(order, slotFrames(in:screen,gap:gap,margin:margin)) {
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
            restrictions.isEmpty ? equalTargets : GroupLayout.fitTargets(equalTargets,minimumSizes:minimums,gap:gap)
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
        var available = end - start - CGFloat(minima.count - 1) * gap
        guard minima.reduce(0,+) <= available else { return nil }
        var lengths = minima
        // Give larger minima their share first, then divide the remaining space evenly.
        let largestFirst = minima.indices.sorted { minima[$0] > minima[$1] }
        for (offset, index) in largestFirst.enumerated() {
            let fairShare = available / CGFloat(minima.count - offset)
            lengths[index] = max(minima[index],fairShare)
            available -= lengths[index]
        }
        var origin = start
        return lengths.map { length in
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
        transitions.indices.compactMap { i in
            let frame = read(i)
            if let frame, Geometry.approximately(frame,transitions[i].to) { return nil }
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
