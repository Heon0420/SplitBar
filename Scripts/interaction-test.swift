import AppKit
import ApplicationServices

func wait(_ seconds: Double) { Thread.sleep(forTimeInterval:seconds) }
func attribute(_ e:AXUIElement,_ name:String) -> CFTypeRef? { var v:CFTypeRef?; guard AXUIElementCopyAttributeValue(e,name as CFString,&v) == .success else { return nil }; return v }
func frame(_ e:AXUIElement) -> CGRect? {
    guard let p = attribute(e,kAXPositionAttribute), let s = attribute(e,kAXSizeAttribute) else { return nil }
    var point = CGPoint.zero,size = CGSize.zero
    guard AXValueGetValue(p as! AXValue,.cgPoint,&point),AXValueGetValue(s as! AXValue,.cgSize,&size) else { return nil }
    return CGRect(origin:point,size:size)
}
func set(_ e:AXUIElement,_ f:CGRect) { var p = f.origin,s = f.size; AXUIElementSetAttributeValue(e,kAXSizeAttribute as CFString,AXValueCreate(.cgSize,&s)!); AXUIElementSetAttributeValue(e,kAXPositionAttribute as CFString,AXValueCreate(.cgPoint,&p)!) }
func mouse(_ type:CGEventType,_ p:CGPoint) { CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:p,mouseButton:.left)?.post(tap:.cghidEventTap) }
func modifier(_ code:CGKeyCode,_ flags:CGEventFlags) {
    let e = CGEvent(keyboardEventSource:CGEventSource(stateID:.hidSystemState),virtualKey:code,keyDown:!flags.isEmpty)!
    e.type = .flagsChanged; e.flags = flags; e.post(tap:.cghidEventTap); wait(0.08)
}
func key(_ code:CGKeyCode,_ flags:CGEventFlags) {
    guard NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "dev.splitbar.practice" else { return }
    modifier(59,.maskControl); modifier(58,[.maskControl,.maskAlternate])
    if flags.contains(.maskShift) { modifier(56,flags) }
    for down in [true,false] {
        let e = CGEvent(keyboardEventSource:CGEventSource(stateID:.hidSystemState),virtualKey:code,keyDown:down)!
        e.flags = flags; e.post(tap:.cghidEventTap); wait(0.15)
    }
    if flags.contains(.maskShift) { modifier(56,[.maskControl,.maskAlternate]) }
    modifier(58,.maskControl); modifier(59,[])
}

guard CommandLine.arguments.count == 2 else {
    print("Usage: swift Scripts/interaction-test.swift <report.json>")
    exit(2)
}
var report:[String:Any] = ["trusted":AXIsProcessTrusted()]
func finish() { if let data = try? JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]) { try? data.write(to:URL(fileURLWithPath:CommandLine.arguments[1])); print(String(data:data,encoding:.utf8)!) } }
guard AXIsProcessTrusted(), let demo = NSRunningApplication.runningApplications(withBundleIdentifier:"dev.splitbar.practice").first,
      let app = (["dev.splitbar.design-preview","dev.splitbar.app"].flatMap { NSRunningApplication.runningApplications(withBundleIdentifier:$0) }).first else { report["result"] = "BLOCKED"; finish(); exit(1) }
let root = AXUIElementCreateApplication(demo.processIdentifier)
AXUIElementSetAttributeValue(root,kAXFrontmostAttribute as CFString,kCFBooleanTrue)
wait(1.5)
guard NSWorkspace.shared.frontmostApplication?.processIdentifier == demo.processIdentifier else { report["result"] = "BLOCKED: practice app is not foreground; no events sent"; finish(); exit(1) }
guard let ws = attribute(root,kAXWindowsAttribute) as? [AXUIElement],ws.count == 2 else { report["result"] = "NO DEMO WINDOWS"; finish(); exit(1) }
let windows = ws.sorted { (frame($0)?.minX ?? 0) < (frame($1)?.minX ?? 0) }
modifier(58,[]); modifier(59,[])
let originals = windows.compactMap(frame)
guard originals.count == 2 else { exit(1) }
let cg = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
let handles = cg.filter { ($0[kCGWindowOwnerPID as String] as? Int32) == app.processIdentifier }.compactMap { d -> CGRect? in
    guard let b = d[kCGWindowBounds as String] as? NSDictionary,let r = CGRect(dictionaryRepresentation:b),r.width <= 30,r.height >= 50 else { return nil }; return r
}
report["handleDetected"] = !handles.isEmpty
if let h = handles.first {
    let start = CGPoint(x:h.midX,y:h.midY)
    mouse(.mouseMoved,start); wait(0.1); mouse(.leftMouseDown,start); wait(0.15)
    for i in 1...12 { mouse(.leftMouseDragged,CGPoint(x:start.x+Double(i)*15,y:start.y)); wait(0.04) }
    mouse(.leftMouseUp,CGPoint(x:start.x+180,y:start.y)); wait(0.5)
    if let l = frame(windows[0]),let r = frame(windows[1]) {
        report["overlayMouseDrag"] = abs(l.width-originals[0].width-180) < 4 && abs(l.maxX-r.minX) < 3 && abs(r.maxX-originals[1].maxX) < 3
        report["afterDrag"] = [NSStringFromRect(l),NSStringFromRect(r)]
    }
}
// Focus the right practice window, then send the configured Left / Right global commands.
AXUIElementSetAttributeValue(windows[1],kAXMainAttribute as CFString,kCFBooleanTrue)
AXUIElementPerformAction(windows[1],kAXRaiseAction as CFString); wait(0.2)
guard NSWorkspace.shared.frontmostApplication?.processIdentifier == demo.processIdentifier else { report["result"] = "BLOCKED: foreground changed"; finish(); exit(1) }
key(123,[.maskControl,.maskAlternate]); wait(0.4)
report["globalLeftShortcut"] = abs((frame(windows[1])?.minX ?? -999)-originals[0].minX) < 3
key(124,[.maskControl,.maskAlternate]); wait(0.4)
report["globalRightShortcut"] = abs((frame(windows[1])?.minX ?? -999)-originals[1].minX) < 3
key(26,[.maskControl,.maskAlternate,.maskShift]); wait(0.5)
report["globalTopLeftShortcut"] = abs((frame(windows[1])?.height ?? 0)-originals[0].height/2) < 3
for i in 0..<2 { set(windows[i],originals[i]) }
wait(0.5)
// Real title-bar drag to the top-left edge; confirm the resulting quarter frame.
if NSWorkspace.shared.frontmostApplication?.processIdentifier == demo.processIdentifier {
    let start = CGPoint(x:originals[1].minX+200,y:originals[1].minY+14)
    let destination = CGPoint(x:originals[0].minX+1,y:1)
    mouse(.mouseMoved,start); wait(0.1); mouse(.leftMouseDown,start); wait(0.15)
    for i in 1...20 {
        let ratio = Double(i)/20
        mouse(.leftMouseDragged,CGPoint(x:start.x+(destination.x-start.x)*ratio,y:start.y+(destination.y-start.y)*ratio))
        wait(0.04)
    }
    wait(0.4); mouse(.leftMouseUp,destination); wait(0.6)
    if let result = frame(windows[1]) {
        report["dragEdgeSnap"] = abs(result.minX-originals[0].minX) < 3 && abs(result.height-originals[0].height/2) < 3 && abs(result.width-originals[0].width) < 3
        report["afterEdgeSnap"] = NSStringFromRect(result)
    }
    for i in 0..<2 { set(windows[i],originals[i]) }
    wait(0.3)
    if let value = attribute(windows[1],kAXZoomButtonAttribute), let button = frame(value as! AXUIElement) {
        mouse(.mouseMoved,CGPoint(x:button.midX,y:button.midY)); wait(1.6)
        let visible = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
        report["greenButtonMenu"] = visible.contains { item in
            guard item[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,let rect = CGRect(dictionaryRepresentation:bounds) else { return false }
            return rect.width >= 170 && rect.width <= 240 && rect.height > 100
        }
        mouse(.mouseMoved,CGPoint(x:originals[1].midX,y:originals[1].midY)); wait(0.3)
    }
}
report["result"] = ["handleDetected","overlayMouseDrag","globalLeftShortcut","globalRightShortcut","globalTopLeftShortcut","dragEdgeSnap","greenButtonMenu"].allSatisfy { report[$0] as? Bool == true } ? "PASS":"FAIL"
finish()

exit(report["result"] as? String == "PASS" ? 0 : 1)
