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
    var status: ((String) -> Void)?
    var paused = false {
        didSet { if paused { stopOperations() } else { refreshPairs() } }
    }
    private var groupMotion: WindowMotion?
    private var groupRetry: DispatchWorkItem?
    private var isAnimatingLayout: Bool { groupMotion != nil || pairs.values.contains(where: \.isAnimatingPair) }
    private struct Placement {
        let motion: WindowMotion
        let command: String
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
    private static let fullScanInterval: TimeInterval = 3.25
    private var lastPairRefresh: TimeInterval?
    private var lastPairWindows: [VisibleWindow]?
    private var lastHoverWindows: [VisibleWindow]?
    private var greenNeedsHitTest = true
    private var lastGreenHitTest = -Double.infinity
    private var cachedFocused: ManagedWindow?
    var activeWindow: ManagedWindow? {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
            guard let window = cachedFocused, !Settings.shared.values.ignoredApps.contains(window.bundleID) else { return nil }
            return window
        }
        return ax.focused()
    }
    init() {
        green.perform = { [weak self] id,w in self?.execute(id, window: w) }
    }
    func start() {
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
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stopOperations()
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            self?.stopOperations()
        }
    }
    func stopOperations() {
        groupRetry?.cancel()
        groupRetry = nil
        groupUI.dismiss(animated:false)
        groupMotion?.cancel(restore:true)
        groupMotion = nil
        let activePlacements = Array(placements.values)
        placements.removeAll()
        for placement in activePlacements { placement.motion.cancel(restore:true) }
        clearPairs()
        cancelDrag()
        green.hide()
    }
    private func clearPairs() {
        lastPairWindows = nil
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
        guard Accessibility.trusted else { Accessibility.request(); status?(L10n.text("시스템 설정에서 SplitBar의 손쉬운 사용 권한을 켜 주세요.")); return }
        if let layout = GroupLayout(command:command) {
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
                target = Geometry.transfer(current, from: display.visible, to: next.visible)
            default:
                guard let unit = layout.unitRect(portrait: settings.portraitThirds && display.visible.height > display.visible.width) else { return }
                target = Geometry.fit(unit: unit, in: display.visible, gap: settings.gap, margin: settings.margin)
            }
        } else if let custom = settings.customLayouts.first(where: { $0.id == command }), custom.isValid {
            target = Geometry.fit(unit: custom.unit, in: display.visible, gap: settings.gap, margin: settings.margin)
        } else { return }
        let restoring = command == Layout.restore.rawValue
        if animate, settings.motion.isEnabled, Display.containing(target)?.id == display.id,
           startPlacement(w,target:target,command:command,restoring:restoring,
                          duration:settings.motion.shortcutDuration,screenID:display.id) { return }
        apply(target, to: w)
        if restoring, let frame = w.frame, Geometry.approximately(frame,target) { w.originalFrame = nil; w.lastSnappedFrame = nil }
        DispatchQueue.main.asyncAfter(deadline: .now()+0.15) { [weak self] in self?.refreshPairs() }
    }
    private func arrange(_ layout: GroupLayout, focusedWindow: ManagedWindow?, animate: Bool, allowRetry: Bool = true) {
        guard !paused, Accessibility.trusted, !isAnimatingLayout, !pairs.values.contains(where:\.dragging),
              groupUI.choosing != layout, placements.isEmpty, NSEvent.pressedMouseButtons == 0 else { return }
        groupUI.dismiss(animated:false)
        let displays = Display.all
        let focusedFrame = (focusedWindow ?? activeWindow)?.frame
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
            groupUI.notice(message,on:display)
            return
        }
        if candidates.count > layout.windowCount {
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
            groupUI.choose(layout,options:options,on:display) { [weak self] ids in
                self?.applyGroupSelection(ids, layout:layout, displayID:display.id, animate:animate)
            }
            return
        }
        let settings = Settings.shared.values
        guard let targets = layout.targets(for:candidates.map(\.frame),in:display.visible,gap:settings.gap,margin:settings.margin) else { return }
        placeGroup(candidates, targets:targets, display:display, animate:animate)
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
            groupUI.notice(message,on:display)
            return
        }
        let settings = Settings.shared.values
        let targets = layout.slotFrames(in:display.visible,gap:settings.gap,margin:settings.margin)
        let selectedIDs = Set(ids)
        let remaining = current.values.filter { !selectedIDs.contains($0.window.id) }.map(\.window)
        placeGroup(selected, targets:targets, display:display, animate:animate, remaining:remaining)
    }
    private func placeGroup(_ candidates: [(window: ManagedWindow, frame: CGRect)], targets: [CGRect], display: Display,
                            animate: Bool, remaining: [ManagedWindow]? = nil, excluded: [String] = []) {
        let windows = candidates.map(\.window)
        let transitions = zip(candidates.map(\.frame),targets).map { FrameTransition(from:$0.0,to:$0.1) }
        guard transitions.contains(where: { !Geometry.approximately($0.from,$0.to,tolerance:1) }) else {
            finishArrangement(windows, transitions:transitions, outcome:.placed, display:display,
                              animate:animate, remaining:remaining, excluded:excluded, alreadyPlaced:true)
            return
        }
        cancelDrag()
        green.hide()
        let movingIDs = Set(windows.map(\.id))
        for pair in pairs.values where movingIDs.contains(pair.first.id) || movingIDs.contains(pair.second.id) {
            pair.hide()
        }
        let settings = Settings.shared.values
        let motionSettings = settings.motion
        let fitting: GroupLayout.Fitting?
        if settings.groupConstraintPolicy == .fitMinimum {
            let known = Dictionary(uniqueKeysWithValues:candidates.enumerated().map { index, candidate in
                (index,candidate.window.knownMinimum(at:candidate.frame))
            }.filter { $0.1 != .zero })
            fitting = GroupLayout.Fitting(targets:targets,gap:settings.gap,knownMinimums:known)
        } else {
            fitting = nil
        }
        let motion = WindowMotion(group:windows,transitions:transitions,workArea:display.visible,
                                  fitting:fitting,duration:motionSettings.shortcutDuration) { [weak self] completed, outcome in
            guard let self, self.groupMotion === completed else { return }
            self.groupMotion = nil
            for (index, minimum) in completed.groupMinimums { windows[index].observedMinimum = minimum }
            let finalTransitions = zip(transitions,completed.finalTargets).map { FrameTransition(from:$0.from,to:$1) }
            self.finishArrangement(windows, transitions:finalTransitions, outcome:outcome, display:display,
                                   animate:animate, remaining:remaining, excluded:excluded, restrictions:completed.groupRestrictions)
        }
        groupMotion = motion
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.id
        }
        motion.start(on:screen,animated:animate && motionSettings.isEnabled)
    }
    private func finishArrangement(_ windows: [ManagedWindow], transitions: [FrameTransition], outcome: GroupLayout.Outcome, display: Display,
                                   animate: Bool, remaining: [ManagedWindow]?, excluded: [String],
                                   restrictions: [Int: CGSize] = [:], alreadyPlaced: Bool = false) {
        let settingsHint = L10n.text("설정 → 일반 → 균등 배치에서 이 동작을 바꿀 수 있습니다.")
        let fitReasons = restrictions.keys.sorted().compactMap { index in
            restrictions[index].map { describeMinimum(windows[index],minimum:$0) }
        }
        if case .failed(let rejected) = outcome {
            let descriptions = rejected.filter { restrictions[$0.index] == nil }.map { mismatch in
                describeMismatch(windows[mismatch.index],mismatch,target:transitions[mismatch.index].to)
            }
            if Settings.shared.values.groupConstraintPolicy == .reduceCount,
               retryReducedGroup(windows,transitions:transitions,rejected:rejected,displayID:display.id,
                                 animate:animate,remaining:remaining,excluded:excluded + descriptions) { return }
            let message = L10n.text("요청한 크기와 위치로 균등하게 배치할 수 없습니다.")
            let detail = (uniqueReasons(fitReasons + excluded + descriptions) + [settingsHint]).joined(separator:"\n")
            status?([message,detail].joined(separator:"\n"))
            groupUI.notice(message,detail:detail,on:display)
            refreshPairs()
            return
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
                if !window.minimize() { couldMinimizeAll = false }
            }
        }
        if remaining != nil || !excluded.isEmpty {
            for window in windows.reversed() { _ = AXUIElementPerformAction(window.element,kAXRaiseAction as CFString) }
        }
        let message: String
        if !couldMinimizeAll { message = L10n.text("창을 배치했지만 일부 창을 최소화할 수 없습니다.") }
        else if !excluded.isEmpty { message = L10n.text("배치 가능한 창 {0}개로 분할했습니다.", String(describing:windows.count)) }
        else if !fitReasons.isEmpty { message = L10n.text("창 {0}개의 최소 크기에 맞춰 분할했습니다.", String(windows.count)) }
        else { message = alreadyPlaced ? L10n.text("이미 균등하게 배치되어 있습니다.") : L10n.text("창을 균등하게 배치했습니다.") }
        let reasons = uniqueReasons(excluded).map { L10n.text("제외 · ") + $0 } + uniqueReasons(fitReasons)
        let detail = reasons.isEmpty ? nil : (reasons + [settingsHint]).joined(separator:"\n")
        status?([message,detail].compactMap { $0 }.joined(separator:"\n"))
        if !couldMinimizeAll || detail != nil { groupUI.notice(message,detail:detail,on:display) }
        refreshPairs()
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
        placements.removeValue(forKey:window.id)?.motion.cancel(restore:false)
    }
    private func startPlacement(_ window: ManagedWindow, target: CGRect, command: String, restoring: Bool,
                                duration: TimeInterval, screenID: CGDirectDisplayID) -> Bool {
        stopPlacement(for:window)
        guard let start = window.frame, !Geometry.approximately(start,target,tolerance:1) else { return false }
        if window.originalFrame == nil { window.originalFrame = start }
        for pair in pairs.values where pair.first.id == window.id || pair.second.id == window.id { pair.hide() }
        let transition = FrameTransition(from:start,to:target)
        let motion = WindowMotion(window:window,transition:transition,duration:duration) { [weak self, weak window] completed, success in
            guard let self, let window, self.placements[window.id]?.motion === completed else { return }
            self.placements.removeValue(forKey:window.id)
            if success, let actual = window.frame {
                self.recordPlacement(window,actual:actual,target:target,restoring:restoring)
            } else {
                self.status?(L10n.text("앱이 창 크기 변경을 거부했습니다."))
            }
            self.refreshPairs()
        }
        placements[window.id] = Placement(motion:motion,command:command)
        let screen = NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == screenID
        }
        motion.start(on:screen)
        return true
    }
    func apply(_ target: CGRect, to w: ManagedWindow) {
        guard !isAnimatingLayout else { return }
        stopPlacement(for:w)
        guard let before = w.frame else { return }
        w.remember()
        guard w.setFrame(target) else { _ = w.setFrame(before); status?(L10n.text("앱이 창 크기 변경을 거부했습니다.")); return }
        if let actual = w.frame {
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
        if !isAnimatingLayout, placements.isEmpty, let focused = ax.focused() { cachedFocused = focused }
        guard !paused, Accessibility.trusted else {
            if !pairs.isEmpty || !placements.isEmpty { stopOperations() }
            return
        }
        let settings = Settings.shared.values
        if !settings.linkedResize, !pairs.isEmpty { clearPairs() }
        guard !isAnimatingLayout, placements.isEmpty else { return }
        if let activePair = pairs.values.first(where: \.dragging) {
            activePair.recoverInterruptedDrag()
            return
        }
        guard settings.linkedResize || settings.greenButton else { return }
        let cg = VisibleWindow.list().filter { $0.layer >= 0 && $0.layer < 20 && ($0.layer == 0 || $0.pid != getpid()) }
        if cg != lastHoverWindows || !onlyIfChanged {
            greenNeedsHitTest = true
            lastHoverWindows = cg
        }
        guard settings.linkedResize else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // WindowServer also exposes changes from apps that do not send accessibility notifications.
        // Periodically revalidate AX-only changes, such as whether a window is resizable.
        if onlyIfChanged, !didMove, cg == lastPairWindows, let lastPairRefresh,
           now - lastPairRefresh < Self.fullScanInterval { return }
        lastPairWindows = cg
        lastPairRefresh = now
        let displays = Display.all
        let windows = ax.visibleWindows(cg).compactMap { w, frame -> (ManagedWindow, CGRect, CGDirectDisplayID)? in
            guard let display = Display.containing(frame, in: displays) else { return nil }
            return (w, frame, display.id)
        }
        let maximumGap = PairBoundary.maximumGap(configured:Settings.shared.values.gap)
        let movingWindowID = didMove ? dragWindow?.id : nil
        var live = Set<String>()
        for (first, firstFrame, screenID) in windows where first.id != movingWindowID {
            for (second, secondFrame, secondScreenID) in windows
                where second.id != first.id && second.id != movingWindowID && secondScreenID == screenID {
                for axis in PairAxis.allCases {
                    guard let boundary = axis.boundary(firstFrame,secondFrame,maximumGap:maximumGap) else { continue }
                    let length = boundary.handleLength(preferred:Settings.shared.values.handleHeight)
                    guard let center = boundary.handleCenter(length:length,exposed:{ firstProbe, secondProbe in
                        visible(first,frame:firstFrame,at:firstProbe,in:cg) &&
                            visible(second,frame:secondFrame,at:secondProbe,in:cg)
                    }) else { continue }
                    let key = axis.rawValue+first.id.uuidString+second.id.uuidString
                    let pair = pairs[key] ?? WindowPair(first: first, second: second, axis: axis)
                    pair.onFinish = { [weak self] in self?.refreshPairs() }
                    pair.onRevealActions = { [weak self, weak pair] in
                        self?.dismissDividerActions(except:pair)
                    }
                    pair.onStartPairAction = { [weak self, weak pair] in
                        guard let self, let pair, !self.paused, !self.isAnimatingLayout, self.placements.isEmpty,
                              !self.pairs.values.contains(where: \.dragging) else { return false }
                        self.cancelDrag()
                        self.green.hide()
                        for neighbor in self.pairs.values where
                            neighbor.first.id == pair.first.id || neighbor.first.id == pair.second.id ||
                            neighbor.second.id == pair.first.id || neighbor.second.id == pair.second.id {
                            neighbor.hide()
                        }
                        return true
                    }
                    pair.onFailure = { [weak self] in self?.status?(L10n.text("창의 최소 크기나 앱 제한 때문에 조절할 수 없습니다.")) }
                    pair.onMinimum = { [weak self] window, area in
                        guard let self, let display = Display.containing(area) else { return }
                        let message = L10n.text("{0} 창은 최소 크기라 더 작게 줄일 수 없습니다.",window.appName)
                        self.status?(message)
                        self.groupUI.notice(message,on:display)
                    }
                    pairs[key] = pair
                    live.insert(key)
                    pair.show(firstFrame,secondFrame,crossOffset:center-boundary.center)
                }
            }
        }
        for key in Array(pairs.keys) where !live.contains(key) { pairs[key]?.hide(); pairs.removeValue(forKey: key) }
    }
    private func dismissDividerActions(outside point: CGPoint? = nil, except active: WindowPair? = nil) {
        for pair in pairs.values where pair !== active { pair.dismissActions(outside:point) }
    }
    private func visible(_ window: ManagedWindow, frame rect: CGRect, at point: CGPoint, in list: [VisibleWindow]) -> Bool {
        for item in list where item.rect.contains(point) {
            // Ignore SplitBar overlays while allowing its normal settings window to cover a boundary.
            if item.pid == getpid() && item.layer != 0 { continue }
            if item.pid == window.pid && Geometry.approximately(item.rect,rect,tolerance: 5) { return true }
            // Ignore desktop wallpaper and menu bar; honor normal and floating occluders.
            // The Dock may publish a transparent full-display layer-20 event surface.
            // It is not an occluding app window. Normal/floating app windows are below it.
            if item.layer >= 0 && item.layer < 20 { return false }
        }
        return false
    }
    func cancelDrag() {
        dragWindow = nil; downFrame = nil; didMove = false; didRestore = false
        pendingFrame = nil; lastZone = nil; firstThird = nil; preview.hide()
    }
    func handle(_ event: NSEvent) {
        if event.type == .leftMouseDown, !placements.isEmpty,
           let (window,_) = ax.at(Display.mouse), placements[window.id] != nil {
            stopPlacement(for:window)
            refreshPairs()
        }
        guard !paused, !isAnimatingLayout, Accessibility.trusted, Settings.shared.values.snapping,
              !pairs.values.contains(where: \.dragging) else { return }
        let mouse = Display.mouse
        switch event.type {
        case .leftMouseDown:
            cancelDrag(); green.hide()
            if let (w,_) = ax.at(mouse) { dragWindow = w; downFrame = w.frame; downPoint = mouse }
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
            if didMove, let w = dragWindow, let frame = pendingFrame, Date().timeIntervalSince(zoneSince) >= Settings.shared.values.snapDelay { apply(frame,to: w) }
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
            // Ultra-wide bottom edge exposes six equal columns; sliding combines any adjacent columns.
            if screen.frame.width/screen.frame.height >= 2.5 {
                let n = min(5,max(0,Int((mouse.x-screen.frame.minX)/screen.frame.width*6)))
                if lastZone == nil { firstThird = n }
                let start = firstThird ?? n
                unit = CGRect(x: Double(min(start,n))/6,y: 0,width: Double(abs(start-n)+1)/6,height: 1)
            }
        } else { firstThird = nil }
        guard let unit else { pendingFrame = nil; preview.hide(); return }
        let frame = Geometry.fit(unit: unit,in: screen.visible,gap: p.gap,margin: p.margin)
        let key = "\(screen.id)-\(frame)"
        if lastZone != key { zoneSince = Date(); lastZone = key; pendingFrame = frame; preview.hide() }
        if Date().timeIntervalSince(zoneSince) >= p.snapDelay { preview.show(frame) }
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
