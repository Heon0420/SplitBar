import AppKit
import ApplicationServices
import TwinSnapCore

/// Only invoked after repeated, conflicting measurements in a user-requested
/// layout. A live edge drag can have different constraints from an AX write.
final class NativeEdgeResize {
    enum Failure { case input, edge, unsettled }
    private(set) var failure: Failure?
    private var movement: UInt32?
    private let rightClicks = CGEventSource.counterForEventType(.hidSystemState,eventType:.rightMouseDown)
    private let keys = CGEventSource.counterForEventType(.hidSystemState,eventType:.keyDown)
    private let clicks = CGEventSource.counterForEventType(.hidSystemState,eventType:.leftMouseDown)
    private var inputChanged: Bool {
        (movement.map { CGEventSource.counterForEventType(.hidSystemState,eventType:.mouseMoved) != $0 } ?? false) ||
        CGEventSource.counterForEventType(.hidSystemState,eventType:.rightMouseDown) != rightClicks ||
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
        guard failure != .input else { return false }
        failure = .edge
        defer { if inputChanged || !idle { failure = .input } }
        guard let id = window.windowServerID, let partnerID = partner.windowServerID,
              idle, !inputChanged, !cancelled(), window.isUsable, partner.isUsable,
              let initial = window.frame,
              let plan = EdgeResizePlan(axis:axis,trailing:trailing,current:initial,target:target,bounds:bounds)
              else { return false }
        func pairIsFront() -> Bool {
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return false }
            return pid == partner.pid || pid == window.pid
        }
        guard pairIsFront() else { return false }
        _ = window.setPosition(plan.anchor.origin)
        let candidates = [CGFloat(0.65),0.35,0.5,0.75,0.25].compactMap {
            EdgeResizePlan(axis:axis,trailing:trailing,current:initial,target:target,
                           bounds:bounds,crossFraction:$0)
        }
        var selected: EdgeResizePlan?
        var raised = false
        let frame = plan.anchor
        for _ in 0..<12 {
            Thread.sleep(forTimeInterval:0.015)
            guard !cancelled(), idle, !inputChanged, pairIsFront() else { return false }
            guard let current = window.frame, Geometry.approximately(current,frame,tolerance:0.49) else { continue }
            let visible = VisibleWindow.list().filter { $0.layer >= 0 && $0.layer < 20 }
            var coveredByPartner = false
            for candidate in candidates {
                let point = candidate.edge
                let covering = visible.first { $0.rect.contains(point) }?.id
                if covering == id && hitsWindow(window,at:point) {
                    selected = candidate
                    break
                }
                if covering == partnerID || (covering == id && hitsWindow(partner,at:point)) {
                    coveredByPartner = true
                }
            }
            if selected != nil { break }
            if coveredByPartner && !raised {
                guard !cancelled(), !inputChanged, idle, pairIsFront(),
                      let app = NSRunningApplication(processIdentifier:window.pid) else { return false }
                raised = true
                app.activate(options:[])
                _ = AXUIElementPerformAction(window.element,kAXRaiseAction as CFString)
            }
        }
        guard let selected, pairIsFront() else { return false }
        let edge = selected.edge
        // Resolve and raise the window before sampling pointer motion. A mouse
        // move during preparation must not cancel an as-yet unstarted drag.
        // Clicks, keys and any movement after arming still veto both attempts.
        if movement == nil {
            let deadline = ProcessInfo.processInfo.systemUptime + 0.55
            while ProcessInfo.processInfo.systemUptime < deadline {
                guard !cancelled(), idle, !inputChanged, pairIsFront() else { return false }
                let count = CGEventSource.counterForEventType(.hidSystemState,eventType:.mouseMoved)
                if CGEventSource.secondsSinceLastEventType(.hidSystemState,eventType:.mouseMoved) >= 0.12 {
                    guard owner(at:edge) == id, hitsWindow(window,at:edge), window.isUsable, partner.isUsable,
                          let current = window.frame, Geometry.approximately(current,frame,tolerance:0.49)
                          else { return false }
                    if CGEventSource.counterForEventType(.hidSystemState,eventType:.mouseMoved) == count {
                        movement = count
                        break
                    }
                }
                Thread.sleep(forTimeInterval:0.01)
            }
        }
        guard movement != nil else { failure = .input; return false }
        guard let cursor = CGEvent(source:nil)?.location, idle, !inputChanged, !cancelled() else { return false }
        let source = CGEventSource(stateID:.privateState)
        func event(_ type: CGEventType, _ point: CGPoint) -> CGEvent? {
            CGEvent(mouseEventSource:source,mouseType:type,mouseCursorPosition:point,mouseButton:.left)
        }
        guard let down = event(.leftMouseDown,edge), let up = event(.leftMouseUp,edge) else { return false }
        func interrupted() -> Bool {
            cancelled() || inputChanged ||
                [CGMouseButton.left,.right,.center].contains { CGEventSource.buttonState(.hidSystemState,button:$0) }
        }
        guard !interrupted(), idle, owner(at:edge) == id, hitsWindow(window,at:edge),
              window.isUsable, partner.isUsable,
              let checked = window.frame, Geometry.approximately(checked,frame,tolerance:0.49) else { return false }
        var position = edge
        guard !interrupted(), idle, pairIsFront() else { return false }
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
        for point in selected.path {
            Thread.sleep(forTimeInterval:0.012)
            guard !interrupted() else { return false }
            guard let drag = event(.leftMouseDragged,point) else { return false }
            position = point
            drag.post(tap:.cgSessionEventTap)
        }
        if axis == .stacked { window.edgeOnlyFloor.height = initial.height }
        else { window.edgeOnlyFloor.width = initial.width }
        failure = .unsettled
        return true
    }
}
