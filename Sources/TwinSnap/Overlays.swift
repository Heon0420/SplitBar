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
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class DividerActionControl: NSObject {
    private let panel = PassivePanel(rect: .zero)
    private let button: NSButton
    static let size: CGFloat = 28
    var perform: (() -> Void)?
    var isPresented: Bool { panel.isPresented }

    init(label: String, symbol: String) {
        let image = NSImage(systemSymbolName:symbol,accessibilityDescription:label) ?? NSImage()
        image.isTemplate = true
        button = DividerActionButton(image:image,target:nil,action:nil)
        super.init()
        button.target = self
        button.action = #selector(pressed)
        button.isBordered = false
        button.contentTintColor = .white
        button.toolTip = label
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

    func show(at rect: CGRect?) {
        guard !isPresented, let rect else { return }
        panel.contentView?.layer?.backgroundColor = Settings.shared.color.cgColor
        panel.setFrame(Geometry.flip(rect, primaryHeight: Display.primaryHeight), display: true, animate: false)
        // Fade the fixed panel; its screen position is never part of the animation.
        panel.reveal()
    }

    func hide(animated: Bool = true) { panel.conceal(animated: animated) }
    func contains(_ point: CGPoint) -> Bool {
        isPresented && Geometry.flip(panel.frame, primaryHeight: Display.primaryHeight).contains(point)
    }

    @objc private func pressed() { perform?() }
}

final class DividerView: NSView {
    let axis: PairAxis
    private let bar = CALayer()
    private let dots = (0..<3).map { _ in CALayer() }
    private var trackingArea: NSTrackingArea?
    private var hovered = false
    private var pressOrigin: CGPoint?
    private var dragStarted = false
    var begin: ((CGFloat) -> Void)?
    var move: ((CGFloat) -> Void)?
    var end: ((Bool) -> Void)?
    var clicked: (() -> Void)?
    var onDragStart: (() -> Void)?

    init(axis: PairAxis) {
        self.axis = axis
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(bar)
        for dot in dots {
            bar.addSublayer(dot)
            dot.backgroundColor = NSColor.white.withAlphaComponent(0.9).cgColor
            dot.cornerRadius = 1.5
        }
        updateColor(animated: false)
    }

    required init?(coder: NSCoder) { nil }

    private var resizeCursor: NSCursor { axis == .sideBySide ? .resizeLeftRight : .resizeUpDown }
    private var strip: CGRect {
        let area = axis.oriented(bounds)
        let stroke = min(area.width, Settings.shared.values.handleWidth)
        return CGRect(x: area.midX-stroke/2, y: area.minY, width: stroke, height: area.height)
    }

    override func layout() {
        super.layout()
        let frame = axis.oriented(strip.insetBy(dx:2,dy:0))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bar.frame = frame
        bar.cornerRadius = min(6, min(frame.width,frame.height)/2)
        for (index,dot) in dots.enumerated() {
            let offset = CGFloat(index-1)*6
            let x = bar.bounds.midX+(axis == .stacked ? offset : 0)
            let y = bar.bounds.midY+(axis == .sideBySide ? offset : 0)
            dot.frame = CGRect(x:x-1.5,y:y-1.5,width:3,height:3)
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
        needsLayout = true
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
        let point = Display.mouse
        pressOrigin = point
        dragStarted = false
        resizeCursor.push()
        begin?(axis.position(point))
        updateColor(animated:true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let origin = pressOrigin else { return }
        let point = Display.mouse
        if !dragStarted {
            guard hypot(point.x-origin.x,point.y-origin.y) >= 3 else { return }
            dragStarted = true
            onDragStart?()
        }
        move?(axis.position(point))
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
        let point = Display.mouse
        let isClick = !dragStarted && hypot(point.x-origin.x,point.y-origin.y) < 3
        if stopTracking() {
            end?(false)
            if isClick { clicked?() }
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
    private let swapControl: DividerActionControl
    private let balanceControl: DividerActionControl
    var dragging = false
    var startFrames: (CGRect, CGRect)?
    var outer = CGRect.zero
    var gap: CGFloat = 0
    var lastMove = Date.distantPast
    private var startPointer: CGFloat = 0
    private var pointerOffset: CGFloat = 0
    private var didResize = false
    private var dragLimits = PairTransaction.Limits()
    private var announcedLimits = Set<Int>()
    private var lastPointerEvent = ProcessInfo.processInfo.systemUptime
    private var pairMotion: WindowMotion?
    var isAnimatingPair: Bool { pairMotion != nil }
    var onFinish: (() -> Void)?
    var onFailure: (() -> Void)?
    var onMinimum: ((ManagedWindow, CGRect) -> Void)?
    var onRevealActions: (() -> Void)?
    var onStartPairAction: (() -> Bool)?
    private var maximumGap: CGFloat { PairBoundary.maximumGap(configured:Settings.shared.values.gap) }
    private var crossOffset: CGFloat = 0

    private func swapWindows() {
        let screen = panel.screen ?? NSScreen.main
        guard !dragging, !isAnimatingPair, Accessibility.trusted, first.isUsable, second.isUsable,
              let beforeFirst = first.frame, let beforeSecond = second.frame,
              axis.isAdjacent(beforeFirst, beforeSecond, maximumGap: maximumGap),
              onStartPairAction?() != false else { return }
        let plan = PairSwap(first:beforeFirst,second:beforeSecond)
        let settings = Settings.shared.values.motion
        if !settings.isEnabled {
            let success = plan.commit(
                read:{ [self] in ($0 == 0 ? first : second).frame },
                write:{ [self] i, rect in (i == 0 ? first : second).setFrame(rect) }
            )
            didFinishSwap(plan,success:success)
            return
        }
        let motion = WindowMotion(plan:plan,first:first,second:second,duration:settings.swapDuration) { [weak self] completed, success in
            guard let self, self.pairMotion === completed else { return }
            self.pairMotion = nil
            self.didFinishSwap(plan,success:success)
        }
        pairMotion = motion
        motion.start(on:screen)
    }

    private func balanceWindows() {
        let screen = panel.screen ?? NSScreen.main
        guard !dragging, !isAnimatingPair, Accessibility.trusted, first.isUsable, second.isUsable,
              let beforeFirst = first.frame, let beforeSecond = second.frame,
              !axis.isEvenSplit(beforeFirst,beforeSecond),
              let plan = PairBalance(first:beforeFirst,second:beforeSecond,axis:axis,maximumGap:maximumGap),
              onStartPairAction?() != false else { return }
        let settings = Settings.shared.values.motion
        if !settings.isEnabled {
            let success = plan.commit(
                read:{ [self] in ($0 == 0 ? first : second).frame },
                write:{ [self] i, rect in (i == 0 ? first : second).setFrame(rect) }
            )
            didFinishBalance(plan,success:success)
            return
        }
        let motion = WindowMotion(balance:plan,first:first,second:second,duration:settings.shortcutDuration) { [weak self] completed, success in
            guard let self, self.pairMotion === completed else { return }
            self.pairMotion = nil
            self.didFinishBalance(plan,success:success)
        }
        pairMotion = motion
        motion.start(on:screen)
    }

    private func didFinishBalance(_ plan: PairBalance, success: Bool) {
        if success {
            if first.originalFrame == nil { first.originalFrame = plan.first.from }
            if second.originalFrame == nil { second.originalFrame = plan.second.from }
            first.lastSnappedFrame = first.frame
            second.lastSnappedFrame = second.frame
        } else { onFailure?() }
        onFinish?()
    }

    func cancelPairAnimation() {
        guard let motion = pairMotion else { return }
        pairMotion = nil
        motion.cancel(restore:true)
    }

    private func didFinishSwap(_ plan: PairSwap, success: Bool) {
        if success {
            if first.originalFrame == nil { first.originalFrame = plan.first }
            if second.originalFrame == nil { second.originalFrame = plan.second }
            first.lastSnappedFrame = plan.second
            second.lastSnappedFrame = plan.first
        } else { onFailure?() }
        onFinish?()
    }
    init(first: ManagedWindow, second: ManagedWindow, axis: PairAxis) {
        self.first = first
        self.second = second
        self.axis = axis
        view = DividerView(axis: axis)
        let swapSymbol = axis == .sideBySide ? "arrow.left.arrow.right" : "arrow.up.arrow.down"
        swapControl = DividerActionControl(label:L10n.text("두 창의 자리 바꾸기"),symbol:swapSymbol)
        balanceControl = DividerActionControl(label:L10n.text("두 창을 5:5로 되돌리기"),symbol:"arrow.counterclockwise")
        panel.contentView = view
        view.toolTip = L10n.text("드래그하여 크기 조절 · 클릭하여 창 메뉴 열기")
        swapControl.perform = { [weak self] in
            self?.dismissActions()
            self?.swapWindows()
        }
        balanceControl.perform = { [weak self] in
            self?.dismissActions()
            self?.balanceWindows()
        }
        view.clicked = { [weak self] in self?.toggleActions() }
        view.onDragStart = { [weak self] in self?.dismissActions() }
        view.begin = { [weak self] x in self?.begin(at: x) }
        view.move = { [weak self] x in self?.resize(x) }
        view.end = { [weak self] cancel in self?.finish(cancel) }
    }
    private func toggleActions() {
        guard panel.isPresented else { return }
        if swapControl.isPresented || balanceControl.isPresented { dismissActions(); return }
        onRevealActions?()
        let anchor = Geometry.flip(panel.frame, primaryHeight: Display.primaryHeight)
        let showsBalance: Bool
        if let a = first.frame, let b = second.frame {
            showsBalance = !axis.isEvenSplit(a,b)
        } else { showsBalance = false }
        let frames = Geometry.dividerButtons(around:anchor,in:Display.containing(anchor)?.visible,
                                             size:DividerActionControl.size,gap:7,showsBalance:showsBalance)
        swapControl.show(at:frames.swap)
        balanceControl.show(at:frames.balance)
    }
    func dismissActions(outside point: CGPoint? = nil, animated: Bool = true) {
        if let point {
            let anchor = Geometry.flip(panel.frame, primaryHeight: Display.primaryHeight)
            if anchor.contains(point) || swapControl.contains(point) || balanceControl.contains(point) { return }
        }
        swapControl.hide(animated:animated)
        balanceControl.hide(animated:animated)
    }

    func begin(at x: CGFloat) {
        guard first.isUsable, second.isUsable, let l = first.frame, let r = second.frame,
              axis.isAdjacent(l, r, maximumGap: maximumGap) else {
            view.stopTracking()
            hide()
            return
        }
        startFrames = (l,r)
        outer = l.union(r)
        let leading = axis.oriented(l).maxX, trailing = axis.oriented(r).minX
        gap = max(0, trailing-leading)
        startPointer = x
        lastPointerEvent = ProcessInfo.processInfo.systemUptime
        pointerOffset = x - (leading+trailing)/2
        lastMove = .distantPast
        didResize = false
        func minimum(_ window: ManagedWindow, _ frame: CGRect) -> CGFloat {
            let size = window.knownMinimum(at:frame)
            return axis == .sideBySide ? size.width : size.height
        }
        dragLimits = .init(leading:minimum(first,l),trailing:minimum(second,r))
        announcedLimits.removeAll()
        dragging = true
    }
    func resize(_ x: CGFloat, force: Bool = false) {
        guard dragging else { return }
        lastPointerEvent = ProcessInfo.processInfo.systemUptime
        guard didResize || abs(x-startPointer) >= 2,
              force || Date().timeIntervalSince(lastMove) > 1.0/45 else { return }
        lastMove = Date()
        guard Accessibility.trusted, first.isUsable, second.isUsable else { finish(true); return }
        var boundary = x - pointerOffset
        if NSEvent.modifierFlags.contains(.option) {
            let span = axis.oriented(outer)
            boundary = span.minX + ((boundary-span.minX)/span.width*10).rounded()/10*span.width
        }
        let ok = PairTransaction.apply(outer: outer, divider: boundary, gap: gap, leftMin: 160, rightMin: 160, axis: axis,limits:&dragLimits,
                                      read: { [self] in $0 == 0 ? first.frame : second.frame },
                                      write: { [self] i,f in (i == 0 ? first : second).setFrame(f) },
                                      shrink: { [self] i,size in _ = (i == 0 ? first : second).setSize(size) })
        let known = [(first,dragLimits.leading),(second,dragLimits.trailing)]
        for (window, minimum) in known where minimum > 0 {
            if axis == .sideBySide { window.observedMinimum.width = minimum }
            else { window.observedMinimum.height = minimum }
        }
        if let limited = dragLimits.limitingWindow(for:boundary,in:outer,gap:gap,axis:axis) {
            if announcedLimits.insert(limited).inserted { onMinimum?(known[limited].0,outer) }
        } else if !ok { onFailure?() }
        guard let a = first.frame, let b = second.frame else { hide(); return }
        if ok, let startFrames,
           !Geometry.approximately(a,startFrames.0,tolerance:0.5) || !Geometry.approximately(b,startFrames.1,tolerance:0.5) { didResize = true }
        place(a,b)
    }
    func finish(_ cancel: Bool) {
        guard dragging else { return }
        if !cancel && didResize { resize(axis.position(Display.mouse), force: true) }
        // The final event can discover that one of the windows has closed.
        guard dragging else { return }
        if didResize, let frames = startFrames {
            if cancel {
                if first.isUsable { _ = first.setFrame(frames.0) }
                if second.isUsable { _ = second.setFrame(frames.1) }
            } else {
                if first.originalFrame == nil { first.originalFrame = frames.0 }
                if second.originalFrame == nil { second.originalFrame = frames.1 }
                first.lastSnappedFrame = first.frame
                second.lastSnappedFrame = second.frame
            }
        }
        dragging = false
        view.stopTracking()
        if cancel { hide() }
        startFrames = nil
        onFinish?()
    }
    func recoverInterruptedDrag() {
        guard dragging else { return }
        if !Accessibility.trusted || !first.isUsable || !second.isUsable {
            finish(true)
        } else if ProcessInfo.processInfo.systemUptime - lastPointerEvent > 0.5,
                  NSEvent.pressedMouseButtons & 1 == 0 {
            finish(false)
        }
    }
    func updatePosition() {
        guard let a = first.frame, let b = second.frame else { hide(); return }
        place(a, b)
    }
    private func place(_ a: CGRect, _ b: CGRect) {
        let l = axis.oriented(a), r = axis.oriented(b)
        let settings = Settings.shared.values
        let crossStart = max(l.minY, r.minY), crossEnd = min(l.maxY, r.maxY)
        let length = min(CGFloat(settings.handleHeight), crossEnd-crossStart-24)
        guard length > 0 else { return }
        let thickness = max(24, CGFloat(settings.handleWidth))
        let crossOrigin = min(max((crossStart+crossEnd-length)/2+crossOffset,crossStart),crossEnd-length)
        let rect = CGRect(x: (l.maxX+r.minX-thickness)/2, y: crossOrigin,
                          width: thickness, height: length)
        let anchor = axis.oriented(rect)
        let frame = Geometry.flip(anchor, primaryHeight: Display.primaryHeight)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        view.syncAppearance()
    }
    func show(_ a: CGRect, _ b: CGRect, crossOffset: CGFloat) {
        self.crossOffset = crossOffset
        place(a, b)
        if axis.isEvenSplit(a,b) { balanceControl.hide(animated:false) }
        panel.reveal()
    }
    func hide() {
        guard !dragging else { return }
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
