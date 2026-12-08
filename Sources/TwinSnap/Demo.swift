import AppKit
import TwinSnapCore

final class DemoDelegate: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.regular)
        let menu = NSMenu(); let item = NSMenuItem(); let sub = NSMenu(); sub.addItem(withTitle:L10n.text("연습 창 종료"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q"); item.submenu = sub; menu.addItem(item); NSApp.mainMenu = menu
        guard let screen = NSScreen.main else { return }
        let available = screen.visibleFrame
        for index in 0..<2 {
            let f = NSRect(x:available.minX+available.width*Double(index)/2,y:available.minY,width:available.width/2,height:available.height)
            let w = NSWindow(contentRect:f,styleMask:[.titled,.closable,.resizable,.miniaturizable],backing:.buffered,defer:false)
            w.title = index == 0 ? "SplitBar Practice · Left" : "SplitBar Practice · Right"
            w.setFrame(f,display:true); w.minSize = NSSize(width:index == 0 ? 240:420,height:240); w.isReleasedWhenClosed = false
            let view = NSView()
            view.wantsLayer = true
            view.layer?.backgroundColor = Settings.shared.color.withAlphaComponent(index == 0 ? 0.10 : 0.19).cgColor
            let label = NSTextField(wrappingLabelWithString:index == 0 ? L10n.text("두 창, 하나의 경계.\n\n가운데 파란 손잡이를\n좌우로 움직여 보세요.\n\nOption: 비율 스냅 일시 해제") : L10n.text("함께 늘어나고, 함께 줄어듭니다.\n\n이 창의 최소 너비는 420pt입니다.\n경계가 최소 크기에서 멈추는지 확인하세요.\n\n실제 작업 창에는 영향을 주지 않는 연습 공간입니다."))
            label.font = .systemFont(ofSize:22,weight:.medium); label.alignment = .center
            view.addSubview(label); label.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([label.centerXAnchor.constraint(equalTo:view.centerXAnchor),label.centerYAnchor.constraint(equalTo:view.centerYAnchor),label.widthAnchor.constraint(lessThanOrEqualTo:view.widthAnchor,constant:-48)])
            w.contentView = view; w.makeKeyAndOrderFront(nil); windows.append(w)
        }
        NSApp.activate(ignoringOtherApps:true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication) -> Bool { true }
}
extension AppDelegate {
    func runIntegration(report:URL) {
        var results: [String:Any] = ["accessibilityTrusted":Accessibility.trusted,"displays":Display.all.count,"architecture":"arm64","shortcutConflicts":Settings.shared.shortcutConflicts]
        func save() { if let data = try? JSONSerialization.data(withJSONObject:results,options:[.prettyPrinted,.sortedKeys]) { try? data.write(to:report) } }
        guard Accessibility.trusted else { results["result"] = "BLOCKED: Accessibility permission required"; save(); return }
        openDemo()
        DispatchQueue.main.asyncAfter(deadline:.now()+3) { [weak self] in
            guard let self else { return }
            let windows = self.manager.ax.visibleWindows(VisibleWindow.list())
                .filter { $0.window.bundleID == "dev.splitbar.practice" }
                .sorted { $0.frame.minX < $1.frame.minX }
                .map(\.window)
            guard windows.count == 2, let originalL = windows[0].frame, let originalR = windows[1].frame else { results["result"] = "FAIL: practice windows unavailable"; save(); return }
            let l = windows[0],r = windows[1]
            l.remember(); r.remember()
            defer { _ = l.setFrame(originalL); _ = r.setFrame(originalR); self.manager.refreshPairs() }
            let outer = originalL.union(originalR)
            let ok = PairTransaction.apply(outer:outer,divider:outer.minX+outer.width*0.6,gap:0,leftMin:160,rightMin:160,read: { $0 == 0 ? l.frame:r.frame },write: { i,f in (i == 0 ? l:r).setFrame(f) })
            results["pairResize60Percent"] = ok && Geometry.isPair(left:l.frame ?? .zero,right:r.frame ?? .zero)
            let minimum = PairTransaction.apply(outer:outer,divider:outer.maxX-50,gap:0,leftMin:160,rightMin:160,read: { $0 == 0 ? l.frame:r.frame },write: { i,f in (i == 0 ? l:r).setFrame(f) })
            results["minimumWidthReconciliation"] = minimum && (r.frame?.width ?? 0) >= 420 && Geometry.isPair(left:l.frame ?? .zero,right:r.frame ?? .zero)
            let paused = self.manager.paused; self.manager.paused = false
            defer { self.manager.paused = paused }
            self.manager.execute("left",window:l); self.manager.execute("right",window:r)
            results["leftRightLayout"] = Geometry.isPair(left:l.frame ?? .zero,right:r.frame ?? .zero)
            self.manager.execute("restore",window:l)
            results["restore"] = Geometry.approximately(l.frame ?? .zero,originalL)
            results["result"] = (results.values.compactMap { $0 as? Bool }.allSatisfy { $0 }) ? "PASS" : "FAIL"
            save()
        }
    }
}
