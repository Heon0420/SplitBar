import AppKit
import QuartzCore
import TwinSnapCore

/// The display wakes the worker. The worker samples time when it can make a write,
/// so a slow Accessibility call cannot build a queue of outdated positions.
final class WindowMotion: NSObject {
    private enum Destination {
        case placement
        case group(workArea: CGRect)
        case swap(PairSwap)
        case balance(PairBalance)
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
    private let completed: (WindowMotion, GroupLayout.Outcome) -> Void
    private var stopClock: (() -> Void)?
    private var lastDisplayTick: CFTimeInterval = 0
    // Accessed only on the worker queue once the clock starts.
    private var finished = false
    private var lastPositions: [CGPoint]
    private var lastSizes: [CGSize]
    private var lastSizeWrite: CFTimeInterval = 0
    private var fitting: GroupLayout.Fitting?
    private var fitRetries = 0
    private var groupWriteCost: [CFTimeInterval]
    private var nextGroupResize: [Int]
    private var pendingGroupSizes: [Int: (size: CGSize, time: CFTimeInterval)] = [:]
    private var lastGroupProbe: CFTimeInterval = 0
    private var animated = false
    var groupRestrictions: [Int: CGSize] { fitting?.restrictions ?? [:] }
    var groupMinimums: [Int: CGSize] { fitting?.minimums ?? [:] }
    var finalTargets: [CGRect] { transitions.map(\.to) }

    convenience init(plan: PairSwap, first: ManagedWindow, second: ManagedWindow, duration: CFTimeInterval,
                     completed: @escaping (WindowMotion, Bool) -> Void) {
        self.init(windows:[first,second], transitions:[
            FrameTransition(from:plan.first,to:plan.second,curve:.quick),
            FrameTransition(from:plan.second,to:plan.first,curve:.quick)
        ], destination:.swap(plan), duration:duration) { motion, outcome in completed(motion,outcome == .placed) }
    }

    convenience init(balance plan: PairBalance, first: ManagedWindow, second: ManagedWindow,
                     duration: CFTimeInterval, completed: @escaping (WindowMotion, Bool) -> Void) {
        self.init(windows:[first,second],transitions:[plan.first,plan.second],destination:.balance(plan),
                  duration:duration) { motion, outcome in completed(motion,outcome == .placed) }
    }

    convenience init(window: ManagedWindow, transition: FrameTransition, duration: CFTimeInterval,
                     completed: @escaping (WindowMotion, Bool) -> Void) {
        self.init(windows:[window],transitions:[transition],destination:.placement,duration:duration) { motion, outcome in
            completed(motion,outcome == .placed)
        }
    }

    convenience init(group windows: [ManagedWindow], transitions: [FrameTransition], workArea: CGRect,
                     fitting: GroupLayout.Fitting?, duration: CFTimeInterval,
                     completed: @escaping (WindowMotion, GroupLayout.Outcome) -> Void) {
        self.init(windows:windows,transitions:transitions,destination:.group(workArea:workArea),duration:duration,
                  fitting:fitting,completed:completed)
    }

    private init(windows: [ManagedWindow], transitions: [FrameTransition], destination: Destination,
                 duration: CFTimeInterval, fitting: GroupLayout.Fitting? = nil,
                 completed: @escaping (WindowMotion, GroupLayout.Outcome) -> Void) {
        self.windows = windows
        windowGroups = Array(Dictionary(grouping: windows.indices, by: { windows[$0].pid }).values)
        self.transitions = transitions
        origins = transitions.map(\.from)
        self.destination = destination
        self.duration = duration
        segmentDuration = duration
        self.fitting = fitting
        self.completed = completed
        lastPositions = transitions.map { $0.from.origin }
        lastSizes = transitions.map { $0.from.size }
        groupWriteCost = Array(repeating:0,count:windowGroups.count)
        nextGroupResize = Array(repeating:0,count:windowGroups.count)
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
        let screenRate = screen?.maximumFramesPerSecond ?? 0
        let nativeRate = screenRate > 0 ? screenRate : 60
        let rate: Int
        if case .group = destination { rate = min(nativeRate,60) }
        else { rate = nativeRate }
        if #available(macOS 14.0, *), let screen {
            let link = screen.displayLink(target:self,selector:#selector(displayTick(_:)))
            let maximum = Float(rate)
            link.preferredFrameRateRange = CAFrameRateRange(minimum:min(60,maximum),maximum:maximum,preferred:maximum)
            lastDisplayTick = CACurrentMediaTime()
            link.add(to:.main,forMode:.common)
            let backup = Timer(timeInterval:1/60.0,repeats:true) { [weak self] _ in
                guard let self, CACurrentMediaTime()-self.lastDisplayTick > 0.07 else { return }
                self.ticks.add(data:1)
            }
            RunLoop.main.add(backup,forMode:.common)
            stopClock = { link.invalidate(); backup.invalidate() }
        } else {
            let timer = Timer(timeInterval:1/Double(rate),repeats:true) { [weak self] _ in self?.ticks.add(data:1) }
            RunLoop.main.add(timer,forMode:.common)
            stopClock = { timer.invalidate() }
        }
    }

    @objc private func displayTick(_ sender: AnyObject) {
        lastDisplayTick = CACurrentMediaTime()
        ticks.add(data:1)
    }

    // Used only for interruption such as quitting or changing Spaces. Wait for any
    // in-flight write before rolling back, so it can never overwrite the restoration.
    func cancel(restore: Bool) {
        stopClock?()
        stopClock = nil
        worker.sync {
            if !finished { ticks.cancel() }
            finished = true
            if restore { restoreOrigins() }
        }
    }

    private func advance() {
        guard !finished else { return }
        let now = CACurrentMediaTime()
        if case .group = destination {
            advanceGroup(at:now)
            return
        }
        guard Accessibility.trusted else { finish(shouldCommit:false); return }
        let progress = (now-started)/segmentDuration
        guard progress < 1 else { finish(shouldCommit:true); return }

        let frames = transitions.map { $0.frame(at:progress) }
        let positions = frames.map { CGPoint(x:$0.minX.rounded(),y:$0.minY.rounded()) }
        // Swap is primarily movement; for a resize, aim to update sizes on every refresh.
        let updateSize: Bool
        if case .swap = destination { updateSize = now-lastSizeWrite >= 1/45.0 }
        else { updateSize = true }
        let sizes = updateSize ? frames.map {
            CGSize(width:$0.width.rounded(),height:$0.height.rounded())
        } : lastSizes
        if updateSize { lastSizeWrite = now }
        let previousPositions = lastPositions, writtenSizes = lastSizes
        let move: (Int) -> Bool = { [windows] i in
            let window = windows[i]
            if positions[i] != previousPositions[i] && !window.setPosition(positions[i]) { return false }
            return sizes[i] == writtenSizes[i] || window.setSize(sizes[i])
        }
        // Some apps reject intermediate sizes but still accept the final placement.
        guard applyFrame(move) else {
            if case .swap = destination { finish(shouldCommit:false) }
            else { finish(shouldCommit:true) }
            return
        }
        lastPositions = positions
        lastSizes = sizes
    }

    private func advanceGroup(at now: CFTimeInterval) {
        if checkGroupSizeReadback(at:now) { return }
        let elapsed = now - started
        guard elapsed < segmentDuration else { finish(shouldCommit:Accessibility.trusted); return }
        let frames = transitions.map { $0.frame(at:elapsed/segmentDuration) }
        let positions = frames.map { CGPoint(x:$0.minX.rounded(),y:$0.minY.rounded()) }
        let previousPositions = lastPositions, previousSizes = lastSizes
        // Independent apps can redraw concurrently. Within each app, write both edges
        // on the same tick when fast, and rotate the resize budget when AX gets slow.
        var sizes = previousSizes
        var costs = groupWriteCost
        var next = nextGroupResize
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: windowGroups.count) { group in
            let indices = self.windowGroups[group]
            let start = self.nextGroupResize[group]
            let began = CACurrentMediaTime()
            let budget = 1.0 / 120
            let slow = self.groupWriteCost[group] > budget
            var resized = false
            var writes: [(Int, CGSize)] = []
            var nextStart = start
            for offset in indices.indices {
                let slot = (start + offset) % indices.count
                let i = indices[slot]
                let window = self.windows[i]
                let size = CGSize(width:frames[i].width.rounded(),height:frames[i].height.rounded())
                let resize = size != previousSizes[i] && (!resized || (!slow && CACurrentMediaTime()-began < budget))
                let shrink = size.width < previousSizes[i].width || size.height < previousSizes[i].height
                if resize && shrink { _ = window.setSize(size) }
                if positions[i] != previousPositions[i] { _ = window.setPosition(positions[i]) }
                if resize && !shrink { _ = window.setSize(size) }
                if resize {
                    writes.append((i,size))
                    resized = true
                    nextStart = (slot+1) % indices.count
                }
            }
            let cost = CACurrentMediaTime()-began
            lock.lock()
            for (i,size) in writes { sizes[i] = size }
            costs[group] = self.groupWriteCost[group] * 0.5 + cost * 0.5
            next[group] = nextStart
            lock.unlock()
        }
        groupWriteCost = costs
        nextGroupResize = next
        lastPositions = positions
        lastSizes = sizes
        if let fitting {
            for i in sizes.indices where pendingGroupSizes[i] == nil {
                let known = fitting.minimums[i] ?? .zero
                let shrinkWidth = sizes[i].width < previousSizes[i].width && (known.width == 0 || sizes[i].width < known.width)
                let shrinkHeight = sizes[i].height < previousSizes[i].height && (known.height == 0 || sizes[i].height < known.height)
                if shrinkWidth || shrinkHeight { pendingGroupSizes[i] = (sizes[i],now) }
            }
        }
    }

    private func checkGroupSizeReadback(at now: CFTimeInterval) -> Bool {
        guard !pendingGroupSizes.isEmpty, now-lastGroupProbe >= 0.05 else { return false }
        let pending = pendingGroupSizes.filter { now-$0.value.time >= 0.025 }
        guard !pending.isEmpty else { return false }
        lastGroupProbe = now
        for index in pending.keys { pendingGroupSizes.removeValue(forKey:index) }
        let lock = NSLock()
        var rejected: [GroupLayout.Mismatch] = []
        _ = applyFrame { [windows] i in
            guard let request = pending[i], let actual = axSize(windows[i].element),
                  (self.lastSizes[i].width <= request.size.width && actual.width > request.size.width + 3 ||
                   self.lastSizes[i].height <= request.size.height && actual.height > request.size.height + 3) else { return true }
            // Check the original size request after the app has had time to apply it.
            lock.lock()
            rejected.append(.init(index:i,actual:CGRect(origin:.zero,size:actual)))
            lock.unlock()
            return true
        }
        let requested = lastSizes.map { CGRect(origin:.zero,size:$0) }
        if retarget(rejected,requested:requested) { return true }
        if !rejected.isEmpty, fitting?.targets == nil {
            finish(shouldCommit:Accessibility.trusted)
            return true
        }
        return false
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

    private func groupShrinkMismatches(sizes: [CGSize], previousSizes: [CGSize]) -> [GroupLayout.Mismatch] {
        var checked = [Int]()
        for i in sizes.indices where sizes[i].width < previousSizes[i].width || sizes[i].height < previousSizes[i].height {
            // Check the shrinking window before moving its neighbors to the tentative boundary.
            if windows[i].setSize(sizes[i]) { lastSizes[i] = sizes[i] }
            if let actual = axSize(windows[i].element), exceeds(actual, sizes[i]) { checked.append(i) }
        }
        guard !checked.isEmpty else { return [] }
        Thread.sleep(forTimeInterval:0.035)
        return checked.compactMap { i -> GroupLayout.Mismatch? in
            guard let actual = windows[i].frame, exceeds(actual.size,sizes[i]) else { return nil }
            return .init(index:i,actual:actual)
        }
    }

    private func exceeds(_ actual: CGSize, _ requested: CGSize) -> Bool {
        actual.width > requested.width + 3 || actual.height > requested.height + 3
    }

    private func retarget(_ rejected: [GroupLayout.Mismatch], requested: [CGRect]) -> Bool {
        guard !rejected.isEmpty, fitRetries < windows.count, fitting?.learn(from:rejected,requested:requested) == true,
              let targets = fitting?.targets else { return false }
        let actual = windows.compactMap(\.frame)
        guard actual.count == windows.count else { return false }
        let remaining = segmentDuration - (CACurrentMediaTime() - started)
        transitions = zip(actual,targets).map { FrameTransition(from:$0,to:$1,curve:animated ? .continuation : .smooth) }
        lastPositions = actual.map(\.origin)
        lastSizes = actual.map(\.size)
        started = CACurrentMediaTime()
        segmentDuration = min(duration,max(0.12,remaining))
        pendingGroupSizes.removeAll(keepingCapacity:true)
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

    private func finish(shouldCommit: Bool) {
        let outcome: GroupLayout.Outcome
        if !shouldCommit {
            restoreOrigins()
            outcome = .failed(windows:[])
        } else {
            switch destination {
            case .swap(let plan):
                outcome = plan.commit(read:{ windows[$0].frame },write:writeFinal) ? .placed : .failed(windows:[])
            case .balance(let plan):
                outcome = plan.commit(read:{ windows[$0].frame },write:writeFinal) ? .placed : .failed(windows:[])
            case .group(let workArea):
                guard let result = finishGroup(in:workArea) else { return }
                outcome = result
            case .placement:
                // A placement can succeed at a size constrained by the app.
                let success = writeFinal(0,transitions[0].to)
                outcome = success ? .placed : .failed(windows:[])
                if !success { restoreOrigins() }
            }
        }
        finished = true
        ticks.cancel()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.stopClock?()
            self.stopClock = nil
            self.completed(self,outcome)
        }
    }

    private func finishGroup(in workArea: CGRect) -> GroupLayout.Outcome? {
        let read: (Int) -> CGRect? = { self.windows[$0].frame }
        let recover: (Int, CGRect) -> Void = { self.recoverGroupFrame($0,$1,workArea:workArea) }
        while fitting == nil || fitting?.targets != nil {
            if fitting != nil {
                let targets = finalTargets
                let rejected = groupShrinkMismatches(sizes:targets.map(\.size),previousSizes:lastSizes)
                if retarget(rejected,requested:targets) {
                    if animated { return nil }
                    continue
                }
                if fitting?.targets == nil { break }
            }
            let result = GroupLayout.commit(transitions,read:read,write:writeFinal,
                                            settle:{ Thread.sleep(forTimeInterval:0.045) },recover:recover,
                                            restoreOnFailure:fitting == nil)
            guard fitting != nil, case .failed(let rejected) = result else { return result }
            guard retarget(rejected,requested:finalTargets) else {
                GroupLayout.restore(origins,read:read,write:writeFinal,recover:recover)
                return result
            }
            if animated { return nil }
        }
        GroupLayout.restore(origins,read:read,write:writeFinal,recover:recover)
        return .failed(windows:[])
    }
}
