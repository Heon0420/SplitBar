import AppKit
import ApplicationServices
import TwinSnapCore

struct WindowPlacementSnapshot {
    let window: ManagedWindow
    let frame: CGRect
    let original: CGRect?
    let snapped: CGRect?
    let minimized: Bool
    let displayID: CGDirectDisplayID?

    init(_ window: ManagedWindow, frame: CGRect, displayID: CGDirectDisplayID? = nil, minimized: Bool = false) {
        self.window = window
        self.frame = frame
        original = window.originalFrame
        snapped = window.lastSnappedFrame
        self.minimized = minimized
        self.displayID = displayID ?? Display.containing(frame)?.id
    }

    func restoreMetadata(at target: CGRect) {
        window.originalFrame = original
        window.lastSnappedFrame = snapped.map { Geometry.approximately($0,frame) ? target : $0 }
    }
}

struct DividerLink {
    let axis: PairAxis
    let leading: [ManagedWindow]
    let trailing: [ManagedWindow]
    let position: CGFloat
    let cross: ClosedRange<CGFloat>
    var windows: [ManagedWindow] { leading + trailing }
    var ids: Set<UUID> { Set(windows.map(\.id)) }

    func intersection(with other: DividerLink, tolerance: CGFloat) -> CGPoint? {
        guard axis != other.axis, !ids.isDisjoint(with:other.ids) else { return nil }
        return LinkedDivider.intersection(axis:axis,position:position,cross:cross,
                                          otherPosition:other.position,otherCross:other.cross,tolerance:tolerance)
    }
}

struct DividerSnap {
    static let percentages = [25, 33, 50, 67, 75]

    static func fraction(_ percent: Int) -> CGFloat {
        switch percent {
        case 33: return 1/3
        case 67: return 2/3
        default: return CGFloat(percent)/100
        }
    }

    static func isSnapPoint(_ length: CGFloat, total: CGFloat) -> Bool {
        percentages.contains { abs(length-total*fraction($0)) <= 1.5 }
    }

    struct Tracking {
        private var held: CGFloat?

        mutating func resolve(_ request: CGFloat, low: CGFloat, available: CGFloat, disabled: Bool) -> CGFloat {
            guard !disabled, available > 0 else { held = nil; return request }
            if let held, abs(request-held) <= 9 { return held }
            held = percentages.map { low + available*DividerSnap.fraction($0) }
                .first { abs(request-$0) <= 4 }
            return held ?? request
        }
    }
}

extension ManagedWindow {
    /// On the same display, leave the opposite edge fixed whenever possible.
    func resize(from old: CGRect, to target: CGRect) -> Bool {
        // Shrink before moving; grow after moving to the destination. Otherwise
        // apps can clamp growth against the edge of the old slot.
        guard old.origin != target.origin else { return old.size == target.size || setSize(target.size) }
        let intermediate = CGSize(width:min(old.width,target.width),height:min(old.height,target.height))
        if intermediate != old.size { _ = setSize(intermediate) }
        let moved = setPosition(target.origin)
        if intermediate == target.size { return moved }
        let sized = setSize(target.size)
        return (moved || setPosition(target.origin)) && sized
    }

    /// Live junction updates need at most one redraw per window in the common case.
    func resizeAtJunction(from old: CGRect, to target: CGRect) {
        let shrink = target.width < old.width || target.height < old.height
        if shrink && old.size != target.size { _ = setSize(target.size) }
        if old.origin != target.origin { _ = setPosition(target.origin) }
        if !shrink && old.size != target.size { _ = setSize(target.size) }
    }

    var isMinimized: Bool { (axValue(element,kAXMinimizedAttribute) as? Bool) == true }
    func unminimize() -> Bool {
        AXUIElementSetAttributeValue(element,kAXMinimizedAttribute as CFString,kCFBooleanFalse) == .success
    }
}

/// AX writes can fail or clamp the requested size. Keep the last valid frames, and
/// roll back the windows touched by this tick if the group no longer fits together.
enum DividerFrames {
    static func applyParallel(_ targets: [CGRect], windows: [ManagedWindow], previous: [CGRect],
                              appGroups: [[Int]], junction: Bool = false) -> (frames: [CGRect], failed: Int?, minimum: CGSize?) {
        guard appGroups.count > 1 else { return apply(targets,windows:windows,previous:previous,junction:junction) }
        let lock = NSLock()
        var actual = previous
        var failures: [(Int,CGSize?)] = []
        DispatchQueue.concurrentPerform(iterations:appGroups.count) { group in
            let indices = appGroups[group]
            let result = apply(indices.map { targets[$0] },windows:indices.map { windows[$0] },
                               previous:indices.map { previous[$0] },junction:junction)
            lock.lock()
            if let index = result.failed { failures.append((indices[index],result.minimum)) }
            else { for (index,frame) in zip(indices,result.frames) { actual[index] = frame } }
            lock.unlock()
        }
        if let failure = failures.min(by:{ $0.0 < $1.0 }) {
            for index in windows.indices where !Geometry.approximately(actual[index],previous[index],tolerance:1) {
                _ = windows[index].resize(from:actual[index],to:previous[index])
            }
            return (previous,failure.0,failure.1)
        }
        return (actual,nil,nil)
    }

    static func apply(_ targets: [CGRect], windows: [ManagedWindow], previous: [CGRect],
                      sameDisplay: Bool = true, junction: Bool = false) -> (frames: [CGRect], failed: Int?, minimum: CGSize?) {
        var actual = previous
        var touched: [Int] = []
        let changed = windows.indices.filter { !Geometry.approximately(previous[$0],targets[$0],tolerance:0.49) }
        let order = changed.sorted { i,j in
            let a = targets[i].width-previous[i].width + targets[i].height-previous[i].height
            let b = targets[j].width-previous[j].width + targets[j].height-previous[j].height
            return a == b ? i < j : a < b
        }
        for index in order {
            let window = windows[index]
            let old = previous[index], target = targets[index]
            touched.append(index)
            if junction { window.resizeAtJunction(from:old,to:target) }
            else { _ = sameDisplay ? window.resize(from:old,to:target) : window.setFrame(target) }
            var frame = window.frame
            func measuredMinimum() -> CGSize? {
                guard let frame else { return nil }
                let width = ResizeEvidence.minimum(requested:target.width,before:old.width,actual:frame.width) ?? 0
                let height = ResizeEvidence.minimum(requested:target.height,before:old.height,actual:frame.height) ?? 0
                return width == 0 && height == 0 ? nil : CGSize(width:width,height:height)
            }
            let firstRead = frame
            if sameDisplay, frame.map({ !Geometry.approximately($0,target,tolerance:2) }) ?? true {
                // AX may apply a write while reporting failure or return its previous
                // frame. Use the complete setter as a bounded fallback.
                _ = window.setFrame(target)
                frame = window.frame
            }
            guard let frame, Geometry.approximately(frame,target,tolerance:2) else {
                let candidate = measuredMinimum()
                let width = candidate.map { abs(($0.width)-(firstRead?.width ?? 0)) <= 1 ? $0.width : 0 } ?? 0
                let height = candidate.map { abs(($0.height)-(firstRead?.height ?? 0)) <= 1 ? $0.height : 0 } ?? 0
                let minimum = width == 0 && height == 0 ? nil : CGSize(width:width,height:height)
                for item in touched.reversed() {
                    guard let current = windows[item].frame,
                          !Geometry.approximately(current,previous[item],tolerance:1) else { continue }
                    _ = windows[item].resize(from:current,to:previous[item])
                }
                return (previous,index,minimum)
            }
            actual[index] = frame
        }
        return (actual,nil,nil)
    }
}

struct LinkedDividerDrag {
    let windows: [ManagedWindow]
    let original: [CGRect]
    private(set) var current: [CGRect]
    let displayID: CGDirectDisplayID?
    let pointer: CGPoint
    private let axes: [AxisDrag]
    private var rejectedTargets: [CGRect]?
    private var nextRetry = -Double.infinity
    private var minimums: [Int:CGSize] = [:]
    private var snaps: [DividerSnap.Tracking]
    private let appGroups: [[Int]]

    private struct AxisDrag {
        let link: DividerLink
        let leading: [Int]
        let trailing: [Int]
        let first: CGFloat
        let second: CGFloat
    }

    init?(links: [DividerLink], pointer: CGPoint) {
        var seen = Set<UUID>()
        windows = links.flatMap(\.windows).filter { seen.insert($0.id).inserted }
        guard windows.allSatisfy(\.isUsable) else { return nil }
        let pids = windows.map(\.pid)
        appGroups = Array(Dictionary(grouping:pids.indices,by:{ pids[$0] }).values)
        original = windows.compactMap(\.frame)
        guard original.count == windows.count else { return nil }
        current = original
        self.pointer = pointer
        snaps = links.map { _ in DividerSnap.Tracking() }
        displayID = original.first.flatMap { Display.containing($0)?.id }
        let indices = Dictionary(uniqueKeysWithValues:windows.enumerated().map { ($0.element.id,$0.offset) })
        let frames = original
        axes = links.map { link in
            let leading = link.leading.compactMap { indices[$0.id] }
            let trailing = link.trailing.compactMap { indices[$0.id] }
            let a = leading.map { link.axis.oriented(frames[$0]).width }.max() ?? 0
            let b = trailing.map { link.axis.oriented(frames[$0]).width }.max() ?? 0
            return AxisDrag(link:link,leading:leading,trailing:trailing,first:a,second:b)
        }
    }

    typealias Update = (ratios: [(axis: PairAxis, percent: Int, snapped: Bool)], limit: ManagedWindow?)

    mutating func update(at point: CGPoint, snapDisabled: Bool, percent: Int? = nil) -> Update {
        var targets = original
        var snapPoints: [CGFloat?] = []
        var limited: ManagedWindow?
        for (axisIndex,axisDrag) in axes.enumerated() {
            let axis = axisDrag.link.axis
            let raw = axis.position(point)-axis.position(pointer)
            let requested = percent.map { (axisDrag.first+axisDrag.second)*DividerSnap.fraction($0)-axisDrag.first }
                ?? snaps[axisIndex].resolve(raw,low:-axisDrag.first,available:axisDrag.first+axisDrag.second,disabled:snapDisabled)
            let limits: (Int) -> (span: CGFloat, minimum: CGFloat) = { [self] index in
                let size = minimums[index] ?? .zero
                let span = axis.oriented(original[index]).width
                return (span,min(span,max(min(160,span),axis == .sideBySide ? size.width : size.height)))
            }
            let leading = axisDrag.leading.map(limits)
            let trailing = axisDrag.trailing.map(limits)
            let delta = LinkedDivider.delta(request:requested,leading:leading,trailing:trailing) ?? 0
            if requested < delta-1, let index = axisDrag.leading.first(where:{ let limit = limits($0); return limit.span+delta <= limit.minimum+1 }) {
                if minimums[index] != nil { limited = windows[index] }
            } else if requested > delta+1, let index = axisDrag.trailing.first(where:{ let limit = limits($0); return limit.span-delta <= limit.minimum+1 }) {
                if minimums[index] != nil { limited = windows[index] }
            }
            snapPoints.append(!snapDisabled && DividerSnap.isSnapPoint(axisDrag.first+requested,total:axisDrag.first+axisDrag.second) ? requested : nil)
            for index in axisDrag.leading { targets[index] = LinkedDivider.resized(targets[index],along:axis,by:delta.rounded(),leading:true) }
            for index in axisDrag.trailing { targets[index] = LinkedDivider.resized(targets[index],along:axis,by:delta.rounded(),leading:false) }
        }
        let now = ProcessInfo.processInfo.systemUptime
        if targets != current && (rejectedTargets != targets || now >= nextRetry || percent != nil) {
            let result = axes.count > 1
                ? DividerFrames.applyParallel(targets,windows:windows,previous:current,appGroups:appGroups,junction:true)
                : DividerFrames.apply(targets,windows:windows,previous:current)
            current = result.frames
            rejectedTargets = result.failed == nil ? nil : targets
            nextRetry = now+0.08
            if let index = result.failed, let minimum = result.minimum {
                let previous = minimums[index] ?? .zero
                minimums[index] = CGSize(width:max(previous.width,minimum.width),height:max(previous.height,minimum.height))
                limited = windows[index]
            } else if result.failed != nil, axes.count > 1 {
                // A window can refuse one dimension without exposing its minimum.
                // Try each requested axis against the last settled layout.
                for entry in axes {
                    let axis = entry.link.axis
                    let oneAxis = zip(targets,current).map { target, settled in
                        let requested = axis.oriented(target)
                        var frame = axis.oriented(settled)
                        frame.origin.x = requested.minX
                        frame.size.width = requested.width
                        return axis.oriented(frame)
                    }
                    let partial = DividerFrames.applyParallel(oneAxis,windows:windows,previous:current,appGroups:appGroups,junction:true)
                    current = partial.frames
                }
            }
        }
        let settled = current
        let ratios = zip(axes,snapPoints).map { entry, snap in
            let axis = entry.link.axis
            let a = entry.leading.map { axis.oriented(settled[$0]).width }.max() ?? 0
            let b = entry.trailing.map { axis.oriented(settled[$0]).width }.max() ?? 0
            return (axis,LinkedDivider.percentage(a,b),snap.map { abs(a-entry.first-$0) <= 1.5 } ?? false)
        }
        return (ratios,limited)
    }

    var verified: Bool {
        zip(windows,current).allSatisfy { window, expected in
            window.frame.map { Geometry.approximately($0,expected,tolerance:2) } ?? false
        }
    }

    func rollback() {
        for (window, frame) in zip(windows,original) where window.frame.map({ !Geometry.approximately($0,frame,tolerance:0.49) }) == true {
            _ = window.setFrame(frame)
        }
    }

    func position(of link: DividerLink) -> CGFloat {
        guard let a = link.leading.first, let index = windows.firstIndex(where:{ $0.id == a.id }) else { return link.position }
        return link.position + link.axis.oriented(current[index]).width-link.axis.oriented(original[index]).width
    }
}

/// Serializes AX writes for one gesture. The caller keeps only the latest pointer
/// while a write is in flight and draws the confirmed frames on the main thread.
final class JunctionResize {
    private let queue = DispatchQueue(label:"dev.splitbar.junction-resize",qos:.userInteractive)
    private var drag: LinkedDividerDrag

    init(_ drag: LinkedDividerDrag) { self.drag = drag }

    func update(at point: CGPoint, snapDisabled: Bool,
                completed: @escaping (LinkedDividerDrag, LinkedDividerDrag.Update) -> Void) {
        queue.async {
            let result = self.drag.update(at:point,snapDisabled:snapDisabled)
            let snapshot = self.drag
            DispatchQueue.main.async { completed(snapshot,result) }
        }
    }

    func finish(cancel: Bool, input: (point: CGPoint, snapDisabled: Bool)?) -> [CGRect]? {
        queue.sync {
            if !cancel, let input { _ = drag.update(at:input.point,snapDisabled:input.snapDisabled) }
            guard !cancel, drag.verified else { drag.rollback(); return nil }
            return drag.current
        }
    }
}
