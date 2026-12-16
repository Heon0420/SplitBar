import AppKit
import QuartzCore
import TwinSnapCore

/// The display wakes the worker. The worker samples time when it can make a write,
/// so a slow Accessibility call cannot build a queue of outdated positions.
final class WindowMotion: NSObject {
    private enum Destination {
        case placement
        case group(workArea: CGRect)
        case rotation(Rotation)
        case swap(PairSwap)
        case balance(PairBalance)
        case exactFrames(sameDisplay: Bool)
    }
    private var transitions: [FrameTransition]
    private let origins: [CGRect]
    private let destination: Destination
    private let windows: [ManagedWindow]
    private let windowGroups: [[Int]]
    private let duration: CFTimeInterval
    private let worker = DispatchQueue(label:"dev.splitbar.window-motion",qos:.userInteractive)
    private let ticks: DispatchSourceUserDataAdd
    private var started = CACurrentMediaTime()
    private var segmentDuration: CFTimeInterval
    private enum Result {
        case action(Bool)
        case rotation(Rotation.Outcome)
        case group(GroupLayout.Outcome)

        var succeeded: Bool {
            if case .action(let success) = self { return success }
            return false
        }
    }
    private let completed: (WindowMotion, Result) -> Void
    private var clock: MotionClock?
    // Accessed only on the worker queue once the clock starts.
    private var finished = false
    private let cancellation = DispatchWorkItem {}
    private var geometrySession: AXGeometrySession?
    private var lastFrames: [CGRect]
    private var fitting: GroupLayout.Fitting?
    private var fitRetries = 0
    private var animated = false
    var groupRestrictions: [Int: CGSize] { fitting?.restrictions ?? [:] }
    var groupMinimums: [Int: CGSize] { fitting?.minimums ?? [:] }
    var finalTargets: [CGRect] { transitions.map(\.to) }

    convenience init(plan: PairSwap, first: ManagedWindow, second: ManagedWindow, duration: CFTimeInterval,
                     completed: @escaping (WindowMotion, Bool) -> Void) {
        let targets = plan.positionOnlyTargets ?? [plan.second,plan.first]
        self.init(windows:[first,second], transitions:[
            FrameTransition(from:plan.first,to:targets[0],curve:.quick),
            FrameTransition(from:plan.second,to:targets[1],curve:.quick)
        ], destination:.swap(plan), duration:duration) { motion, outcome in completed(motion,outcome.succeeded) }
    }

    convenience init(balance plan: PairBalance, first: ManagedWindow, second: ManagedWindow,
                     duration: CFTimeInterval, completed: @escaping (WindowMotion, Bool) -> Void) {
        self.init(windows:[first,second],transitions:[plan.first,plan.second],destination:.balance(plan),
                  duration:duration) { motion, outcome in completed(motion,outcome.succeeded) }
    }

    convenience init(exact windows: [ManagedWindow], transitions: [FrameTransition], duration: CFTimeInterval,
                     sameDisplay: Bool = true, completed: @escaping (WindowMotion, Bool) -> Void) {
        self.init(windows:windows,transitions:transitions,destination:.exactFrames(sameDisplay:sameDisplay),duration:duration) { motion,outcome in
            completed(motion,outcome.succeeded)
        }
    }

    convenience init(window: ManagedWindow, transition: FrameTransition, duration: CFTimeInterval,
                     completed: @escaping (WindowMotion, Bool) -> Void) {
        self.init(windows:[window],transitions:[transition],destination:.placement,duration:duration) { motion, outcome in
            completed(motion,outcome.succeeded)
        }
    }

    convenience init(rotation: Rotation, windows: [ManagedWindow], transitions: [FrameTransition],
                     duration: CFTimeInterval, completed: @escaping (WindowMotion, Rotation.Outcome) -> Void) {
        self.init(windows:windows,transitions:transitions,destination:.rotation(rotation),duration:duration) { motion,result in
            if case .rotation(let outcome) = result { completed(motion,outcome) }
            else { completed(motion,.rejected) }
        }
    }

    convenience init(group windows: [ManagedWindow], transitions: [FrameTransition], workArea: CGRect,
                     fitting: GroupLayout.Fitting?, duration: CFTimeInterval,
                     completed: @escaping (WindowMotion, GroupLayout.Outcome) -> Void) {
        self.init(windows:windows,transitions:transitions,destination:.group(workArea:workArea),duration:duration,
                  fitting:fitting) { motion,result in
            if case .group(let outcome) = result { completed(motion,outcome) }
            else { completed(motion,.failed(windows:[])) }
        }
    }

    private init(windows: [ManagedWindow], transitions: [FrameTransition], destination: Destination,
                 duration: CFTimeInterval, fitting: GroupLayout.Fitting? = nil,
                 completed: @escaping (WindowMotion, Result) -> Void) {
        self.windows = windows
        windowGroups = Array(Dictionary(grouping: windows.indices, by: { windows[$0].pid }).values)
        self.transitions = transitions
        origins = transitions.map(\.from)
        self.destination = destination
        self.duration = duration
        segmentDuration = duration
        self.fitting = fitting
        self.completed = completed
        lastFrames = origins
        ticks = DispatchSource.makeUserDataAddSource(queue:worker)
        super.init()
        ticks.setEventHandler { [weak self] in self?.advance() }
        ticks.activate()
    }

    func start(on screen: NSScreen?, animated: Bool = true) {
        started = CACurrentMediaTime()
        self.animated = animated
        if let fitting, let targets = fitting.targets {
            transitions = zip(transitions,targets).map { FrameTransition(from:$0.from,to:$1) }
        }
        if !animated || (fitting != nil && fitting?.targets == nil) {
            worker.async { [weak self] in
                guard let self, !self.finished else { return }
                self.finish(shouldCommit:Accessibility.trusted)
            }
            return
        }
        clock = MotionClock(screen:screen) { [weak self] in self?.ticks.add(data:1) }
    }

    // Used only for interruption such as quitting or changing Spaces. Wait for any
    // in-flight write before rolling back, so it can never overwrite the restoration.
    func cancel(restore: Bool) {
        cancellation.cancel()
        clock?.stop()
        clock = nil
        worker.sync {
            if !finished { ticks.cancel() }
            finished = true
            if restore { restoreOrigins() }
            geometrySession?.close()
            geometrySession = nil
        }
    }

    private func advance() {
        guard !finished else { return }
        if geometrySession == nil { geometrySession = AXGeometrySession(pids:windows.map(\.pid)) }
        let now = CACurrentMediaTime()
        let progress = (now-started)/segmentDuration
        guard progress < 1 else { finish(shouldCommit:Accessibility.trusted); return }
        let group: Bool
        if case .group = destination { group = true } else { group = false }
        if !group && !Accessibility.trusted { finish(shouldCommit:false); return }

        // Sample all windows at a single time. When an app is slow the dispatch
        // source coalesces refreshes for the whole layout, never individual edges.
        let frames = transitions.map { $0.displayFrame(at:progress) }
        guard frames != lastFrames else { return }
        let success = applyFrame { [windows, destination, lastFrames] i in
            let previous = lastFrames[i], target = frames[i]
            guard previous != target else { return true }
            switch destination {
            case .group, .rotation, .swap:
                // A rejected intermediate frame is handled by final group fitting.
                windows[i].resizeForMotion(from:previous,to:target)
                return true
            case .exactFrames, .balance:
                return windows[i].resize(from:previous,to:target)
            case .placement:
                if target.origin != previous.origin && !windows[i].setPosition(target.origin) { return false }
                return target.size == previous.size || windows[i].setSize(target.size)
            }
        }
        guard success else { finish(shouldCommit:true); return }
        lastFrames = frames
    }

    private func applyFrame(_ move: (Int) -> Bool) -> Bool {
        if windowGroups.count == 1 { return windowGroups[0].allSatisfy(move) }
        // Separate apps can receive their Accessibility requests in the same refresh interval.
        let lock = NSLock()
        var succeeded = true
        DispatchQueue.concurrentPerform(iterations:windowGroups.count) { index in
            if !windowGroups[index].allSatisfy(move) {
                lock.lock()
                succeeded = false
                lock.unlock()
            }
        }
        return succeeded
    }

    private func writeFinal(_ index: Int, _ frame: CGRect) -> Bool { windows[index].setFrame(frame) }

    private func restoreOrigins() {
        for (i, origin) in origins.enumerated() { _ = writeFinal(i,origin) }
    }

    private func retarget(_ rejected: [GroupLayout.Mismatch], requested: [CGRect]) -> Bool {
        guard fitRetries < windows.count*2,
              let targets = fitting?.retry(after:rejected,requested:requested) else { return false }
        let actual = windows.compactMap(\.frame)
        guard actual.count == windows.count else { return false }
        let remaining = segmentDuration - (CACurrentMediaTime() - started)
        transitions = zip(actual,targets).map { FrameTransition(from:$0,to:$1,curve:animated ? .continuation : .smooth) }
        lastFrames = actual
        started = CACurrentMediaTime()
        segmentDuration = min(duration,max(0.12,remaining))
        fitRetries += 1
        return true
    }

    private func recoverGroupFrame(_ index: Int, _ target: CGRect, workArea: CGRect) {
        let window = windows[index]
        guard let actual = window.frame else { return }
        let sizeMatches = abs(actual.width-target.width) <= 3 && abs(actual.height-target.height) <= 3
        if !sizeMatches {
            // Resize where the whole target can fit, then put the window back in its slot.
            if abs(actual.minY-workArea.minY) > 1 {
                _ = window.setPosition(CGPoint(x:target.minX,y:workArea.minY))
                Thread.sleep(forTimeInterval:0.025)
            }
            _ = window.setSize(target.size)
        }
        _ = window.setPosition(target.origin)
    }

    private func recoverRotationFrame(_ index: Int, _ target: CGRect) {
        let window = windows[index]
        // Anchor before growing, then reassert the position after the app clamps its size.
        _ = window.setPosition(target.origin)
        Thread.sleep(forTimeInterval:0.018)
        if window.frame?.size != target.size { _ = window.setSize(target.size) }
        _ = window.setPosition(target.origin)
    }

    private(set) var rotationFailure: NativeEdgeResize.Failure?

    /// The solver expects leading/trailing order. A swap reverses the original
    /// indices and group selection order is independent of the target slots.
    private func commitPair(_ plan: Rotation, indices: [Int]) -> Rotation.Outcome {
        let ordered = indices.map { windows[$0] }
        let resize = NativeEdgeResize()
        let outcome = plan.commit(origins:indices.map { origins[$0] },initial:indices.map { transitions[$0].to },
            read:{ ordered[$0].frame }, write:{ i,target in
                let window = ordered[i]
                if window.frame?.size == target.size { _ = window.setPosition(target.origin) }
                else { _ = window.setFrame(target) }
            },recover:{ self.recoverRotationFrame(indices[$0],$1) },
            wait:{ Thread.sleep(forTimeInterval:0.045) },
            edgeResize:{ i,target in
                resize.apply(ordered[i],partner:ordered[1-i],target:target,
                    axis:plan.axis,trailing:i == 1,bounds:plan.bounds,cancelled:{ self.cancellation.isCancelled })
            }, cancelled:{ self.cancellation.isCancelled })
        rotationFailure = resize.failure
        if case .placed(let actual) = outcome {
            for (i,slot) in indices.enumerated() {
                transitions[slot] = FrameTransition(from:origins[slot],to:actual[i])
            }
        }
        return outcome
    }

    private func commitRotation(_ plan: Rotation) -> Rotation.Outcome {
        let outcome = commitPair(plan,indices:[0,1])
        if case .placed = outcome { return outcome }
        GroupLayout.restore(origins,read:{ self.windows[$0].frame },write:writeFinal,recover:recoverRotationFrame)
        return outcome
    }

    private func commitSwap(_ swap: PairSwap) -> Bool {
        guard let axis = swap.axis, swap.positionOnlyTargets != nil else {
            return swap.commit(read:{ windows[$0].frame },write:writeFinal)
        }
        let plan = Rotation(axis:axis,targets:[transitions[1].to,transitions[0].to])
        if case .placed = commitPair(plan,indices:[1,0]) { return true }
        GroupLayout.restore(origins,read:{ self.windows[$0].frame },write:writeFinal,recover:recoverRotationFrame)
        return false
    }

    private func commitPlacement() -> Bool {
        let target = transitions[0].to
        if writeFinal(0,target) { return true }
        // A slow app can reply before WindowServer has applied its frame.
        Thread.sleep(forTimeInterval:0.035)
        return windows[0].frame.map { Geometry.approximately($0,target,tolerance:2) } == true
            || writeFinal(0,target)
    }

    /// Only group fitting may request another animation segment instead of completing.
    private func commitDestination() -> Result? {
        switch destination {
        case .swap(let plan):
            return .action(commitSwap(plan))
        case .balance(let plan):
            return .action(plan.commit(read:{ windows[$0].frame },write:writeFinal))
        case .rotation(let plan):
            return .rotation(commitRotation(plan))
        case .group(let area):
            return finishGroup(in:area).map(Result.group)
        case .exactFrames(let sameDisplay):
            let actual = windows.compactMap(\.frame)
            let ok = actual.count == windows.count
                && DividerFrames.apply(finalTargets,windows:windows,previous:actual,sameDisplay:sameDisplay).failed == nil
            if !ok { restoreOrigins() }
            return .action(ok)
        case .placement:
            let ok = commitPlacement()
            if !ok { restoreOrigins() }
            return .action(ok)
        }
    }

    private func finish(shouldCommit: Bool) {
        if geometrySession == nil { geometrySession = AXGeometrySession(pids:windows.map(\.pid)) }
        let outcome: Result
        if shouldCommit {
            guard let result = commitDestination() else { return }
            outcome = result
        } else {
            restoreOrigins()
            outcome = .action(false)
        }
        finished = true
        geometrySession?.close()
        geometrySession = nil
        ticks.cancel()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.clock?.stop()
            self.clock = nil
            self.completed(self,outcome)
        }
    }

    /// Retry the affected row or column without disturbing a third window.
    /// Only use rectangular slots with a shared cross-axis and verify the
    /// complete group before accepting the result.
    private func fitGroupPair(_ rejected: [GroupLayout.Mismatch]) -> Bool {
        let slots = finalTargets
        guard (2...3).contains(slots.count) else { return false }
        for axis in PairAxis.allCases {
            let frames = slots.map(axis.oriented)
            for i in frames.indices {
                for j in frames.indices where frames[i].maxX <= frames[j].minX {
                    guard abs(frames[i].minY-frames[j].minY) <= 1,
                          abs(frames[i].maxY-frames[j].maxY) <= 1,
                          rejected.allSatisfy({ $0.index == i || $0.index == j }) else { continue }
                    let plan = Rotation(axis:axis,targets:[slots[i],slots[j]])
                    let others = slots.indices.filter { $0 != i && $0 != j }
                    guard others.allSatisfy({ k in
                        guard let frame = windows[k].frame else { return false }
                        return !frame.intersects(plan.bounds) && Geometry.approximately(frame,slots[k],tolerance:1)
                    }) else { continue }
                    guard case .placed = commitPair(plan,indices:[i,j]) else { return false }
                    let actual = windows.compactMap(\.frame)
                    guard actual.count == slots.count, plan.accepts([actual[i],actual[j]]),
                          others.allSatisfy({ k in
                              Geometry.approximately(actual[k],slots[k],tolerance:1) &&
                              !actual[k].intersects(actual[i]) && !actual[k].intersects(actual[j])
                          }) else { return false }
                    fitting = nil
                    return true
                }
            }
        }
        return false
    }

    private func finishGroup(in workArea: CGRect) -> GroupLayout.Outcome? {
        let read: (Int) -> CGRect? = { self.windows[$0].frame }
        let recover: (Int, CGRect) -> Void = { self.recoverGroupFrame($0,$1,workArea:workArea) }
        if windows.count == 2 {
            if fitGroupPair([]) { return .placed }
            let mismatches = windows.indices.compactMap { i -> GroupLayout.Mismatch? in
                guard let frame = read(i), !Geometry.approximately(frame,transitions[i].to,tolerance:0.5) else { return nil }
                return GroupLayout.Mismatch(index:i,actual:frame)
            }
            GroupLayout.restore(origins,read:read,write:writeFinal,recover:recover)
            return .failed(windows:mismatches)
        }
        while fitting == nil || fitting?.targets != nil {
            // Intermediate sizes can lag while an app redraws. Learn constraints
            // only after committing and retrying the final frame.
            let result = GroupLayout.commit(transitions,read:read,write:writeFinal,
                                            settle:{ Thread.sleep(forTimeInterval:0.045) },recover:recover,
                                            restoreOnFailure:false)
            guard case .failed(let rejected) = result else { return result }
            guard windows.count == 3, retarget(rejected,requested:finalTargets) else {
                if windows.count == 3, fitGroupPair(rejected) { return .placed }
                GroupLayout.restore(origins,read:read,write:writeFinal,recover:recover)
                return result
            }
            if animated { return nil }
        }
        GroupLayout.restore(origins,read:read,write:writeFinal,recover:recover)
        return .failed(windows:[])
    }
}
