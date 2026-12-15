import AppKit
import ApplicationServices
import TwinSnapCore

/// Only invoked after repeated, conflicting measurements in a user-requested
/// rotation. A live edge drag can have different constraints from an AX write.
struct NativeEdgeResize {
    // One input snapshot per rotation. User activity disarms both attempts.
    private let movement = CGEventSource.counterForEventType(.hidSystemState,eventType:.mouseMoved)
    private let keys = CGEventSource.counterForEventType(.hidSystemState,eventType:.keyDown)
    private let clicks = CGEventSource.counterForEventType(.hidSystemState,eventType:.leftMouseDown)
    private var inputChanged: Bool {
        CGEventSource.counterForEventType(.hidSystemState,eventType:.mouseMoved) != movement ||
        CGEventSource.counterForEventType(.hidSystemState,eventType:.keyDown) != keys ||
        CGEventSource.counterForEventType(.hidSystemState,eventType:.leftMouseDown) != clicks
    }

    private var idle: Bool {
        let flags = CGEventSource.flagsState(.combinedSessionState)
        return flags.intersection([.maskShift,.maskControl,.maskAlternate,.maskCommand]).isEmpty &&
            ![CGMouseButton.left,.right,.center].contains { CGEventSource.buttonState(.combinedSessionState,button:$0) }
    }

    private func owner(at point: CGPoint) -> CGWindowID? {
        VisibleWindow.list().first { $0.layer >= 0 && $0.layer < 20 && $0.rect.contains(point) }?.id
    }

    private func hitsWindow(_ window: ManagedWindow, at point: CGPoint) -> Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system,0.08)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system,Float(point.x),Float(point.y),&hit) == .success,
              let hit else { return false }
        let role = axValue(hit,kAXRoleAttribute) as? String
        guard let role, [kAXWindowRole,kAXGroupRole,kAXToolbarRole,kAXScrollAreaRole,
                         kAXSplitGroupRole,kAXStaticTextRole,"AXLayoutArea"].contains(role),
              let owner = role == kAXWindowRole ? hit : axElement(axValue(hit,kAXWindowAttribute)) else { return false }
        var actions: CFArray?
        guard CFEqual(owner,window.element),
              AXUIElementCopyActionNames(hit,&actions) == .success,
              let names = actions as? [String] else { return false }
        return !names.contains(kAXPressAction)
    }

    func apply(_ window: ManagedWindow, partner: ManagedWindow, target: CGRect,
                      axis: PairAxis, trailing: Bool, bounds: CGRect, cancelled: () -> Bool) -> Bool {
        guard let id = window.windowServerID, let partnerID = partner.windowServerID,
              idle, !inputChanged, !cancelled(), window.isUsable, partner.isUsable,
              let initial = window.frame,
              let plan = EdgeResizePlan(axis:axis,trailing:trailing,current:initial,target:target,bounds:bounds)
              else { return false }
        let edge = plan.edge
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier == partner.pid || front.processIdentifier == window.pid,
              CGEventSource.secondsSinceLastEventType(.hidSystemState,eventType:.mouseMoved) >= 0.06 else { return false }
        _ = window.setPosition(plan.anchor.origin)
        Thread.sleep(forTimeInterval:0.025)
        guard let frame = window.frame, Geometry.approximately(frame,plan.anchor,tolerance:0.49) else { return false }
        let covering = owner(at:edge)
        if covering == partnerID || (covering == id && hitsWindow(partner,at:edge)) {
            guard !cancelled(), !inputChanged, idle else { return false }
            guard let app = NSRunningApplication(processIdentifier:window.pid) else { return false }
            app.activate(options:[])
            _ = AXUIElementPerformAction(window.element,kAXRaiseAction as CFString)
            for _ in 0..<10 {
                Thread.sleep(forTimeInterval:0.015)
                if owner(at:edge) == id, hitsWindow(window,at:edge) { break }
            }
        }
        // Never click through a covering app, modal sheet, or moved window.
        guard owner(at:edge) == id, hitsWindow(window,at:edge), window.isUsable,
              let current = window.frame, Geometry.approximately(current,frame,tolerance:0.49),
              let cursor = CGEvent(source:nil)?.location, idle, !inputChanged, !cancelled() else { return false }
        let source = CGEventSource(stateID:.privateState)
        func event(_ type: CGEventType, _ point: CGPoint) -> CGEvent? {
            CGEvent(mouseEventSource:source,mouseType:type,mouseCursorPosition:point,mouseButton:.left)
        }
        guard let down = event(.leftMouseDown,edge), let up = event(.leftMouseUp,edge) else { return false }
        func interrupted() -> Bool {
            cancelled() || inputChanged ||
                [CGMouseButton.left,.right,.center].contains { CGEventSource.buttonState(.hidSystemState,button:$0) }
        }
        guard !interrupted(), idle, owner(at:edge) == id,
              let checked = window.frame, Geometry.approximately(checked,frame,tolerance:0.49) else { return false }
        var position = edge
        down.post(tap:.cgSessionEventTap)
        defer {
            up.location = position
            up.post(tap:.cgSessionEventTap)
            Thread.sleep(forTimeInterval:0.012)
            if !interrupted(), CGEvent(source:nil)?.location == position {
                CGWarpMouseCursorPosition(cursor)
            }
        }
        // A small first movement engages the resize handle before the main stroke.
        for point in plan.path {
            Thread.sleep(forTimeInterval:0.012)
            guard !interrupted() else { return false }
            guard let drag = event(.leftMouseDragged,point) else { return false }
            position = point
            drag.post(tap:.cgSessionEventTap)
        }
        return true
    }
}
