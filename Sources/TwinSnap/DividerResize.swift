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

    /// Live updates need at most one redraw per window in the common case.
    func resizeForMotion(from old: CGRect, to target: CGRect) {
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
    static func apply(_ targets: [CGRect], windows: [ManagedWindow], previous: [CGRect],
                      sameDisplay: Bool = true) -> (frames: [CGRect], failed: Int?) {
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
            _ = sameDisplay ? window.resize(from:old,to:target) : window.setFrame(target)
            var frame = window.frame
            if sameDisplay, frame.map({ !Geometry.approximately($0,target,tolerance:2) }) ?? true {
                // AX may apply a write while reporting failure or return its previous
                // frame. Use the complete setter as a bounded fallback.
                _ = window.setFrame(target)
                frame = window.frame
            }
            guard let frame, Geometry.approximately(frame,target,tolerance:2) else {
                for item in touched.reversed() {
                    guard let current = windows[item].frame,
                          !Geometry.approximately(current,previous[item],tolerance:1) else { continue }
                    _ = windows[item].resize(from:current,to:previous[item])
                }
                return (previous,index)
            }
            actual[index] = frame
        }
        return (actual,nil)
    }
}

struct LinkedDividerDrag {
    let windows: [ManagedWindow]
    let original: [CGRect]
    private(set) var current: [CGRect]
    let displayID: CGDirectDisplayID?
    let pointer: CGPoint
    private let axes: [AxisDrag]
    private var stopped: Int?
    private let protectedSizes: [CGSize]
    private var minimums: [Int:CGSize] = [:]
    private var snaps: [DividerSnap.Tracking]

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
        original = windows.compactMap(\.frame)
        guard original.count == windows.count else { return nil }
        current = original
        protectedSizes = windows.map(\.edgeOnlyFloor)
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

    typealias Ratios = [(axis: PairAxis, percent: Int, snapped: Bool)]
    typealias Update = (ratios: Ratios, limit: ManagedWindow?)

    var initialRatios: Ratios {
        axes.map { ($0.link.axis, LinkedDivider.percentage($0.first,$0.second), false) }
    }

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
                return (span,max(min(160,span),axis == .sideBySide ? size.width : size.height))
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
        if let stopped {
            limited = windows[stopped]
        } else if targets != current {
            if let index = targets.indices.first(where: {
                DividerStep.requiresEdge(from:current[$0].size,to:targets[$0].size,floor:protectedSizes[$0])
            }) {
                limited = windows[index]
            } else {
                let members = windows
                let result = DividerStep.apply(previous:current,targets:targets,
                    read:{ members[$0].frame },
                    size:{ _ = members[$0].setSize($1) },
                    move:{ _ = members[$0].setPosition($1) },
                    settle:{ Thread.sleep(forTimeInterval:0.009) })
                switch result {
                case .accepted(let frames):
                    current = frames
                case .blocked(let index,let floor):
                    limited = windows[index]
                    if floor == .zero {
                        stopped = index
                    } else {
                        let old = minimums[index] ?? .zero
                        minimums[index] = CGSize(width:max(old.width,floor.width),height:max(old.height,floor.height))
                    }
                case .needsRepair(let index):
                    // No further writes against stale frames during this gesture.
                    stopped = index
                    limited = windows[index]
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

    func verify(_ frames: [CGRect]) -> Bool {
        DividerStep.matches(windows.compactMap(\.frame),frames)
    }

    @discardableResult
    func restore(_ frames: [CGRect]) -> Bool {
        for (window, frame) in zip(windows,frames) {
            guard let actual = window.frame, actual != frame, window.isUsable else { continue }
            if actual.size != frame.size { _ = window.setSize(frame.size) }
            if window.frame?.origin != frame.origin { _ = window.setPosition(frame.origin) }
        }
        return verify(frames)
    }

    func finish(cancel: Bool, cancelled: () -> Bool = { false }) -> [CGRect]? {
        if cancel { _ = restore(original); return nil }
        // A delayed AX reply may invalidate the last sample after mouse-up.
        Thread.sleep(forTimeInterval:0.035)
        if verify(current) { return current }
        let repair = NativeEdgeResize()
        if restore(current) {
            Thread.sleep(forTimeInterval:0.025)
            if verify(current) { return current }
        }
        // Some apps grow a perpendicular dimension even on a width-only AX
        // write. Only recover an oversized window against a verified neighbour
        // after release, never while the user is still dragging.
        if !cancelled(), repairOvershoot(repair,cancelled:cancelled) { return current }
        if current != original { _ = restore(original) }
        return nil
    }

    private func repairOvershoot(_ repair: NativeEdgeResize, cancelled: () -> Bool) -> Bool {
        let live = windows.compactMap(\.frame)
        guard live.count == current.count else { return false }
        let mismatched = live.indices.filter { !Geometry.approximately(live[$0],current[$0],tolerance:0.51) }
        guard mismatched.count == 1, let i = mismatched.first else { return false }
        for axis in PairAxis.allCases {
            let target = axis.oriented(current[i]), actual = axis.oriented(live[i])
            guard actual.width >= target.width+3, abs(actual.height-target.height) <= 1,
                  abs(actual.minY-target.minY) <= 1, abs(actual.minX-target.minX) <= 2 else { continue }
            for j in current.indices where j != i {
                let trailing = axis.oriented(current[j]).minX < target.minX
                let a = current[trailing ? j : i], b = current[trailing ? i : j]
                guard axis.isAdjacent(a,b,maximumGap:32), !a.intersects(b) else { continue }
                guard repair.apply(windows[i],partner:windows[j],target:current[i],axis:axis,
                                   trailing:trailing,bounds:a.union(b),cancelled:cancelled) else { return false }
                Thread.sleep(forTimeInterval:0.045)
                return verify(current)
            }
        }
        return false
    }

    func position(of link: DividerLink) -> CGFloat {
        guard let a = link.leading.first, let index = windows.firstIndex(where:{ $0.id == a.id }) else { return link.position }
        return link.position + link.axis.oriented(current[index]).width-link.axis.oriented(original[index]).width
    }
}

/// One instance per gesture. The main thread owns sampling and presentation.
/// Only the serial queue touches the mutable window transaction.
final class DividerResize {
    typealias Input = (point: CGPoint, snapDisabled: Bool)
    enum Result {
        case pair([CGRect], Int?, Bool)
        case linked(LinkedDividerDrag, LinkedDividerDrag.Update)
    }
    private let queue = DispatchQueue(label:"dev.splitbar.divider",qos:.userInteractive)
    private let apply: (Input) -> Result?
    private let settle: (Bool) -> [CGRect]?
    private let cancellation = DispatchWorkItem {}

    init(_ initial: LinkedDividerDrag, pair: Bool = false) {
        var drag = initial
        apply = { input in
            let result = drag.update(at:input.point,snapDisabled:input.snapDisabled)
            if pair {
                let limit = result.limit.flatMap { window in drag.windows.firstIndex { $0.id == window.id } }
                return .pair(drag.current,limit,input.snapDisabled)
            }
            return .linked(drag,result)
        }
        let token = cancellation
        settle = { drag.finish(cancel:$0,cancelled:{ token.isCancelled }) }
    }

    private var samples = DragSampler<Input>()
    private var clock: MotionClock?
    private var present: ((Result) -> Void)?
    private(set) var lastPointerEvent = ProcessInfo.processInfo.systemUptime
    var isTracking: Bool { clock != nil }

    func start(on screen: NSScreen?, present: @escaping (Result) -> Void) {
        self.present = present
        clock = MotionClock(screen:screen) { [weak self] in
            self?.samples.refresh()
            self?.flush()
        }
    }

    func submit(_ input: Input) {
        guard isTracking else { return }
        lastPointerEvent = ProcessInfo.processInfo.systemUptime
        samples.submit(input)
        flush()
    }

    private func flush() {
        guard isTracking, let input = samples.take() else { return }
        queue.async { [self] in
            let result = self.apply(input)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.samples.completed()
                if let result { self.present?(result) }
                self.flush()
            }
        }
    }

    func finish(completed: @escaping ([CGRect]?) -> Void) {
        guard isTracking else { return }
        clock?.stop()
        clock = nil
        let input = samples.finish(cancel:false)
        queue.async {
            guard !self.cancellation.isCancelled else { return }
            let final = input.flatMap(self.apply)
            let frames = self.settle(false)
            DispatchQueue.main.async {
                if let final { self.present?(final) }
                self.present = nil
                completed(frames)
            }
        }
    }

    func cancel() {
        cancellation.cancel()
        clock?.stop()
        clock = nil
        present = nil
        // Wait for in-flight writes before restoring the original positions.
        queue.sync { _ = settle(true) }
    }
}
