import AppKit
import ApplicationServices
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

    func conceal(animated: Bool = true, duration: TimeInterval = 0.12) {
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
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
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
    let button: DividerActionButton
    private weak var panel: PassivePanel?
    private let label: String
    private var hint: PassivePanel?
    private var hintWork: DispatchWorkItem?
    var perform: (() -> Void)?
    var whenUnavailable: (() -> Void)?
    private var available = true

    init(label: String, icon: DividerActionIcon? = nil, title: String, panel: PassivePanel) {
        self.label = label
        self.panel = panel
        button = DividerActionButton(title:title,target:nil,action:nil)
        if let icon {
            button.image = icon.image(label:label)
            button.imagePosition = .imageLeading
        }
        super.init()
        button.target = self
        button.action = #selector(pressed)
        button.bezelStyle = .recessed
        button.isBordered = true
        button.font = .systemFont(ofSize:11,weight:.medium)
        button.hoverChanged = { [weak self] inside in self?.updateHint(inside) }
        button.setAccessibilityLabel(label)
    }

    func setEnabled(_ enabled: Bool) {
        available = enabled
        button.isEnabled = enabled || whenUnavailable != nil
        button.alphaValue = enabled ? 1 : 0.55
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
        guard let panel, panel.isPresented else { return }
        let anchor = panel.convertToScreen(button.convert(button.bounds,to:nil))
        let buttonFrame = Geometry.flip(anchor,primaryHeight:Display.primaryHeight)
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
        frame.origin = CGPoint(x:anchor.midX-frame.width/2,y:anchor.maxY+4)
        if let screen = Display.containing(buttonFrame) {
            let visible = Geometry.flip(screen.visible,primaryHeight:Display.primaryHeight)
            if frame.maxY > visible.maxY { frame.origin.y = anchor.minY-frame.height-4 }
            frame = Geometry.clamp(frame,to:visible)
        }
        tooltip.setFrame(frame,display:true)
        tooltip.reveal(interactive:false,animated:false)
    }

    func hideHint() { updateHint(false) }

    @objc private func pressed() {
        if available { perform?() }
        else { whenUnavailable?() }
    }
}

private final class RatioBadge {
    private let panel = PassivePanel(rect:.zero)
    private let text = NSTextField(labelWithString:"")
    private let background = NSView(frame:CGRect(x:0,y:0,width:64,height:22))
    private static let neutralFill = NSColor(white:0.15,alpha:0.96).cgColor
    private var lastPercent: Int?
    private var badgeAccent: NSColor?
    private var badgeForeground: NSColor?

    init() {
        panel.hasShadow = false
        panel.level = .popUpMenu
        background.wantsLayer = true
        background.layer?.cornerRadius = 6
        background.layer?.masksToBounds = true
        text.font = .monospacedDigitSystemFont(ofSize:12,weight:.semibold)
        text.alignment = .center
        text.frame = CGRect(x:0,y:3,width:64,height:17)
        background.addSubview(text)
        panel.contentView = background
    }

    func show(_ percent: Int, at center: CGPoint, snapped: Bool) {
        if lastPercent != percent {
            text.stringValue = "\(percent) : \(100-percent)"
            lastPercent = percent
        }
        if !panel.isPresented {
            badgeAccent = nil
            badgeForeground = nil
        }
        if snapped && badgeAccent == nil {
            badgeAccent = Settings.shared.color
            badgeForeground = Settings.shared.values.accentForeground
        }
        let fill = snapped ? badgeAccent?.cgColor ?? Self.neutralFill : Self.neutralFill
        if background.layer?.backgroundColor != fill { background.layer?.backgroundColor = fill }
        let foreground = snapped ? badgeForeground ?? .white : .white
        if text.textColor != foreground { text.textColor = foreground }
        let frame = CGRect(x:center.x-32,y:center.y-11,width:64,height:22)
        if panel.isPresented {
            if panel.frame.origin != frame.origin { panel.setFrameOrigin(frame.origin) }
        } else {
            panel.setFrame(frame,display:true)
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
        bar.cornerRadius = min(frame.width,frame.height)/2
        bar.borderWidth = 0.75
        bar.borderColor = NSColor.white.withAlphaComponent(0.44).cgColor
        for (index,dot) in dots.enumerated() {
            let offset = CGFloat(index-1)*5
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

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColor(animated:false)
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
        let active = hovered || pressOrigin != nil
        let neutral = NSColor(srgbRed:0.30,green:0.33,blue:0.38,alpha:1)
        let target = (active ? Settings.shared.color : neutral).withAlphaComponent(active ? 1 : 0.88).cgColor
        let dotColor = active ? Settings.shared.values.accentForeground : .white
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for dot in dots { dot.backgroundColor = dotColor.cgColor }
        CATransaction.commit()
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
// One fixed, click-through surface for all proposed tiles. Only the layer
// geometry changes during a drag, independent of remote application latency.
private final class DividerGuide {
    private let panel = PassivePanel(rect:.zero)
    private let tiles: [CALayer]

    init(bounds: CGRect, count: Int) {
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue-1)
        panel.setFrame(Geometry.flip(bounds,primaryHeight:Display.primaryHeight),display:false)
        let view = NSView(frame:CGRect(origin:.zero,size:bounds.size))
        view.wantsLayer = true
        panel.contentView = view
        let color = Settings.shared.color
        tiles = (0..<count).map { _ in
            let tile = CALayer()
            tile.cornerRadius = 10
            tile.borderWidth = 1.25
            tile.borderColor = color.withAlphaComponent(0.45).cgColor
            tile.backgroundColor = color.withAlphaComponent(Settings.shared.values.previewOpacity * 0.35).cgColor
            view.layer?.addSublayer(tile)
            return tile
        }
    }

    var windowID: CGWindowID? {
        return CGWindowID(exactly:panel.windowNumber)
    }

    func show(_ frames: [CGRect], in bounds: CGRect) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (tile,frame) in zip(tiles,frames) {
            tile.frame = CGRect(x:frame.minX-bounds.minX,y:bounds.maxY-frame.maxY,
                                width:frame.width,height:frame.height)
        }
        CATransaction.commit()
        panel.reveal(interactive:false,animated:false)
    }

    func hide() { panel.conceal(animated:false) }
}

final class TransitionGuide {
    private let panel = PassivePanel(rect:.zero)
    private let tiles: [CALayer]
    private let bounds: CGRect

    init(from: [CGRect], to: [CGRect]) {
        let bounds = (from + to).reduce(CGRect.null) { $0.union($1) }
        self.bounds = bounds
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue-1)
        panel.setFrame(Geometry.flip(bounds,primaryHeight:Display.primaryHeight),display:false)
        let view = NSView(frame:CGRect(origin:.zero,size:bounds.size))
        view.wantsLayer = true
        panel.contentView = view
        let color = Settings.shared.color
        let fill = color.withAlphaComponent(0.03).cgColor
        tiles = from.map { frame in
            let tile = CALayer()
            tile.cornerRadius = 10
            tile.borderWidth = 1.25
            tile.borderColor = color.withAlphaComponent(0.45).cgColor
            tile.backgroundColor = fill
            tile.frame = Self.localFrame(frame,in:bounds)
            view.layer?.addSublayer(tile)
            return tile
        }
    }

    private static func localFrame(_ frame: CGRect, in bounds: CGRect) -> CGRect {
        CGRect(x:frame.minX-bounds.minX,y:bounds.maxY-frame.maxY,
               width:frame.width,height:frame.height)
    }

    func animate(to targets: [CGRect], duration: CFTimeInterval) {
        panel.reveal(interactive:false,animated:false)
        let timing = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (tile,target) in zip(tiles,targets) {
            let next = Self.localFrame(target,in:bounds)
            let oldPosition = tile.presentation()?.position ?? tile.position
            let oldBounds = tile.presentation()?.bounds ?? tile.bounds
            let newPosition = CGPoint(x:next.midX,y:next.midY)
            let newBounds = CGRect(origin:.zero,size:next.size)
            tile.position = newPosition
            tile.bounds = newBounds

            let move = CABasicAnimation(keyPath:"position")
            move.fromValue = NSValue(point:oldPosition)
            move.toValue = NSValue(point:newPosition)
            move.duration = duration
            move.timingFunction = timing
            tile.add(move,forKey:"morphPosition")

            let resize = CABasicAnimation(keyPath:"bounds")
            resize.fromValue = NSValue(rect:oldBounds)
            resize.toValue = NSValue(rect:newBounds)
            resize.duration = duration
            resize.timingFunction = timing
            tile.add(resize,forKey:"morphBounds")
        }
        CATransaction.commit()
    }

    func finish(animated: Bool) { panel.conceal(animated:animated) }
}

final class WindowPair {
    var sharesWindows: (() -> Bool)?
    private var guide: DividerGuide?
    let first: ManagedWindow
    let second: ManagedWindow
    let panel = PassivePanel(rect: .zero)
    let axis: PairAxis
    let view: DividerView
    private final class ActionControls {
        let panel = PassivePanel(rect:.zero)
        let swap: DividerActionControl
        let balance: DividerActionControl
        let rotate: DividerActionControl
        let undo: DividerActionControl
        var ordered: [DividerActionControl] { [swap,balance,rotate,undo] }

        init() {
            swap = DividerActionControl(label:L10n.text("두 창의 자리 바꾸기"),icon:.swap,title:L10n.text("교환"),panel:panel)
            balance = DividerActionControl(label:L10n.text("두 창을 5:5로 되돌리기"),icon:.balance,title:"5:5",panel:panel)
            rotate = DividerActionControl(label:L10n.text("분할 방향 전환"),icon:.rotate,title:L10n.text("방향"),panel:panel)
            undo = DividerActionControl(label:L10n.text("이전 배치 복원"),icon:.undo,title:L10n.text("복원"),panel:panel)
            let material = NSVisualEffectView()
            material.material = .popover
            material.blendingMode = .withinWindow
            material.state = .active
            material.wantsLayer = true
            material.layer?.cornerRadius = 8
            material.layer?.masksToBounds = true
            let row = NSStackView(views:ordered.map(\.button))
            row.spacing = 3
            row.edgeInsets = NSEdgeInsets(top:4,left:5,bottom:4,right:5)
            material.addSubview(row)
            row.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo:material.leadingAnchor),
                row.trailingAnchor.constraint(equalTo:material.trailingAnchor),
                row.topAnchor.constraint(equalTo:material.topAnchor),
                row.bottomAnchor.constraint(equalTo:material.bottomAnchor)
            ])
            panel.contentView = material
            panel.setContentSize(row.fittingSize)
        }

        func show(around anchor: CGRect, enabled: [Bool]) {
            guard let frame = Geometry.dividerToolbarFrame(around:anchor,in:Display.containing(anchor)?.visible,
                                                           size:panel.frame.size) else { return }
            for (control, active) in zip(ordered,enabled) { control.setEnabled(active) }
            panel.setFrame(Geometry.flip(frame,primaryHeight:Display.primaryHeight),display:true)
            panel.reveal()
        }

        func hide(animated: Bool) {
            ordered.forEach { $0.hideHint() }
            panel.conceal(animated:animated)
        }
    }
    private var controls: ActionControls?
    var dragging: Bool { resizeWorker != nil }
    var outer = CGRect.zero
    private var resizeWorker: DividerResize?
    private var announcedLimits = Set<Int>()
    private var pairMotion: WindowMotion?
    private var pairGuide: TransitionGuide?
    private var pairStartWork: DispatchWorkItem?
    var isAnimatingPair: Bool { pairMotion != nil }
    var onFinish: (() -> Void)?
    var onFailure: (() -> Void)?
    var onSwapFailure: (() -> Void)?
    var neighborWindow: (() -> ManagedWindow?)?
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
    private var pendingLimit: ManagedWindow?
    private var ratioBadges: [RatioBadge] = []
    var participatingWindows: [ManagedWindow] { (link?.windows ?? [first,second]) + (companion?.windows ?? []) }
    var ids: Set<UUID> { (link?.ids ?? [first.id,second.id]).union(companion?.ids ?? []) }
    private var isExpanded: Bool { canRestoreExpansion?() == true }
    private var permitsPairActions: Bool { link == nil && !view.junction && !isExpanded }


    private func swapWindows() {
        let screen = panel.screen ?? NSScreen.main
        guard permitsPairActions, !dragging, !isAnimatingPair, Accessibility.trusted, first.isUsable, second.isUsable,
              let beforeFirst = first.frame, let beforeSecond = second.frame,
              axis.isAdjacent(beforeFirst, beforeSecond, maximumGap: maximumGap) else { onSwapFailure?(); return }
        guard onStartPairAction?() != false else { onSwapFailure?(); return }
        let plan = PairSwap(first:beforeFirst,second:beforeSecond,axis:axis)
        let snapshots = [WindowPlacementSnapshot(first,frame:beforeFirst), WindowPlacementSnapshot(second,frame:beforeSecond)]
        let settings = Settings.shared.values.motion
        let motion = WindowMotion(plan:plan,first:first,second:second,duration:settings.swapDuration) { [weak self] completed, success in
            guard let self, self.pairMotion === completed else { return }
            self.pairMotion = nil
            self.didFinishPairAction(success:success,snapshots:snapshots,onFailure:self.onSwapFailure)
        }
        pairMotion = motion
        motion.start(on:screen,animated:settings.isEnabled)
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
            self.pairGuide?.finish(animated:success)
            self.pairGuide = nil
            self.didFinishPairAction(success:success,snapshots:snapshots)
        }
        pairMotion = motion
        if Settings.shared.values.dividerDragPreview {
            let targets = [plan.first.to,plan.second.to]
            let guide = TransitionGuide(from:[beforeFirst,beforeSecond],to:targets)
            let duration = 0.11
            pairGuide = guide
            guide.animate(to:targets,duration:duration)
            let work = DispatchWorkItem { [weak self, weak motion] in
                guard let self, let motion, self.pairMotion === motion else { return }
                self.pairStartWork = nil
                motion.start(on:screen,animated:false)
            }
            pairStartWork = work
            DispatchQueue.main.asyncAfter(deadline:.now()+duration * 0.55,execute:work)
        } else {
            motion.start(on:screen)
        }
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
        let wasPending = pairStartWork != nil
        pairStartWork?.cancel()
        pairStartWork = nil
        pairGuide?.finish(animated:false)
        pairGuide = nil
        guard let motion = pairMotion else { return }
        pairMotion = nil
        motion.cancel(restore:!wasPending)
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
        view.begin = { [weak self] point in self?.begin(at:point) }
        view.move = { [weak self] point, option in self?.resizeWorker?.submit((point,option)) }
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
        menu.rotate.whenUnavailable = { [weak self] in
            self?.dismissActions()
            self?.rotate?()
        }
        menu.rotate.perform = menu.rotate.whenUnavailable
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
        guard let menu = controls, menu.panel.isPresented else { return }
        let actions = availability(using:frames)
        menu.swap.setEnabled(actions.swap)
        menu.balance.setEnabled(actions.balance)
    }

    private func toggleActions() {
        guard panel.isPresented else { return }
        let menu = actionControls()
        if menu.panel.isPresented { dismissActions(); return }
        onRevealActions?()
        let anchor = Geometry.flip(panel.frame,primaryHeight:Display.primaryHeight)
        var current: [UUID:CGRect] = [:]
        for window in participatingWindows where current[window.id] == nil { current[window.id] = window.frame }
        let actions = availability(using:current)
        menu.show(around:anchor,enabled:[actions.swap,actions.balance,canRotate?() == true,canUndo?() == true])
    }

    func applyRatio(_ percent: Int) {
        guard !isExpanded, !dragging, !isAnimatingPair,
              let a = first.frame, let b = second.frame,
              onStartPairAction?() != false else { return }
        let defaultLink = DividerLink(axis:axis,leading:[first],trailing:[second],
                                      position:(axis.oriented(a).maxX+axis.oriented(b).minX)/2,cross:0...0)
        let links = [link ?? defaultLink,companion].compactMap { $0 }
        guard let drag = LinkedDividerDrag(links:links,pointer:.zero) else { onFinish?(); return }
        dragSnapshot = zip(drag.windows,drag.original).map {
            WindowPlacementSnapshot($0,frame:$1,displayID:drag.displayID)
        }
        let worker = DividerResize(drag,percent:percent)
        resizeWorker = worker
        worker.finishRatio { [weak self, weak worker] limited, frames in
            guard let self, let worker, self.resizeWorker === worker else { return }
            if let limited { self.onMinimum?(limited,a.union(b)) }
            if let frames { self.finishChanges(self.dragSnapshot,actual:frames) }
            else { self.onFailure?() }
            self.endGesture(cancel:false)
        }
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
        guard let controls else { return }
        if let point {
            let anchor = Geometry.flip(panel.frame,primaryHeight:Display.primaryHeight)
            let toolbar = Geometry.flip(controls.panel.frame,primaryHeight:Display.primaryHeight)
            if anchor.contains(point) || (controls.panel.isPresented && toolbar.contains(point)) { return }
        }
        controls.hide(animated:animated)
    }

    func begin(at point: CGPoint) {
        guard !dragging else { view.stopTracking(); return }
        guard !isExpanded, canBeginDrag?() != false else { view.stopTracking(); return }
        if let link {
            let links = [link,companion].compactMap { $0 }
            guard let drag = LinkedDividerDrag(links:links,pointer:point) else {
                view.stopTracking()
                return
            }
            dragSnapshot = zip(drag.windows,drag.original).map { WindowPlacementSnapshot($0,frame:$1,displayID:drag.displayID) }
            pendingLimit = nil
            outer = drag.original.reduce(CGRect.null) { $0.union($1) }
            startTracking(DividerResize(drag,grouped:sharesWindows?() == true,
                                        previewOnly:Settings.shared.values.dividerDragPreview),initialRatios:drag.initialRatios)
            return
        }
        guard first.isUsable, second.isUsable, let l = first.frame, let r = second.frame,
              axis.isAdjacent(l, r, maximumGap: maximumGap) else {
            view.stopTracking()
            hide()
            return
        }
        let divider = DividerLink(axis:axis,leading:[first],trailing:[second],
                                   position:(axis.oriented(l).maxX+axis.oriented(r).minX)/2,cross:0...0)
        let neighbor = neighborWindow?()
        guard let drag = LinkedDividerDrag(links:[divider],pointer:point,neighbor:neighbor) ??
                LinkedDividerDrag(links:[divider],pointer:point) else { view.stopTracking(); return }
        dragSnapshot = zip(drag.windows,drag.original).map { WindowPlacementSnapshot($0,frame:$1,displayID:drag.displayID) }
        outer = drag.original.reduce(CGRect.null) { $0.union($1) }
        startTracking(DividerResize(drag,pair:true,grouped:sharesWindows?() == true,
                                        previewOnly:Settings.shared.values.dividerDragPreview),initialRatios:drag.initialRatios)
    }

    private func startTracking(_ worker: DividerResize, initialRatios: LinkedDividerDrag.Ratios) {
        announcedLimits.removeAll()
        resizeWorker = worker
        if worker.previewsLayout {
            let overlay = DividerGuide(bounds:outer,count:dragSnapshot.count)
            overlay.show(dragSnapshot.map(\.frame),in:outer)
            guide = overlay
        }
        worker.start(on:panel.screen) { [weak self] result in
            self?.showResize(result)
        }
        dismissActions()
        onDragBegan?()
        showRatios(initialRatios)
    }

    private func showResize(_ result: DividerResize.Result) {
        switch result {
        case let .pair(frames,limit,option):
            if let limit, announcedLimits.insert(limit).inserted {
                onMinimum?(dragSnapshot[limit].window,outer)
            }
            place(frames[0],frames[1])
            let a = axis.oriented(frames[0]).width, b = axis.oriented(frames[1]).width
            let snapped = !option && DividerSnap.isSnapPoint(a,total:a+b)
            showRatios([(axis,LinkedDivider.percentage(a,b),snapped)])
        case let .linked(drag,update):
            if resizeWorker?.isTracking == true { guide?.show(drag.current,in:outer) }
            if link == nil {
                place(drag.current[0],drag.current[1])
                showRatios(update.ratios)
            } else { showLinkedResize(drag,result:update) }
        }
    }

    private func showLinkedResize(_ drag: LinkedDividerDrag, result: LinkedDividerDrag.Update) {
        guard let link else { return }
        pendingLimit = result.limit
        if let companion {
            let point = axis.oriented(CGPoint(x:drag.position(of:link),y:drag.position(of:companion)))
            placeJunction(point)
        } else {
            placeLink(position:drag.position(of:link),crossCenter:crossOffset)
        }
        showRatios(result.ratios)
    }

    func finish(_ cancel: Bool) {
        guard let worker = resizeWorker else { return }
        if cancel {
            guide?.hide()
            worker.cancel()
            endGesture(cancel:true)
        } else {
            // Keep ownership until the final write is verified. The main
            // thread remains free to draw the last acknowledged sample.
            worker.finish { [weak self, weak worker] frames in
                guard let self, let worker, self.resizeWorker === worker else { return }
                if let frames {
                    self.finishChanges(self.dragSnapshot,actual:frames)
                    if self.dragSnapshot.count >= 3 {
                        for snapshot in self.dragSnapshot.reversed() {
                            _ = AXUIElementPerformAction(snapshot.window.element,kAXRaiseAction as CFString)
                        }
                    }
                    if let limited = self.pendingLimit {
                        self.onMinimum?(limited,self.outer)
                    }
                }
                else { self.onFailure?() }
                self.endGesture(cancel:false)
            }
        }
    }

    private func endGesture(cancel: Bool) {
        guide?.hide()
        guide = nil
        resizeWorker = nil
        dragSnapshot = []
        pendingLimit = nil
        ratioBadges.forEach { $0.hide() }
        view.stopTracking()
        if cancel { hide() }
        onFinish?()
    }
    func recoverInterruptedDrag() {
        guard let worker = resizeWorker, worker.isTracking else { return }
        // Do not query remote windows on the UI thread during an active resize.
        guard ProcessInfo.processInfo.systemUptime - worker.lastPointerEvent > 0.5 else { return }
        let windows = dragSnapshot.map { $0.window }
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
    private func showRatios(_ values: LinkedDividerDrag.Ratios) {
        guard Settings.shared.values.splitRatioVisible else { ratioBadges.forEach { $0.hide() }; return }
        while ratioBadges.count < values.count { ratioBadges.append(RatioBadge()) }
        let anchor = panel.frame
        let screen = panel.screen?.visibleFrame
        for (badge,value) in zip(ratioBadges,values) {
            let verticalHandle = value.axis == .sideBySide
            var center = verticalHandle
                ? CGPoint(x:anchor.midX,y:anchor.minY-16)
                : CGPoint(x:anchor.maxX+37,y:anchor.midY)
            if let screen {
                if verticalHandle && center.y-11 < screen.minY { center.y = anchor.maxY+16 }
                if !verticalHandle && center.x+32 > screen.maxX { center.x = anchor.minX-37 }
                center.x = min(max(center.x,screen.minX+32),screen.maxX-32)
                center.y = min(max(center.y,screen.minY+11),screen.maxY-11)
            }
            badge.show(value.percent,at:center,snapped:value.snapped)
        }
        for badge in ratioBadges.dropFirst(values.count) { badge.hide() }
    }

    func show(link: DividerLink, center: CGFloat, length: CGFloat = 0, companion: DividerLink? = nil, junction: CGPoint? = nil, visibleWindows: [VisibleWindow]) {
        self.link = link
        self.companion = companion
        crossOffset = center
        handleLength = length > 0 ? length : nil
        if let junction { placeJunction(junction) }
        else { placeLink(position:link.position,crossCenter:center) }
        let seam = CGRect(x:link.position,y:link.cross.lowerBound,width:1,
                          height:link.cross.upperBound-link.cross.lowerBound)
        configureVisibility(boundary:junction.map { CGRect(origin:$0,size:CGSize(width:1,height:1)) } ?? axis.oriented(seam),
                            visibleWindows:visibleWindows)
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

    func show(_ a: CGRect, _ b: CGRect, crossOffset: CGFloat, length: CGFloat = 0, visibleWindows: [VisibleWindow]) {
        link = nil
        companion = nil
        self.crossOffset = crossOffset
        handleLength = length > 0 ? length : nil
        place(a, b)
        let l = axis.oriented(a), r = axis.oriented(b)
        let start = max(l.minY,r.minY)
        configureVisibility(boundary:axis.oriented(CGRect(x:(l.maxX+r.minX)/2,y:start,
                                                         width:1,height:min(l.maxY,r.maxY)-start)),visibleWindows:visibleWindows)
    }

    private var boundary = CGRect.null
    private var visibility = DividerVisibility()
    private var hiddenByOverlappingWindow = false
    private(set) var autoHides = false
    var hasPlacement: Bool { panelTarget != nil }

    private func configureVisibility(boundary: CGRect, visibleWindows: [VisibleWindow]) {
        self.boundary = boundary
        let settings = Settings.shared.values
        autoHides = settings.autoHideAll || (!settings.autoHideApps.isEmpty &&
            participatingWindows.contains { settings.autoHideApps.contains($0.bundleID) })
        updateVisibility(using:visibleWindows)
    }

    func updateVisibility(using visibleWindows: [VisibleWindow]) {
        guard let panelTarget, !dragging else { return }
        let animated = Settings.shared.values.motion.isEnabled
        let padding: CGFloat = hiddenByOverlappingWindow ? 32 : 24
        let targetRect = Geometry.flip(panelTarget,primaryHeight:Display.primaryHeight)
        let currentRect = Geometry.flip(panel.frame,primaryHeight:Display.primaryHeight)
        let participants = participatingWindows
        func covered(_ rect: CGRect) -> Bool {
            DividerDiscovery.coveringWindow(in:rect,by:visibleWindows,participants:participants) != nil
        }

        if covered(targetRect.insetBy(dx:-padding,dy:-padding)) ||
            (panel.isVisible && currentRect != targetRect && covered(currentRect.insetBy(dx:-padding,dy:-padding))) {
            if !hiddenByOverlappingWindow || panel.isPresented {
                dismissActions(animated:false)
                view.resetHover()
            }
            hiddenByOverlappingWindow = true
            // End a fade immediately if a fast-moving window has reached the bar.
            panel.conceal(animated:animated && !(panel.isVisible && covered(currentRect)),duration:0.09)
            return
        }
        hiddenByOverlappingWindow = false
        let interacting = controls?.panel.isPresented == true ||
            (panel.isPresented && NSEvent.pressedMouseButtons & 1 != 0)
        if !autoHides || visibility.visible(pointer:Display.mouse,boundary:boundary,
            now:ProcessInfo.processInfo.systemUptime,presented:panel.isPresented,interacting:interacting) {
            panel.reveal(animated:animated)
        } else if panel.isPresented {
            panel.conceal(animated:animated)
            view.resetHover()
        }
    }
    func hide(animated: Bool = false) {
        guard !dragging else { return }
        panelTarget = nil
        hiddenByOverlappingWindow = false
        visibility = DividerVisibility()
        dismissActions(animated:false)
        view.stopTracking()
        panel.conceal(animated:animated && Settings.shared.values.motion.isEnabled,duration:0.09)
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
