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
        let session = AXGeometrySession(pids:[pid])
        defer { session.close() }
        return resizeInSession(from:old,to:target)
    }

    func resizeInSession(from old: CGRect, to target: CGRect) -> Bool {
        // Shrink before moving; grow after moving to the destination. Otherwise
        // apps can clamp growth against the edge of the old slot.
        guard old.origin != target.origin else { return old.size == target.size || writeSizeInSession(target.size) }
        let intermediate = CGSize(width:min(old.width,target.width),height:min(old.height,target.height))
        if intermediate != old.size { _ = writeSizeInSession(intermediate) }
        let moved = writePositionInSession(target.origin)
        if intermediate == target.size { return moved }
        let sized = writeSizeInSession(target.size)
        return (moved || writePositionInSession(target.origin)) && sized
    }

    /// Live updates need at most one redraw per window in the common case.
    func resizeForMotion(from old: CGRect, to target: CGRect) {
        let shrinkW = target.width < old.width, shrinkH = target.height < old.height
        let growW = target.width > old.width, growH = target.height > old.height
        if (shrinkW || shrinkH) && (growW || growH) && old.origin != target.origin {
            let safeOrigin = CGPoint(x:min(old.minX,target.minX),y:min(old.minY,target.minY))
            if safeOrigin != old.origin { _ = writePositionInSession(safeOrigin) }
            _ = writeSizeInSession(target.size)
            if target.origin != safeOrigin { _ = writePositionInSession(target.origin) }
            return
        }
        let shrink = shrinkW || shrinkH
        if shrink && old.size != target.size { _ = writeSizeInSession(target.size) }
        if old.origin != target.origin { _ = writePositionInSession(target.origin) }
        if !shrink && old.size != target.size { _ = writeSizeInSession(target.size) }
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
    // During a constrained gesture current is the preview. Keep the last
    // verified geometry separately for cancellation and failed commits.
    private var deferred: (base: [CGRect], fixed: PairAxis)?
    private let chain: (order: [Int], seam: Int)?
    private var temporaryFloors: [Int:CGSize] = [:]
    private var minimums: [Int:CGSize] = [:]
    private var snaps: [DividerSnap.Tracking]

    private struct AxisDrag {
        let link: DividerLink
        let leading: [Int]
        let trailing: [Int]
        let first: CGFloat
        let second: CGFloat
    }

    init?(links: [DividerLink], pointer: CGPoint, neighbor: ManagedWindow? = nil) {
        var seen = Set<UUID>()
        windows = (links.flatMap(\.windows) + [neighbor].compactMap { $0 }).filter { seen.insert($0.id).inserted }
        guard windows.allSatisfy(\.isUsable) else { return nil }
        original = windows.compactMap(\.frame)
        guard original.count == windows.count else { return nil }
        current = original
        if neighbor != nil, links.count == 1, let link = links.first, original.count == 3 {
            let row = original.map(link.axis.oriented)
            let order = row.indices.sorted { row[$0].minX < row[$1].minX }
            guard let seam = order.firstIndex(of:0), seam+1 < order.count, order[seam+1] == 1,
                  zip(order,order.dropFirst()).allSatisfy({
                      let a = row[$0], b = row[$1]
                      return (0...PairBoundary.maximumGap(configured:Settings.shared.values.gap)).contains(b.minX-a.maxX) &&
                          abs(a.minY-b.minY) <= 2 && abs(a.maxY-b.maxY) <= 2
                  }) else { return nil }
            chain = (order,seam)
        } else {
            chain = nil
        }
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

    mutating func useSnaps(from preview: Self) { snaps = preview.snaps }

    var initialRatios: Ratios {
        axes.map { ($0.link.axis, LinkedDivider.percentage($0.first,$0.second), false) }
    }

    mutating func update(at point: CGPoint, snapDisabled: Bool, percent: Int? = nil,
                         cancelled: () -> Bool = { false }) -> Update {
        let before = current
        var subdivisions = 0
        var plan = propose(at:point,snapDisabled:snapDisabled,percent:percent)
        let members = windows
        var limited = plan.limit
        // Replan the same sample after learning a minimum, including mouse-up.
        // A failed rollback is never retried against an unverified snapshot.
        for attempt in 0..<6 {
            guard stopped == nil, plan.frames != current else { break }
            if let deferred {
                current = DividerStep.keeping(deferred.fixed,from:deferred.base,in:plan.frames)
                break
            }
            guard !cancelled() else { break }
            let result = DividerStep.apply(previous:current,targets:plan.frames,
                read:{ members[$0].frame },size:{ _ = members[$0].writeSizeInSession($1) },
                move:{ _ = members[$0].writePositionInSession($1) },settle:{ Thread.sleep(forTimeInterval:0.020) })
            switch result {
            case .accepted(let frames):
                current = frames
            case .blocked(let i,let measured):
                logAbort("blocked index=\(i)",targets:plan.frames)
                // An unchanged window can mean the write was ignored. Only
                // learn a floor along an axis that has actually shrunk.
                let floor = CGSize(width:measured.width < original[i].width-0.51 ? measured.width : 0,
                                   height:measured.height < original[i].height-0.51 ? measured.height : 0)
                if chain != nil, measured != .zero {
                    let old = temporaryFloors[i] ?? .zero
                    temporaryFloors[i] = CGSize(width:max(old.width,measured.width),height:max(old.height,measured.height))
                    if floor == .zero {
                        let revised = propose(at:point,snapDisabled:snapDisabled,percent:percent)
                        limited = revised.limit ?? members[i]
                        if attempt < 5, revised.frames != plan.frames { plan = revised; continue }
                        break
                    }
                }
                limited = floor == .zero ? nil : members[i]
                if floor == .zero {
                    guard subdivisions < 3, attempt < 5 else { break }
                    subdivisions += 1
                    plan.frames = zip(current,plan.frames).map { old, target in
                        CGRect(x:old.minX + ((target.minX-old.minX)/2).rounded(.towardZero),
                               y:old.minY + ((target.minY-old.minY)/2).rounded(.towardZero),
                               width:old.width + ((target.width-old.width)/2).rounded(.towardZero),
                               height:old.height + ((target.height-old.height)/2).rounded(.towardZero))
                    }
                    continue
                }
                let old = minimums[i] ?? .zero
                minimums[i] = CGSize(width:max(old.width,floor.width),height:max(old.height,floor.height))
                let revised = propose(at:point,snapDisabled:snapDisabled,percent:percent)
                if attempt < 5, revised.frames != plan.frames {
                    plan = revised
                    limited = plan.limit ?? limited
                    continue
                }
            case .needsRepair(let i):
                logAbort("needsRepair index=\(i)",targets:plan.frames)
                if attempt < 5, reconcileExpansion(i) {
                    plan = propose(at:point,snapDisabled:snapDisabled,percent:percent)
                    continue
                }
                let live = members.compactMap(\.frame)
                if let fixed = DividerStep.expandedAxis(previous:current,live:live,index:i),
                   axes.contains(where: { $0.link.axis != fixed && $0.link.windows.count == 3 }) {
                    deferred = (current,fixed)
                    current = DividerStep.keeping(fixed,from:current,in:plan.frames)
                    break
                }
                stopped = i
                limited = members[i]
            }
            break
        }
        if plan.limit == nil && (before != current || (axes.count > 1 && current != original)) { limited = nil }
        return feedback(snapPoints:plan.snaps,limited:limited)
    }

    // Preview uses only the captured geometry. No AX queries or writes.
    mutating func previewMove(at point: CGPoint, snapDisabled: Bool) -> Update {
        let plan = propose(at:point,snapDisabled:snapDisabled,percent:nil)
        current = plan.frames
        return feedback(snapPoints:plan.snaps,limited:nil)
    }

    private func feedback(snapPoints: [CGFloat?], limited: ManagedWindow?) -> Update {
        let settled = current
        let ratios = zip(axes,snapPoints).map { entry, snap in
            let axis = entry.link.axis
            let a = entry.leading.map { axis.oriented(settled[$0]).width }.max() ?? 0
            let b = entry.trailing.map { axis.oriented(settled[$0]).width }.max() ?? 0
            return (axis,LinkedDivider.percentage(a,b),snap.map { abs(a-entry.first-$0) <= 1.5 } ?? false)
        }
        return (ratios,limited)
    }

    private mutating func propose(at point: CGPoint, snapDisabled: Bool, percent: Int?)
        -> (frames:[CGRect], snaps:[CGFloat?], limit:ManagedWindow?) {
        var targets = original
        if axes.count == 1, minimums.values.contains(where: { $0 != .zero }), let axis = axes.first?.link.axis {
            targets = DividerStep.keeping(axis,from:original,in:current)
        }
        var snapPoints: [CGFloat?] = []
        var limited: ManagedWindow?
        for (axisIndex,axisDrag) in axes.enumerated() {
            let axis = axisDrag.link.axis
            let raw = axis.position(point)-axis.position(pointer)
            // A tiny cross-axis drift at a junction must not trigger a snap.
            let hold = axes.count > 1 && percent == nil && abs(raw) < 4 &&
                axisDrag.leading.allSatisfy { axis.oriented(current[$0]).width == axis.oriented(original[$0]).width }
            let requested = percent.map { (axisDrag.first+axisDrag.second)*DividerSnap.fraction($0)-axisDrag.first }
                ?? (hold ? 0 : snaps[axisIndex].resolve(raw,low:-axisDrag.first,available:axisDrag.first+axisDrag.second,disabled:snapDisabled))
            let limits: (Int) -> (span: CGFloat, minimum: CGFloat) = { [self] index in
                let size = minimums[index] ?? .zero
                let span = axis.oriented(original[index]).width
                let learned = axis == .sideBySide ? size.width : size.height
                let temporary = temporaryFloors[index] ?? .zero
                let held = axis == .sideBySide ? temporary.width : temporary.height
                return (span,max(min(160,span),learned,held))
            }
            if let chain, percent == nil {
                let result = DividerStep.resizeChain(chain.order.map { targets[$0] },axis:axis,
                    seamAfter:chain.seam,delta:requested,minimums:chain.order.map { limits($0).minimum })
                for (index, frame) in zip(chain.order,result.frames) { targets[index] = frame }
                limited = result.limit.map { windows[chain.order[$0]] }
                snapPoints.append(nil)
                continue
            }
            let leading = axisDrag.leading.map(limits)
            let trailing = axisDrag.trailing.map(limits)
            let delta = LinkedDivider.delta(request:requested,leading:leading,trailing:trailing) ?? 0
            if requested < delta-1, let index = axisDrag.leading.first(where:{ let limit = limits($0); return limit.span+delta <= limit.minimum+1 }) {
                if limits(index).minimum > min(160,limits(index).span) { limited = windows[index] }
            } else if requested > delta+1, let index = axisDrag.trailing.first(where:{ let limit = limits($0); return limit.span-delta <= limit.minimum+1 }) {
                if limits(index).minimum > min(160,limits(index).span) { limited = windows[index] }
            }
            snapPoints.append(!snapDisabled && DividerSnap.isSnapPoint(axisDrag.first+requested,total:axisDrag.first+axisDrag.second) ? requested : nil)
            let step = delta.rounded(.towardZero)
            for index in axisDrag.leading { targets[index] = LinkedDivider.resized(targets[index],along:axis,by:step,leading:true) }
            for index in axisDrag.trailing { targets[index] = LinkedDivider.resized(targets[index],along:axis,by:step,leading:false) }
        }
        return (targets,snapPoints,limited)
    }

    private mutating func reconcileExpansion(_ i: Int) -> Bool {
        guard windows.count == 3 else { return false }
        let live = windows.compactMap(\.frame)
        for axis in PairAxis.allCases {
            guard let fit = DividerStep.reconcileT(previous:current,live:live,expanded:i,along:axis) else { continue }
            let j = fit.neighbor
            // Shrink the neighbor first. The expanded tile only needs positioning.
            _ = windows[j].resize(from:live[j],to:fit.frames[j])
            if live[i].origin != fit.frames[i].origin { _ = windows[i].setPosition(fit.frames[i].origin) }
            guard verify(fit.frames) else { _ = restoreVerified(current); return false }
            current = fit.frames
            return true
        }
        return false
    }

    func verify(_ frames: [CGRect], tolerance: CGFloat = 0.51) -> Bool {
        let live = windows.compactMap(\.frame)
        if tolerance == 0.51 { return DividerStep.matches(live,frames) }
        return matchesWithoutOverlap(live,frames,tolerance:tolerance)
    }

    private func hasNoOverlap(_ frames: [CGRect]) -> Bool {
        frames.indices.allSatisfy { i in
            frames[i].width > 0 && frames[i].height > 0 &&
                frames.indices.dropFirst(i+1).allSatisfy { !frames[i].intersects(frames[$0]) }
        }
    }

    private func matchesWithoutOverlap(_ live: [CGRect], _ targets: [CGRect], tolerance: CGFloat) -> Bool {
        live.count == targets.count && hasNoOverlap(live) &&
            zip(live,targets).allSatisfy { Geometry.approximately($0,$1,tolerance:tolerance) }
    }

    @discardableResult
    func restoreVerified(_ targets: [CGRect]) -> Bool {
        guard windows.count == targets.count, windows.allSatisfy(\.isUsable) else { return false }
        let session = AXGeometrySession(pids:windows.map(\.pid))
        defer { session.close() }
        func apply(_ live: [CGRect]) {
            let reduced = zip(live,targets).map { now, target in
                CGSize(width:min(now.width,target.width),height:min(now.height,target.height))
            }
            for i in windows.indices where reduced[i] != live[i].size {
                _ = windows[i].writeSizeInSession(reduced[i])
            }
            for i in windows.indices where live[i].origin != targets[i].origin {
                _ = windows[i].writePositionInSession(targets[i].origin)
            }
            for i in windows.indices where windows[i].frame?.size != targets[i].size {
                _ = windows[i].writeSizeInSession(targets[i].size)
            }
        }
        var live = windows.compactMap(\.frame)
        guard live.count == targets.count else { return false }
        if matchesWithoutOverlap(live,targets,tolerance:0.51) { return true }
        logAbort("restore",targets:targets)
        apply(live)
        for poll in 0...8 {
            if poll > 0 { Thread.sleep(forTimeInterval:0.020) }
            live = windows.compactMap(\.frame)
            if matchesWithoutOverlap(live,targets,tolerance:2) { return true }
            if poll == 4, live.count == targets.count { apply(live) }
        }
        return false
    }

    private func repackFlush(_ live: [CGRect]) -> [CGRect]? {
        guard live.count == current.count else { return nil }
        var targets = current
        for entry in axes {
            let axis = entry.link.axis
            let oriented = targets.map(axis.oriented)
            let observed = live.map(axis.oriented)
            func minimum(_ i: Int) -> CGFloat {
                let span = observed[i].width
                let learned = axis.oriented(CGRect(origin:.zero,size:minimums[i] ?? .zero)).width
                return max(1,learned,span > oriented[i].width+0.51 ? span : 0)
            }
            guard let left = entry.leading.map({ oriented[$0].minX+minimum($0) }).max(),
                  let right = entry.trailing.map({ oriented[$0].maxX-minimum($0)-2 }).min(),
                  let trailingEdge = entry.leading.map({ oriented[$0].maxX }).max(),
                  let leadingEdge = entry.trailing.map({ oriented[$0].minX }).min(),
                  left <= right else { return nil }
            let seam = min(max(((trailingEdge+leadingEdge-2)/2).rounded(),left),right)
            for i in entry.leading {
                var frame = oriented[i]
                frame.size.width = seam-frame.minX
                targets[i] = axis.oriented(frame)
            }
            for i in entry.trailing {
                var frame = oriented[i]
                frame.origin.x = seam+2
                frame.size.width = oriented[i].maxX-frame.minX
                targets[i] = axis.oriented(frame)
            }
        }
        guard hasNoOverlap(targets), restoreVerified(targets) else { return nil }
        let settled = windows.compactMap(\.frame)
        return matchesWithoutOverlap(settled,targets,tolerance:2) ? settled : nil
    }

    func finish(cancel: Bool, cancelled: () -> Bool = { false }) -> [CGRect]? {
        if cancel { restoreVerified(original); return nil }
        func mergeLearned() {
            for (i, size) in minimums where size != .zero { windows[i].mergeMinimum(size) }
        }
        if let deferred, !cancelled() {
            let target = constrainedTarget(from:deferred.base,fixed:deferred.fixed)
            if commit(target,cancelled:cancelled) ||
                (!cancelled() && restoreVerified(deferred.base)) {
                let live = windows.compactMap(\.frame)
                if live.count == windows.count, hasNoOverlap(live) {
                    mergeLearned()
                    return live
                }
            }
        }
        for poll in 0...8 {
            guard !cancelled() else { return nil }
            if poll > 0 { Thread.sleep(forTimeInterval:0.015) }
            let live = windows.compactMap(\.frame)
            if matchesWithoutOverlap(live,current,tolerance:2) { mergeLearned(); return live }
        }
        guard !cancelled() else { return nil }
        let live = windows.compactMap(\.frame)
        if let settled = repackFlush(live) { mergeLearned(); return settled }
        logAbort("finishFailed",targets:current)
        restoreVerified(original)
        return nil
    }

    // Probe only shrinking tiles before enlarging their peers. If the drag
    // exceeds a real width/height limit, move the whole seam up to that limit.
    private func constrainedTarget(from base: [CGRect], fixed: PairAxis) -> [CGRect] {
        guard let moving = axes.first(where: { $0.link.axis != fixed && $0.link.windows.count == 3 }),
              let first = moving.leading.first, windows.allSatisfy(\.isUsable) else { return base }
        let axis = moving.link.axis
        var delta = axis.oriented(current[first]).width - axis.oriented(base[first]).width
        for i in delta > 0 ? moving.trailing : moving.leading {
            let span = axis.oriented(base[i]).width
            let requested = span - abs(delta)
            guard let live = windows[i].frame else { return base }
            var probe = axis.oriented(live)
            if abs(probe.width - requested) <= 0.5 { continue }
            probe.size.width = requested
            _ = windows[i].setSize(axis.oriented(probe).size)
            guard let reply = windows[i].frame else { return base }
            let accepted = max(0,span - axis.oriented(reply).width)
            delta = delta > 0 ? min(delta,accepted) : max(delta,-accepted)
        }
        return base.indices.map { i in
            LinkedDivider.resized(base[i],along:axis,by:delta,leading:moving.leading.contains(i))
        }
    }

    private func commit(_ frames: [CGRect], cancelled: () -> Bool) -> Bool {
        guard windows.allSatisfy(\.isUsable) else { return false }
        for i in frames.indices {
            guard let old = windows[i].frame else { return false }
            if old != frames[i] { _ = windows[i].resize(from:old,to:frames[i]) }
        }
        Thread.sleep(forTimeInterval:0.035)
        return !cancelled() && verify(frames,tolerance:2)
    }

    private func logAbort(_ reason: String, targets: [CGRect]) {
        let before = original.map { NSStringFromRect($0) }
        let requested = targets.map { NSStringFromRect($0) }
        let live = windows.map { $0.frame.map { NSStringFromRect($0) } ?? "nil" }
        DiagLog.write("drag abort: reason=\(reason) orig=\(before) target=\(requested) actual=\(live)")
    }

    func position(of link: DividerLink) -> CGFloat {
        func frames(for members: [ManagedWindow]) -> [CGRect] {
            members.compactMap { member in
                windows.firstIndex(where: { $0.id == member.id }).map { current[$0] }
            }
        }
        return LinkedDivider.gapCenter(leading:frames(for:link.leading),trailing:frames(for:link.trailing),
                                       axis:link.axis) ?? link.position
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
    let previewsLayout: Bool
    // Used strictly on the main thread while previewsLayout is true.
    private var preview: LinkedDividerDrag
    private let applyLive: (Input, LinkedDividerDrag?) -> Result?
    private let settle: (Bool) -> [CGRect]?
    private let cancellation = DispatchWorkItem {}

    init(_ initial: LinkedDividerDrag, pair: Bool = false, grouped: Bool = false, previewOnly: Bool = false, percent: Int? = nil) {
        let staged = previewOnly || grouped || initial.windows.count >= 3
        previewsLayout = staged
        preview = initial
        var drag = initial
        var started = false
        var session: AXGeometrySession?
        let token = cancellation
        applyLive = { input, previewState in
            if session == nil { session = AXGeometrySession(pids:drag.windows.map(\.pid)) }
            if staged || percent != nil {
                // A display change or an external window move invalidates the snapshot.
                guard drag.verify(drag.original,tolerance:3), drag.windows.allSatisfy(\.isUsable) else { return nil }
                if let previewState { drag.useSnaps(from:previewState) }
            }
            started = true
            let previous = drag.current
            var result = drag.update(at:input.point,snapDisabled:input.snapDisabled,percent:percent,
                                     cancelled:{ token.isCancelled })
            if percent != nil, result.limit != nil, drag.current == drag.original {
                result = drag.update(at:input.point,snapDisabled:input.snapDisabled,percent:percent,
                                     cancelled:{ token.isCancelled })
            }
            guard drag.current != previous || result.limit != nil else { return nil }
            if pair {
                let limit = result.limit.flatMap { window in drag.windows.firstIndex { $0.id == window.id } }
                return .pair(drag.current,limit,input.snapDisabled)
            }
            return .linked(drag,result)
        }
        settle = { cancel in
            defer { session?.close(); session = nil }
            guard started else { return nil }
            return drag.finish(cancel:cancel,cancelled:{ token.isCancelled })
        }
    }

    private var latest: Input?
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
        latest = input
        samples.submit(input)
        flush()
    }

    private func flush() {
        guard isTracking, let input = samples.take() else { return }
        if previewsLayout {
            let previous = preview.current
            let update = preview.previewMove(at:input.point,snapDisabled:input.snapDisabled)
            samples.completed()
            if previous != preview.current { present?(.linked(preview,update)) }
            return
        }
        queue.async { [self] in
            let result = self.applyLive(input,nil)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isTracking else { return }
                self.samples.completed()
                if let result { self.present?(result) }
                self.flush()
            }
        }
    }

    func finish(completed: @escaping ([CGRect]?) -> Void) {
        guard isTracking else { return }
        let pending = samples.finish(cancel:false)
        let input = previewsLayout ? latest : pending
        if previewsLayout, let input {
            let update = preview.previewMove(at:input.point,snapDisabled:input.snapDisabled)
            present?(.linked(preview,update))
        }
        clock?.stop()
        clock = nil
        let finalPreview = previewsLayout ? preview : nil
        commit(input:input,preview:finalPreview) { [weak self] result, frames in
            if let result { self?.present?(result) }
            self?.present = nil
            completed(frames)
        }
    }

    func finishRatio(completed: @escaping (ManagedWindow?, [CGRect]?) -> Void) {
        commit(input:(.zero,false),preview:nil) { result, frames in
            if case .linked(_,let update)? = result { completed(update.limit,frames) }
            else { completed(nil,frames) }
        }
    }

    private func commit(input: Input?, preview: LinkedDividerDrag?,
                        completed: @escaping (Result?, [CGRect]?) -> Void) {
        queue.async {
            guard !self.cancellation.isCancelled else { return }
            let started = ProcessInfo.processInfo.systemUptime
            let final = input.flatMap { self.applyLive($0,preview) }
            let frames = self.settle(false)
            if CommandLine.arguments.contains("--profile-window-motion") {
                NSLog("SplitBar divider commit: %.1fms settled=%@",
                      (ProcessInfo.processInfo.systemUptime-started)*1000,frames == nil ? "no" : "yes")
            }
            DispatchQueue.main.async {
                guard !self.cancellation.isCancelled else { return }
                completed(final,frames)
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
