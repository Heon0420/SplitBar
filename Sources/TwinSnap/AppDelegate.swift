import AppKit
import SwiftUI
import Sparkle
import TwinSnapCore

final class SplitBarSettingsWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command,.option,.control,.shift])
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "w" || (event.keyCode == 13 && event.charactersIgnoringModifiers?.first?.isASCII == false) {
            performClose(nil)
            return true
        }
        if modifiers == .command, event.charactersIgnoringModifiers?.lowercased() == "m" ||
            (event.keyCode == 46 && event.charactersIgnoringModifiers?.first?.isASCII == false) {
            performMiniaturize(nil)
            return true
        }
        return super.performKeyEquivalent(with:event)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate, NSWindowDelegate {
    private let updates = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    let manager = WindowManager()
    lazy var hotkeys = Hotkeys()
    var statusItem: NSStatusItem?
    private var palette: NSPopover?
    private var paletteClickMonitors: [Any] = []
    private var menuLanguage: AppLanguage?
    private var shortcutsActive = false
    var settingsWindow: NSWindow?
    private var tutorialWindow: NSWindow?
    private var aboutWindow: NSWindow?
    private var installerCleanup: InstallerCleanup?
    private static let tutorialConfirmed = "didConfirmTutorial"
    var lastExternalApp: NSRunningApplication?
    var trustedBefore = Accessibility.trusted
    var userPaused = false
    var recordingShortcut = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.applicationIconImage = SplitBarBrand.icon
        _ = Settings.shared
        if !AppBuild.isDesignPreview && !CommandLine.arguments.contains("--ui-smoke-test") && !CommandLine.arguments.contains("--integration-test") {
            updates.startUpdater()
        }
        setupApplicationMenu()
        hotkeys.cancelDivider = { [weak self] in self?.manager.cancelActiveDivider() ?? false }
        hotkeys.perform = { [weak self] in self?.manager.execute($0,animate:true) }
        manager.status = {
            Settings.shared.message = $0
            if CommandLine.arguments.contains("--integration-test") { print("ACTION:", $0); fflush(stdout) }
        }
        Settings.shared.onChange = { [weak self] in self?.reload() }
        manager.start(); checkMagnet(); reload()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier != getpid() { self?.lastExternalApp = app }
            // Keep registered shortcuts available across ordinary app switches.
            guard let self else { return }
            if self.shouldEnableShortcuts != self.shortcutsActive { self.refreshHotkeys() }
        }
        lastExternalApp = NSWorkspace.shared.frontmostApplication
        installerCleanup = InstallerCleanup()
        if !AppBuild.isDesignPreview { installerCleanup?.start() }
        if AppBuild.isDesignPreview { showSettings() }
        else if !UserDefaults.standard.bool(forKey:Self.tutorialConfirmed),
           !CommandLine.arguments.contains("--integration-test"), !CommandLine.arguments.contains("--ui-smoke-test") {
            help()
        } else if !UserDefaults.standard.bool(forKey:"welcomed") || !Accessibility.trusted {
            showSettings(); UserDefaults.standard.set(true,forKey:"welcomed")
        }
        Timer.scheduledTimer(withTimeInterval:1,repeats:true) { [weak self] _ in
            guard let self else { return }
            self.checkMagnet()
            if CommandLine.arguments.contains("--integration-test") {
                print("STATUS", "trusted=",Accessibility.trusted,"paused=",self.manager.paused,"pairs=",self.manager.pairs.count,"hotkeys=",self.hotkeys.refs.count,"front=",NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "none")
                fflush(stdout)
            }
            let trusted = Accessibility.trusted
            if trusted != self.trustedBefore {
                self.trustedBefore = trusted
                self.reload()
                Settings.shared.message = trusted ? L10n.text("권한이 허용되었습니다. 창을 선택해 배치해 보세요.") : L10n.text("손쉬운 사용 권한이 해제되었습니다.")
            }
        }
        if let index = CommandLine.arguments.firstIndex(of:"--ui-smoke-test"), CommandLine.arguments.count > index+1 {
            let path = CommandLine.arguments[index+1]
            showSettings()
            DispatchQueue.main.asyncAfter(deadline:.now()+2) { [weak self] in self?.captureSettings(at:URL(fileURLWithPath:path),tab:0) }
        }
        if let index = CommandLine.arguments.firstIndex(of:"--integration-test"), CommandLine.arguments.count > index+1 {
            let path = CommandLine.arguments[index+1]
            DispatchQueue.main.asyncAfter(deadline:.now()+2) { [weak self] in self?.runIntegration(report:URL(fileURLWithPath:path)) }
        }
    }
    func setupApplicationMenu() {
        menuLanguage = L10n.language
        let menu = NSMenu(); let app = NSMenuItem(); let submenu = NSMenu()
        let settings = NSMenuItem(title:L10n.text("SplitBar 설정…"),action:#selector(showSettings),keyEquivalent:","); settings.target = self
        submenu.addItem(settings)
        submenu.addItem(withTitle:L10n.text("창 닫기"),action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        submenu.addItem(.separator())
        submenu.addItem(withTitle:L10n.text("SplitBar 종료"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        app.submenu = submenu; menu.addItem(app)
        let edit = NSMenuItem(); let edits = NSMenu(title:L10n.text("편집"))
        edits.addItem(withTitle:L10n.text("잘라내기"),action:#selector(NSText.cut(_:)),keyEquivalent:"x")
        edits.addItem(withTitle:L10n.text("복사"),action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        edits.addItem(withTitle:L10n.text("붙여넣기"),action:#selector(NSText.paste(_:)),keyEquivalent:"v")
        edits.addItem(withTitle:L10n.text("모두 선택"),action:#selector(NSText.selectAll(_:)),keyEquivalent:"a")
        edit.submenu = edits; menu.addItem(edit)
        let windowItem = NSMenuItem()
        let windows = NSMenu(title:L10n.text("윈도우"))
        windows.addItem(withTitle:L10n.text("최소화"),action:#selector(NSWindow.performMiniaturize(_:)),keyEquivalent:"m")
        windowItem.submenu = windows
        menu.addItem(windowItem)
        NSApp.windowsMenu = windows
        NSApp.mainMenu = menu
    }
    func checkMagnet() {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier:"com.crowdcafe.windowmagnet").isEmpty
        if running != Settings.shared.magnetRunning {
            Settings.shared.magnetRunning = running
            manager.paused = userPaused || running
            manager.cancelDrag(); manager.green.hide(); reload()
        }
    }
    private var shouldEnableShortcuts: Bool {
        let bundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        return Accessibility.trusted && !manager.paused && !recordingShortcut && !Settings.shared.values.ignoredApps.contains(bundle)
    }
    private func refreshHotkeys() {
        shortcutsActive = shouldEnableShortcuts
        if shortcutsActive { hotkeys.reload() } else { hotkeys.clear() }
    }
    func reload() {
        manager.trimUndoHistory()
        if menuLanguage != L10n.language {
            setupApplicationMenu()
            if !AppBuild.isDesignPreview { settingsWindow?.title = L10n.text("SplitBar 설정") }
            closePalette()
            manager.stopOperations()
        }
        refreshHotkeys()
        if Settings.shared.values.showMenuIcon {
            if statusItem == nil {
                let item = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
                item.button?.image = SplitBarBrand.menuBarIcon
                item.button?.target = self
                item.button?.action = #selector(togglePalette)
                statusItem = item
            }
            statusItem?.button?.setAccessibilityLabel(L10n.text("SplitBar 배치 팔레트"))
        } else if let item = statusItem {
            closePalette()
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
        manager.refreshPairs()
    }
    @objc func togglePalette() {
        if palette != nil { closePalette(); return }
        guard let button = statusItem?.button else { return }
        let front = NSWorkspace.shared.frontmostApplication
        let app = front?.processIdentifier == getpid() ? lastExternalApp : front
        let id = app?.bundleIdentifier
        let window = manager.activeWindow
        let preferences = Settings.shared.values
        let popover = NSPopover()
        let preview = LayoutPalette(preferences:preferences,trusted:Accessibility.trusted,paused:manager.paused,
                                    appName:app?.localizedName,
                                    appIgnored:id.map { preferences.ignoredApps.contains($0) } ?? false,
                                    canUndo:manager.canUndo,canExpand:manager.hasExpansion == false && manager.expansionAction(for:window) != nil,
                                    canRestoreExpansion:manager.hasExpansion,
                                    canCheckUpdates:!AppBuild.isDesignPreview && updates.updater.canCheckForUpdates,
                                    resize:{ [weak popover] in
            DispatchQueue.main.async { [weak popover] in
                guard let popover, let view = popover.contentViewController?.view else { return }
                view.layoutSubtreeIfNeeded()
                popover.contentSize = view.fittingSize
            }
        }) { [weak self] action in
            guard let self else { return }
            self.closePalette()
            self.performPaletteAction(action,window:window,applicationID:id)
        }
        popover.behavior = .transient
        popover.animates = preferences.motion.isEnabled
        popover.delegate = self
        let controller = NSHostingController(rootView:preview)
        controller.view.layoutSubtreeIfNeeded()
        popover.contentViewController = controller
        popover.contentSize = controller.view.fittingSize
        palette = popover
        popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
        monitorPaletteClicks(popover,button:button)
    }
    private func monitorPaletteClicks(_ popover: NSPopover, button: NSStatusBarButton) {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown,.rightMouseDown,.otherMouseDown]
        if let monitor = NSEvent.addLocalMonitorForEvents(matching:clicks,handler:{ [weak self, weak popover, weak button] event in
            guard let self, let popover, self.palette === popover else { return event }
            if let contentWindow = popover.contentViewController?.view.window, event.window === contentWindow {
                return event
            }
            if let button, let statusWindow = button.window, event.window === statusWindow,
               button.bounds.contains(button.convert(event.locationInWindow,from:nil)) {
                return event
            }
            self.closePalette()
            return event
        }) { paletteClickMonitors.append(monitor) }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching:clicks,handler:{ [weak self, weak popover] _ in
            guard let self, let popover, self.palette === popover else { return }
            self.closePalette()
        }) { paletteClickMonitors.append(monitor) }
    }
    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === palette else { return }
        palette = nil
        stopMonitoringPaletteClicks()
    }
    private func closePalette() {
        let previous = palette
        palette = nil
        stopMonitoringPaletteClicks()
        previous?.close()
    }
    private func stopMonitoringPaletteClicks() {
        for monitor in paletteClickMonitors { NSEvent.removeMonitor(monitor) }
        paletteClickMonitors.removeAll()
    }
    private func performPaletteAction(_ action: LayoutPalette.Action, window: ManagedWindow?, applicationID: String?) {
        switch action {
        case .layout(let id): manager.execute(id,window:window,animate:true)
        case .permission: permission()
        case .settings: showSettings()
        case .ignore:
            if let applicationID { toggleIgnored(applicationID) }
        case .linked: toggleLinked()
        case .pause: togglePause()
        case .practice: openDemo()
        case .help: help()
        case .about: about()
        case .updates: updates.checkForUpdates(nil)
        case .undo: manager.execute(WindowManager.undoCommand)
        case .expand: manager.expansionAction(for:window)?()
        case .restoreExpansion: manager.restoreExpansion()
        case .hideMenuIcon:
            Settings.shared.values.showMenuIcon = false
            Settings.shared.save()
        case .quit: quit()
        }
    }
    @objc func permission() { Accessibility.openSettings() }
    @objc func toggleLinked() { Settings.shared.values.linkedResize.toggle(); Settings.shared.save() }
    @objc func togglePause() { userPaused.toggle(); manager.paused = userPaused || Settings.shared.magnetRunning; manager.cancelDrag(); manager.green.hide(); reload() }
    private func toggleIgnored(_ id: String) {
        if Settings.shared.values.ignoredApps.contains(id) { Settings.shared.values.ignoredApps.removeAll { $0 == id } }
        else { Settings.shared.values.ignoredApps.append(id) }
        Settings.shared.save()
    }
    @objc func showSettings() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        if settingsWindow == nil {
            let window = SplitBarSettingsWindow(contentRect:NSRect(x:0,y:0,width:790,height:690),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
            window.title = AppBuild.isDesignPreview ? "SplitBar · " + L10n.text("디자인 미리보기") : L10n.text("SplitBar 설정"); window.contentMinSize = NSSize(width:750,height:540)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.contentView = SettingsHostingView(rootView:SettingsView(updater:updates, recorderState: { [weak self] active in self?.recordingShortcut = active; self?.reload() },demo: { [weak self] in self?.openDemo() }))
            window.delegate = self
            window.center(); settingsWindow = window
        }
        if settingsWindow?.isMiniaturized == true { settingsWindow?.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps:true); settingsWindow?.makeKeyAndOrderFront(nil)
    }
    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        let appWindows = [settingsWindow,tutorialWindow,aboutWindow].compactMap { $0 }
        guard appWindows.contains(where:{ $0 === window }) else { return }
        if window === tutorialWindow { tutorialWindow = nil }
        if window === aboutWindow { aboutWindow = nil }
        if !appWindows.contains(where:{ $0 !== window && $0.isVisible }) {
            NSApp.setActivationPolicy(.accessory)
        }
    }
    @objc func openDemo() {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/SplitBarDemo.app")
        guard FileManager.default.fileExists(atPath:url.path) else { Settings.shared.message = L10n.text("앱 번들의 연습 도구를 찾을 수 없습니다."); return }
        let config = NSWorkspace.OpenConfiguration(); config.arguments = ["--demo"]
        NSWorkspace.shared.openApplication(at:url,configuration:config) { _,error in if let error { DispatchQueue.main.async { Settings.shared.message = error.localizedDescription } } }
    }
    @objc func help() {
        if tutorialWindow == nil {
            let content = NSHostingView(rootView:TutorialView(openPermissions:{ [weak self] in
                self?.permission()
            },confirm:{ [weak self] in
                UserDefaults.standard.set(true,forKey:Self.tutorialConfirmed)
                UserDefaults.standard.set(true,forKey:"welcomed")
                self?.tutorialWindow?.close()
            }))
            let window = NSWindow(contentRect:CGRect(origin:.zero,size:content.fittingSize),
                                  styleMask:[.titled,.closable],backing:.buffered,defer:false)
            window.title = "SplitBar"
            window.isReleasedWhenClosed = false
            window.contentView = content
            window.delegate = self
            window.center()
            tutorialWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps:true)
        tutorialWindow?.makeKeyAndOrderFront(nil)
    }
    @objc func about() {
        if aboutWindow == nil {
            let content = NSHostingView(rootView:AboutView())
            let window = NSWindow(contentRect:CGRect(origin:.zero,size:content.fittingSize),
                                  styleMask:[.titled,.closable],backing:.buffered,defer:false)
            window.title = L10n.text("SplitBar 정보")
            window.isReleasedWhenClosed = false
            window.contentView = content
            window.delegate = self
            window.center()
            aboutWindow = window
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps:true)
        aboutWindow?.makeKeyAndOrderFront(nil)
    }
    @objc func quit() { NSApp.terminate(nil) }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        if let tutorialWindow { tutorialWindow.makeKeyAndOrderFront(nil) }
        else { showSettings() }
        return true
    }
    func applicationWillTerminate(_ notification:Notification) {
        closePalette()
        hotkeys.clear()
        manager.stopOperations()
    }
}

extension AppDelegate {
    func captureSettings(at folder:URL,tab:Int) {
        try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        guard tab < SettingsView.tabs.count else {
            let report:[String:Any] = ["result":"PASS: all settings tabs rendered","accessibilityTrusted":Accessibility.trusted,"displays":Display.all.count,"shortcutConflicts":Settings.shared.shortcutConflicts]
            if let data = try? JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]) { try? data.write(to:folder.appendingPathComponent("smoke-report.json")) }
            NSApp.terminate(nil); return
        }
        NotificationCenter.default.post(name:Notification.Name("SplitBarPreviewTab"),object:tab)
        DispatchQueue.main.asyncAfter(deadline:.now()+0.8) { [weak self] in
            guard let self, let view = self.settingsWindow?.contentView,
                  let image = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return }
            view.cacheDisplay(in:view.bounds,to:image)
            if let data = image.representation(using:.png,properties:[:]) { try? data.write(to:folder.appendingPathComponent("settings-\(tab).png")) }
            self.captureSettings(at:folder,tab:tab+1)
        }
    }
}
