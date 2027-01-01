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
func set(_ e:AXUIElement,_ f:CGRect) { var p = f.origin,s = f.size; AXUIElementSetAttributeValue(e,kAXPositionAttribute as CFString,AXValueCreate(.cgPoint,&p)!); AXUIElementSetAttributeValue(e,kAXSizeAttribute as CFString,AXValueCreate(.cgSize,&s)!); AXUIElementSetAttributeValue(e,kAXPositionAttribute as CFString,AXValueCreate(.cgPoint,&p)!) }
func mouse(_ type:CGEventType,_ p:CGPoint) { CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:p,mouseButton:.left)?.post(tap:.cghidEventTap) }
func modifier(_ code:CGKeyCode,_ flags:CGEventFlags) {
    let e = CGEvent(keyboardEventSource:CGEventSource(stateID:.hidSystemState),virtualKey:code,keyDown:!flags.isEmpty)!
    e.type = .flagsChanged; e.flags = flags; e.post(tap:.cghidEventTap); wait(0.08)
}
guard CommandLine.arguments.count == 2 else {
    print("Usage: swift Scripts/edge-case-test.swift <report.json>")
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
let initialFrames = windows.compactMap(frame)
guard initialFrames.count == 2 else { exit(1) }
// Give the practice pair its own vertical extent. After one closes, a real
// full-height background window must not become a legitimate new partner.
let expectedFrames = initialFrames.map { $0.insetBy(dx: 0, dy: 77) }
for (window, rect) in zip(windows, expectedFrames) { set(window,rect) }
wait(0.9)
let originals = windows.compactMap(frame)
guard originals == expectedFrames else {
    report["result"] = "BLOCKED: could not isolate the practice windows"
    finish(); exit(1)
}

func handle() -> CGRect? {
    guard let left = frame(windows[0]) else { return nil }
    let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] ?? []
    return list.compactMap { item -> CGRect? in
        guard item[kCGWindowOwnerPID as String] as? Int32 == app.processIdentifier,
              let bounds = item[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation:bounds), rect.width <= 30,
              rect.height >= 50, abs(rect.midX-left.maxX) < 48 else { return nil }
        return rect
    }.first
}
func practiceIsFrontmost() -> Bool {
    NSWorkspace.shared.frontmostApplication?.processIdentifier == demo.processIdentifier
}
func frames() -> [CGRect] { windows.compactMap(frame) }
func reset() { for (window, rect) in zip(windows, originals) { set(window, rect) }; wait(0.85) }
func closeEnough(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a-b) <= 2 }
func paired(_ rects: [CGRect]) -> Bool {
    rects.count == 2 && closeEnough(rects[0].maxX,rects[1].minX) &&
        closeEnough(rects[0].minX,originals[0].minX) && closeEnough(rects[1].maxX,originals[1].maxX)
}
func drag(to x: CGFloat, offset: CGFloat = 0, option: Bool = false) -> Bool {
    let deadline = Date().addingTimeInterval(2)
    while practiceIsFrontmost(), handle() == nil, Date() < deadline { wait(0.1) }
    guard practiceIsFrontmost(), let h = handle() else { print("Drag blocked:",practiceIsFrontmost(),handle() as Any); return false }
    let start = CGPoint(x:h.midX+offset,y:h.midY)
    let flags: CGEventFlags = option ? .maskAlternate : []
    if option { modifier(58, flags) }
    defer { if option { modifier(58,[]) } }
    func post(_ type: CGEventType, _ x: CGFloat) {
        let event = CGEvent(mouseEventSource:nil,mouseType:type,mouseCursorPosition:CGPoint(x:x,y:start.y),mouseButton:.left)
        event?.flags = flags
        event?.post(tap:.cghidEventTap)
    }
    post(.mouseMoved,start.x); wait(0.08)
    post(.leftMouseDown,start.x); wait(0.09)
    for step in 1...12 {
        if !practiceIsFrontmost() { post(.leftMouseUp,start.x); return false }
        post(.leftMouseDragged,start.x+(x-start.x)*CGFloat(step)/12); wait(0.036)
    }
    post(.leftMouseUp,x); wait(0.33)
    return true
}
let leftEdge = originals[0].minX, rightEdge = originals[1].maxX
let midpoint = originals[0].maxX
if practiceIsFrontmost(), let h = handle() {
    let point = CGPoint(x:h.midX+4,y:h.midY)
    mouse(.mouseMoved,point); wait(0.08)
    mouse(.leftMouseDown,point); wait(0.12); mouse(.leftMouseUp,point); wait(0.35)
    report["offsetClickKeepsFrames"] = frames() == originals
} else { report["offsetClickKeepsFrames"] = false }
reset()
let offsetDrag = drag(to:midpoint+104,offset:4,option:true)
let offsetFrames = frames()
print("Offset drag:",midpoint+100,offsetFrames)
report["offsetDragMovesByPointerDelta"] = offsetDrag && paired(offsetFrames) && closeEnough(offsetFrames[0].maxX,midpoint+100)
reset()
var roundTrips = true
for target in [midpoint+180, midpoint-190, midpoint+65, midpoint-50, midpoint] {
    let didDrag = drag(to:target,option:true)
    let observed = frames()
    print("Round trip:",target,observed)
    roundTrips = roundTrips && didDrag && paired(observed) && closeEnough(observed[0].maxX,target)
}
report["fiveConsecutiveDrags"] = roundTrips
reset()
let reachedRightLimit = drag(to:rightEdge-70)
let rightLimit = frames()
report["rightWindowMinimum420"] = reachedRightLimit && paired(rightLimit) && closeEnough(rightLimit[1].width,420)
let reachedLeftLimit = drag(to:leftEdge+65)
let leftLimit = frames()
print("Limits:",reachedRightLimit,rightLimit,reachedLeftLimit,leftLimit)
report["leftWindowMinimum240"] = reachedLeftLimit && paired(leftLimit) && closeEnough(leftLimit[0].width,240)
reset()
let contentWidth = originals[0].width + originals[1].width
let snapWidth = contentWidth * (2.0/3.0)
let nearSnap = leftEdge + snapWidth + 4
let normalDrag = drag(to:nearSnap)
let normalFrames = frames()
let ordinarySnaps = normalDrag && paired(normalFrames) && abs(normalFrames[0].width-snapWidth) <= 1.5
reset()
let optionDrag = drag(to:nearSnap,option:true)
let optionFrames = frames()
report["optionDisablesRatioSnap"] = ordinarySnaps && optionDrag && paired(optionFrames) &&
    abs(optionFrames[0].width-(snapWidth+4)) <= 1.5 &&
    abs(optionFrames[0].width-normalFrames[0].width) >= 2.5
print("Snap evidence:",snapWidth,normalFrames,optionFrames)
reset()
var right = originals[1]
right.origin.x -= 90
set(windows[1],right); wait(0.95)
report["overlappingWindowsHideHandle"] = handle() == nil
reset()
report["handleReturnsWhenAligned"] = handle() != nil
if practiceIsFrontmost(), let h = handle(),
   let button = attribute(windows[1],kAXCloseButtonAttribute), CFGetTypeID(button) == AXUIElementGetTypeID() {
    let point = CGPoint(x:h.midX,y:h.midY)
    mouse(.mouseMoved,point); wait(0.08)
    mouse(.leftMouseDown,point); wait(0.14)
    mouse(.leftMouseDragged,CGPoint(x:point.x+75,y:point.y))
    let dragDeadline = Date().addingTimeInterval(0.8)
    while frame(windows[0]).map({ closeEnough($0.maxX,midpoint) }) == true, Date() < dragDeadline { wait(0.04) }
    report["pairWasResizedBeforeClose"] = frame(windows[0]).map { $0.maxX > midpoint+20 } == true
    let closed = AXUIElementPerformAction(button as! AXUIElement,kAXPressAction as CFString) == .success
    mouse(.leftMouseUp,CGPoint(x:point.x+75,y:point.y))
    let timeout = Date().addingTimeInterval(3)
    while handle() != nil && Date() < timeout { wait(0.1) }
    let remaining = attribute(root,kAXWindowsAttribute) as? [AXUIElement]
    if !closed || remaining?.count != 1 || handle() != nil {
        print("Close evidence:",closed,remaining?.count as Any,handle() as Any)
    }
    report["closeDuringDragClearsHandle"] = closed && remaining?.count == 1 && handle() == nil
    report["closeDuringDragRestoresSurvivor"] = closed && frame(windows[0]) == originals[0]
} else { report["closeDuringDragClearsHandle"] = false }
let checks = report.filter { $0.key != "trusted" }
report["result"] = checks.values.allSatisfy { $0 as? Bool == true } ? "PASS" : "FAIL"
finish()
exit(report["result"] as? String == "PASS" ? 0 : 1)
