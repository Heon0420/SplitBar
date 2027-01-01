import AppKit
import QuartzCore
import TwinSnapCore

/// A single app may be busy applying a frame. Only its most recent pending
/// sample is retained, and no other app has to wait for that write.
private final class MotionLane {
    let pid: pid_t
    private let windows: [ManagedWindow]
    private let queue = DispatchQueue(label:"dev.splitbar.motion-app",qos:.userInteractive)
    private let lock = NSLock()
    private let cancellation: DispatchWorkItem
    private var pending: [CGRect]?
    private var running = false
    private var suspended = false
    // From here on, mutable fields belong to the lane queue.
    private var previous: [CGRect]
    private var pacing: MotionPacing
    private var previousWrite: CFTimeInterval?
    private var writes = 0
    private var maxWrite: CFTimeInterval = 0
    private var maxGap: CFTimeInterval = 0

    init(windows: [ManagedWindow], transitions: [FrameTransition], cancellation: DispatchWorkItem) {
        self.windows = windows
        pid = windows[0].pid
        self.cancellation = cancellation
        previous = transitions.map(\.from)
        pacing = MotionPacing(resizes:transitions.contains { $0.from.size != $0.to.size })
    }

    func submit(_ frames: [CGRect]) {
        lock.lock()
        defer { lock.unlock() }
        guard !suspended else { return }
        pending = frames
        if !running {
            running = true
            queue.async { self.writePending() }
        }
    }

    private func writePending() {
        while true {
            lock.lock()
            guard let frames = pending, !suspended, !cancellation.isCancelled else {
                pending = nil
                running = false
                lock.unlock()
                return
            }
            pending = nil
            lock.unlock()

            let start = CACurrentMediaTime()
            guard frames != previous, pacing.shouldWrite(at:start) else { continue }
            for i in frames.indices where previous[i] != frames[i] && !cancellation.isCancelled {
                windows[i].resizeForMotion(from:previous[i],to:frames[i])
            }
            previous = frames
            let end = CACurrentMediaTime()
            pacing.record(start:start,end:end)
            writes += 1
            maxWrite = max(maxWrite,end-start)
            if let previousWrite { maxGap = max(maxGap,start-previousWrite) }
            previousWrite = start
        }
    }

    /// Drop unapplied samples before landing or restoring. A write already
    /// inside Accessibility must finish before a final frame can be sent.
    func discardPending() {
        lock.lock()
        suspended = true
        pending = nil
        lock.unlock()
    }

    func waitUntilIdle() { queue.sync {} }

    func resume() {
        lock.lock()
        suspended = false
        lock.unlock()
    }

    func reset(_ transitions: [FrameTransition]) {
        queue.sync {
            previous = transitions.map(\.from)
            pacing = MotionPacing(resizes:transitions.contains { $0.from.size != $0.to.size })
            // Include the gap across a retarget in the latency measurements.
        }
        resume()
    }

    func statistics() -> (writes: Int, maxWrite: CFTimeInterval, maxGap: CFTimeInterval) {
        queue.sync { (writes,maxWrite,maxGap) }
    }
}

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
    private var lanes: [MotionLane] = []
    private var usesIndependentLanes: Bool {
        switch destination {
        case .group, .rotation, .swap: return true
        case .balance, .exactFrames, .placement: return false
        }
    }
    private let duration: CFTimeInterval
    private let worker = DispatchQueue(label:"dev.splitbar.window-motion",qos:.userInteractive)
    private let ticks: DispatchSourceUserDataAdd
    private var started: CFTimeInterval = 0
    private var pacing = MotionPacing(resizes:false)
    private let profile = CommandLine.arguments.contains("--profile-window-motion")
    private var setupDuration: CFTimeInterval = 0
    private var writeCount = 0
    private var maxWriteDuration: CFTimeInterval = 0
    private var maxWriteGap: CFTimeInterval = 0
    private var previousWrite: CFTimeInterval?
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
    var onRetarget: (([CGRect]) -> Void)?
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
        let fittedTargets = fitting?.targets
        if let fittedTargets {
            transitions = zip(transitions,fittedTargets).map { FrameTransition(from:$0.from,to:$1,curve:$0.curve) }
        }
        let resizes = changesWindowSize
        let hasTargets = fitting == nil || fittedTargets != nil
        self.animated = animated && !resizes && hasTargets
        pacing = MotionPacing(resizes:false)
        if !self.animated {
            worker.async { [weak self] in
                guard let self, !self.finished, !self.cancellation.isCancelled else { return }
                let trusted = Accessibility.trusted
                if trusted, resizes, hasTargets { self.applyFinalTargets() }
                if !self.cancellation.isCancelled { self.finish(shouldCommit:trusted) }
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
            drainPendingLanes()
            if restore { restoreOrigins() }
            geometrySession?.close()
            geometrySession = nil
        }
    }

    private func advance() {
        guard !finished, !cancellation.isCancelled else { return }
        if geometrySession == nil {
            let setupStarted = CACurrentMediaTime()
            geometrySession = AXGeometrySession(pids:windows.map(\.pid))
            started = CACurrentMediaTime()
            setupDuration = started - setupStarted
            if usesIndependentLanes {
                lanes = windowGroups.map { group in
                    MotionLane(windows:group.map { windows[$0] },transitions:group.map { transitions[$0] },
                               cancellation:cancellation)
                }
            }
        }
        let now = CACurrentMediaTime()
        let progress = (now-started)/segmentDuration
        guard progress < 1 else {
            drainPendingLanes()
            let trusted = Accessibility.trusted
            if trusted && !cancellation.isCancelled { applyFinalTargets() }
            if !cancellation.isCancelled { finish(shouldCommit:trusted) }
            return
        }
        let group: Bool
        if case .group = destination { group = true } else { group = false }
        if !group && !Accessibility.trusted { finish(shouldCommit:false); return }

        let frames = transitions.map { $0.displayFrame(at:progress) }
        if !lanes.isEmpty {
            for (lane,indices) in zip(lanes,windowGroups) { lane.submit(indices.map { frames[$0] }) }
            return
        }
        // Shared-edge transactions still advance both windows together.
        guard pacing.shouldWrite(at:now), frames != lastFrames else { return }
        let writeStarted = CACurrentMediaTime()
        let success = applyFrame { [windows, destination, lastFrames] i in
            let previous = lastFrames[i], target = frames[i]
            guard previous != target else { return true }
            switch destination {
            case .group, .rotation, .swap:
                // A rejected intermediate frame is handled by final group fitting.
                windows[i].resizeForMotion(from:previous,to:target)
                return true
            case .exactFrames, .balance:
                return windows[i].resizeInSession(from:previous,to:target)
            case .placement:
                if target.origin != previous.origin && !windows[i].writePositionInSession(target.origin) { return false }
                return target.size == previous.size || windows[i].writeSizeInSession(target.size)
            }
        }
        let writeEnded = CACurrentMediaTime()
        pacing.record(start:writeStarted,end:writeEnded)
        if profile {
            writeCount += 1
            maxWriteDuration = max(maxWriteDuration,writeEnded-writeStarted)
            if let previousWrite { maxWriteGap = max(maxWriteGap,writeStarted-previousWrite) }
            previousWrite = writeStarted
        }
        guard success else { finish(shouldCommit:true); return }
        lastFrames = frames
    }

    private func drainPendingLanes() {
        for lane in lanes { lane.discardPending() }
        for lane in lanes { lane.waitUntilIdle() }
    }

    private var changesWindowSize: Bool {
        transitions.contains {
            abs($0.from.width-$0.to.width) > 1 || abs($0.from.height-$0.to.height) > 1
        }
    }

    private func applyFinalTargets() {
        if geometrySession == nil { geometrySession = AXGeometrySession(pids:windows.map(\.pid)) }
        let targets = finalTargets
        _ = applyFrame { [self] index in
            if !cancellation.isCancelled, let frame = windows[index].frame {
                _ = windows[index].resizeInSession(from:frame,to:targets[index])
            }
            // Verify the whole batch at commit, including rejected writes.
            return true
        }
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

    private func retarget(after rejected: [GroupLayout.Mismatch], requested: [CGRect]) -> Bool {
        drainPendingLanes()
        guard fitRetries < windows.count*2,
              let targets = fitting?.retry(after:rejected,requested:requested) else { return false }
        let actual = windows.compactMap(\.frame)
        guard actual.count == windows.count else { return false }
        transitions = zip(actual,targets).map { FrameTransition(from:$0,to:$1,curve:.smooth) }
        lastFrames = actual
        started = CACurrentMediaTime()
        segmentDuration = min(duration,max(0.16,duration * 0.7))
        if animated, !changesWindowSize {
            pacing = MotionPacing(resizes:false)
            for (lane,indices) in zip(lanes,windowGroups) {
                lane.reset(indices.map { transitions[$0] })
            }
        }
        fitRetries += 1
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.cancellation.isCancelled else { return }
            self.onRetarget?(targets)
        }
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

    /// The solver expects leading/trailing order. A swap reverses the original
    /// indices and group selection order is independent of the target slots.
    private func commitPair(_ plan: Rotation, indices: [Int], allowEdgeResize: Bool = false) -> Rotation.Outcome {
        let ordered = indices.map { windows[$0] }
        var requested = indices.map { transitions[$0].to }
        var attemptedEdgeResize = false
        let outcome = plan.commit(origins:indices.map { origins[$0] },initial:requested,
            read:{ ordered[$0].frame },write:{ i,target in
                requested[i] = target
                let window = ordered[i]
                if window.frame?.size == target.size { _ = window.setPosition(target.origin) }
                else { _ = window.setFrame(target) }
            },recover:{ i,target in
                requested[i] = target
                self.recoverRotationFrame(indices[i],target)
            },wait:{
                func atTarget(_ frames: [CGRect?]) -> Bool {
                    zip(frames,requested).allSatisfy { frame, target in
                        frame.map { Geometry.approximately($0,target,tolerance:0.51) } ?? false
                    }
                }
                let before = ordered.map(\.frame)
                if atTarget(before) { return }
                var last = before
                var stableReads = 0
                for step in 1...9 {
                    Thread.sleep(forTimeInterval:0.015)
                    if self.cancellation.isCancelled { return }
                    let current = ordered.map(\.frame)
                    if atTarget(current) { return }
                    if current != before {
                        stableReads = current == last && current.allSatisfy { $0 != nil } ? stableReads+1 : 0
                        if stableReads >= 2 { return }
                    } else {
                        stableReads = 0
                        // Allow even a roughly 97ms response to arrive before
                        // treating the unchanged baseline as a rejected write.
                        if step >= 7, current.allSatisfy({ $0 != nil }) { return }
                    }
                    last = current
                }
            }, edgeResize:allowEdgeResize ? { i,target in
                let current = ordered[i].frame
                DiagLog.write("edgeResize enter: idx=\(i) current=\(current.map { NSStringFromRect($0) } ?? "nil") target=\(NSStringFromRect(target))")
                attemptedEdgeResize = true
                guard let current else {
                    DiagLog.write("edgeResize skip: idx=\(i) reason=frameUnavailable")
                    return false
                }
                let deficit = max(current.width-target.width,current.height-target.height)
                guard deficit <= 48 else {
                    DiagLog.write("edgeResize skip: idx=\(i) deficit=\(deficit)")
                    return false
                }
                requested[i] = target
                return NativeEdgeResize.apply(ordered[i],target:target,axis:plan.axis,bounds:plan.bounds,
                                              cancelled:{ self.cancellation.isCancelled })
            } : nil, cancelled:{ self.cancellation.isCancelled })
        if allowEdgeResize, !attemptedEdgeResize {
            DiagLog.write("edgeResize notInvoked: rotationOutcome=\(outcome)")
        }
        if case .placed(let actual) = outcome {
            for (i,slot) in indices.enumerated() {
                transitions[slot] = FrameTransition(from:origins[slot],to:actual[i])
            }
        }
        return outcome
    }

    private func waitForAXFrames(read: () -> [CGRect?], atTarget: ([CGRect?]) -> Bool) {
        var last = read()
        if atTarget(last) { return }
        var stableReads = 0
        for _ in 0..<7 {
            Thread.sleep(forTimeInterval:0.015)
            if cancellation.isCancelled { return }
            let current = read()
            stableReads = current == last && current.allSatisfy { $0 != nil } ? stableReads+1 : 0
            if atTarget(current) || stableReads >= 2 { return }
            last = current
        }
    }

    private func commitRotation(_ plan: Rotation) -> Rotation.Outcome {
        let outcome = commitPair(plan,indices:[0,1],allowEdgeResize:true)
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
        drainPendingLanes()
        let commitStarted = CACurrentMediaTime()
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
        if profile {
            let commitDuration = (CACurrentMediaTime()-commitStarted)*1000
            let laneStats = lanes.map { $0.statistics() }
            for (lane,stats) in zip(lanes,laneStats) {
                NSLog("SplitBar motion lane: pid=%d writes=%d maxWrite=%.1fms maxGap=%.1fms",
                      lane.pid,stats.writes,stats.maxWrite*1000,stats.maxGap*1000)
            }
            NSLog("SplitBar motion: windows=%d writes=%d setup=%.1fms maxWrite=%.1fms maxGap=%.1fms commit=%.1fms retargets=%d",
                  windows.count,laneStats.map(\.writes).max() ?? writeCount,setupDuration*1000,
                  (laneStats.map(\.maxWrite).max() ?? maxWriteDuration)*1000,
                  (laneStats.map(\.maxGap).max() ?? maxWriteGap)*1000,commitDuration,fitRetries)
        }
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
                        return !frame.intersects(plan.bounds) && GroupLayout.acceptsGridSnap(frame,target:slots[k],originTolerance:2)
                    }) else { continue }
                    guard case .placed = commitPair(plan,indices:[i,j]) else { return false }
                    let actual = windows.compactMap(\.frame)
                    guard actual.count == slots.count, plan.accepts([actual[i],actual[j]]),
                          others.allSatisfy({ k in
                              GroupLayout.acceptsGridSnap(actual[k],target:slots[k],originTolerance:2) &&
                              !actual[k].intersects(actual[i]) && !actual[k].intersects(actual[j])
                          }) else { return false }
                    let accepted = [i,j].map { GroupLayout.Mismatch(index:$0,actual:actual[$0]) }
                    _ = fitting?.learn(from:rejected+accepted,requested:slots)
                    return true
                }
            }
        }
        return false
    }

    private func finishGroup(in workArea: CGRect) -> GroupLayout.Outcome? {
        drainPendingLanes()
        let read: (Int) -> CGRect? = { self.windows[$0].frame }
        let recover: (Int, CGRect) -> Void = { self.recoverGroupFrame($0,$1,workArea:workArea) }
        if windows.count == 2, fitting != nil {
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
                                            settle:{
                                                self.waitForAXFrames(read:{ self.windows.map(\.frame) }) { frames in
                                                    GroupLayout.matchesSettledTargets(self.transitions,read:{ frames[$0] })
                                                }
                                            },recover:recover,restoreOnFailure:false)
            guard case .failed(let rejected) = result else { return result }
            guard windows.count == 3, retarget(after:rejected,requested:finalTargets) else {
                if windows.count == 3, fitGroupPair(rejected) { return .placed }
                GroupLayout.restore(origins,read:read,write:writeFinal,recover:recover)
                return result
            }
            if changesWindowSize {
                guard !cancellation.isCancelled, Accessibility.trusted else { return .failed(windows:rejected) }
                applyFinalTargets()
            } else if animated {
                return nil
            }
        }
        GroupLayout.restore(origins,read:read,write:writeFinal,recover:recover)
        return .failed(windows:[])
    }
}
