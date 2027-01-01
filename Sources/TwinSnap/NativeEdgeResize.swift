import AppKit
import ApplicationServices
import TwinSnapCore

/// A last resort for rotation when Accessibility cannot shrink a window.
enum NativeEdgeResize {
    static func apply(_ window: ManagedWindow, target: CGRect, axis: PairAxis, bounds: CGRect,
                      cancelled: () -> Bool) -> Bool {
        func abort(_ reason: String) -> Bool {
            DiagLog.write("edgeResize abort: reason=\(reason) pid=\(window.pid)")
            return false
        }

        guard !cancelled() else { return abort("cancelledBeforeSetup") }
        guard let id = window.windowServerID else { return abort("windowIDUnavailable") }
        guard let before = window.frame else { return abort("frameUnavailable") }
        guard let display = Display.containing(bounds) else { return abort("displayUnavailable") }
        guard window.isUsable else { return abort("windowUnavailable") }
        let deficit = axis.oriented(before).width-axis.oriented(target).width
        guard deficit > 0, deficit <= 48 else { return abort("deficit=\(deficit)") }

        func isTargetFront() -> Bool {
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system,0.08)
            var pid: pid_t = 0
            if let focused = axElement(axValue(system,kAXFocusedApplicationAttribute)),
               AXUIElementGetPid(focused,&pid) == .success, pid > 0 { return pid == window.pid }
            return NSWorkspace.shared.frontmostApplication?.processIdentifier == window.pid
        }

        if !isTargetFront() {
            let app = AXUIElementCreateApplication(window.pid)
            AXUIElementSetMessagingTimeout(app,0.08)
            _ = AXUIElementSetAttributeValue(app,kAXFrontmostAttribute as CFString,kCFBooleanTrue)
            _ = NSRunningApplication(processIdentifier:window.pid)?.activate(options:[.activateIgnoringOtherApps])
        }
        _ = AXUIElementPerformAction(window.element,kAXRaiseAction as CFString)
        for _ in 0..<12 {
            if cancelled() { return abort("cancelledDuringSetup") }
            if isTargetFront() { break }
            Thread.sleep(forTimeInterval:0.015)
        }
        guard !cancelled() else { return abort("cancelledAfterRaise") }
        guard isTargetFront() else { return abort("notFront") }

        let origin = axis == .stacked
            ? CGPoint(x:target.minX,y:bounds.minY)
            : CGPoint(x:bounds.minX,y:target.minY)
        var keepPlacement = false
        defer {
            if !keepPlacement, window.frame?.origin != before.origin { _ = window.setPosition(before.origin) }
        }
        _ = window.setPosition(origin)
        var anchored: CGRect?
        for _ in 0..<8 {
            if cancelled() { return abort("cancelledDuringSetup") }
            if let frame = window.frame,
               abs(frame.minX-origin.x) <= 0.51, abs(frame.minY-origin.y) <= 0.51 {
                anchored = frame
                break
            }
            Thread.sleep(forTimeInterval:0.015)
        }
        guard let frame = anchored else { return abort("anchorUnsettled") }
        let shrink = axis.oriented(frame).width-axis.oriented(target).width
        guard shrink > 0, shrink <= 48 else { return abort("anchoredDeficit=\(shrink)") }

        // Hit just inside the bottom or right edge, even for a trailing slot.
        func points(at fraction: CGFloat) -> (anchor: CGPoint, target: CGPoint) {
            if axis == .stacked {
                let anchor = CGPoint(x:frame.minX+frame.width*fraction,y:frame.maxY-2)
                return (anchor,CGPoint(x:anchor.x,y:anchor.y-shrink))
            }
            let anchor = CGPoint(x:frame.maxX-2,y:frame.minY+frame.height*fraction)
            return (anchor,CGPoint(x:anchor.x-shrink,y:anchor.y))
        }
        func safe(_ point: CGPoint) -> Bool {
            point.y >= bounds.minY+80 && point.y <= bounds.maxY-2 &&
                point.x >= bounds.minX+2 && point.x <= bounds.maxX-2 &&
                display.visible.insetBy(dx:2,dy:2).contains(point)
        }
        func anchorBlock(at anchor: CGPoint) -> String? {
            let covering = VisibleWindow.list().filter { $0.layer >= 0 && $0.rect.contains(anchor) }
            let top = covering.first
            let owner = covering.first { $0.pid != getpid() }
            let behindOwnOverlay = top?.pid == getpid() && owner?.layer == 0 && owner?.pid == window.pid
            guard owner?.id == id || behindOwnOverlay else {
                let actual = owner.map { String($0.id) } ?? "nil"
                let pid = owner.map { String($0.pid) } ?? "nil"
                let layer = owner.map { String($0.layer) } ?? "nil"
                return "ownerMismatch actual=\(actual) expected=\(id) actualPID=\(pid) actualLayer=\(layer)"
            }
            guard isTargetFront() else { return "notFrontAtAnchor" }
            let system = AXUIElementCreateSystemWide()
            AXUIElementSetMessagingTimeout(system,0.08)
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(system,Float(anchor.x),Float(anchor.y),&hit) == .success,
               let hit {
                var pid: pid_t = 0
                if AXUIElementGetPid(hit,&pid) == .success, pid != window.pid { return "hitPIDMismatch actual=\(pid)" }
                if behindOwnOverlay, owner?.id != id,
                   let hitWindow = axElement(axValue(hit,kAXWindowAttribute)),
                   !CFEqual(hitWindow,window.element) { return "hitWindowMismatch" }
                if let role = axValue(hit,kAXRoleAttribute) as? String,
                   [kAXButtonRole,"AXLink",kAXTextFieldRole,kAXPopUpButtonRole,kAXMenuButtonRole,"AXSearchField"].contains(role) {
                    return "interactiveRole=\(role)"
                }
            }
            return nil
        }

        guard !cancelled() else { return abort("cancelledBeforeWarp") }
        var selected: (anchor: CGPoint,target: CGPoint)?
        var blocked = "noSafeAnchor"
        for fraction in [CGFloat(0.5),0.65,0.35,0.75,0.25] {
            let candidate = points(at:fraction)
            guard safe(candidate.anchor), safe(candidate.target) else {
                blocked = "unsafeCoord anchor=\(NSStringFromPoint(candidate.anchor)) target=\(NSStringFromPoint(candidate.target)) bounds=\(NSStringFromRect(bounds))"
                continue
            }
            if let reason = anchorBlock(at:candidate.anchor) {
                blocked = reason
                continue
            }
            selected = candidate
            break
        }
        guard let (anchor,targetPoint) = selected else { return abort(blocked) }
        guard let savedCursor = CGEvent(source:nil)?.location else { return abort("cursorUnavailable") }
        guard !CGEventSource.buttonState(.hidSystemState,button:.left) else { return abort("leftButtonHeld") }
        let source = CGEventSource(stateID:.privateState)
        func event(_ type: CGEventType, at point: CGPoint) -> CGEvent? {
            CGEvent(mouseEventSource:source,mouseType:type,mouseCursorPosition:point,mouseButton:.left)
        }
        guard let down = event(.leftMouseDown,at:anchor), let up = event(.leftMouseUp,at:anchor),
              let drag = event(.leftMouseDragged,at:targetPoint) else { return abort("eventCreationFailed") }

        defer { CGWarpMouseCursorPosition(savedCursor) }
        guard CGWarpMouseCursorPosition(anchor) == .success else { return abort("cursorWarpFailed") }
        guard !cancelled() else { return abort("cancelledAfterWarp") }
        if let reason = anchorBlock(at:anchor) { return abort(reason) }
        guard let cursor = CGEvent(source:nil)?.location,
              hypot(cursor.x-anchor.x,cursor.y-anchor.y) <= 2 else { return abort("cursorMissedAnchor") }

        let input: [CGEventType] = [.keyDown,.rightMouseDown,.otherMouseDown,.scrollWheel]
        let counts = input.map { CGEventSource.counterForEventType(.hidSystemState,eventType:$0) }
        func interrupted() -> Bool {
            cancelled() || zip(input,counts).contains {
                CGEventSource.counterForEventType(.hidSystemState,eventType:$0.0) != $0.1
            }
        }
        down.post(tap:.cgSessionEventTap)
        var pressed = true
        defer { if pressed { up.post(tap:.cgSessionEventTap) } }
        Thread.sleep(forTimeInterval:0.015)
        guard !interrupted() else { return abort("interruptedBeforeDrag") }
        guard isTargetFront() else { return abort("notFrontBeforeDrag") }
        guard let pointer = CGEvent(source:nil)?.location,
              hypot(pointer.x-anchor.x,pointer.y-anchor.y) <= 24 else { return abort("cursorDeviation") }
        drag.post(tap:.cgSessionEventTap)
        up.location = targetPoint
        Thread.sleep(forTimeInterval:0.015)
        up.post(tap:.cgSessionEventTap)
        pressed = false
        for _ in 0..<5 {
            guard !interrupted() else { return abort("interruptedAfterDrag") }
            if let actual = window.frame, axis.oriented(actual).width < axis.oriented(frame).width-2 {
                guard window.setPosition(target.origin) else { return abort("targetPositionRejected") }
                keepPlacement = true
                DiagLog.write("edgeResize done: before=\(NSStringFromRect(before)) target=\(NSStringFromRect(target)) after=\(NSStringFromRect(actual))")
                return true
            }
            Thread.sleep(forTimeInterval:0.015)
        }
        return abort("noShrinkAfterDrag")
    }
}
