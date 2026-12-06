import AppKit
import ApplicationServices
import TwinSnapCore

func axValue(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
    return value
}
func axElement(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
}
func axPoint(_ element: AXUIElement) -> CGPoint? {
    guard let value = axValue(element, kAXPositionAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var p = CGPoint.zero
    return AXValueGetValue(value as! AXValue, .cgPoint, &p) ? p : nil
}
func axSize(_ element: AXUIElement) -> CGSize? {
    guard let value = axValue(element, kAXSizeAttribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    var s = CGSize.zero
    return AXValueGetValue(value as! AXValue, .cgSize, &s) ? s : nil
}
func axFrame(_ element: AXUIElement) -> CGRect? {
    guard let p = axPoint(element), let s = axSize(element) else { return nil }
    return CGRect(origin: p, size: s)
}
func axSettable(_ element: AXUIElement, _ name: String) -> Bool {
    var flag = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(element, name as CFString, &flag) == .success && flag.boolValue
}

final class ManagedWindow: Identifiable {
    let id = UUID()
    let element: AXUIElement
    let pid: pid_t
    let bundleID: String
    var originalFrame: CGRect?
    var lastSnappedFrame: CGRect?
    var observedMinimum = CGSize.zero

    var appName: String { NSRunningApplication(processIdentifier:pid)?.localizedName ?? bundleID }

    func knownMinimum(at frame: CGRect) -> CGSize {
        // An external resize below an observed limit invalidates that measurement.
        CGSize(width: frame.width + 1 >= observedMinimum.width ? observedMinimum.width : 0,
               height: frame.height + 1 >= observedMinimum.height ? observedMinimum.height : 0)
    }
    init(_ element: AXUIElement, pid: pid_t, bundleID: String) {
        self.element = element; self.pid = pid; self.bundleID = bundleID
        AXUIElementSetMessagingTimeout(element, 0.12)
    }
    var frame: CGRect? { axFrame(element) }
    var isFullScreen: Bool { (axValue(element,"AXFullScreen") as? Bool) == true }
    var isUsable: Bool {
        guard NSRunningApplication(processIdentifier: pid)?.isTerminated == false,
              (axValue(element, kAXMinimizedAttribute) as? Bool) != true,
              !isFullScreen else { return false }
        let subrole = axValue(element, kAXSubroleAttribute) as? String
        if subrole != kAXStandardWindowSubrole {
            // Safari web apps can expose their primary, resizable window as AXDialog.
            guard subrole == kAXDialogSubrole, bundleID.hasPrefix("com.apple.Safari.WebApp."),
                  (axValue(element, kAXModalAttribute) as? Bool) != true,
                  axElement(axValue(element, kAXMinimizeButtonAttribute)) != nil else { return false }
        }
        return axSettable(element, kAXPositionAttribute) && axSettable(element, kAXSizeAttribute)
    }
    @discardableResult func setPosition(_ position: CGPoint) -> Bool {
        var position = position
        guard let value = AXValueCreate(.cgPoint, &position) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
    }
    @discardableResult func setSize(_ size: CGSize) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        let result = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
        if result == .success { return true }
        // Native Gemini reports AXAttributeUnsupported after applying the requested width.
        guard result == .attributeUnsupported, bundleID == "com.google.GeminiMacOS",
              let actual = axSize(element) else { return false }
        return abs(actual.width - size.width) <= 1
    }
    @discardableResult func setFrame(_ target: CGRect) -> Bool {
        guard target.width.isFinite, target.height.isFinite, target.minX.isFinite, target.minY.isFinite,
              target.width > 0, target.height > 0 else { return false }
        // Moving before and after sizing handles apps that clamp to their current display.
        let movedBeforeResize = setPosition(target.origin)
        let resized = setSize(target.size)
        let movedAfterResize = setPosition(target.origin)
        return (movedBeforeResize || movedAfterResize) && resized
    }
    func minimize() -> Bool {
        let result = AXUIElementSetAttributeValue(element,kAXMinimizedAttribute as CFString,kCFBooleanTrue)
        if result == .success || (axValue(element,kAXMinimizedAttribute) as? Bool) == true { return true }
        guard let button = axElement(axValue(element,kAXMinimizeButtonAttribute)) else { return false }
        return AXUIElementPerformAction(button,kAXPressAction as CFString) == .success
    }
    func remember() { if originalFrame == nil { originalFrame = frame } }
}
struct Display {
    let id: CGDirectDisplayID
    let frame: CGRect
    let visible: CGRect
    let name: String
    static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
    static var all: [Display] {
        let height = primaryHeight
        return NSScreen.screens.map {
            Display(id: ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0,
                    frame: Geometry.flip($0.frame, primaryHeight: height),
                    visible: Geometry.flip($0.visibleFrame, primaryHeight: height), name: $0.localizedName)
        }
    }
    static func containing(_ rect: CGRect) -> Display? {
        containing(rect, in: all)
    }
    static func containing(_ rect: CGRect, in displays: [Display]) -> Display? {
        displays.max { a,b in
            let x = a.frame.intersection(rect), y = b.frame.intersection(rect)
            return (x.isNull ? 0 : x.width*x.height) < (y.isNull ? 0 : y.width*y.height)
        }
    }
    static var mouse: CGPoint { let p = NSEvent.mouseLocation; return CGPoint(x: p.x, y: primaryHeight-p.y) }
}
struct VisibleWindow: Equatable {
    let id: CGWindowID
    let pid: pid_t
    let rect: CGRect
    let layer: Int
    static func list() -> [VisibleWindow] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        return list.compactMap { d in
            guard let p = d[kCGWindowOwnerPID as String] as? Int32,
                  let id = d[kCGWindowNumber as String] as? UInt32,
                  let bounds = d[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bounds),
                  (d[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { return nil }
            return VisibleWindow(id: id, pid: p, rect: r, layer: d[kCGWindowLayer as String] as? Int ?? 0)
        }
    }
}
final class Accessibility {
    private var registry: [ManagedWindow] = []
    static var trusted: Bool { AXIsProcessTrusted() }
    static func request() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
    func wrap(_ element: AXUIElement) -> ManagedWindow? {
        var pid: pid_t = 0; AXUIElementGetPid(element, &pid)
        guard pid != getpid(), let app = NSRunningApplication(processIdentifier: pid),
              let bundle = app.bundleIdentifier, !Settings.shared.values.ignoredApps.contains(bundle) else { return nil }
        if let existing = registry.first(where: { $0.pid == pid && CFEqual($0.element, element) }) { return existing }
        let w = ManagedWindow(element, pid: pid, bundleID: bundle)
        guard w.isUsable else { return nil }
        registry.append(w)
        return w
    }
    func focused() -> ManagedWindow? {
        guard Self.trusted, let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.12)
        guard let element = axElement(axValue(root, kAXFocusedWindowAttribute)) else { return nil }
        return wrap(element)
    }
    func at(_ point: CGPoint) -> (ManagedWindow, AXUIElement)? {
        guard Self.trusted else { return nil }
        let system = AXUIElementCreateSystemWide(); AXUIElementSetMessagingTimeout(system, 0.12)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let hit else { return nil }
        let role = axValue(hit, kAXRoleAttribute) as? String
        let window = role == kAXWindowRole ? hit : axElement(axValue(hit, kAXWindowAttribute))
        guard let window, let managed = wrap(window) else { return nil }
        return (managed, hit)
    }
    func visibleWindows(_ cg: [VisibleWindow], forPlacement: Bool = false) -> [(window: ManagedWindow, frame: CGRect)] {
        guard Self.trusted else { return [] }
        let windowsByPID = Dictionary(grouping: cg.filter { $0.layer == 0 && $0.pid != getpid() }, by: \.pid)
        var result: [(window: ManagedWindow, frame: CGRect)] = []
        var checkedFrames = Set<UUID>()
        for (pid, visible) in windowsByPID {
            guard let app = NSRunningApplication(processIdentifier: pid), !app.isHidden,
                  !Settings.shared.values.ignoredApps.contains(app.bundleIdentifier ?? "") else { continue }
            let webApp = app.bundleIdentifier?.hasPrefix("com.apple.Safari.WebApp.") == true
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, forPlacement && webApp ? 0.25 : 0.08)
            var windows = axValue(root,kAXWindowsAttribute) as? [AXUIElement] ?? []
            if webApp, forPlacement || windows.isEmpty {
                for attribute in [kAXMainWindowAttribute,kAXFocusedWindowAttribute] {
                    if let window = axElement(axValue(root,attribute)),
                       !windows.contains(where:{ CFEqual($0,window) }) { windows.append(window) }
                }
            }
            for element in windows {
                guard let w = wrap(element), w.isUsable, let frame = w.frame else { continue }
                checkedFrames.insert(w.id)
                guard visible.contains(where: { Geometry.approximately($0.rect, frame, tolerance: 5) }) else { continue }
                result.append((w, frame))
            }
        }
        // Bound retained restore history; AX equality, not window titles, identifies windows.
        registry.removeAll {
            NSRunningApplication(processIdentifier: $0.pid)?.isTerminated != false ||
                (!checkedFrames.contains($0.id) && $0.frame == nil)
        }
        return result
    }
}
