import AppKit
import ApplicationServices
import TwinSnapCore

final class WindowManager {
    let ax = Accessibility()
    let preview = Preview()
    let green = GreenMenu()
    private let groupUI = GroupPlacementUI()
    var pairs: [String: WindowPair] = [:]
    var timer: Timer?
    var monitors: [Any] = []
    private let minimizeObserver = DividerMinimizeObserver()
    private var minimizing: [UUID:TimeInterval] = [:]
    var status: ((String) -> Void)?
    var paused = false {
        didSet { if paused { stopOperations() } else { refreshPairs() } }
    }
    private var rotationDisplay: Display?
    private var layoutMotion: WindowMotion?
    private var transitionGuide: TransitionGuide?
    private var layoutStartWork: DispatchWorkItem?
    private var undoInterruption: (() -> Void)?
    private var groupRetry: DispatchWorkItem?
    private var isAnimatingLayout: Bool { layoutMotion != nil || pairs.values.contains(where: \.isAnimatingPair) }
    private struct Placement {
        let motion: WindowMotion
        let command: String
        let snapshot: WindowPlacementSnapshot
    }
    private var placements: [UUID: Placement] = [:]
    private var dragWindow: ManagedWindow?
    private var downFrame: CGRect?
    private var downPoint = CGPoint.zero
    private var didMove = false
    private var didRestore = false
    private var pendingFrame: CGRect?
    private var zoneSince = Date.distantPast
    private var lastZone: String?
    private var firstThird: Int?
    private var previousMouse = CGPoint.zero
    private var mouseStillSince = Date()
    private var hoverTimer: Timer?
    private var dockPressPending = false
    private var dockDividerRefresh: DispatchWorkItem?
    private var lastDividerCoverageCheck = -Double.infinity
    private static let fullScanInterval: TimeInterval = 3.25
    private var lastPairRefresh: TimeInterval?
    private var lastPairWindows: [VisibleWindow]?
    private var lastHoverWindows: [VisibleWindow]?
    private var greenNeedsHitTest = true
    private var lastGreenHitTest = -Double.infinity
    private var cachedFocused: ManagedWindow?
    static let undoCommand = "undoPlacement"
    private struct Expansion {
        let key: String
        let axis: PairAxis
        let snapshots: [WindowPlacementSnapshot]
        let expanded: ManagedWindow
        let target: CGRect
    }
    private struct UndoEntry {
        let snapshots: [WindowPlacementSnapshot]
        let expansion: Expansion?
    }
    private var expansion: Expansion? {
        didSet { expansionInvalidSince = nil }
    }
    private var expansionInvalidSince: TimeInterval?
    private var undoHistory: [UndoEntry] = []
    var canUndo: Bool { !paused && !undoHistory.isEmpty && !isAnimatingLayout && placements.isEmpty && !pairs.values.contains(where: \.dragging) }

    private func recordUndo(_ snapshots: [WindowPlacementSnapshot]) {
        guard !snapshots.isEmpty else { return }
        undoHistory.append(UndoEntry(snapshots:snapshots,expansion:expansion))
        trimUndoHistory()
    }

    func trimUndoHistory() {
        let excess = undoHistory.count-Settings.shared.values.undoHistoryLimit
        if excess > 0 { undoHistory.removeFirst(excess) }
    }

    private func undoPlacement() {
        guard canUndo else { return }
        let displays = Display.all
        let onscreen = VisibleWindow.list()
        while let entry = undoHistory.popLast() {
            let snapshots = entry.snapshots.filter { snapshot in
                let window = snapshot.window
                if window.isMinimized { return true }
                guard window.isUsable, let frame = window.frame else { return false }
                return onscreen.contains {
                    $0.pid == window.pid && $0.layer == 0 &&
                        ($0.id == window.windowServerID || Geometry.approximately($0.rect,frame,tolerance:5))
                }
            }
            var previous: [WindowPlacementSnapshot] = []
            var targets: [CGRect] = []
            for snapshot in snapshots {
                let window = snapshot.window
                let minimized = window.isMinimized
                guard let frame = window.frame ?? (minimized ? snapshot.frame : nil),
                      let display = displays.first(where:{ $0.id == snapshot.displayID })
                        ?? Display.containing(frame,in:displays) else { continue }
                previous.append(WindowPlacementSnapshot(window,frame:frame,displayID:display.id,minimized:minimized))
                targets.append(Geometry.clamp(snapshot.frame,to:display.visible))
            }
            guard !previous.isEmpty else { continue }
            let restorable = previous.map(\.window)
            let wanted = snapshots.filter { snapshot in restorable.contains { $0.id == snapshot.window.id } }
            cancelDrag()
            green.hide()
            let rollback = { [weak self] in
                guard let self else { return }
                for item in previous {
                    if item.window.isMinimized && !item.minimized { _ = item.window.unminimize() }
                    if !Geometry.approximately(item.window.frame ?? .null,item.frame,tolerance:0.49) {
                        _ = item.window.setFrame(item.frame)
                    }
                    if item.minimized { _ = item.window.minimize() }
                }
                self.undoHistory.append(entry)
            }
            let complete: (Bool) -> Void = { [weak self] framesRestored in
                guard let self else { return }
                if framesRestored && wanted.allSatisfy({ !$0.minimized || $0.window.minimize() }) {
                    for (snapshot, target) in zip(wanted,targets) { snapshot.restoreMetadata(at:target) }
                    self.expansion = entry.expansion
                    if let expanded = self.expansion?.expanded {
                        _ = AXUIElementPerformAction(expanded.element,kAXRaiseAction as CFString)
                    }
                } else {
                    rollback()
                    self.status?(L10n.text("창의 최소 크기나 앱 제한 때문에 조절할 수 없습니다."))
                }
                self.refreshPairs()
            }
            let unhidden = previous.allSatisfy { !$0.minimized || $0.window.unminimize() }
            let effectiveFrames = unhidden ? restorable.compactMap(\.frame) : []
            guard effectiveFrames.count == restorable.count else { complete(false); return }
            let motionSettings = Settings.shared.values.motion
            if motionSettings.isEnabled, effectiveFrames != targets {
                let ids = Set(restorable.map(\.id))
                for pair in pairs.values where !pair.ids.isDisjoint(with:ids) { pair.hide() }
                let transitions = zip(effectiveFrames,targets).map { FrameTransition(from:$0,to:$1) }
                let motion = WindowMotion(exact:restorable,transitions:transitions,duration:motionSettings.shortcutDuration,
                                          sameDisplay:false) { [weak self] completed, success in
                    guard let self, self.layoutMotion === completed else { return }
                    self.layoutMotion = nil
                    self.undoInterruption = nil
                    complete(success)
                }
                layoutMotion = motion
                undoInterruption = rollback
                let displayID = Display.containing(effectiveFrames[0])?.id
                let screen = NSScreen.screens.first {
                    ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == displayID
                }
                motion.start(on:screen ?? NSScreen.main)
            } else {
                complete(DividerFrames.apply(targets,windows:restorable,previous:effectiveFrames,sameDisplay:false).failed == nil)
            }
            return
        }
    }

    var activeWindow: ManagedWindow? {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
            guard let window = cachedFocused, !Settings.shared.values.ignoredApps.contains(window.bundleID) else { return nil }
            return window
        }
        return ax.focused()
    }
    init() {
        green.perform = { [weak self] id,w in self?.execute(id, window: w) }
        minimizeObserver.changed = { [weak self] element, minimized in
            guard let self else { return }
            if minimized {
                let windows = self.pairs.values.flatMap(\.participatingWindows)
                if let window = windows.first(where:{ CFEqual($0.element,element) }) {
                    self.hideDividersForMinimizing(window)
                }
            } else if self.dockDividerRefresh != nil {
                self.suppressDividersForDockTransition()
            } else {
                self.hideUndisplayedDividers(respondingToPointer:true)
                self.refreshPairs()
            }
        }
    }
    func start() {
        removeLegacyMinimumSizeCaches()
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if event.type == .leftMouseDown { self?.dismissDividerActions(outside:Display.mouse) }
            self?.handle(event)
        }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown, handler: { [weak self] event in
            self?.dismissDividerActions(outside:Display.mouse)
            return event
        }) { monitors.append(m) }
        let pairTimer = Timer(timeInterval: 0.65, repeats: true) { [weak self] _ in self?.refreshPairs(onlyIfChanged: true) }
        RunLoop.main.add(pairTimer, forMode: .common)
        timer = pairTimer
        hoverTimer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in self?.hover() }
        let coverageTimer = Timer(timeInterval:1.0/60.0,repeats:true) { [weak self] _ in
            self?.hideUndisplayedDividers()
        }
        RunLoop.main.add(coverageTimer,forMode:.common)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stopOperations()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.stopOperations()
            self.ax.resetSizeConstraints()
            DiagLog.write("screen parameters changed: reset window size constraints")
        }
    }
    func stopOperations() {
        groupRetry?.cancel()
        groupRetry = nil
        groupUI.dismiss(animated:false)
        let interrupted = rotationDisplay
        rotationDisplay = nil
        let layoutWasPending = layoutStartWork != nil
        clearLayoutGuide(animated:false)
        layoutMotion?.cancel(restore:!layoutWasPending)
        layoutMotion = nil
        undoInterruption?()
        undoInterruption = nil
        let activePlacements = Array(placements.values)
        placements.removeAll()
        for placement in activePlacements { placement.motion.cancel(restore:true) }
        clearPairs()
        cancelDrag()
        green.hide()
        if let interrupted {
            rotationNotice(L10n.text("분할 방향 전환이 중단되었습니다."),on:Display.containing(interrupted.frame))
        }
    }
    private func clearPairs() {
        lastPairWindows = nil
        minimizing.removeAll()
        minimizeObserver.update([])
        let previous = Array(pairs.values)
        pairs.removeAll()
        for pair in previous {
            pair.onFinish = nil
            pair.cancelPairAnimation()
            pair.finish(true)
            pair.hide()
        }
    }
    func execute(_ command: String, window: ManagedWindow? = nil, animate: Bool = false) {
        groupRetry?.cancel()
        groupRetry = nil
        guard !isAnimatingLayout, !pairs.values.contains(where: \.dragging) else { return }
        guard !paused else { status?(L10n.text("SplitBar이 일시 정지되어 있습니다.")); return }
        guard Accessibility.trusted else { Accessibility.request(); status?(Accessibility.permissionInstructions); return }
        if command == Self.undoCommand { undoPlacement(); return }
        if let layout = GroupLayout(command:command) {
            // A group shortcut immediately after a placement supersedes that animation.
            for placement in Array(placements.values) { stopPlacement(for:placement.snapshot.window) }
            arrange(layout, focusedWindow:window, animate:animate)
            return
        }
        if groupUI.choosing != nil { groupUI.dismiss() }
        guard let w = window ?? activeWindow, w.isUsable,
              !Settings.shared.values.ignoredApps.contains(w.bundleID), let current = w.frame, let display = Display.containing(current) else {
            status?(L10n.text("조절 가능한 일반 창을 선택해 주세요.")); return
        }
        // Key repeat should not perpetually restart the same animation.
        if placements[w.id]?.command == command { return }
        let settings = Settings.shared.values
        let target: CGRect
        if let layout = Layout(rawValue: command) {
            switch layout {
            case .restore:
                guard let original = w.originalFrame else { status?(L10n.text("이 창의 저장된 원래 크기가 없습니다.")); return }
                let screen = Display.containing(original) ?? display
                target = Geometry.clamp(original, to: screen.visible)
            case .center:
                target = Geometry.clamp(CGRect(x: display.visible.midX-current.width/2, y: display.visible.midY-current.height/2, width: current.width, height: current.height), to: display.visible)
            case .nextDisplay, .previousDisplay:
                let displays = Display.all.sorted { $0.frame.minX == $1.frame.minX ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
                guard displays.count > 1, let index = displays.firstIndex(where: { $0.id == display.id }) else { status?(L10n.text("연결된 화면이 하나입니다.")); return }
                let next = displays[(index + (layout == .nextDisplay ? 1 : displays.count-1)) % displays.count]
                clearExpansion(involving:[w.id])
                transfer(w, from:display, to:next)
                return
            default:
                guard let unit = layout.unitRect(portrait: settings.portraitThirds && display.visible.height > display.visible.width) else { return }
                target = Geometry.fit(unit: unit, in: display.visible, gap: settings.gap, margin: settings.margin)
            }
        } else if let custom = settings.customLayouts.first(where: { $0.id == command }), custom.isValid {
            target = Geometry.fit(unit: custom.unit, in: display.visible, gap: settings.gap, margin: settings.margin)
        } else { return }
        clearExpansion(involving:[w.id])
        let restoring = command == Layout.restore.rawValue
        if animate, settings.motion.isEnabled, Display.containing(target)?.id == display.id,
           startPlacement(w,target:target,command:command,restoring:restoring,
                          duration:settings.motion.shortcutDuration,screenID:display.id) { return }
        apply(target, to: w)
        if restoring, let frame = w.frame, Geometry.approximately(frame,target) { w.originalFrame = nil; w.lastSnappedFrame = nil }
        DispatchQueue.main.asyncAfter(deadline: .now()+0.15) { [weak self] in self?.refreshPairs() }
    }
    private func transfer(_ window: ManagedWindow, from source: Display, to destination: Display) {
        stopPlacement(for:window)
        guard let before = window.frame else { return }
        if dragWindow?.id == window.id { cancelDrag() }
        let target = Geometry.transfer(before,from:source.visible,to:destination.visible)
        let snapshot = WindowPlacementSnapshot(window,frame:before,displayID:source.id)
        let session = AXGeometrySession(pids:[window.pid])
        let actual = DisplayTransfer.apply(target,from:before,in:destination.visible,
                                           readFrame:{ window.frame },setFrame:window.setFrame,setPosition:window.setPosition)
        session.close()

        if let actual, !Geometry.approximately(actual,before,tolerance:0.49) {
            if window.originalFrame == nil { window.originalFrame = before }
            recordUndo([snapshot])
        }
        if let actual, Display.containing(actual)?.id == destination.id {
            recordPlacement(window,actual:actual,target:target,restoring:false)
        } else {
            status?(L10n.text("대상 디스플레이로 창을 이동할 수 없습니다."))
        }
        DispatchQueue.main.asyncAfter(deadline: .now()+0.15) { [weak self] in self?.refreshPairs() }
    }

    private func arrange(_ layout: GroupLayout, focusedWindow: ManagedWindow?, animate: Bool, allowRetry: Bool = true) {
        guard !paused, Accessibility.trusted, !isAnimatingLayout, !pairs.values.contains(where:\.dragging),
              groupUI.choosing != layout, placements.isEmpty, NSEvent.pressedMouseButtons == 0 else { return }
        groupUI.dismiss(animated:false)
        let displays = Display.all
        let focus = focusedWindow ?? activeWindow
        let focusedFrame = focus?.frame
        guard let display = focusedFrame.flatMap({ Display.containing($0, in: displays) })
            ?? displays.first(where: { $0.frame.contains(Display.mouse) }) ?? displays.first else { return }
        let candidates = groupCandidates(on:display,among:displays)
        if candidates.count < layout.windowCount {
            if allowRetry {
                let retry = DispatchWorkItem { [weak self] in
                    self?.groupRetry = nil
                    self?.arrange(layout,focusedWindow:focusedWindow,animate:animate,allowRetry:false)
                }
                groupRetry = retry
                DispatchQueue.main.asyncAfter(deadline:.now()+0.16,execute:retry)
                return
            }
            let message: String
            switch candidates.count {
            case 0: message = L10n.text("현재 화면에 배치할 수 있는 창이 없습니다.")
            case 1: message = L10n.text("현재 화면에 배치할 수 있는 창이 하나뿐입니다.")
            default: message = L10n.text("현재 화면에 배치할 수 있는 창이 {0}개뿐입니다.", String(describing:candidates.count))
            }
            status?(message)
            showGroupNotice(message,on:display)
            return
        }
        let settings = Settings.shared.values
        if layout == .equalHalves, settings.smartSplit,
           let plan = SmartSplit(frames:candidates.map(\.frame),
                                 focused:candidates.firstIndex { $0.window.id == focus?.id },
                                 screen:display.visible,gap:settings.gap,margin:settings.margin) {
            // Raise only this pair. Automatic selection must never minimize unrelated windows.
            placeGroup(plan.indices.map { candidates[$0] },targets:plan.targets,display:display,
                       animate:animate,remaining:candidates.count > 2 ? [] : nil)
            return
        }
        if candidates.count > layout.windowCount {
            chooseGroup(layout,candidates:candidates,on:display,animate:animate)
            return
        }
        guard let targets = layout.targets(for:candidates.map(\.frame),in:display.visible,gap:settings.gap,margin:settings.margin) else { return }
        placeGroup(candidates, targets:targets, display:display, animate:animate)
    }
    private func chooseGroup(_ layout: GroupLayout, candidates: [(window: ManagedWindow, frame: CGRect)],
                             on display: Display, animate: Bool, message: String? = nil) {
        let fallbackIcon = NSImage(systemSymbolName:"macwindow",accessibilityDescription:nil) ?? NSImage()
        var appDetails: [pid_t: (name: String, icon: NSImage)] = [:]
        let options = candidates.map { entry in
            let pid = entry.window.pid
            if appDetails[pid] == nil {
                let app = NSRunningApplication(processIdentifier:pid)
                appDetails[pid] = (app?.localizedName ?? entry.window.bundleID, app?.icon ?? fallbackIcon)
            }
            let details = appDetails[pid] ?? (entry.window.bundleID, fallbackIcon)
            let title = (axValue(entry.window.element,kAXTitleAttribute) as? String ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
            return GroupWindowOption(id:entry.window.id,application:details.name,
                                     title:title.isEmpty ? details.name : title,icon:details.icon)
        }.sorted {
            let order = $0.application.localizedStandardCompare($1.application)
            return order == .orderedSame ? $0.title.localizedStandardCompare($1.title) == .orderedAscending : order == .orderedAscending
        }
        groupUI.choose(layout,options:options,on:display,message:message) { [weak self] ids in
            self?.applyGroupSelection(ids, layout:layout, displayID:display.id, animate:animate)
        }
    }

    private func showGroupNotice(_ message: String, detail: String? = nil, on display: Display) {
        let junctions = pairs.values.filter { $0.view.junction && $0.panel.isPresented }.map { $0.panel.frame }
        groupUI.notice(message,detail:detail,on:display,avoiding:junctions)
    }

    private func groupCandidates(on display: Display, among displays: [Display]) -> [(window: ManagedWindow, frame: CGRect)] {
        var seen = Set<UUID>()
        return ax.visibleWindows(VisibleWindow.list(),forPlacement:true).filter {
            Display.containing($0.frame, in:displays)?.id == display.id && seen.insert($0.window.id).inserted
        }.sorted { $0.window.id.uuidString < $1.window.id.uuidString }
    }
    private func applyGroupSelection(_ ids: [UUID], layout: GroupLayout, displayID: CGDirectDisplayID, animate: Bool) {
        guard !paused, Accessibility.trusted, !isAnimatingLayout, placements.isEmpty,
              !pairs.values.contains(where:\.dragging),
              ids.count == layout.windowCount, Set(ids).count == ids.count else { return }
        let displays = Display.all
        guard let display = displays.first(where:{ $0.id == displayID }) else { return }
        let current = Dictionary(uniqueKeysWithValues:groupCandidates(on:display,among:displays).map { ($0.window.id,$0) })
        let selected = ids.compactMap { current[$0] }
        guard selected.count == ids.count else {
            let message = L10n.text("선택한 창이 바뀌었습니다. 단축키를 눌러 다시 선택하세요.")
            status?(message)
            showGroupNotice(message,on:display)
            return
        }
        let settings = Settings.shared.values
        let targets = layout.slotFrames(in:display.visible,gap:settings.gap,margin:settings.margin)
        let selectedIDs = Set(ids)
        let remaining = current.values.filter { !selectedIDs.contains($0.window.id) }.map(\.window)
        placeGroup(selected, targets:targets, display:display, animate:animate, remaining:remaining)
    }
    private func clearExpansion(involving ids: Set<UUID>) {
        guard let expansion, expansion.snapshots.contains(where: { ids.contains($0.window.id) }) else { return }
        self.expansion = nil
        expansionInvalidSince = nil
    }

    private func placeGroup(_ candidates: [(window: ManagedWindow, frame: CGRect)], targets: [CGRect], display: Display,
                            animate: Bool, remaining: [ManagedWindow]? = nil, excluded: [String] = [], rotatingThree: Bool = false) {
        let windows = candidates.map(\.window)
        let movingIDs = Set(windows.map(\.id))
        clearExpansion(involving:movingIDs)
        let before = candidates.map { WindowPlacementSnapshot($0.window,frame:$0.frame,displayID:display.id) }
        let transitions = zip(candidates.map(\.frame),targets).map { FrameTransition(from:$0.0,to:$0.1,curve:.decelerate) }
        guard transitions.contains(where: { !Geometry.approximately($0.from,$0.to,tolerance:1) }) else {
            finishArrangement(windows, transitions:transitions, outcome:.placed, display:display,
                              animate:animate, remaining:remaining, excluded:excluded, before:before, alreadyPlaced:true, rotatingThree:rotatingThree)
            return
        }
        cancelDrag()
        green.hide()
        for pair in pairs.values where !movingIDs.isDisjoint(with:pair.ids) {
            pair.hide()
        }
        let settings = Settings.shared.values
        let motionSettings = settings.motion
        let fitting: GroupLayout.Fitting?
        if targets.count == 3 || settings.groupConstraintPolicy == .fitMinimum {
            let known = Dictionary(uniqueKeysWithValues:candidates.enumerated().map { index, candidate in
                (index,candidate.window.knownMinimum(at:candidate.frame))
            }.filter { $0.1 != .zero })
            let cached = GroupLayout.Fitting(targets:targets,gap:settings.gap,knownMinimums:known,workArea:display.visible)
            fitting = cached.targets != nil ? cached : GroupLayout.Fitting(targets:targets,gap:settings.gap,knownMinimums:[:],workArea:display.visible)
        } else {
            fitting = nil
        }
        let motion = WindowMotion(group:windows,transitions:transitions,workArea:display.visible,
                                  fitting:fitting,duration:motionSettings.shortcutDuration) { [weak self] completed, outcome in
            guard let self, self.layoutMotion === completed else { return }
            self.layoutMotion = nil
            self.clearLayoutGuide(animated:outcome == .placed)
            for (index, minimum) in completed.groupMinimums { windows[index].mergeMinimum(minimum) }
            if outcome != .placed {
                let requested = targets.map { NSStringFromRect($0) }.joined(separator:", ")
                let actual = windows.map { $0.frame.map { NSStringFromRect($0) } ?? "nil" }.joined(separator:", ")
                DiagLog.write("group placement outcome=\(outcome) targets=[\(requested)] actual=[\(actual)] minimums=\(completed.groupMinimums)")
            }
            let finalTransitions = zip(transitions,completed.finalTargets).map { FrameTransition(from:$0.from,to:$1) }
            let requestedT = GroupLayout.isTLayout(targets)
            let appliedT = GroupLayout.isTLayout(completed.finalTargets)
            var alternateLayoutNotice: String?
            if outcome == .placed, rotatingThree, appliedT {
                alternateLayoutNotice = L10n.text("방향을 전환해 창 3개를 T자로 배치했습니다.")
            } else if outcome == .placed, targets.count == 3, requestedT != appliedT {
                alternateLayoutNotice = appliedT
                    ? L10n.text("나란히 배치할 수 없어 창 3개를 T자로 배치했습니다.")
                    : L10n.text("T자로 배치할 수 없어 창 3개를 나란히 배치했습니다.")
            }
            self.finishArrangement(windows, transitions:finalTransitions, outcome:outcome, display:display,
                                   animate:animate, remaining:remaining, excluded:excluded, before:before,
                                   restrictions:completed.groupRestrictions, alternateLayoutNotice:alternateLayoutNotice, rotatingThree:rotatingThree)
        }
        motion.onRetarget = { [weak self, weak motion] targets in
            guard let self, let motion, self.layoutMotion === motion else { return }
            self.transitionGuide?.animate(to:targets,duration:0.12)
        }
        layoutMotion = motion
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.id
        }
        if animate && motionSettings.isEnabled && settings.dividerDragPreview {
            let previewTargets = fitting?.targets ?? targets
            startLayoutGuide(motion,from:candidates.map(\.frame),to:previewTargets,on:screen,
                             duration:0.11)
        } else {
            motion.start(on:screen,animated:animate && motionSettings.isEnabled)
        }
    }

    private func startLayoutGuide(_ motion: WindowMotion, from: [CGRect], to targets: [CGRect],
                                  on screen: NSScreen?, duration: TimeInterval) {
        let guide = TransitionGuide(from:from,to:targets)
        transitionGuide = guide
        guide.animate(to:targets,duration:duration)
        let work = DispatchWorkItem { [weak self, weak motion] in
            guard let self, let motion, self.layoutMotion === motion else { return }
            self.layoutStartWork = nil
            motion.start(on:screen,animated:false)
        }
        layoutStartWork = work
        DispatchQueue.main.asyncAfter(deadline:.now()+duration * 0.55,execute:work)
    }

    private func clearLayoutGuide(animated: Bool) {
        layoutStartWork?.cancel()
        layoutStartWork = nil
        transitionGuide?.finish(animated:animated)
        transitionGuide = nil
    }
    private func finishArrangement(_ windows: [ManagedWindow], transitions: [FrameTransition], outcome: GroupLayout.Outcome, display: Display,
                                   animate: Bool, remaining: [ManagedWindow]?, excluded: [String],
                                   before: [WindowPlacementSnapshot], restrictions: [Int: CGSize] = [:],
                                   alreadyPlaced: Bool = false, alternateLayoutNotice: String? = nil, rotatingThree: Bool = false) {
        let settingsHint = L10n.text("설정 → 일반 → 균등 배치에서 이 동작을 바꿀 수 있습니다.")
        let fitReasons = restrictions.keys.sorted().compactMap { index in
            restrictions[index].map { describeMinimum(windows[index],minimum:$0) }
        }
        if case .failed(let rejected) = outcome {
            let descriptions = rejected.filter { restrictions[$0.index] == nil }.map { mismatch in
                describeMismatch(windows[mismatch.index],mismatch,target:transitions[mismatch.index].to)
            }
            if !rotatingThree, Settings.shared.values.groupConstraintPolicy == .reduceCount,
               retryReducedGroup(windows,transitions:transitions,rejected:rejected,displayID:display.id,
                                 animate:animate,remaining:remaining,excluded:excluded + descriptions) { return }
            let message = L10n.text("요청한 크기와 위치로 균등하게 배치할 수 없습니다.")
            let detail = (uniqueReasons(fitReasons + excluded + descriptions) + [settingsHint]).joined(separator:"\n")
            status?([message,detail].joined(separator:"\n"))
            refreshPairs()
            showGroupNotice(message,detail:detail,on:display)
            return
        }
        var snapshots = before.filter { snapshot in
            snapshot.window.frame.map { !Geometry.approximately($0,snapshot.frame,tolerance:0.49) } ?? false
        }
        if !alreadyPlaced {
            for (window, transition) in zip(windows,transitions) {
                if window.originalFrame == nil { window.originalFrame = transition.from }
                window.lastSnappedFrame = window.frame ?? transition.to
            }
        }
        var couldMinimizeAll = true
        if let remaining {
            let displays = Display.all
            let ignored = Settings.shared.values.ignoredApps
            for window in remaining where !ignored.contains(window.bundleID) {
                guard NSRunningApplication(processIdentifier:window.pid)?.isHidden == false,
                      let frame = window.frame, Display.containing(frame,in:displays)?.id == display.id,
                      !window.isFullScreen else { continue }
                let snapshot = WindowPlacementSnapshot(window,frame:frame,displayID:display.id,minimized:window.isMinimized)
                if !window.minimize() { couldMinimizeAll = false }
                else if !snapshot.minimized { snapshots.append(snapshot) }
            }
        }
        var reorderedSettings = false
        if !alreadyPlaced || remaining != nil || !excluded.isEmpty {
            for window in windows.reversed() { _ = AXUIElementPerformAction(window.element,kAXRaiseAction as CFString) }
            if !alreadyPlaced {
                let tiles = transitions.map(\.to)
                // AXRaise can leave the active SplitBar settings window above
                // other apps. Move only that normal window behind the tiles.
                for window in NSApp.windows where window is SplitBarSettingsWindow &&
                        window.isVisible && window.level == .normal {
                    let frame = Geometry.flip(window.frame,primaryHeight:Display.primaryHeight)
                    if tiles.contains(where: { $0.intersects(frame) }) {
                        window.orderBack(nil)
                        reorderedSettings = true
                    }
                }
            }
        }
        recordUndo(snapshots)
        let message: String
        let minimizeNotice = L10n.text("창을 배치했지만 일부 창을 최소화할 수 없습니다.")
        if let alternateLayoutNotice { message = alternateLayoutNotice }
        else if rotatingThree && GroupLayout.isTLayout(transitions.map(\.to)) {
            message = L10n.text("방향을 전환해 창 3개를 T자로 배치했습니다.")
        }
        else if !couldMinimizeAll { message = minimizeNotice }
        else if !excluded.isEmpty { message = L10n.text("배치 가능한 창 {0}개로 분할했습니다.", String(describing:windows.count)) }
        else if !fitReasons.isEmpty { message = L10n.text("창 {0}개의 최소 크기에 맞춰 분할했습니다.", String(windows.count)) }
        else if transitions.count == 2 && abs(transitions[0].to.width-transitions[1].to.width) > 1 { message = L10n.text("창을 배치했습니다.") }
        else { message = alreadyPlaced ? L10n.text("이미 균등하게 배치되어 있습니다.") : L10n.text("창을 균등하게 배치했습니다.") }
        let reasons = uniqueReasons(excluded).map { L10n.text("제외 · ") + $0 } + uniqueReasons(fitReasons)
        var details = reasons.isEmpty ? [] : reasons + [settingsHint]
        if alternateLayoutNotice != nil, !couldMinimizeAll { details.append(minimizeNotice) }
        let detail = details.isEmpty ? nil : details.joined(separator:"\n")
        status?([message,detail].compactMap { $0 }.joined(separator:"\n"))
        refreshPairs()
        if reorderedSettings {
            // WindowServer may publish the new stacking order after the AX call returns.
            DispatchQueue.main.asyncAfter(deadline:.now()+0.04) { [weak self] in
                self?.refreshPairs(onlyIfChanged:true)
            }
        }
        if alternateLayoutNotice != nil || (rotatingThree && GroupLayout.isTLayout(transitions.map(\.to))) ||
            !couldMinimizeAll || (detail != nil && !rotatingThree) {
            showGroupNotice(message,detail:detail,on:display)
        }
    }

    private func describeMismatch(_ window: ManagedWindow, _ mismatch: GroupLayout.Mismatch, target: CGRect) -> String {
        let minimum = mismatch.minimumSize(for:target)
        if minimum != .zero { return describeMinimum(window,minimum:minimum) }
        return window.appName + " · " + L10n.text("목표 크기나 위치를 적용할 수 없음")
    }

    private func describeMinimum(_ window: ManagedWindow, minimum: CGSize) -> String {
        let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0))
        let dimensions = [(L10n.text("너비"),minimum.width),(L10n.text("높이"),minimum.height)].compactMap { label, size in
            size > 0 ? "\(label) \(Double(size).formatted(format)) pt" : nil
        }
        return L10n.text("{0} · 최소 {1}보다 작게 줄일 수 없음", window.appName, dimensions.joined(separator:", "))
    }

    private func uniqueReasons(_ reasons: [String]) -> [String] {
        var seen = Set<String>()
        return reasons.filter { seen.insert($0).inserted }
    }

    private func retryReducedGroup(_ windows: [ManagedWindow], transitions: [FrameTransition],
                                   rejected: [GroupLayout.Mismatch], displayID: CGDirectDisplayID, animate: Bool,
                                   remaining: [ManagedWindow]?, excluded: [String]) -> Bool {
        let settings = Settings.shared.values
        guard !paused, Accessibility.trusted,
              let plan = GroupLayout.reducedLayout(targets:transitions.map(\.to),excluding:rejected.map(\.index)) else { return false }
        let displays = Display.all
        guard let display = displays.first(where:{ $0.id == displayID }),
              let candidates = retryCandidates(plan.indices.map { windows[$0] },on:display,among:displays,settings:settings) else { return false }
        let targets = plan.layout.slotFrames(in:display.visible,gap:settings.gap,margin:settings.margin)
        placeGroup(candidates,targets:targets,display:display,animate:animate,remaining:remaining,excluded:excluded)
        return true
    }

    private func retryCandidates(_ windows: [ManagedWindow], on display: Display, among displays: [Display], settings: Preferences)
        -> [(window: ManagedWindow, frame: CGRect)]? {
        let candidates = windows.compactMap { window -> (window: ManagedWindow, frame: CGRect)? in
            guard !settings.ignoredApps.contains(window.bundleID), window.isUsable,
                  let frame = window.frame, Display.containing(frame,in:displays)?.id == display.id else { return nil }
            return (window,frame)
        }
        return candidates.count == windows.count ? candidates : nil
    }
    private func stopPlacement(for window: ManagedWindow) {
        guard let placement = placements.removeValue(forKey:window.id) else { return }
        placement.motion.cancel(restore:false)
        if let frame = window.frame, !Geometry.approximately(frame,placement.snapshot.frame,tolerance:0.49) {
            recordUndo([placement.snapshot])
        }
    }
    private func startPlacement(_ window: ManagedWindow, target: CGRect, command: String, restoring: Bool,
                                duration: TimeInterval, screenID: CGDirectDisplayID) -> Bool {
        stopPlacement(for:window)
        guard let start = window.frame, !Geometry.approximately(start,target,tolerance:1) else { return false }
        let snapshot = WindowPlacementSnapshot(window,frame:start,displayID:screenID)
        if window.originalFrame == nil { window.originalFrame = start }
        for pair in pairs.values where pair.ids.contains(window.id) { pair.hide() }
        let transition = FrameTransition(from:start,to:target,curve:.decelerate)
        let motion = WindowMotion(window:window,transition:transition,duration:duration) { [weak self, weak window] completed, success in
            guard let self, let window, self.placements[window.id]?.motion === completed else { return }
            self.placements.removeValue(forKey:window.id)
            if success, let actual = window.frame {
                if !Geometry.approximately(actual,start,tolerance:0.49) { self.recordUndo([snapshot]) }
                self.recordPlacement(window,actual:actual,target:target,restoring:restoring)
            } else {
                self.status?(L10n.text("앱이 창 크기 변경을 거부했습니다."))
            }
            self.refreshPairs()
        }
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == screenID
        }
        placements[window.id] = Placement(motion:motion,command:command,snapshot:snapshot)
        motion.start(on:screen)
        return true
    }
    func apply(_ target: CGRect, to w: ManagedWindow, undoFrame: CGRect? = nil) {
        guard !isAnimatingLayout else { return }
        stopPlacement(for:w)
        guard let before = w.frame else { return }
        let snapshot = WindowPlacementSnapshot(w,frame:undoFrame ?? before)
        w.remember()
        guard w.setFrame(target) else { _ = w.setFrame(before); status?(L10n.text("앱이 창 크기 변경을 거부했습니다.")); return }
        if let actual = w.frame {
            if !Geometry.approximately(actual,snapshot.frame,tolerance:0.49) { recordUndo([snapshot]) }
            recordPlacement(w,actual:actual,target:target,restoring:false)
        }
    }
    private func recordPlacement(_ window: ManagedWindow, actual: CGRect, target: CGRect, restoring: Bool) {
        window.lastSnappedFrame = actual
        if restoring && Geometry.approximately(actual,target) {
            window.originalFrame = nil
            window.lastSnappedFrame = nil
        }
        if !Geometry.approximately(actual,target,tolerance:5) { status?(L10n.text("앱의 최소 크기 또는 창 제한 때문에 배치가 일부 조정되었습니다.")) }
        else { status?(L10n.text("창을 배치했습니다.")) }
    }
    func refreshPairs(onlyIfChanged: Bool = false) {
        guard !paused, Accessibility.trusted else {
            if !pairs.isEmpty || !placements.isEmpty { stopOperations() }
            return
        }
        let settings = Settings.shared.values
        if !settings.linkedResize, !pairs.isEmpty { clearPairs() }
        guard dockDividerRefresh == nil, !isAnimatingLayout, placements.isEmpty else { return }
        if let activePair = pairs.values.first(where: \.dragging) {
            activePair.recoverInterruptedDrag()
            return
        }
        guard settings.linkedResize || settings.greenButton else { return }
        let cg = dividerWindows(from:VisibleWindow.list())
        if cg != lastHoverWindows || !onlyIfChanged {
            greenNeedsHitTest = true
            lastHoverWindows = cg
        }
        guard settings.linkedResize else {
            if !onlyIfChanged, let focused = ax.focused() { cachedFocused = focused }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        // WindowServer also exposes changes from apps that do not send accessibility notifications.
        // Periodically revalidate AX-only changes, such as whether a window is resizable.
        if onlyIfChanged, !didMove, cg == lastPairWindows, let lastPairRefresh,
           now - lastPairRefresh < Self.fullScanInterval { return }
        if let focused = ax.focused() { cachedFocused = focused }
        lastPairWindows = cg
        lastPairRefresh = now
        let displays = Display.all
        var seenWindows = Set<UUID>()
        let movingWindowID = didMove ? dragWindow?.id : nil
        minimizing = minimizing.filter { $0.value > now }
        let entries = ax.visibleWindows(cg).compactMap { window, frame -> DividerDiscovery.Entry? in
            guard window.id != movingWindowID, minimizing[window.id] == nil, seenWindows.insert(window.id).inserted,
                  let display = Display.containing(frame,in:displays) else { return nil }
            return DividerDiscovery.Entry(window:window,frame:frame,displayID:display.id)
        }
        let discovery = DividerDiscovery(entries:entries,settings:settings,visibleWindows:cg)
        let detected = discovery.detect()
        let frames = discovery.frames
        var live = Set<String>()
        for item in detected.junctions {
            let pair = divider(key:item.key,link:item.vertical,junction:true)
            pair.show(link:item.vertical,center:item.point.y,companion:item.horizontal,junction:item.point,visibleWindows:cg)
            pair.refreshActionAvailability(using:frames)
            live.insert(item.key)
        }
        for item in detected.segments {
            let pair = divider(key:item.key,link:item.link,junction:false)
            if let offset = item.pairOffset, let a = frames[pair.first.id], let b = frames[pair.second.id] {
                pair.show(a,b,crossOffset:offset,length:item.length,visibleWindows:cg)
            } else {
                pair.show(link:item.link,center:item.center,length:item.length,visibleWindows:cg)
            }
            pair.refreshActionAvailability(using:frames)
            live.insert(item.key)
        }
        if let expansion {
            let valid = expansionIsValid(expansion)
            if valid { expansionInvalidSince = nil }
            if valid, minimizing[expansion.expanded.id] == nil, !live.contains(expansion.key) {
                let a = expansion.snapshots[0], b = expansion.snapshots[1]
                let first = expansion.axis.oriented(a.frame), second = expansion.axis.oriented(b.frame)
                let position = (first.maxX+second.minX)/2
                let cross = max(first.minY,second.minY)...min(first.maxY,second.maxY)
                let link = DividerLink(axis:expansion.axis,leading:[a.window],trailing:[b.window],position:position,cross:cross)
                let point = expansion.axis.oriented(CGPoint(x:position,y:(cross.lowerBound+cross.upperBound)/2))
                if discovery.isExposed(expansion.expanded,at:point,fallback:expansion.target) {
                    let pair = divider(key:expansion.key,link:link,junction:false)
                    pair.show(a.frame,b.frame,crossOffset:0,visibleWindows:cg)
                    live.insert(expansion.key)
                }
            } else if !valid {
                // AX and the WindowServer can report different states while the Dock
                // animates a minimized window. Let that transition settle before clearing.
                if let since = expansionInvalidSince, now-since >= 0.65 { self.expansion = nil }
                else if expansionInvalidSince == nil { expansionInvalidSince = now }
            }
        }
        for key in Array(pairs.keys) where !live.contains(key) { pairs.removeValue(forKey:key)?.hide() }
        minimizeObserver.update(pairs.values.flatMap(\.participatingWindows))
    }

    private func hideDividersForMinimizing(_ window: ManagedWindow) {
        let linked = pairs.values.filter { $0.ids.contains(window.id) }
        guard !linked.isEmpty else { return }
        minimizing[window.id] = ProcessInfo.processInfo.systemUptime+0.75
        lastPairWindows = nil
        for pair in linked {
            pair.finish(true)
            pair.hide()
        }
    }

    private func divider(key: String, link: DividerLink, junction: Bool) -> WindowPair {
        if let existing = pairs[key] { return existing }
        let pair = WindowPair(first:link.leading[0],second:link.trailing[0],axis:link.axis,junction:junction)
        pair.onFinish = { [weak self] in self?.refreshPairs() }
        pair.onRevealActions = { [weak self, weak pair] in self?.dismissDividerActions(except:pair) }
        pair.onStartPairAction = { [weak self, weak pair] in
            guard let self, let pair, !self.paused, !self.isAnimatingLayout, self.placements.isEmpty,
                  !self.pairs.values.contains(where: \.dragging) else { return false }
            self.clearExpansion(involving:pair.ids)
            self.cancelDrag()
            self.green.hide()
            for neighbor in self.pairs.values where !neighbor.ids.isDisjoint(with:pair.ids) { neighbor.hide() }
            return true
        }
        pair.onFailure = { [weak self] in self?.status?(L10n.text("창의 최소 크기나 앱 제한 때문에 조절할 수 없습니다.")) }
        pair.neighborWindow = { [weak self, weak pair] in
            guard let self, let pair, let frames = self.pairActionFrames(pair) else { return nil }
            return self.rotationNeighbor(of:pair,frames:frames)?.window
        }
        pair.onSwapFailure = { [weak self, weak pair] in
            guard let self, let pair else { return }
            let message = L10n.text("현재 배치나 앱의 창 크기 제한 때문에 위치를 교환할 수 없습니다.")
            self.status?(message)
            let anchor = Geometry.flip(pair.panel.frame,primaryHeight:Display.primaryHeight)
            if let display = Display.containing(anchor) { self.showGroupNotice(message,on:display) }
        }
        pair.onMinimum = { [weak self] window, area in
            guard let self, let display = Display.containing(area) else { return }
            let message = L10n.text("{0} 창의 크기 제한으로 이 방향으로 더 조절할 수 없습니다.",window.appName)
            self.status?(message)
            self.showGroupNotice(message,on:display)
        }
        pair.canBeginDrag = { [weak self] in
            guard let self else { return false }
            return !self.paused && !self.isAnimatingLayout && self.placements.isEmpty
                && !self.pairs.values.contains(where: \.dragging)
        }
        pair.sharesWindows = { [weak self, weak pair] in
            guard let self, let pair else { return false }
            let ids = pair.ids
            return self.pairs.values.contains { other in
                other !== pair && !other.ids.isDisjoint(with:ids) && !other.ids.isSubset(of:ids)
            }
        }
        pair.onDragBegan = { [weak self, weak pair] in
            guard let self, let pair else { return }
            self.green.hide()
            for neighbor in self.pairs.values where neighbor !== pair && !neighbor.ids.isDisjoint(with:pair.ids) {
                neighbor.hide()
            }
        }
        pair.recordUndo = { [weak self] in self?.recordUndo($0) }
        pair.canUndo = { [weak self] in self?.canUndo == true }
        pair.undo = { [weak self] in self?.execute(Self.undoCommand) }
        pair.canRestoreExpansion = { [weak self] in self?.expansion?.key == key }
        pair.canRotate = { [weak self, weak pair] in
            guard let self, let pair else { return false }
            return self.rotationTargets(for:pair) != nil
        }
        pair.canExpand = { [weak self, weak pair] in
            guard let self, let pair else { return false }
            return self.expansion == nil && self.expansionFrames(pair) != nil
        }
        pair.rotate = { [weak self, weak pair] in
            guard let self, let pair else { return }
            self.rotate(pair)
        }
        pair.expand = { [weak self, weak pair] leading in
            guard let self, let pair else { return }
            self.expand(pair,key:key,leading:leading)
        }
        pairs[key] = pair
        return pair
    }

    private func pairActionFrames(_ pair: WindowPair) -> [CGRect]? {
        guard !paused, !isAnimatingLayout, placements.isEmpty, !pair.dragging,
              !pair.view.junction, pair.link == nil,
              expansion?.snapshots.contains(where:{ pair.ids.contains($0.window.id) }) != true,
              pair.first.isUsable, pair.second.isUsable,
              let a = pair.first.frame, let b = pair.second.frame,
              pair.axis.isAdjacent(a,b,maximumGap:PairBoundary.maximumGap(configured:Settings.shared.values.gap)) else { return nil }
        return [a,b]
    }

    private func layoutAddsOverlap(_ targets: [CGRect], replacing frames: [CGRect], of pair: WindowPair) -> Bool {
        let listed = VisibleWindow.list().filter { $0.layer == 0 && $0.pid != getpid() }
        let owners = [pair.first,pair.second]
        let ownOrder = owners.enumerated().compactMap { index, window in
            listed.firstIndex { item in
                item.pid == window.pid && (item.id == window.windowServerID ||
                    Geometry.approximately(item.rect,frames[index],tolerance:5))
            }
        }
        let foreground = ownOrder.min().map { listed.prefix($0) } ?? listed.prefix(0)
        return foreground.enumerated().contains { order, item in
            guard !ownOrder.contains(order) else { return false }
            return targets.contains { target in
                let overlap = target.intersection(item.rect)
                guard !overlap.isNull, overlap.width > 2, overlap.height > 2 else { return false }
                let covered = frames.map { $0.intersection(overlap) }.reduce(CGFloat.zero) {
                    $0 + ($1.isNull ? 0 : $1.width*$1.height)
                }
                return overlap.width*overlap.height-covered > max(overlap.width,overlap.height)*2
            }
        }
    }

    private func rotationTargets(for pair: WindowPair, from frames: [CGRect]? = nil,
                                 minimums: [CGSize] = [.zero,.zero]) -> [CGRect]? {
        guard let frames = frames ?? pairActionFrames(pair),
              let display = Display.containing(frames[0].union(frames[1])) else { return nil }
        guard let result = LinkedDivider.rotated(frames[0],frames[1],from:pair.axis,
                                                 minimums:(minimums[0],minimums[1]),within:display.visible) else { return nil }
        let targets = [result.0,result.1]
        return layoutAddsOverlap(targets,replacing:frames,of:pair) ? nil : targets
    }

    private func expansionFrames(_ pair: WindowPair) -> [CGRect]? {
        guard let frames = pairActionFrames(pair) else { return nil }
        let area = frames[0].union(frames[1])
        guard Display.containing(area)?.visible.insetBy(dx:-2,dy:-2).contains(area) == true,
              !layoutAddsOverlap([area],replacing:frames,of:pair) else { return nil }
        return frames
    }

    private func rotationNotice(_ message: String, detail: String? = nil, on display: Display?) {
        status?([message,detail].compactMap { $0 }.joined(separator:"\n"))
        if let display { showGroupNotice(message,detail:detail,on:display) }
    }

    private func rotationNeighbor(of pair: WindowPair, frames: [CGRect]) -> WindowPlacementSnapshot? {
        let union = frames[0].union(frames[1])
        let displays = Display.all
        guard let display = Display.containing(union,in:displays) else { return nil }
        let gap = Settings.shared.values.gap
        let maximumGap = PairBoundary.maximumGap(configured:gap)
        let crossAxis: PairAxis = pair.axis == .stacked ? .sideBySide : .stacked
        let footprint = crossAxis.oriented(union)
        let candidates = ax.visibleWindows(VisibleWindow.list(),forPlacement:true).compactMap { window, frame -> WindowPlacementSnapshot? in
            guard !pair.ids.contains(window.id), !union.intersects(frame),
                  Display.containing(frame,in:displays)?.id == display.id else { return nil }
            let neighbor = crossAxis.oriented(frame)
            let distance = max(neighbor.minX-footprint.maxX,footprint.minX-neighbor.maxX)
            let spansPair = abs(neighbor.minY-footprint.minY) <= 12 && abs(neighbor.maxY-footprint.maxY) <= 12 &&
                (0...maximumGap).contains(distance)
            let group = frames+[frame]
            if GroupLayout.isTLayout(group) {
                guard spansPair else { return nil }
            } else {
                guard GroupLayout.alternateRotation(frames:group,from:pair.axis,gap:gap,minimums:[:]) != nil
                else { return nil }
            }
            return WindowPlacementSnapshot(window,frame:frame,displayID:display.id)
        }
        return candidates.count == 1 ? candidates.first : nil
    }

    private func rotate(_ pair: WindowPair) {
        let anchor = Geometry.flip(pair.panel.frame,primaryHeight:Display.primaryHeight)
        let display = Display.containing(anchor)
        guard let frames = pairActionFrames(pair) else {
            rotationNotice(L10n.text("현재 배치에서는 분할 방향을 전환할 수 없습니다."),on:display)
            return
        }
        let neighbor = rotationNeighbor(of:pair,frames:frames)
        let windows = [pair.first,pair.second]
        if let neighbor, let display, GroupLayout.isTLayout(frames+[neighbor.frame]) {
            let group = frames+[neighbor.frame]
            let groupWindows = windows+[neighbor.window]
            let known = Dictionary(uniqueKeysWithValues:groupWindows.enumerated().map {
                ($0.offset,$0.element.knownMinimum(at:group[$0.offset]))
            })
            guard let alternate = GroupLayout.alternateRotation(frames:group,from:pair.axis,
                      gap:Settings.shared.values.gap,minimums:known) else {
                rotationNotice(L10n.text("현재 배치에서는 분할 방향을 전환할 수 없습니다."),on:display)
                return
            }
            guard pair.onStartPairAction?() != false else { return }
            placeGroup(zip(groupWindows,group).map { (window:$0.0,frame:$0.1) },
                       targets:alternate,display:display,animate:true,rotatingThree:true)
            return
        }
        guard let targets = rotationTargets(for:pair,from:frames), targets != frames else {
            rotationNotice(L10n.text("현재 배치에서는 분할 방향을 전환할 수 없습니다."),on:display)
            return
        }
        guard pair.onStartPairAction?() != false else { return }
        let before = zip(windows,frames).map { WindowPlacementSnapshot($0,frame:$1) }
        let settings = Settings.shared.values.motion
        let targetAxis: PairAxis = pair.axis == .sideBySide ? .stacked : .sideBySide
        let plan = Rotation(axis:targetAxis,targets:targets)
        let known = Dictionary(uniqueKeysWithValues:windows.indices.map {
            ($0,windows[$0].knownMinimum(at:frames[$0]))
        })
        // Old measurements guide the animation but can never veto a new attempt.
        let initial = plan.fit(known) ?? plan.fit([:]) ?? targets
        let transitions = zip(frames,initial).map { FrameTransition(from:$0,to:$1,curve:.decelerate) }
        let motion = WindowMotion(rotation:plan,windows:windows,transitions:transitions,
                                  duration:settings.shortcutDuration) { [weak self] completed, outcome in
            guard let self, self.layoutMotion === completed else { return }
            self.layoutMotion = nil
            self.rotationDisplay = nil
            if case .placed = outcome {
                self.clearLayoutGuide(animated:true)
                for window in windows {
                    AXUIElementPerformAction(window.element,kAXRaiseAction as CFString)
                }
            } else {
                self.clearLayoutGuide(animated:false)
                let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
                let original = frames.map { NSStringFromRect($0) }.joined(separator:", ")
                DiagLog.write("rotation outcome: \(outcome) front=\(front) area=\(NSStringFromRect(plan.bounds)) frames=\(original)")
            }
            if case .constrained(let sizes) = outcome {
                for (index, minimum) in sizes where windows.indices.contains(index) {
                    windows[index].mergeMinimum(minimum)
                }
            }
            switch outcome {
            case .placed(let actual):
                self.recordUndo(before)
                for (snapshot, frame) in zip(before,actual) {
                    if snapshot.original == nil { snapshot.window.originalFrame = snapshot.frame }
                    snapshot.window.lastSnappedFrame = frame
                }
                if abs(targetAxis.oriented(actual[0]).width-targetAxis.oriented(targets[0]).width) > 2 {
                    self.rotationNotice(L10n.text("창 크기에 맞춰 분할 비율을 조정했습니다."),on:display)
                }
            case .constrained(let limits):
                let sizes = windows.indices.map { index in
                    targetAxis.oriented(CGRect(origin:.zero,size:limits[index] ?? .zero)).width
                }
                let available = targetAxis.oriented(plan.bounds).width
                let shortage = Int(ceil(sizes[0]+sizes[1]-available))
                let dimension = targetAxis == .stacked ? L10n.text("높이") : L10n.text("너비")
                let detail = windows.indices.map { "\(windows[$0].appName) \(Int(sizes[$0]))pt" }
                    .joined(separator:" + ") + " > \(Int(available))pt"
                self.rotationNotice(L10n.text("현재 배치에 필요한 {0}보다 {1}pt 부족합니다.",dimension,String(shortage)),
                                    detail:detail,on:display)
            case .rejected:
                self.rotationNotice(L10n.text("두 창이 겹치지 않도록 배치할 수 없어 방향 전환을 중단했습니다."),on:display)
            }
            self.refreshPairs()
        }
        rotationDisplay = display
        layoutMotion = motion
        let screen = pair.panel.screen ?? NSScreen.main
        if settings.isEnabled && Settings.shared.values.dividerDragPreview {
            startLayoutGuide(motion,from:frames,to:initial,on:screen,
                             duration:0.11)
        } else {
            motion.start(on:screen,animated:settings.isEnabled)
        }
    }

    private func expand(_ pair: WindowPair, key: String, leading: Bool) {
        guard expansion == nil, let frames = expansionFrames(pair),
              pair.onStartPairAction?() != false else { return }
        let windows = [pair.first,pair.second]
        let before = zip(windows,frames).map { WindowPlacementSnapshot($0,frame:$1) }
        let index = leading ? 0 : 1
        let expanded = windows[index]
        let target = frames[0].union(frames[1])
        // Keep the companion in its slot under the expanded window, avoiding the
        // asynchronous Dock minimize/unminimize animation during restore and Undo.
        let result = DividerFrames.apply([target],windows:[expanded],previous:[frames[index]])
        if result.failed == nil, AXUIElementPerformAction(expanded.element,kAXRaiseAction as CFString) == .success {
            recordUndo(before)
            expansion = Expansion(key:key,axis:pair.axis,snapshots:before,expanded:expanded,target:target)
        } else {
            _ = expanded.setFrame(frames[index])
            pair.onFailure?()
        }
        refreshPairs()
    }

    private func expansionIsValid(_ state: Expansion) -> Bool {
        !state.expanded.isMinimized
            && state.expanded.frame.map { Geometry.approximately($0,state.target,tolerance:2) } == true
            && state.snapshots.filter { $0.window.id != state.expanded.id }.allSatisfy { snapshot in
                !snapshot.window.isMinimized
                    && snapshot.window.frame.map { Geometry.approximately($0,snapshot.frame,tolerance:2) } == true
            }
    }

    func expansionAction(for window: ManagedWindow?) -> (() -> Void)? {
        guard let window, let pair = pairs.values.first(where:{ $0.hasPlacement &&
            ($0.first.id == window.id || $0.second.id == window.id) && $0.canExpand?() == true }) else { return nil }
        let leading = pair.first.id == window.id
        return { [weak pair] in pair?.expand?(leading) }
    }

    var hasExpansion: Bool { expansion != nil && !paused && !isAnimatingLayout && placements.isEmpty }

    func restoreExpansion() {
        guard hasExpansion, let state = expansion, expansionIsValid(state) else { return }
        guard let current = state.expanded.frame,
              let snapshot = state.snapshots.first(where:{ $0.window.id == state.expanded.id }) else { return }
        let before = WindowPlacementSnapshot(state.expanded,frame:current)
        let result = DividerFrames.apply([snapshot.frame],windows:[state.expanded],previous:[current])
        if result.failed == nil {
            recordUndo([before])
            snapshot.restoreMetadata(at:snapshot.frame)
            expansion = nil
        } else {
            status?(L10n.text("창의 최소 크기나 앱 제한 때문에 조절할 수 없습니다."))
        }
        refreshPairs()
    }

    private func dismissDividerActions(outside point: CGPoint? = nil, except active: WindowPair? = nil) {
        for pair in pairs.values where pair !== active { pair.dismissActions(outside:point) }
    }
    func cancelActiveDivider() -> Bool {
        guard let pair = pairs.values.first(where: \.dragging) else { return false }
        // Leave the event tap before waiting for an in-flight window write.
        DispatchQueue.main.async { [weak pair] in pair?.finish(true) }
        return true
    }

    func cancelDrag() {
        dragWindow = nil; downFrame = nil; didMove = false; didRestore = false
        pendingFrame = nil; lastZone = nil; firstThird = nil; preview.hide()
    }
    func handle(_ event: NSEvent) {
        if event.type == .leftMouseDragged || event.type == .leftMouseUp {
            hideUndisplayedDividers(respondingToPointer:true)
        }
        let mouse = event.cgEvent?.location ?? Display.mouse
        if event.type == .leftMouseDown {
            dockPressPending = !paused && !pairs.isEmpty && isDockPress(at:mouse)
            if dockPressPending { suppressDividersForDockTransition() }
        } else if event.type == .leftMouseUp, dockPressPending {
            dockPressPending = false
            suppressDividersForDockTransition()
        }
        let needsHit = !pairs.isEmpty || !placements.isEmpty || Settings.shared.values.snapping
        let hit = event.type == .leftMouseDown && needsHit && Accessibility.trusted && !paused ? ax.at(mouse) : nil
        if let (window,element) = hit {
            if !pairs.isEmpty,
               (axValue(element,kAXSubroleAttribute) as? String) == kAXMinimizeButtonSubrole {
                hideDividersForMinimizing(window)
                cancelDrag()
                return
            }
            if placements[window.id] != nil {
                stopPlacement(for:window)
                refreshPairs()
            }
        }
        guard !paused, !isAnimatingLayout, Accessibility.trusted, Settings.shared.values.snapping,
              !pairs.values.contains(where: \.dragging) else { return }
        switch event.type {
        case .leftMouseDown:
            cancelDrag(); green.hide()
            if let (w,_) = hit { dragWindow = w; downFrame = w.frame; downPoint = mouse }
        case .leftMouseDragged:
            guard let w = dragWindow, let initial = downFrame, let actual = w.frame else { return }
            if event.modifierFlags.contains(.control) { pendingFrame = nil; preview.hide(); return }
            // Content drags and native resize gestures must never trigger edge snapping.
            if !didMove {
                guard abs(actual.minX-initial.minX)+abs(actual.minY-initial.minY) > 4 else { return }
                guard abs(actual.width-initial.width) < 4 && abs(actual.height-initial.height) < 4 else { cancelDrag(); return }
                didMove = true
            }
            if !didRestore, Settings.shared.values.restoreOnDrag, let original = w.originalFrame, let snapped = w.lastSnappedFrame,
               Geometry.approximately(initial,snapped,tolerance: 5), hypot(mouse.x-downPoint.x,mouse.y-downPoint.y) > 18 {
                let fraction = min(max((downPoint.x-initial.minX)/initial.width,0.05),0.95)
                var restored = CGRect(x: mouse.x-original.width*fraction,y: mouse.y-min(24,downPoint.y-initial.minY),width: original.width,height: original.height)
                if let screen = Display.all.first(where: { $0.frame.contains(mouse) }) { restored = Geometry.clamp(restored,to: screen.visible) }
                _ = w.setFrame(restored); didRestore = true; w.lastSnappedFrame = nil
            }
            updateSnap(mouse)
        case .leftMouseUp:
            if didMove, let w = dragWindow {
                if let frame = pendingFrame, Date().timeIntervalSince(zoneSince) >= Settings.shared.values.snapDelay {
                    apply(frame,to:w,undoFrame:downFrame)
                } else if didRestore, let initial = downFrame, let actual = w.frame,
                          !Geometry.approximately(initial,actual,tolerance:0.49) {
                    recordUndo([WindowPlacementSnapshot(w,frame:initial)])
                }
            }
            cancelDrag()
            DispatchQueue.main.asyncAfter(deadline: .now()+0.2) { [weak self] in self?.refreshPairs() }
        default: break
        }
    }
    private func updateSnap(_ mouse: CGPoint) {
        let p = Settings.shared.values
        guard let screen = Display.all.first(where: { $0.frame.contains(mouse) }),
              let zone = SnapZone.hit(mouse,screen: screen.frame,threshold: p.edgeThreshold,portrait: p.portraitThirds && screen.frame.height > screen.frame.width),
              !p.disabledZones.contains(zone.rawValue) else {
            pendingFrame = nil; lastZone = nil; firstThird = nil; preview.hide(); return
        }
        let command = p.zoneCommands[zone.rawValue] ?? zone.defaultLayout.rawValue
        let portrait = p.portraitThirds && screen.visible.height > screen.visible.width
        var unit = Layout(rawValue: command)?.unitRect(portrait: portrait) ?? p.customLayouts.first(where: { $0.id == command })?.unit
        let thirds: [SnapZone] = [.bottomStart,.bottomMiddle,.bottomEnd]
        if let index = thirds.firstIndex(of: zone), p.zoneCommands[zone.rawValue] == nil {
            if firstThird == nil { firstThird = index }
            if let start = firstThird, abs(start-index) == 1 {
                unit = portrait ? CGRect(x: 0,y: Double(min(start,index))/3,width: 1,height: 2.0/3) : CGRect(x: Double(min(start,index))/3,y: 0,width: 2.0/3,height: 1)
            }
        } else { firstThird = nil }
        guard let unit else { pendingFrame = nil; preview.hide(); return }
        let frame = Geometry.fit(unit: unit,in: screen.visible,gap: p.gap,margin: p.margin)
        let key = "\(screen.id)-\(frame)"
        if lastZone != key { zoneSince = Date(); lastZone = key; pendingFrame = frame; preview.hide() }
        if Date().timeIntervalSince(zoneSince) >= p.snapDelay { preview.show(frame) }
    }
    private func dividerWindows(from snapshot: [VisibleWindow]) -> [VisibleWindow] {
        let ownedWindows = Set(NSApp.windows.filter { $0.isVisible && !($0 is PassivePanel) }.compactMap { CGWindowID(exactly:$0.windowNumber) })
        return snapshot.filter { item in
            item.layer >= 0 && (item.pid == getpid() ? ownedWindows.contains(item.id) : item.layer < 20)
        }
    }

    private func isDockPress(at point: CGPoint) -> Bool {
        guard let dock = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first,
              let display = Display.all.first(where:{ $0.frame.contains(point) }) else { return false }
        let dockPID = dock.processIdentifier
        let covering = VisibleWindow.list().first { $0.layer >= 0 && $0.rect.contains(point) }
        if covering?.pid == dockPID { return true }

        // With auto-hide enabled, Dock items can be exposed before their
        // window is visible in the WindowServer snapshot.
        let edgeDistance = min(point.x-display.frame.minX,display.frame.maxX-point.x,
                               display.frame.maxY-point.y)
        guard edgeDistance <= 110 else { return false }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.04)
        var element: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&element) == .success,
              let element else { return false }
        var pid: pid_t = 0
        return AXUIElementGetPid(element,&pid) == .success && pid == dockPID
    }

    private func suppressDividersForDockTransition() {
        dockDividerRefresh?.cancel()
        for pair in pairs.values { pair.hide(animated:true) }
        let refresh = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.dockPressPending, NSEvent.pressedMouseButtons & 1 != 0 {
                self.suppressDividersForDockTransition()
                return
            }
            self.dockPressPending = false
            self.dockDividerRefresh = nil
            self.refreshPairs()
        }
        dockDividerRefresh = refresh
        DispatchQueue.main.asyncAfter(deadline:.now()+0.48,execute:refresh)
    }

    private func hideUndisplayedDividers(respondingToPointer: Bool = false) {
        guard dockDividerRefresh == nil, !paused, !isAnimatingLayout, placements.isEmpty, !pairs.isEmpty,
              !pairs.values.contains(where: \.dragging) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let pointerActive = respondingToPointer || NSEvent.pressedMouseButtons & 1 != 0
        let minimumInterval = pointerActive ? 1.0/120.0 : 1.0/30.0
        guard now-lastDividerCoverageCheck >= minimumInterval else { return }
        lastDividerCoverageCheck = now
        // The WindowServer exposes the animated bounds before AX reports minimization.
        let visible = dividerWindows(from:VisibleWindow.list())
        let onscreen = Dictionary(uniqueKeysWithValues:visible.map { ($0.id,$0.rect) })
        guard !onscreen.isEmpty else { return }
        let previous = Dictionary(uniqueKeysWithValues:(lastPairWindows ?? []).map { ($0.id,$0.rect) })
        for pair in pairs.values where pair.hasPlacement {
            let participants = pair.participatingWindows
            let moved = participants.contains { window in
                guard let id = window.windowServerID else { return false }
                guard let displayed = onscreen[id] else { return true }
                guard let detected = previous[id] else { return false }
                return !Geometry.approximately(displayed,detected,tolerance:8)
            }
            if moved {
                pair.hide()
                lastPairRefresh = nil
            } else {
                pair.updateVisibility(using:visible)
            }
        }
    }

    private func hover() {
        if !paused, didMove, let frame = pendingFrame, NSEvent.pressedMouseButtons & 1 != 0,
           Date().timeIntervalSince(zoneSince) >= Settings.shared.values.snapDelay, !preview.panel.isPresented {
            preview.show(frame)
        }
        guard !paused, !isAnimatingLayout, Accessibility.trusted, Settings.shared.values.greenButton, dragWindow == nil,
              !pairs.values.contains(where: \.dragging), NSEvent.pressedMouseButtons == 0 else {
            greenNeedsHitTest = true
            green.hide()
            return
        }
        if green.containsMouse { return }
        let mouse = Display.mouse
        if hypot(mouse.x-previousMouse.x,mouse.y-previousMouse.y) > 3 {
            previousMouse = mouse; mouseStillSince = Date()
            greenNeedsHitTest = true
            lastGreenHitTest = -.infinity
            if Date().timeIntervalSince(green.lastShown) > 0.6 { green.hide() }
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let sinceLastHitTest = now - lastGreenHitTest
        guard Date().timeIntervalSince(mouseStillSince) > 0.6, sinceLastHitTest > 0.9,
              greenNeedsHitTest || sinceLastHitTest >= Self.fullScanInterval else { return }
        lastGreenHitTest = now
        greenNeedsHitTest = false
        guard let (w,hit) = ax.at(mouse), let zoom = axElement(axValue(w.element,kAXZoomButtonAttribute)),
              CFEqual(hit,zoom), let frame = axFrame(zoom) else { green.hide(); return }
        green.show(for: w,button: frame)
    }
}
