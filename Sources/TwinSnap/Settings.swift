import AppKit
import Carbon
import SwiftUI
import TwinSnapCore

typealias WindowLayout = TwinSnapCore.Layout

extension GroupLayout {
    var numberedCommand: String { self == .tiledThirds ? "group3T" : "group\(windowCount)" }
    init?(command: String) {
        guard let layout = Self.allCases.first(where:{ $0.numberedCommand == command }) else { return nil }
        self = layout
    }
}

struct Shortcut: Codable, Equatable {
    var key: UInt32
    var modifiers: UInt32
    static let base = UInt32(controlKey | optionKey)
    var label: String {
        var s = ""
        if modifiers & UInt32(controlKey) != 0 { s += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { s += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { s += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { s += "⌘" }
        return s + (Self.keyNames[key] ?? "Key \(key)")
    }
    static let keyNames: [UInt32: String] = [0:"A",1:"S",2:"D",3:"F",4:"H",5:"G",6:"Z",7:"X",8:"C",9:"V",11:"B",12:"Q",13:"W",14:"E",15:"R",16:"Y",17:"T",18:"1",19:"2",20:"3",21:"4",22:"6",23:"5",24:"=",25:"9",26:"7",27:"−",28:"8",29:"0",30:"]",31:"O",32:"U",33:"[",34:"I",35:"P",36:"↩",37:"L",38:"J",39:"'",40:"K",41:";",42:"\\",43:",",44:"/",45:"N",46:"M",47:".",48:"⇥",49:"Space",50:"`",51:"⌫",53:"⎋",96:"F5",97:"F6",98:"F7",99:"F3",100:"F8",101:"F9",103:"F11",109:"F10",111:"F12",118:"F4",120:"F2",122:"F1",123:"←",124:"→",125:"↓",126:"↑"]
    static var defaults: [String: Shortcut] {
        let basic: [(WindowLayout, Int)] = [
            (.left,kVK_LeftArrow), (.right,kVK_RightArrow), (.top,kVK_UpArrow), (.bottom,kVK_DownArrow),
            (.leftThird,kVK_ANSI_5), (.centerThird,kVK_ANSI_6), (.rightThird,kVK_ANSI_7),
            (.maximize,kVK_Return), (.restore,kVK_Delete)
        ]
        let shifted: [(WindowLayout, Int)] = [
            (.topLeft,kVK_ANSI_7), (.topRight,kVK_ANSI_9), (.bottomLeft,kVK_ANSI_1), (.bottomRight,kVK_ANSI_3),
            (.leftTwoThirds,kVK_ANSI_4), (.centerTwoThirds,kVK_ANSI_5), (.rightTwoThirds,kVK_ANSI_6)
        ]
        var values = Dictionary(uniqueKeysWithValues: basic.map { ($0.0.rawValue, Shortcut(key:UInt32($0.1),modifiers:base)) })
        for (layout,key) in shifted {
            values[layout.rawValue] = Shortcut(key:UInt32(key),modifiers:base | UInt32(shiftKey))
        }
        values[WindowLayout.nextDisplay.rawValue] = Shortcut(key: 124, modifiers: base | UInt32(cmdKey))
        values[WindowLayout.previousDisplay.rawValue] = Shortcut(key: 123, modifiers: base | UInt32(cmdKey))
        for (layout, key) in zip([GroupLayout.equalHalves,.equalThirds], [kVK_ANSI_2, kVK_ANSI_3]) {
            values[layout.numberedCommand] = Shortcut(key: UInt32(key), modifiers: base)
        }
        values[GroupLayout.tiledThirds.numberedCommand] = Shortcut(key:UInt32(kVK_ANSI_C),modifiers:base)
        return values
    }
    var isReservedForUndo: Bool {
        key == UInt32(kVK_ANSI_Z) && (modifiers == UInt32(cmdKey) || modifiers == UInt32(cmdKey | shiftKey))
    }
    static func from(_ event: NSEvent) -> Shortcut {
        var m: UInt32 = 0
        if event.modifierFlags.contains(.control) { m |= UInt32(controlKey) }
        if event.modifierFlags.contains(.option) { m |= UInt32(optionKey) }
        if event.modifierFlags.contains(.command) { m |= UInt32(cmdKey) }
        if event.modifierFlags.contains(.shift) { m |= UInt32(shiftKey) }
        return Shortcut(key: UInt32(event.keyCode), modifiers: m)
    }
}
struct CustomLayout: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var name = L10n.text("나만의 배치")
    var x = 10.0
    var y = 10.0
    var width = 80.0
    var height = 80.0
    var unit: CGRect { CGRect(x: x/100, y: y/100, width: width/100, height: height/100) }
    var isValid: Bool { [x,y,width,height].allSatisfy(\.isFinite) && x >= 0 && y >= 0 && width >= 1 && height >= 1 && x+width <= 100 && y+height <= 100 }
}
enum Accent: String, CaseIterable {
    case blue, mint, orange, purple, red, pink, yellow, green, teal, cyan, indigo, brown, coral, lime, navy
    case black, graphite, slate, sand, lavender, rose, amber, forest

    var title: String {
        switch self {
        case .blue: return L10n.text("파랑")
        case .mint: return L10n.text("민트")
        case .orange: return L10n.text("주황")
        case .purple: return L10n.text("보라")
        case .red: return L10n.text("빨강")
        case .pink: return L10n.text("분홍")
        case .yellow: return L10n.text("노랑")
        case .green: return L10n.text("초록")
        case .teal: return L10n.text("청록")
        case .cyan: return L10n.text("하늘색")
        case .indigo: return L10n.text("인디고")
        case .brown: return L10n.text("갈색")
        case .coral: return L10n.text("코랄")
        case .lime: return L10n.text("라임")
        case .navy: return L10n.text("네이비")
        case .black: return L10n.text("블랙")
        case .graphite: return L10n.text("그래파이트")
        case .slate: return L10n.text("슬레이트")
        case .sand: return L10n.text("샌드")
        case .lavender: return L10n.text("라벤더")
        case .rose: return L10n.text("로즈")
        case .amber: return L10n.text("앰버")
        case .forest: return L10n.text("포레스트")
        }
    }

    var color: NSColor {
        switch self {
        case .blue: return .systemBlue
        case .mint: return .systemMint
        case .orange: return .systemOrange
        case .purple: return .systemPurple
        case .red: return .systemRed
        case .pink: return .systemPink
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .teal: return .systemTeal
        case .cyan: return .systemCyan
        case .indigo: return .systemIndigo
        case .brown: return .systemBrown
        case .coral: return NSColor(srgbRed:0.91,green:0.34,blue:0.32,alpha:1)
        case .lime: return NSColor(srgbRed:0.48,green:0.70,blue:0.12,alpha:1)
        case .navy: return NSColor(srgbRed:0.23,green:0.37,blue:0.62,alpha:1)
        case .black: return NSColor(srgbRed:0,green:0,blue:0,alpha:1)
        case .graphite: return NSColor(srgbRed:0.3,green:0.32,blue:0.36,alpha:1)
        case .slate: return NSColor(srgbRed:0.35,green:0.49,blue:0.6,alpha:1)
        case .sand: return NSColor(srgbRed:0.72,green:0.58,blue:0.39,alpha:1)
        case .lavender: return NSColor(srgbRed:0.64,green:0.53,blue:0.83,alpha:1)
        case .rose: return NSColor(srgbRed:0.73,green:0.26,blue:0.43,alpha:1)
        case .amber: return NSColor(srgbRed:0.92,green:0.58,blue:0.12,alpha:1)
        case .forest: return NSColor(srgbRed:0.16,green:0.45,blue:0.35,alpha:1)
        }
    }
}

struct MotionPreferences: Codable, Equatable {
    var enabled = true
    var swapDuration = 0.24
    var shortcutDuration = 0.26

    var isEnabled: Bool { enabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    mutating func sanitize() {
        let defaults = MotionPreferences()
        swapDuration = swapDuration.isFinite ? min(max(swapDuration,0.16),0.60) : defaults.swapDuration
        shortcutDuration = shortcutDuration.isFinite ? min(max(shortcutDuration,0.16),0.60) : defaults.shortcutDuration
    }
}

enum GroupConstraintPolicy: String, Codable, CaseIterable {
    case fitMinimum, reduceCount, keepOriginal

    var title: String {
        switch self {
        case .fitMinimum: return L10n.text("최소 크기에 맞춰 배치")
        case .reduceCount: return L10n.text("맞지 않는 창을 제외하고 다시 배치")
        case .keepOriginal: return L10n.text("기존 배치 유지")
        }
    }
}

enum DarkAppearanceAccent: String, Codable, CaseIterable {
    case keepSelected, black

    var title: String {
        L10n.text(self == .black ? "블랙으로 전환" : "선택한 색상 유지")
    }
}

struct Preferences: Codable, Equatable {
    // Optional storage allows settings from earlier versions to keep decoding.
    var darkAppearanceAccent: DarkAppearanceAccent?

    var selectedAccent: Accent { Accent(rawValue:accent) ?? .blue }
    func effectiveAccent(isDark: Bool) -> Accent {
        isDark && darkAppearanceAccent == .black ? .black : selectedAccent
    }
    var accentColor: NSColor {
        effectiveAccent(isDark:NSApp?.effectiveAppearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua).color
    }
    var accentForeground: NSColor {
        guard let rgb = accentColor.usingColorSpace(.sRGB) else { return .white }
        func linear(_ channel: CGFloat) -> CGFloat {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055,2.4)
        }
        let luminance = 0.2126 * linear(rgb.redComponent) + 0.7152 * linear(rgb.greenComponent) + 0.0722 * linear(rgb.blueComponent)
        return luminance > 0.179 ? .black : .white
    }
    private var languageChoice: AppLanguage?
    var appLanguage: AppLanguage {
        get { languageChoice ?? .system }
        set { languageChoice = newValue }
    }
    var snapping = true
    var shortcutsEnabled = true
    var linkedResize = true
    var greenButton = true
    var restoreOnDrag = true
    private var ratioVisible: Bool?
    private var linkedGroups: Bool?
    private var showJunction: Bool?
    private var undoLimit: Int?
    var splitRatioVisible: Bool {
        get { ratioVisible ?? true }
        set { ratioVisible = newValue }
    }
    var multiWindowResize: Bool {
        get { linkedGroups ?? true }
        set { linkedGroups = newValue }
    }
    var junctionVisible: Bool {
        get { showJunction ?? true }
        set { showJunction = newValue }
    }
    var undoHistoryLimit: Int {
        get { min(max(undoLimit ?? 10,1),50) }
        set { undoLimit = newValue }
    }
    var showMenuIcon = true
    var portraitThirds = true
    var gap: Double { 2 }
    var margin: Double { 0 }
    var edgeThreshold = 14.0
    var snapDelay = 0.18
    var handleWidth = 12.0
    var handleHeight = 60.0
    var previewOpacity = 0.30
    var accent = "blue"
    private var preserveEdge: Bool?
    private var dragPreviewOnly: Bool?
    private var hideHandles: Bool?
    private var hiddenHandleApps: [String]?
    var smartSplit: Bool {
        get { preserveEdge ?? true }
        set { preserveEdge = newValue }
    }
    var dividerDragPreview: Bool {
        get { dragPreviewOnly ?? true }
        set { dragPreviewOnly = newValue }
    }
    var autoHideAll: Bool {
        get { hideHandles ?? false }
        set { hideHandles = newValue }
    }
    var autoHideApps: [String] {
        get { hiddenHandleApps ?? [] }
        set { hiddenHandleApps = newValue }
    }
    var ignoredApps: [String] = []
    var shortcuts = Shortcut.defaults
    var customLayouts: [CustomLayout] = []
    var disabledZones: [String] = []
    var zoneCommands: [String: String] = [:]
    var greenCommands: [String] = ["left","right","topLeft","topRight","bottomLeft","bottomRight","maximize","center","restore"]
    // Optional storage keeps settings saved by older builds decodable.
    var motionOverrides: MotionPreferences?
    private var groupAutoApply: Bool?
    private var groupAutoFallback: Bool?
    private var groupConstraintChoice: GroupConstraintPolicy?
    private var numberedGroupShortcutsMigrated: Bool?
    private var centerDefaultRemoved: Bool?
    private var tGroupShortcutMigrated: Bool?
    var groupAutoApplyEnabled: Bool {
        get { groupAutoApply ?? true }
        set { groupAutoApply = newValue }
    }
    var groupConstraintPolicy: GroupConstraintPolicy {
        get { groupConstraintChoice ?? (groupAutoFallback == false ? .keepOriginal : .fitMinimum) }
        set { groupConstraintChoice = newValue }
    }
    var motion: MotionPreferences { motionOverrides ?? MotionPreferences() }
    mutating func resetAppearance() {
        let defaults = Preferences()
        handleWidth = defaults.handleWidth
        handleHeight = defaults.handleHeight
        previewOpacity = defaults.previewOpacity
        accent = defaults.accent
        darkAppearanceAccent = defaults.darkAppearanceAccent
    }

    mutating func sanitize() {
        func bounded(_ n: Double, _ low: Double, _ high: Double, _ fallback: Double) -> Double { n.isFinite ? min(max(n, low), high) : fallback }
        let defaults = Preferences()
        shortcuts.removeValue(forKey:"group4")
        shortcuts.removeValue(forKey:"equalQuadrants")
        let retired = Set((1...6).map { "sixth\($0)" })
        shortcuts = shortcuts.filter { !retired.contains($0.key) }
        zoneCommands = zoneCommands.filter { $0.value != "group4" && !retired.contains($0.value) }
        greenCommands.removeAll { retired.contains($0) }
        for layout in GroupLayout.allCases { shortcuts.removeValue(forKey:layout.rawValue) }
        if numberedGroupShortcutsMigrated != true {
            for layout in GroupLayout.allCases {
                let id = layout.numberedCommand
                if let shortcut = defaults.shortcuts[id], shortcuts[id] == nil, !shortcuts.values.contains(shortcut) {
                    shortcuts[id] = shortcut
                }
            }
            numberedGroupShortcutsMigrated = true
        }
        if tGroupShortcutMigrated != true {
            let id = GroupLayout.tiledThirds.numberedCommand
            if let shortcut = defaults.shortcuts[id], shortcuts[id] == nil, !shortcuts.values.contains(shortcut) {
                shortcuts[id] = shortcut
            }
            tGroupShortcutMigrated = true
        }
        if centerDefaultRemoved != true {
            let center = WindowLayout.center.rawValue
            if shortcuts[center] == Shortcut(key:UInt32(kVK_Space),modifiers:Shortcut.base) {
                shortcuts.removeValue(forKey:center)
            }
            centerDefaultRemoved = true
        }
        edgeThreshold = bounded(edgeThreshold,4,40,14); snapDelay = bounded(snapDelay,0,1,0.18)
        handleWidth = bounded(handleWidth,8,30,defaults.handleWidth); handleHeight = bounded(handleHeight,50,240,defaults.handleHeight)
        previewOpacity = bounded(previewOpacity,0.05,0.6,defaults.previewOpacity)
        if shortcuts[WindowManager.undoCommand]?.isReservedForUndo == true {
            shortcuts.removeValue(forKey:WindowManager.undoCommand)
        }
        motionOverrides?.sanitize()
        customLayouts = customLayouts.filter(\.isValid)
        var ids = Set<String>(); customLayouts = customLayouts.filter { ids.insert($0.id).inserted }
    }
}
final class Settings: ObservableObject {
    static let shared = Settings()
    @Published var values: Preferences {
        didSet { L10n.language = values.appLanguage }
    }
    @Published var message = ""
    @Published var magnetRunning = false
    @Published var shortcutConflicts: [String] = []
    var onChange: (() -> Void)?
    let file: URL
    var syncFolder: URL? { UserDefaults.standard.url(forKey: "syncFolder") }
    private var lastSync = Date.distantPast
    private var syncTimer: Timer?
    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = appSupport.appendingPathComponent(AppBuild.isDesignPreview ? "SplitBar Design Preview" : "SplitBar")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("settings.json")
        let legacy = appSupport.appendingPathComponent(AppBuild.isDesignPreview ? "SplitBar/settings.json" : "TwinSnap/settings.json")
        let source = FileManager.default.fileExists(atPath:file.path) ? file : legacy
        values = (try? JSONDecoder().decode(Preferences.self, from: Data(contentsOf:source))) ?? Preferences()
        values.sanitize()
        L10n.language = values.appLanguage
        if source == legacy, let data = try? JSONEncoder().encode(values) { try? data.write(to:file,options:.atomic) }
        syncTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.pullSync() }
    }
    func save() {
        values.sanitize()
        do {
            let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try e.encode(values)
            try data.write(to: file, options: .atomic)
            if let folder = syncFolder {
                let target = folder.appendingPathComponent("SplitBar-settings.json")
                try data.write(to: target, options: .atomic)
                lastSync = modification(target)
            }
            onChange?()
        } catch { message = L10n.text("설정 저장 실패: {0}", String(describing:error.localizedDescription)) }
    }
    func modification(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
    func pullSync() {
        guard let folder = syncFolder else { return }
        let url = folder.appendingPathComponent("SplitBar-settings.json")
        let date = modification(url)
        guard date > lastSync else { return }
        do {
            var updated = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: url)); updated.sanitize()
            values = updated; lastSync = date
            try JSONEncoder().encode(updated).write(to: file, options: .atomic)
            onChange?()
        } catch { message = L10n.text("동기화 파일을 읽을 수 없습니다: {0}", String(describing:error.localizedDescription)) }
    }
    func chooseSyncFolder() {
        let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.message = L10n.text("iCloud Drive 안에 SplitBar 폴더를 선택하면 macOS가 설정 파일을 동기화합니다. 기존 파일이 있으면 불러옵니다.")
        guard p.runModal() == .OK, let url = p.url else { return }
        UserDefaults.standard.set(url, forKey: "syncFolder"); lastSync = .distantPast
        if FileManager.default.fileExists(atPath: url.appendingPathComponent("SplitBar-settings.json").path) { pullSync() } else { save() }
        objectWillChange.send()
    }
    var color: NSColor { values.accentColor }
}
