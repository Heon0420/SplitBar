import AppKit
import Carbon
import TwinSnapCore

final class Hotkeys {
    var refs: [EventHotKeyRef] = []
    var commands: [UInt32: String] = [:]
    var handler: EventHandlerRef?
    var perform: ((String) -> Void)?
    var cancelDivider: (() -> Bool)?
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var bindings: [String:String] = [:]
    private var consumed = Set<UInt32>()
    private var displayKeysByHotkeyID: [UInt32:UInt32] = [:]
    private var pressedDisplayKeys = Set<UInt32>()
    private var lastCommand = ""
    private var lastInvocation = 0.0
    init() {
        let specs = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32($0))
        }
        let installed = InstallEventHandler(GetEventDispatcherTarget(), { _, event, data in
            guard let event, let data else { return OSStatus(eventNotHandledErr) }
            let owner = Unmanaged<Hotkeys>.fromOpaque(data).takeUnretainedValue()
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, let command = owner.commands[id.id] else { return OSStatus(eventNotHandledErr) }
            let displayKey = owner.displayKeysByHotkeyID[id.id]
            if GetEventKind(event) == UInt32(kEventHotKeyReleased) {
                if let displayKey { owner.pressedDisplayKeys.remove(displayKey) }
                return noErr
            }
            if let displayKey, owner.consumed.contains(displayKey) || !owner.pressedDisplayKeys.insert(displayKey).inserted { return noErr }
            owner.invoke(command)
            return noErr
        }, specs.count, specs, Unmanaged.passUnretained(self).toOpaque(), &handler)
        if installed != noErr { Settings.shared.message = L10n.text("단축키 이벤트 연결 실패: {0}", String(describing:installed)) }
    }
    private static func isDisplayTransfer(_ command: String) -> Bool {
        command == Layout.nextDisplay.rawValue || command == Layout.previousDisplay.rawValue
    }
    private func invoke(_ command: String) {
        let now = ProcessInfo.processInfo.systemUptime
        // Carbon and the event tap may both report a physical key; execute it only once.
        guard command != lastCommand || now-lastInvocation > 0.08 else { return }
        lastCommand = command; lastInvocation = now; perform?(command)
    }
    private static func signature(_ key:UInt32,_ modifiers:UInt32) -> String { "\(key):\(modifiers)" }
    func clear() {
        if let tap { CGEvent.tapEnable(tap:tap,enable:false); CFMachPortInvalidate(tap) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(),source,.commonModes) }
        tap = nil; source = nil; consumed = []; bindings = [:]
        displayKeysByHotkeyID = [:]; pressedDisplayKeys = []
        refs.forEach { UnregisterEventHotKey($0) }; refs = []; commands = [:]
    }
    func reload() {
        clear()
        let s = Settings.shared
        s.shortcutConflicts = []
        guard s.values.shortcutsEnabled else { installTap(); return }
        var seen: [Shortcut] = []
        for (index, entry) in s.values.shortcuts.sorted(by: { $0.key < $1.key }).enumerated() {
            let (command, shortcut) = entry
            if seen.contains(shortcut) { s.shortcutConflicts.append(L10n.text("{0}: 중복 {1}", String(describing:command), String(describing:shortcut.label))); continue }
            seen.append(shortcut)
            var ref: EventHotKeyRef?
            let id = UInt32(index+1)
            let code = RegisterEventHotKey(shortcut.key, shortcut.modifiers, EventHotKeyID(signature: 0x5457534E, id: id), GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &ref)
            if code == noErr, let ref {
                refs.append(ref); commands[id] = command
                if Self.isDisplayTransfer(command) { displayKeysByHotkeyID[id] = shortcut.key }
                bindings[Self.signature(shortcut.key,shortcut.modifiers)] = command
            } else { s.shortcutConflicts.append(L10n.text("{0}: {1} 사용 중 ({2})", String(describing:command), String(describing:shortcut.label), String(describing:code))) }
        }
        installTap()
    }
    private func installTap() {
        guard Accessibility.trusted, !bindings.isEmpty || cancelDivider != nil else { return }
        // Normalize implicit Fn/numeric-pad flags on arrow keys before dispatch. Reserve
        // combinations through Carbon for conflict reporting, consume matching raw input
        // through a public event tap, and retain Carbon as the permission-free fallback.
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        tap = CGEvent.tapCreate(tap:.cgSessionEventTap,place:.headInsertEventTap,options:.defaultTap,
                               eventsOfInterest:mask,callback: { _,type,event,data in
            guard let data else { return Unmanaged.passUnretained(event) }
            let owner = Unmanaged<Hotkeys>.fromOpaque(data).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                owner.consumed.removeAll()
                if let tap = owner.tap { CGEvent.tapEnable(tap:tap,enable:true) }
                return Unmanaged.passUnretained(event)
            }
            let key = UInt32(event.getIntegerValueField(.keyboardEventKeycode))
            if type == .keyUp {
                // Clear a Carbon press even if its release reaches the raw input path.
                owner.pressedDisplayKeys.remove(key)
                return owner.consumed.remove(key) != nil ? nil : Unmanaged.passUnretained(event)
            }
            var modifiers:UInt32 = 0
            if event.flags.contains(.maskControl) { modifiers |= UInt32(controlKey) }
            if event.flags.contains(.maskAlternate) { modifiers |= UInt32(optionKey) }
            if event.flags.contains(.maskCommand) { modifiers |= UInt32(cmdKey) }
            if event.flags.contains(.maskShift) { modifiers |= UInt32(shiftKey) }
            if key == UInt32(kVK_Escape), modifiers == 0, owner.cancelDivider?() == true {
                owner.consumed.insert(key)
                return nil
            }
            guard let command = owner.bindings[Hotkeys.signature(key,modifiers)] else { return Unmanaged.passUnretained(event) }
            let firstDown = owner.consumed.insert(key).inserted
            if Hotkeys.isDisplayTransfer(command),
               !firstDown || owner.pressedDisplayKeys.contains(key) { return nil }
            if event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
               Hotkeys.isDisplayTransfer(command) || GroupLayout(command:command) != nil { return nil }
            // Never block the input-event callback with cross-process Accessibility calls.
            DispatchQueue.main.async { [weak owner] in owner?.invoke(command) }
            return nil
        },userInfo:Unmanaged.passUnretained(self).toOpaque())
        if let tap {
            source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault,tap,0)
            if let source { CFRunLoopAddSource(CFRunLoopGetMain(),source,.commonModes) }
            CGEvent.tapEnable(tap:tap,enable:true)
        } else { Settings.shared.message = L10n.text("키보드 입력 연결을 열지 못해 기본 단축키 방식을 사용합니다. 권한을 확인해 주세요.") }
    }
    deinit { clear(); if let handler { RemoveEventHandler(handler) } }
}
