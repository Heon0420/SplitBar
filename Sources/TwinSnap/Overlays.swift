import AppKit
import QuartzCore
import TwinSnapCore

final class PassivePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    private(set) var isPresented = false
    private var transitionID = UUID()

    init(rect: CGRect) {
        super.init(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = .floating; isReleasedWhenClosed = false; hidesOnDeactivate = false
        collectionBehavior = [.transient, .ignoresCycle, .moveToActiveSpace]
    }

    func reveal(interactive: Bool = true, animated: Bool = true) {
        guard !isPresented else { return }
        isPresented = true
        transitionID = UUID()
        ignoresMouseEvents = !interactive
        if !animated || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            alphaValue = 1
            orderFrontRegardless()
            return
        }
        if !isVisible { alphaValue = 0; orderFrontRegardless() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 1
        }
    }

    func conceal(animated: Bool = true) {
        guard isPresented || (isVisible && !animated) else { return }
        isPresented = false
        ignoresMouseEvents = true
        let id = UUID()
        transitionID = id
        guard animated, isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            orderOut(nil)
            alphaValue = 0
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, self.transitionID == id else { return }
            self.orderOut(nil)
        })
    }
}

final class Preview {
    let panel = PassivePanel(rect: .zero)
    private let view = NSView()
    init() {
        view.wantsLayer = true
        view.layer?.borderWidth = 3
        view.layer?.cornerRadius = 12
        panel.contentView = view
    }
    func show(_ frame: CGRect) {
        view.layer?.backgroundColor = Settings.shared.color.withAlphaComponent(Settings.shared.values.previewOpacity).cgColor
        view.layer?.borderColor = Settings.shared.color.cgColor
        let panelFrame = Geometry.flip(frame, primaryHeight: Display.primaryHeight)
        if panel.frame != panelFrame { panel.setFrame(panelFrame, display: true) }
        panel.reveal(interactive: false)
    }
    func hide() { panel.conceal() }
}

private final class DividerActionButton: NSButton {
    private var hoverArea: NSTrackingArea?
    var hoverChanged: ((Bool) -> Void)?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],
                                  owner:self,userInfo:nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { hoverChanged?(true) }
    override func mouseExited(with event: NSEvent) { hoverChanged?(false) }
    override func mouseDown(with event: NSEvent) {
        hoverChanged?(false)
        super.mouseDown(with:event)
    }
}

private final class DividerActionControl: NSObject {
    private let panel = PassivePanel(rect: .zero)
    private let button: DividerActionButton
    private let label: String
    private var hint: PassivePanel?
    private var hintWork: DispatchWorkItem?
    static let size: CGFloat = 28
    var perform: (() -> Void)?
    var whenUnavailable: (() -> Void)?
    private var available = true
    var isPresented: Bool { panel.isPresented }

    init(label: String, icon: DividerActionIcon? = nil, title: String = "") {
        self.label = label
        button = DividerActionButton(title:title,target:nil,action:nil)
        if let icon {
            button.image = icon.image(label:label)
            button.imagePosition = .imageOnly
        }
        super.init()
        button.target = self
        button.action = #selector(pressed)
        button.isBordered = false
        button.contentTintColor = .white
        if !title.isEmpty {
            button.attributedTitle = NSAttributedString(string:title,attributes:[
                .font: NSFont.monospacedDigitSystemFont(ofSize:11,weight:.semibold),
                .foregroundColor: NSColor.white
            ])
        }
        button.hoverChanged = { [weak self] inside in self?.updateHint(inside) }
        button.setAccessibilityLabel(label)
        let content = NSView()
        content.wantsLayer = true
        content.layer?.cornerRadius = 9
        content.layer?.borderWidth = 1
        content.layer?.borderColor = NSColor.white.withAlphaComponent(0.3).cgColor
        button.frame = CGRect(x:0,y:0,width:Self.size,height:Self.size)
        content.addSubview(button)
        panel.contentView = content
    }

    func setEnabled(_ enabled: Bool) {
        available = enabled
        button.isEnabled = enabled || whenUnavailable != nil
        panel.contentView?.layer?.backgroundColor = Settings.shared.color.withAlphaComponent(enabled ? 1 : 0.44).cgColor
    }

    func show(at rect: CGRect?, enabled: Bool) {
        guard let rect else { hide(animated:false); return }
        setEnabled(enabled)
        panel.setFrame(Geometry.flip(rect, primaryHeight: Display.primaryHeight), display: true, animate: false)
        // Fade the fixed panel; its screen position is never part of the animation.
        panel.reveal()
    }

    private func updateHint(_ inside: Bool) {
        hintWork?.cancel()
        hintWork = nil
        guard inside else { hint?.conceal(animated:false); return }
        let work = DispatchWorkItem { [weak self] in self?.showHint() }
        hintWork = work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.3,execute:work)
    }

    private func showHint() {
        guard isPresented else { return }
        let buttonFrame = Geometry.flip(panel.frame,primaryHeight:Display.primaryHeight)
        guard buttonFrame.contains(Display.mouse) else { return }
        let tooltip: PassivePanel
        if let hint { tooltip = hint }
        else {
            let text = NSTextField(labelWithString:label)
            text.font = .systemFont(ofSize:11,weight:.medium)
            text.textColor = .white
            let size = CGSize(width:ceil(text.fittingSize.width)+14,height:22)
            let content = NSView(frame:CGRect(origin:.zero,size:size))
            content.wantsLayer = true
            content.layer?.backgroundColor = NSColor(white:0.14,alpha:0.96).cgColor
            content.layer?.cornerRadius = 6
            text.frame = CGRect(x:7,y:(size.height-ceil(text.fittingSize.height))/2,
                                width:size.width-14,height:ceil(text.fittingSize.height))
            content.addSubview(text)
            tooltip = PassivePanel(rect:content.frame)
            tooltip.level = .popUpMenu
            tooltip.contentView = content
            hint = tooltip
        }
        var frame = tooltip.frame
        frame.origin = CGPoint(x:panel.frame.midX-frame.width/2,y:panel.frame.maxY+4)
        if let screen = Display.containing(buttonFrame) {
            let visible = Geometry.flip(screen.visible,primaryHeight:Display.primaryHeight)
            if frame.maxY > visible.maxY { frame.origin.y = panel.frame.minY-frame.height-4 }
            frame = Geometry.clamp(frame,to:visible)
        }
        tooltip.setFrame(frame,display:true)
        tooltip.reveal(interactive:false,animated:false)
    }

    func hide(animated: Bool = true) {
        updateHint(false)
        panel.conceal(animated:animated)
    }

    func contains(_ point: CGPoint) -> Bool {
        isPresented && Geometry.flip(panel.frame, primaryHeight: Display.primaryHeight).contains(point)
    }

    @objc private func pressed() {
        if available { perform?() }
        else { whenUnavailable?() }
    }
}

private final class RatioBadge {
    private let panel = PassivePanel(rect:.zero)
    private let text = NSTextField(labelWithString:"")
    private let background = NSVisualEffectView()
    private var lastPercent: Int?
    private var highlighted = false

    init() {
        panel.hasShadow = false
        background.material = .popover
        background.blendingMode = .withinWindow
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 11
        background.layer?.masksToBounds = true
        text.font = .monospacedDigitSystemFont(ofSize:12,weight:.semibold)
        text.alignment = .center
        text.frame = CGRect(x:0,y:3,width:48,height:17)
        background.addSubview(text)
        panel.contentView = background
    }

    func show(_ percent: Int, at center: CGPoint, snapped: Bool) {
        if lastPercent != percent {
            text.stringValue = percent.formatted(.percent.scale(1).precision(.fractionLength(0)))
            lastPercent = percent
        }
        if highlighted != snapped || !panel.isPresented {
            highlighted = snapped
            text.textColor = snapped ? Settings.shared.values.accentForeground : .labelColor
            background.layer?.backgroundColor = snapped ? Settings.shared.color.cgColor : nil
        }
        let frame = CGRect(x:center.x-24,y:center.y-11,width:48,height:22)
        if panel.isPresented {
            if panel.frame.origin != frame.origin { panel.setFrameOrigin(frame.origin) }
        } else {
            panel.setFrame(frame,display:false)
            panel.reveal(interactive:false,animated:false)
        }
    }

    func hide() { panel.conceal(animated:false) }
}

final class DividerView: NSView {
    let axis: PairAxis
    let junction: Bool
    private let bar = CALayer()
    private let dots: [CALayer]
    private var trackingArea: NSTrackingArea?
    private var hovered = false
    private var displayedHandleWidth: CGFloat = 0
    private var pressOrigin: CGPoint?
    private var dragStarted = false
    var begin: ((CGPoint) -> Void)?
    var move: ((CGPoint, Bool) -> Void)?
    var end: ((Bool) -> Void)?
    var clicked: (() -> Void)?
    var onDragStart: (() -> Void)?

    init(axis: PairAxis, junction: Bool = false) {
        self.axis = axis
        self.junction = junction
        dots = (0..<(junction ? 1 : 3)).map { _ in CALayer() }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(bar)
        for dot in dots {
            bar.addSublayer(dot)
            dot.backgroundColor = NSColor.white.withAlphaComponent(junction ? 1 : 0.9).cgColor
            dot.cornerRadius = junction ? 2.5 : 1.5
        }
        updateColor(animated: false)
    }

    required init?(coder: NSCoder) { nil }

    private var resizeCursor: NSCursor { junction ? .crosshair : (axis == .sideBySide ? .resizeLeftRight : .resizeUpDown) }
    private var strip: CGRect {
        let area = axis.oriented(bounds)
        let stroke = min(area.width, Settings.shared.values.handleWidth)
        return CGRect(x: area.midX-stroke/2, y: area.minY, width: stroke, height: area.height)
    }

    override func layout() {
        super.layout()
        let frame = junction ? bounds.insetBy(dx:2,dy:2) : axis.oriented(strip.insetBy(dx:2,dy:0))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bar.frame = frame
        bar.cornerRadius = min(6, min(frame.width,frame.height)/2)
        for (index,dot) in dots.enumerated() {
            let offset = CGFloat(index-1)*6
            let x = bar.bounds.midX+(axis == .stacked ? offset : 0)
            let y = bar.bounds.midY+(axis == .sideBySide ? offset : 0)
            if junction {
                dot.frame = CGRect(x:bar.bounds.midX-2.5,y:bar.bounds.midY-2.5,width:5,height:5)
            } else { dot.frame = CGRect(x:x-1.5,y:y-1.5,width:3,height:3) }
        }
        CATransaction.commit()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited,.activeAlways,.inVisibleRect],
                                  owner: self, userInfo: nil)
        trackingArea = area
        addTrackingArea(area)
    }

    func syncAppearance() {
        let mouse = window.map { convert($0.convertPoint(fromScreen: NSEvent.mouseLocation),from:nil) }
        hovered = mouse.map(bounds.contains) ?? false
        updateColor(animated: true)
        let width = Settings.shared.values.handleWidth
        if displayedHandleWidth != width {
            displayedHandleWidth = width
            needsLayout = true
        }
    }

    func resetHover() { hovered = false; updateColor(animated: false) }

    private func updateColor(animated: Bool) {
        let target = (hovered || pressOrigin != nil ? Settings.shared.color : NSColor.systemGray)
            .withAlphaComponent(hovered || pressOrigin != nil ? 0.96 : 0.80).cgColor
        guard bar.backgroundColor != target else { return }
        let previous = bar.presentation()?.backgroundColor ?? bar.backgroundColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bar.backgroundColor = target
        CATransaction.commit()
        if animated, let previous, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let change = CABasicAnimation(keyPath:"backgroundColor")
            change.fromValue = previous
            change.toValue = target
            change.duration = 0.16
            change.timingFunction = CAMediaTimingFunction(name:.easeInEaseOut)
            bar.add(change,forKey:"accent")
        } else {
            bar.removeAnimation(forKey:"accent")
        }
    }

    override func mouseEntered(with event: NSEvent) { hovered = true; updateColor(animated:true) }
    override func mouseExited(with event: NSEvent) { hovered = false; updateColor(animated:true) }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor:resizeCursor) }

    override func mouseDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.control) else { return }
        pressOrigin = event.cgEvent?.location ?? Display.mouse
        dragStarted = false
        resizeCursor.push()
        updateColor(animated:true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = pressOrigin else { return }
        let point = event.cgEvent?.location ?? Display.mouse
        if !dragStarted {
            guard hypot(point.x-origin.x,point.y-origin.y) >= 3 else { return }
            dragStarted = true
            begin?(origin)
            onDragStart?()
        }
        move?(point,event.modifierFlags.contains(.option))
    }

    @discardableResult
    func stopTracking() -> Bool {
        guard pressOrigin != nil else { return false }
        pressOrigin = nil
        NSCursor.pop()
        syncAppearance()
        return true
    }

    override func mouseUp(with event: NSEvent) {
        guard let origin = pressOrigin else { return }
        let point = event.cgEvent?.location ?? Display.mouse
        let isClick = !dragStarted && hypot(point.x-origin.x,point.y-origin.y) < 3
        stopTracking()
        if isClick { clicked?() }
        else if dragStarted {
            move?(point,event.modifierFlags.contains(.option))
            end?(false)
        }
    }
    override func cancelOperation(_ sender: Any?) { if stopTracking() { end?(true) } }
}
final class WindowPair {
    let first: ManagedWindow
    let second: ManagedWindow
    let panel = PassivePanel(rect: .zero)
    let axis: PairAxis
    let view: DividerView
    private struct ActionControls {
        let swap = DividerActionControl(label:L10n.text("두 창의 자리 바꾸기"),icon:.swap)
        let balance = DividerActionControl(label:L10n.text("두 창을 5:5로 되돌리기"),title:"5:5")
        let rotate = DividerActionControl(label:L10n.text("분할 방향 전환"),icon:.rotate)
        let undo = DividerActionControl(label:L10n.text("이전 배치 복원"),icon:.undo)
        var ordered: [DividerActionControl] { [undo,balance,swap,rotate] }
    }
    private var controls: ActionControls?
    var dragging = false
    var startFrames: (CGRect, CGRect)?
    private var geometrySession: AXGeometrySession?
    var outer = CGRect.zero
    var gap: CGFloat = 0
    private var lastMove = -Double.infinity
    private var pendingResize: DispatchWorkItem?
    private var pendingInput: (point: CGPoint, snapDisabled: Bool)?
    private var snap = DividerSnap.Tracking()
    private var lastRequest: CGFloat?
    private var retryAfter = -Double.infinity
    private var pointerOffset: CGFloat = 0
    private var pairFrames: [CGRect] = []
    private var needsPairReadback = false
    private var didResize = false
    private var dragLimits = PairTransaction.Limits()
    private var announcedLimits = Set<Int>()
    private var lastPointerEvent = ProcessInfo.processInfo.systemUptime
    private var pairMotion: WindowMotion?
    var isAnimatingPair: Bool { pairMotion != nil }
    var onFinish: (() -> Void)?
    var onFailure: (() -> Void)?
    var onSwapFailure: (() -> Void)?
    var onMinimum: ((ManagedWindow, CGRect) -> Void)?
    var onRevealActions: (() -> Void)?
    var onStartPairAction: (() -> Bool)?
    private var maximumGap: CGFloat { PairBoundary.maximumGap(configured:Settings.shared.values.gap) }
    private var crossOffset: CGFloat = 0
    private var handleLength: CGFloat?
    private var panelTarget: CGRect?
    var link: DividerLink?
    var companion: DividerLink?
    var canRotate: (() -> Bool)?
    var rotate: (() -> Void)?
    var canExpand: (() -> Bool)?
    var expand: ((Bool) -> Void)?
    var canRestoreExpansion: (() -> Bool)?
    var canUndo: (() -> Bool)?
    var undo: (() -> Void)?
    var recordUndo: (([WindowPlacementSnapshot]) -> Void)?
    var onDragBegan: (() -> Void)?
    var canBeginDrag: (() -> Bool)?
    private var dragSnapshot: [WindowPlacementSnapshot] = []
    private var linkedDrag: LinkedDividerDrag?
    private var junctionResize: JunctionResize?
    private var junctionInFlight = false
    private var lastJunctionBadgeUpdate = -Double.infinity
    private var ratioBadges: [RatioBadge] = []
    private var pressedForDrag = false
    var participatingWindows: [ManagedWindow] { (link?.windows ?? [first,second]) + (companion?.windows ?? []) }
    var ids: Set<UUID> { (link?.ids ?? [first.id,second.id]).union(companion?.ids ?? []) }
    private var isExpanded: Bool { canRestoreExpansion?() == true }
    private var permitsPairActions: Bool { link == nil && !view.junction && !isExpanded }


    private func swapWindows() {
        let screen = panel.screen ?? NSScreen.main
        guard permitsPairActions, !dragging, !isAnimatingPair, Accessibility.trusted, first.isUsable, second.isUsable,
              let beforeFirst = first.frame, let beforeSecond = second.frame,
              axis.isAdjacent(beforeFirst, beforeSecond, maximumGap: maximumGap),
              onStartPairAction?() != false else { onSwapFailure?(); return }
        let plan = PairSwap(first:beforeFirst,second:beforeSecond,axis:axis)
        let snapshots = [WindowPlacementSnapshot(first,frame:beforeFirst), WindowPlacementSnapshot(second,frame:beforeSecond)]
        let settings = Settings.shared.values.motion
        if !settings.isEnabled {
            let success = plan.commit(
                read:{ [self] in ($0 == 0 ? first : second).frame },
                write:{ [self] i, rect in (i == 0 ? first : second).setFrame(rect) }
            )
            didFinishPairAction(success:success,snapshots:snapshots,onFailure:onSwapFailure)
            return
        }
        let motion = WindowMotion(plan:plan,first:first,second:second,duration:settings.swapDuration) { [weak self] completed, success in
            guard let self, self.pairMotion === completed else { return }
            self.pairMotion = nil
            self.didFinishPairAction(success:success,snapshots:snapshots,onFailure:self.onSwapFailure)
        }
        pairMotion = motion
        motion.start(on:screen)
    }

    private func balanceWindows() {
        let screen = panel.screen ?? NSScreen.main
        guard permitsPairActions, !dragging, !isAnimatingPair, Accessibility.trusted, first.isUsable, second.isUsable,
              let beforeFirst = first.frame, let beforeSecond = second.frame,
              !axis.isEvenSplit(beforeFirst,beforeSecond),
              let plan = PairBalance(first:beforeFirst,second:beforeSecond,axis:axis,maximumGap:maximumGap),
              onStartPairAction?() != false else { return }
        let snapshots = [WindowPlacementSnapshot(first,frame:beforeFirst), WindowPlacementSnapshot(second,frame:beforeSecond)]
        let settings = Settings.shared.values.motion
        if !settings.isEnabled {
            let success = plan.commit(
                read:{ [self] in ($0 == 0 ? first : second).frame },
                write:{ [self] i, rect in (i == 0 ? first : second).setFrame(rect) }
            )
            didFinishPairAction(success:success,snapshots:snapshots)
            return
        }
        let motion = WindowMotion(balance:plan,first:first,second:second,duration:settings.shortcutDuration) { [weak self] completed, success in
            guard let self, self.pairMotion === completed else { return }
            self.pairMotion = nil
            self.didFinishPairAction(success:success,snapshots:snapshots)
        }
        pairMotion = motion
        motion.start(on:screen)
    }

    private func didFinishPairAction(success: Bool, snapshots: [WindowPlacementSnapshot], onFailure: (() -> Void)? = nil) {
        if success {
            recordUndo?(snapshots)
            for snapshot in snapshots {
                if snapshot.window.originalFrame == nil { snapshot.window.originalFrame = snapshot.frame }
                snapshot.window.lastSnappedFrame = snapshot.window.frame
            }
        } else { (onFailure ?? self.onFailure)?() }
        onFinish?()
    }

    func cancelPairAnimation() {
        guard let motion = pairMotion else { return }
        pairMotion = nil
        motion.cancel(restore:true)
    }

    init(first: ManagedWindow, second: ManagedWindow, axis: PairAxis, junction: Bool = false) {
        self.first = first
        self.second = second
        self.axis = axis
        view = DividerView(axis:axis,junction:junction)
        panel.contentView = view
        if junction { panel.level = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+1) }
        view.toolTip = L10n.text("드래그하여 크기 조절 · 클릭하여 창 메뉴 열기")
        view.clicked = { [weak self] in self?.toggleActions() }
        view.onDragStart = { [weak self] in
            self?.pressedForDrag = true
            self?.dismissActions()
            if self?.dragging == true { self?.onDragBegan?() }
        }
        view.begin = { [weak self] x in self?.begin(at: x) }
        view.move = { [weak self] point, option in self?.queueResize(point,snapDisabled:option) }
        view.end = { [weak self] cancel in self?.finish(cancel) }
    }
    private func actionControls() -> ActionControls {
        if let controls { return controls }
        let menu = ActionControls()
        menu.swap.perform = { [weak self] in
            self?.dismissActions()
            self?.swapWindows()
        }
        menu.swap.whenUnavailable = { [weak self] in
            self?.dismissActions()
            self?.onSwapFailure?()
        }
        menu.balance.perform = { [weak self] in
            self?.dismissActions()
            guard let self else { return }
            if self.permitsPairActions { self.balanceWindows() }
            else { self.applyRatio(50) }
        }
        menu.rotate.perform = { [weak self] in
            self?.dismissActions()
            self?.rotate?()
        }
        menu.undo.perform = { [weak self] in
            self?.dismissActions()
            self?.undo?()
        }
        controls = menu
        return menu
    }

    private func availability(using frames: [UUID:CGRect]) -> (swap: Bool, balance: Bool) {
        guard !isExpanded else { return (false,false) }
        if let link {
            for edge in [link,companion].compactMap({ $0 }) {
                let span: (ManagedWindow) -> CGFloat? = { window in frames[window.id].map { edge.axis.oriented($0).width } }
                if let leading = edge.leading.compactMap(span).max(), let trailing = edge.trailing.compactMap(span).max(),
                   abs(leading-trailing) > 1 { return (false,true) }
            }
            return (false,false)
        }
        guard let a = frames[first.id], let b = frames[second.id], axis.isAdjacent(a,b,maximumGap:maximumGap) else {
            return (false,false)
        }
        return (true,!axis.isEvenSplit(a,b))
    }

    func refreshActionAvailability(using frames: [UUID:CGRect]) {
        guard let menu = controls, menu.balance.isPresented || menu.swap.isPresented else { return }
        let actions = availability(using:frames)
        menu.swap.setEnabled(actions.swap)
        menu.balance.setEnabled(actions.balance)
    }

    private func toggleActions() {
        guard panel.isPresented else { return }
        let menu = actionControls()
        if menu.ordered.contains(where: \.isPresented) { dismissActions(); return }
        onRevealActions?()
        let anchor = Geometry.flip(panel.frame,primaryHeight:Display.primaryHeight)
        let frames = Geometry.dividerActionFrames(around:anchor,in:Display.containing(anchor)?.visible,
                                                 size:DividerActionControl.size,gap:7)
        var current: [UUID:CGRect] = [:]
        for window in participatingWindows where current[window.id] == nil { current[window.id] = window.frame }
        let actions = availability(using:current)
        let enabled = [canUndo?() == true,actions.balance,actions.swap,canRotate?() == true]
        for (control, placement) in zip(menu.ordered,zip(frames,enabled)) {
            control.show(at:placement.0,enabled:placement.1)
        }
    }

    func applyRatio(_ percent: Int) {
        guard !isExpanded, !dragging, !isAnimatingPair,
              let a = first.frame, let b = second.frame,
              onStartPairAction?() != false else { return }
        let defaultLink = DividerLink(axis:axis,leading:[first],trailing:[second],
                                      position:(axis.oriented(a).maxX+axis.oriented(b).minX)/2,cross:0...0)
        let links = [link ?? defaultLink,companion].compactMap { $0 }
        guard var drag = LinkedDividerDrag(links:links,pointer:.zero) else { onFinish?(); return }
        let snapshots = zip(drag.windows,drag.original).map { WindowPlacementSnapshot($0,frame:$1,displayID:drag.displayID) }
        var result = drag.update(at:.zero,snapDisabled:false,percent:percent)
        if result.limit != nil && drag.current == drag.original {
            result = drag.update(at:.zero,snapDisabled:false,percent:percent)
        }
        if let limited = result.limit { onMinimum?(limited,a.union(b)) }
        if drag.verified { finishChanges(snapshots, actual:drag.current) }
        else { drag.rollback(); onFailure?() }
        onFinish?()
    }

    private func finishChanges(_ snapshots: [WindowPlacementSnapshot], actual: [CGRect]) {
        let changed = zip(snapshots,actual).filter { !Geometry.approximately($0.0.frame,$0.1,tolerance:0.49) }
        guard !changed.isEmpty else { return }
        recordUndo?(changed.map(\.0))
        for (original, frame) in changed {
            if original.window.originalFrame == nil { original.window.originalFrame = original.frame }
            original.window.lastSnappedFrame = frame
        }
    }

    func dismissActions(outside point: CGPoint? = nil, animated: Bool = true) {
        guard let controls = controls?.ordered else { return }
        if let point {
            let anchor = Geometry.flip(panel.frame, primaryHeight: Display.primaryHeight)
            if anchor.contains(point) || controls.contains(where:{ $0.contains(point) }) { return }
        }
        controls.forEach { $0.hide(animated:animated) }
    }

    func begin(at point: CGPoint) {
        geometrySession?.close()
        geometrySession = AXGeometrySession(pids:participatingWindows.map(\.pid))
        defer {
            if !dragging { geometrySession?.close(); geometrySession = nil }
        }
        pressedForDrag = false
        guard !isExpanded, canBeginDrag?() != false else { return }
        if let link {
            let links = [link,companion].compactMap { $0 }
            guard let drag = LinkedDividerDrag(links:links,pointer:point) else {
                view.stopTracking()
                return
            }
            dragSnapshot = zip(drag.windows,drag.original).map { WindowPlacementSnapshot($0,frame:$1,displayID:drag.displayID) }
            linkedDrag = drag
            if companion != nil {
                junctionResize = JunctionResize(drag)
                lastJunctionBadgeUpdate = -.infinity
            }
            outer = drag.original.reduce(CGRect.null) { $0.union($1) }
            announcedLimits.removeAll()
            lastPointerEvent = ProcessInfo.processInfo.systemUptime
            lastMove = -.infinity
            dragging = true
            return
        }
        guard first.isUsable, second.isUsable, let l = first.frame, let r = second.frame,
              axis.isAdjacent(l, r, maximumGap: maximumGap) else {
            view.stopTracking()
            hide()
            return
        }
        startFrames = (l,r)
        pairFrames = [l,r]
        needsPairReadback = false
        dragSnapshot = [WindowPlacementSnapshot(first,frame:l), WindowPlacementSnapshot(second,frame:r)]
        outer = l.union(r)
        let leading = axis.oriented(l).maxX, trailing = axis.oriented(r).minX
        gap = max(0, trailing-leading)
        lastPointerEvent = ProcessInfo.processInfo.systemUptime
        pointerOffset = axis.position(point) - (leading+trailing)/2
        lastMove = -.infinity
        didResize = false
        snap = DividerSnap.Tracking()
        lastRequest = nil
        retryAfter = -.infinity
        dragLimits = .init()
        announcedLimits.removeAll()
        dragging = true
    }
    private var tickInterval: TimeInterval { link == nil || companion != nil ? 1.0/60 : 1.0/45 }

    private func queueResize(_ point: CGPoint, snapDisabled: Bool) {
        guard dragging else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lastPointerEvent = now
        pendingInput = (point,snapDisabled)
        scheduleResize(at:now)
    }

    private func scheduleResize(at now: TimeInterval) {
        guard !junctionInFlight, pendingInput != nil else { return }
        if now-lastMove >= tickInterval {
            pendingResize?.cancel()
            flushResize()
        } else if pendingResize == nil {
            let work = DispatchWorkItem { [weak self] in self?.flushResize() }
            pendingResize = work
            DispatchQueue.main.asyncAfter(deadline:.now()+max(0,lastMove+tickInterval-now),execute:work)
        }
    }

    private func flushResize() {
        pendingResize = nil
        guard let input = pendingInput else { return }
        pendingInput = nil
        resize(at:input.point,snapDisabled:input.snapDisabled)
    }

    func resize(at point: CGPoint, snapDisabled option: Bool) {
        guard dragging, pressedForDrag else { return }
        let now = ProcessInfo.processInfo.systemUptime
        lastPointerEvent = now
        lastMove = now
        if let junctionResize {
            junctionInFlight = true
            junctionResize.update(at:point,snapDisabled:option) { [weak self, weak junctionResize] drag,result in
                guard let self, let junctionResize, self.junctionResize === junctionResize else { return }
                self.junctionInFlight = false
                self.showLinkedResize(drag,result:result)
                self.scheduleResize(at:ProcessInfo.processInfo.systemUptime)
            }
            return
        }
        if var drag = linkedDrag {
            let result = drag.update(at:point,snapDisabled:option)
            linkedDrag = drag
            showLinkedResize(drag,result:result)
            return
        }
        let span = axis.oriented(outer)
        let raw = axis.position(point) - pointerOffset
        let boundary = snap.resolve(raw,low:span.minX+gap/2,available:span.width-gap,disabled:option)
        if boundary == lastRequest && now < retryAfter { return }
        lastRequest = boundary
        var settled = pairFrames
        let windows = [first,second]
        let ok = PairTransaction.apply(outer:outer,divider:boundary,gap:gap,
                                       leftMin:min(160,axis.oriented(pairFrames[0]).width),
                                       rightMin:min(160,axis.oriented(pairFrames[1]).width),axis:axis,limits:&dragLimits,
                                       previous:needsPairReadback ? nil : (pairFrames[0],pairFrames[1]),
                                       read:{ index in
                                           guard let frame = windows[index].frame else { return nil }
                                           settled[index] = frame
                                           return frame
                                       },
                                       write:{ index,frame in windows[index].resize(from:settled[index],to:frame) },
                                       shrink:{ index,size in _ = windows[index].setSize(size) })
        needsPairReadback = !ok
        retryAfter = now+(ok ? tickInterval : 0.08)
        guard ok else { return }
        if let index = dragLimits.limitingWindow(for:boundary,in:outer,gap:gap,axis:axis),
           announcedLimits.insert(index).inserted { onMinimum?(windows[index],outer) }
        pairFrames = settled
        let a = settled[0], b = settled[1]
        if let startFrames,
           !Geometry.approximately(a,startFrames.0,tolerance:0.5) || !Geometry.approximately(b,startFrames.1,tolerance:0.5) { didResize = true }
        place(a,b)
        let l = axis.oriented(a), r = axis.oriented(b)
        let snapped = !option && DividerSnap.isSnapPoint(l.width,total:l.width+r.width)
        showRatios([(axis,LinkedDivider.percentage(l.width,r.width),snapped)])
    }
    private func showLinkedResize(_ drag: LinkedDividerDrag, result: LinkedDividerDrag.Update) {
        guard let link else { return }
        if let window = result.limit, let index = drag.windows.firstIndex(where:{ $0.id == window.id }),
           announcedLimits.insert(index).inserted { onMinimum?(window,outer) }
        if let companion {
            let point = axis.oriented(CGPoint(x:drag.position(of:link),y:drag.position(of:companion)))
            placeJunction(point)
            let now = ProcessInfo.processInfo.systemUptime
            guard now-lastJunctionBadgeUpdate >= 1/30.0 else { return }
            lastJunctionBadgeUpdate = now
        } else {
            placeLink(position:drag.position(of:link),crossCenter:crossOffset)
        }
        showRatios(result.ratios)
    }

    func finish(_ cancel: Bool) {
        defer { geometrySession?.close(); geometrySession = nil }
        guard dragging else { return }
        pendingResize?.cancel()
        if let junctionResize {
            self.junctionResize = nil
            junctionInFlight = false
            if let frames = junctionResize.finish(cancel:cancel,input:pendingInput) {
                finishChanges(dragSnapshot,actual:frames)
            }
            linkedDrag = nil
        } else if !cancel { flushResize() }
        pendingResize = nil
        pendingInput = nil
        retryAfter = -.infinity
        if let drag = linkedDrag {
            if cancel || !drag.verified { drag.rollback() }
            else { finishChanges(dragSnapshot,actual:drag.current) }
            linkedDrag = nil
        }
        // The final event can discover that one of the windows has closed.
        guard dragging else { return }
        if didResize, let frames = startFrames {
            if cancel {
                if first.isUsable { _ = first.setFrame(frames.0) }
                if second.isUsable { _ = second.setFrame(frames.1) }
            } else if let a = first.frame, let b = second.frame,
                      Geometry.approximately(a,pairFrames[0],tolerance:2),
                      Geometry.approximately(b,pairFrames[1],tolerance:2) {
                finishChanges(dragSnapshot,actual:[a,b])
            } else {
                // A late reply on mouse-up should not jump back to the start of the drag.
                if first.isUsable, second.isUsable,
                   first.setFrame(pairFrames[0]), second.setFrame(pairFrames[1]) {
                    finishChanges(dragSnapshot,actual:pairFrames)
                }
            }
        }
        didResize = false
        dragSnapshot = []
        ratioBadges.forEach { $0.hide() }
        dragging = false
        view.stopTracking()
        if cancel { hide() }
        startFrames = nil
        onFinish?()
    }
    func recoverInterruptedDrag() {
        guard dragging else { return }
        // Do not query remote windows on the UI thread during an active resize.
        guard ProcessInfo.processInfo.systemUptime - lastPointerEvent > 0.5 else { return }
        let windows = linkedDrag?.windows ?? [first,second]
        if !Accessibility.trusted || windows.contains(where:{ $0.isMinimized }) {
            finish(true)
            return
        }
        if windows.contains(where:{ !$0.isUsable }) {
            finish(true)
        } else if NSEvent.pressedMouseButtons & 1 == 0 { finish(false) }
    }
    private func place(_ a: CGRect, _ b: CGRect) {
        let l = axis.oriented(a), r = axis.oriented(b)
        let settings = Settings.shared.values
        let crossStart = max(l.minY, r.minY), crossEnd = min(l.maxY, r.maxY)
        let length = min(handleLength ?? settings.handleHeight,crossEnd-crossStart-24)
        guard length > 0 else { return }
        let thickness = max(24, CGFloat(settings.handleWidth))
        let crossOrigin = min(max((crossStart+crossEnd-length)/2+crossOffset,crossStart),crossEnd-length)
        let rect = CGRect(x: (l.maxX+r.minX-thickness)/2, y: crossOrigin,
                          width: thickness, height: length)
        let anchor = axis.oriented(rect)
        placePanel(anchor)
    }
    private func showRatios(_ values: [(axis: PairAxis, percent: Int, snapped: Bool)]) {
        guard Settings.shared.values.splitRatioVisible else { ratioBadges.forEach { $0.hide() }; return }
        while ratioBadges.count < values.count*2 { ratioBadges.append(RatioBadge()) }
        let center = CGPoint(x:panel.frame.midX,y:panel.frame.midY)
        for (index,value) in values.enumerated() {
            let sideBySide = value.axis == .sideBySide
            let offset: CGFloat = sideBySide ? 42 : 26
            let a = CGPoint(x:center.x-(sideBySide ? offset : 0),y:center.y+(sideBySide ? 0 : offset))
            let b = CGPoint(x:center.x+(sideBySide ? offset : 0),y:center.y-(sideBySide ? 0 : offset))
            ratioBadges[index*2].show(value.percent,at:a,snapped:value.snapped)
            ratioBadges[index*2+1].show(100-value.percent,at:b,snapped:value.snapped)
        }
    }

    func show(link: DividerLink, center: CGFloat, length: CGFloat = 0, companion: DividerLink? = nil, junction: CGPoint? = nil) {
        self.link = link
        self.companion = companion
        crossOffset = center
        handleLength = length > 0 ? length : nil
        if let junction { placeJunction(junction) }
        else { placeLink(position:link.position,crossCenter:center) }
        panel.reveal()
    }

    private func placeLink(position: CGFloat, crossCenter: CGFloat) {
        let settings = Settings.shared.values
        let thickness = max(24,settings.handleWidth)
        let length = handleLength ?? settings.handleHeight
        let rect = CGRect(x:position-thickness/2,y:crossCenter-length/2,width:thickness,height:length)
        placePanel(axis.oriented(rect))
    }

    private func placeJunction(_ point: CGPoint) {
        placePanel(CGRect(x:point.x-10,y:point.y-10,width:20,height:20))
    }

    private func placePanel(_ rect: CGRect) {
        let frame = Geometry.flip(rect,primaryHeight:Display.primaryHeight)
        if panelTarget != frame {
            panelTarget = frame
            if !dragging && panel.isPresented && Settings.shared.values.motion.isEnabled {
                dismissActions(animated:false)
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.16
                    context.timingFunction = CAMediaTimingFunction(name:.easeOut)
                    panel.animator().setFrame(frame,display:true)
                }
            } else { panel.setFrame(frame,display:!dragging) }
        }
        if !dragging { view.syncAppearance() }
    }

    func show(_ a: CGRect, _ b: CGRect, crossOffset: CGFloat, length: CGFloat = 0) {
        link = nil
        companion = nil
        self.crossOffset = crossOffset
        handleLength = length > 0 ? length : nil
        place(a, b)
        panel.reveal()
    }
    func hide() {
        guard !dragging else { return }
        panelTarget = nil
        dismissActions(animated:false)
        panel.conceal(animated:false)
        view.resetHover()
    }
}
final class GreenMenu: NSObject {
    let panel = PassivePanel(rect: .zero)
    var targetWindow: ManagedWindow?
    var perform: ((String, ManagedWindow) -> Void)?
    var lastShown = Date.distantPast
    func show(for window: ManagedWindow, button: CGRect) {
        if panel.isPresented && targetWindow?.id == window.id { return }
        targetWindow = window; lastShown = Date()
        let stack = NSStackView(); stack.orientation = .vertical; stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)
        let header = NSTextField(labelWithString: "SplitBar"); header.font = .boldSystemFont(ofSize: 12); stack.addArrangedSubview(header)
        for id in Settings.shared.values.greenCommands {
            let title = Layout(rawValue: id)?.title ?? Settings.shared.values.customLayouts.first(where: { $0.id == id })?.name
            guard let title else { continue }
            let b = NSButton(title: title, target: self, action: #selector(selected(_:))); b.identifier = NSUserInterfaceItemIdentifier(id)
            b.bezelStyle = .rounded; b.setButtonType(.momentaryPushIn); stack.addArrangedSubview(b)
            b.widthAnchor.constraint(equalToConstant: 160).isActive = true
        }
        let effect = NSVisualEffectView(); effect.material = .popover; effect.state = .active; effect.wantsLayer = true; effect.layer?.cornerRadius = 12
        effect.addSubview(stack); stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([stack.leadingAnchor.constraint(equalTo: effect.leadingAnchor), stack.trailingAnchor.constraint(equalTo: effect.trailingAnchor), stack.topAnchor.constraint(equalTo: effect.topAnchor), stack.bottomAnchor.constraint(equalTo: effect.bottomAnchor)])
        panel.contentView = effect
        let size = stack.fittingSize
        let proposed = CGRect(x: button.minX-20, y: button.maxY+6, width: max(180,size.width), height: max(100,size.height))
        let frame = Display.containing(button).map { Geometry.clamp(proposed, to: $0.visible) } ?? proposed
        panel.setFrame(Geometry.flip(frame, primaryHeight: Display.primaryHeight), display: true); panel.reveal()
    }
    @objc func selected(_ sender: NSButton) {
        if let w = targetWindow, let id = sender.identifier?.rawValue { perform?(id,w) }
        hide()
    }
    func hide() { panel.conceal(); targetWindow = nil }
    var containsMouse: Bool { panel.isPresented && panel.frame.insetBy(dx: -20, dy: -20).contains(NSEvent.mouseLocation) }
}
