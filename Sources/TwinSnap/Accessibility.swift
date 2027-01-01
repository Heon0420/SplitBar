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
    var values: CFArray?
    let names = [kAXPositionAttribute,kAXSizeAttribute] as CFArray
    if AXUIElementCopyMultipleAttributeValues(element,names,[],&values) == .success,
       let pair = values as? [AnyObject], pair.count == 2,
       CFGetTypeID(pair[0]) == AXValueGetTypeID(), CFGetTypeID(pair[1]) == AXValueGetTypeID() {
        var position = CGPoint.zero, size = CGSize.zero
        if AXValueGetValue(pair[0] as! AXValue,.cgPoint,&position),
           AXValueGetValue(pair[1] as! AXValue,.cgSize,&size) { return CGRect(origin:position,size:size) }
    }
    guard let position = axPoint(element), let size = axSize(element) else { return nil }
    return CGRect(origin:position,size:size)
}
func axSettable(_ element: AXUIElement, _ name: String) -> Bool {
    var flag = DarwinBoolean(false)
    return AXUIElementIsAttributeSettable(element, name as CFString, &flag) == .success && flag.boolValue
}

/// Keep overlapping operations in one app from re-enabling AppKit's AX frame
/// animations while another resize is still in progress.
final class AXGeometrySession {
    private struct Entry {
        let root: AXUIElement
        var users: Int
        let enhanced: Bool
    }
    // Keep the registry bounded. Different apps normally use different locks,
    // and requests to the same app always serialize.
    private final class RegistryShard {
        let lock = NSLock()
        var entries: [pid_t:Entry] = [:]
    }

    private static let shards = (0..<32).map { _ in RegistryShard() }
    private static func shard(for pid: pid_t) -> RegistryShard {
        shards[Int(UInt32(bitPattern:pid)) % shards.count]
    }

    private let closeLock = NSLock()
    private var pids: [pid_t]

    init(pids: [pid_t]) {
        let targets = Array(Set(pids)).sorted()
        self.pids = targets
        Self.forEachApp(targets) { pid in
            let shard = Self.shard(for:pid)
            shard.lock.lock()
            defer { shard.lock.unlock() }
            if var entry = shard.entries[pid] {
                entry.users += 1
                shard.entries[pid] = entry
                return
            }
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root,0.12)
            let enhanced = (axValue(root,"AXEnhancedUserInterface") as? Bool) == true
            if enhanced {
                // Safari can apply this write while returning notImplemented.
                _ = AXUIElementSetAttributeValue(root,"AXEnhancedUserInterface" as CFString,kCFBooleanFalse)
            }
            shard.entries[pid] = Entry(root:root,users:1,enhanced:enhanced)
        }
    }

    func close() {
        closeLock.lock()
        let targets = pids
        pids.removeAll()
        closeLock.unlock()
        Self.forEachApp(targets) { pid in
            let shard = Self.shard(for:pid)
            shard.lock.lock()
            defer { shard.lock.unlock() }
            guard var entry = shard.entries[pid] else { return }
            entry.users -= 1
            if entry.users == 0 {
                if entry.enhanced {
                    _ = AXUIElementSetAttributeValue(entry.root,"AXEnhancedUserInterface" as CFString,kCFBooleanTrue)
                }
                shard.entries.removeValue(forKey:pid)
            } else {
                shard.entries[pid] = entry
            }
        }
    }

    private static func forEachApp(_ targets: [pid_t], operation: (pid_t) -> Void) {
        if targets.count == 1 { operation(targets[0]) }
        else if !targets.isEmpty {
            DispatchQueue.concurrentPerform(iterations:targets.count) { operation(targets[$0]) }
        }
    }

    deinit { close() }
}

final class ManagedWindow: Identifiable {
    let id = UUID()
    let element: AXUIElement
    let pid: pid_t
    let bundleID: String
    var originalFrame: CGRect?
    var lastSnappedFrame: CGRect?
    var observedMinimum = CGSize.zero
    var windowServerID: CGWindowID?

    var appName: String { NSRunningApplication(processIdentifier:pid)?.localizedName ?? bundleID }

    func mergeMinimum(_ measured: CGSize) {
        observedMinimum = CGSize(width:max(observedMinimum.width,measured.width),
                                 height:max(observedMinimum.height,measured.height))
    }

    func knownMinimum(at frame: CGRect) -> CGSize {
        // An external resize below an observed limit invalidates that measurement.
        let width = frame.width + 1 >= observedMinimum.width ? observedMinimum.width : 0
        let height = frame.height + 1 >= observedMinimum.height ? observedMinimum.height : 0
        return CGSize(width:width,height:height)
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
            // Some apps expose their main window as a non-modal dialog.
            guard subrole == kAXDialogSubrole,
                  (axValue(element, kAXModalAttribute) as? Bool) != true,
                  axElement(axValue(element, kAXMinimizeButtonAttribute)) != nil else { return false }
        }
        return axSettable(element, kAXPositionAttribute) && axSettable(element, kAXSizeAttribute)
    }
    @discardableResult func setPosition(_ position: CGPoint) -> Bool {
        let session = AXGeometrySession(pids:[pid])
        defer { session.close() }
        return writePositionInSession(position)
    }
    @discardableResult func writePositionInSession(_ position: CGPoint) -> Bool {
        var position = position
        guard let value = AXValueCreate(.cgPoint, &position) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value) == .success
    }
    @discardableResult func setSize(_ size: CGSize) -> Bool {
        let session = AXGeometrySession(pids:[pid])
        defer { session.close() }
        return writeSizeInSession(size)
    }
    @discardableResult func writeSizeInSession(_ size: CGSize) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        let result = AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
        if result == .success { return true }
        // Some apps apply the size despite reporting AXAttributeUnsupported. Verify it directly.
        guard result == .attributeUnsupported,
              let actual = axSize(element) else { return false }
        return abs(actual.width - size.width) <= 1 && abs(actual.height - size.height) <= 1
    }
    @discardableResult func setFrame(_ target: CGRect) -> Bool {
        let session = AXGeometrySession(pids:[pid])
        defer { session.close() }
        guard target.width.isFinite, target.height.isFinite, target.minX.isFinite, target.minY.isFinite,
              target.width > 0, target.height > 0 else { return false }
        // Moving before and after sizing handles apps that clamp to their current display.
        let movedBeforeResize = writePositionInSession(target.origin)
        let resized = writeSizeInSession(target.size)
        let movedAfterResize = writePositionInSession(target.origin)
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

    func resetSizeConstraints() {
        for window in registry {
            window.observedMinimum = .zero
        }
    }

    static var trusted: Bool { AXIsProcessTrusted() }
    static func request() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }
    static var permissionPaneName: String {
        if #available(macOS 27.3, *) { return L10n.text("시스템 및 앱 보호 기능 오버라이드") }
        if #available(macOS 27, *) { return L10n.text("기기 제어 및 데이터 접근") }
        return L10n.text("손쉬운 사용")
    }

    static var currentAppName: String {
        Bundle.main.object(forInfoDictionaryKey:"CFBundleDisplayName") as? String ?? "SplitBar"
    }

    static var permissionInstructions: String {
        L10n.text("시스템 설정 → 개인정보 보호 및 보안 → {0}에서 SplitBar를 선택하세요.",permissionPaneName)
    }

    static func openSettings() {
        let workspace = NSWorkspace.shared
        let appControlAnchor = "com.apple.preference.security?Privacy_Accessibility"
        let accessibilityAnchor = "com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
        // On macOS 27 the legacy app-control anchor follows the permission used
        // by window managers. Earlier versions expose the Accessibility pane.
        let destinations = if #available(macOS 27, *) {
            [appControlAnchor,"com.apple.settings.PrivacySecurity.extension?Privacy"]
        } else {
            [accessibilityAnchor,appControlAnchor]
        }
        for anchor in destinations {
            if let url = URL(string:"x-apple.systempreferences:" + anchor), workspace.open(url) { return }
        }

        // Opening System Settings itself still lets users navigate manually if
        // the deep link is unavailable.
        if let settingsApp = workspace.urlForApplication(withBundleIdentifier:"com.apple.systempreferences") {
            _ = workspace.open(settingsApp)
        } else {
            request()
        }
        Settings.shared.message = permissionInstructions
    }

    func wrap(_ element: AXUIElement, recheck: Bool = false) -> ManagedWindow? {
        var pid: pid_t = 0; AXUIElementGetPid(element, &pid)
        guard pid != getpid(), let app = NSRunningApplication(processIdentifier: pid),
              let bundle = app.bundleIdentifier, !Settings.shared.values.ignoredApps.contains(bundle) else { return nil }
        if let existing = registry.first(where: { $0.pid == pid && CFEqual($0.element, element) }) {
            return !recheck || existing.isUsable ? existing : nil
        }
        let w = ManagedWindow(element, pid: pid, bundleID: bundle)
        guard w.isUsable else { return nil }
        registry.append(w)
        return w
    }
    func focused() -> ManagedWindow? {
        guard Self.trusted, let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.12)
        if let focused = axElement(axValue(root,kAXFocusedWindowAttribute)) { return wrap(focused) }
        if let main = axElement(axValue(root,kAXMainWindowAttribute)) { return wrap(main) }
        let visible = VisibleWindow.list().filter { $0.pid == app.processIdentifier }
        return visibleWindows(visible,forPlacement:true).first?.window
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
            let root = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(root, forPlacement ? 0.25 : 0.12)
            var windows = axValue(root,kAXWindowsAttribute) as? [AXUIElement] ?? []
            if windows.isEmpty || (forPlacement && windows.count < visible.count) {
                for attribute in [kAXMainWindowAttribute,kAXFocusedWindowAttribute] {
                    if let window = axElement(axValue(root,attribute)),
                       !windows.contains(where:{ CFEqual($0,window) }) { windows.append(window) }
                }
            }
            // During a Safari transition AXWindows can briefly omit a window that
            // WindowServer still shows. Only reuse an element previously matched to this ID.
            if windows.count < visible.count {
                let visibleIDs = Set(visible.map(\.id))
                for known in registry where known.pid == pid {
                    if let id = known.windowServerID, visibleIDs.contains(id),
                       !windows.contains(where: { CFEqual($0,known.element) }) { windows.append(known.element) }
                }
            }
            var unmatched = visible
            for element in windows {
                guard let w = wrap(element,recheck:true), let frame = w.frame else { continue }
                checkedFrames.insert(w.id)
                let match = unmatched.firstIndex { $0.id == w.windowServerID }
                    ?? unmatched.firstIndex { Geometry.approximately($0.rect,frame,tolerance:5) }
                guard let match else { continue }
                let onscreen = unmatched.remove(at:match)
                w.windowServerID = onscreen.id
                result.append((w,frame))
            }
        }
        // Bound retained restore history; AX equality, not window titles, identifies windows.
        registry.removeAll {
            NSRunningApplication(processIdentifier: $0.pid)?.isTerminated != false ||
                (windowsByPID[$0.pid] != nil && !checkedFrames.contains($0.id) && $0.frame == nil)
        }
        return result
    }
}

func removeLegacyMinimumSizeCaches() {
    for version in 1...4 {
        UserDefaults.standard.removeObject(forKey:"SplitBar.MinimumSizeCache.v\(version)")
    }
}

enum DiagLog {
    private static let queue = DispatchQueue(label:"dev.splitbar.diagnostics",qos:.utility)
    private static let timestamp = ISO8601DateFormatter()
    private static let maximumBytes = 512 * 1024

    static func write(_ message: String) {
        let date = Date()
        queue.async {
            let files = FileManager.default
            guard let caches = files.urls(for:.cachesDirectory,in:.userDomainMask).first else { return }
            let directory = caches.appendingPathComponent("SplitBar",isDirectory:true)
            let url = directory.appendingPathComponent("diag.log")
            let data = Data("\(timestamp.string(from:date)) SplitBar \(message)\n".utf8)
            do {
                try files.createDirectory(at:directory,withIntermediateDirectories:true)
                if let size = try? url.resourceValues(forKeys:[.fileSizeKey]).fileSize,
                   size + data.count <= maximumBytes {
                    let file = try FileHandle(forWritingTo:url)
                    defer { try? file.close() }
                    _ = try file.seekToEnd()
                    try file.write(contentsOf:data)
                } else {
                    try data.write(to:url,options:.atomic)
                }
            } catch {
                NSLog("SplitBar could not write diagnostic log: %@",String(describing:error))
            }
        }
    }
}
