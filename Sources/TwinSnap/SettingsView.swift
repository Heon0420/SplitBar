import AppKit
import Carbon
import SwiftUI
import Sparkle
import ServiceManagement
import TwinSnapCore

// Explicit wrapper alias avoids the newer SDK State macro and supports the CLT-only toolchain.
typealias ViewState<Value> = SwiftUI.State<Value>

struct SettingsView: View {
    static let tabs = ["일반","단축키","드래그 / 초록 버튼","사용자 배치","무시할 앱","애니메이션","동기화 / 정보"]
    @ObservedObject var settings = Settings.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var tab = 0
    @ViewState private var showingAccents = false
    @ViewState private var recording: String?
    @ViewState private var customEditor: CustomLayout?
    @ViewState private var trusted = Accessibility.trusted
    @ViewState private var loginEnabled = SMAppService.mainApp.status == .enabled
    @ViewState private var autoChecks = false
    @ViewState private var canCheck = false
    let updater: SPUStandardUpdaterController
    let recorderState: (Bool) -> Void
    let demo: () -> Void
    func b<T>(_ key: WritableKeyPath<Preferences,T>) -> Binding<T> {
        Binding(get: { settings.values[keyPath:key] },set: { settings.values[keyPath:key] = $0 })
    }
    private func motionBinding<T>(_ key: WritableKeyPath<MotionPreferences,T>) -> Binding<T> {
        Binding(get: { settings.values.motion[keyPath:key] },set: { value in
            var motion = settings.values.motion
            motion[keyPath:key] = value
            settings.values.motionOverrides = motion
        })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(nsImage:SplitBarBrand.inAppIcon(accent:settings.color))
                    .resizable().scaledToFit().frame(width:54,height:54).accessibilityHidden(true)
                VStack(alignment: .leading,spacing: 4) {
                    Text("SplitBar").font(.largeTitle.bold())
                    Text(L10n.text("두 창의 경계를, 하나의 손잡이로.")).foregroundStyle(.secondary)
                }
                Spacer()
                Button { updater.checkForUpdates(nil) } label: {
                    Image(systemName:"arrow.triangle.2.circlepath")
                }
                .help(L10n.text("지금 업데이트 확인…"))
                .accessibilityLabel(L10n.text("지금 업데이트 확인…"))
                .disabled(!canCheck)
                Label(trusted ? L10n.text("권한 허용됨") : L10n.text("권한 필요"),systemImage: trusted ? "checkmark.shield.fill" : "lock.shield")
                    .foregroundStyle(trusted ? .green : .orange)
                if !trusted { Button(L10n.text("권한 설정")) { Accessibility.request() } }
            }
            if !trusted {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L10n.text("손쉬운 사용 권한을 켜야 두 창 사이에 손잡이가 나타납니다."))
                        .font(.callout.weight(.semibold))
                    Text(L10n.text("시스템 설정의 손쉬운 사용 목록에서 SplitBar을 켜세요. 목록에 없거나 이미 켜져 있는데 아래 기능이 작동하지 않으면 현재 앱을 목록에 다시 추가하세요."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(L10n.text("Finder에서 현재 앱 보기")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                    .help(L10n.text("Finder에서 선택된 SplitBar 앱을 손쉬운 사용 목록으로 드래그하세요."))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.orange.opacity(0.12))
                .cornerRadius(8)
            }
            if settings.magnetRunning {
                HStack {
                    Label(L10n.text("Magnet이 실행 중입니다. 충돌을 막기 위해 SplitBar을 일시 정지했습니다."),systemImage:"pause.circle.fill").font(.callout)
                    Spacer()
                    Button(L10n.text("Magnet 종료 후 시작")) {
                        NSRunningApplication.runningApplications(withBundleIdentifier:"com.crowdcafe.windowmagnet").forEach { _ = $0.terminate() }
                    }
                }.padding(10).background(Color.orange.opacity(0.12)).cornerRadius(8)
            }
            HStack(spacing: 4) {
                ForEach(Array(Self.tabs.enumerated()),id: \.offset) { index,titleKey in
                    let title = L10n.text(titleKey)
                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration:0.16)) { tab = index }
                    } label: {
                        Text(title).font(.system(size:12,weight:.medium))
                            .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
                            .padding(.horizontal,4)
                            .frame(maxWidth:.infinity).frame(height:40)
                            .foregroundStyle(tab == index ? Color(nsColor:settings.values.accentForeground) : Color.primary)
                            .background(RoundedRectangle(cornerRadius:7).fill(tab == index ? Color(nsColor:settings.color) : Color(nsColor:.controlBackgroundColor)))
                    }.buttonStyle(.plain).help(title).accessibilityLabel(title).accessibilityAddTraits(tab == index ? .isSelected : [])
                }
            }
            Group {
                switch tab {
                case 0: general
                case 1: shortcuts
                case 2: triggers
                case 3: custom
                case 4: ignored
                case 5: animations
                default: sync
                }
            }
            .id(tab)
            .transition(.opacity)
            .frame(maxWidth:.infinity,maxHeight:.infinity)
            if !settings.message.isEmpty { Text(settings.message).font(.callout).foregroundStyle(.secondary).lineLimit(2) }
        }
        .padding(24).frame(minWidth: 790, minHeight: 590)
        .background(Color(nsColor: .windowBackgroundColor))
        .accentColor(Color(nsColor:settings.color))
        .tint(Color(nsColor:settings.color))
        .onChange(of: settings.values) { _ in settings.save() }
        .environment(\.locale, Locale(identifier:settings.values.appLanguage.rawValue))
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SplitBarPreviewTab"))) { note in if let index = note.object as? Int { tab = index } }
        .onReceive(Timer.publish(every: 1,on: .main,in: .common).autoconnect()) { _ in trusted = Accessibility.trusted }
        .onReceive(updater.updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
        .sheet(item: Binding(get: { recording.map { RecordingID(id:$0) } },set: { recording = $0?.id })) { item in
            RecordSheet(command: item.id,finish: { shortcut in
                if let shortcut { settings.values.shortcuts[item.id] = shortcut }
                recording = nil; recorderState(false)
            })
        }
        .sheet(item: $customEditor) { value in
            CustomEditor(value: value) { edited in
                if let edited {
                    if let i = settings.values.customLayouts.firstIndex(where: { $0.id == edited.id }) { settings.values.customLayouts[i] = edited }
                    else { settings.values.customLayouts.append(edited) }
                }
                customEditor = nil
            }
        }
    }
    private var animations: some View {
        Form {
            Section(L10n.text("창 애니메이션")) {
                Toggle(L10n.text("창 교환·배치·비율 복원에 애니메이션 사용"),isOn:motionBinding(\.enabled))
                animationDuration(L10n.text("창 교환 시간"),value:motionBinding(\.swapDuration))
                animationDuration(L10n.text("배치·비율 복원 시간"),value:motionBinding(\.shortcutDuration))
                Text(L10n.text("시간을 줄이면 창이 더 빨리 이동합니다."))
                    .font(.caption).foregroundStyle(.secondary)
                if reduceMotion {
                    Label(L10n.text("macOS에서 동작 줄이기가 켜져 있어 창이 즉시 이동합니다."),systemImage:"accessibility")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(L10n.text("애니메이션 기본값 복원")) { settings.values.motionOverrides = nil }
            }
        }.formStyle(.grouped)
    }

    private func animationDuration(_ title: String, value: Binding<Double>) -> some View {
        HStack {
            Slider(value:value,in:0.16...0.60,step:0.01) { Text(title) }
            Text("\(Int((value.wrappedValue*1000).rounded())) ms")
                .monospacedDigit().frame(width:65,alignment:.trailing)
        }.disabled(!settings.values.motion.enabled || reduceMotion)
    }
    var general: some View {
        Form {
            Section(L10n.text("언어")) {
                Picker(L10n.text("앱 언어"),selection:b(\.appLanguage)) {
                    ForEach(AppLanguage.allCases,id:\.self) { Text($0.name).tag($0) }
                }
            }
            Section(L10n.text("동작")) {
                Toggle(L10n.text("가운데 손잡이로 두 창 함께 조절"),isOn: b(\.linkedResize))
                Toggle(L10n.text("드래그 중 분할 비율 표시"),isOn:b(\.splitRatioVisible))
                    .disabled(!settings.values.linkedResize)
                Toggle(L10n.text("여러 창 연동 조절"),isOn:b(\.multiWindowResize))
                    .disabled(!settings.values.linkedResize)
                Toggle(L10n.text("분할 교차점 표시"),isOn:b(\.junctionVisible))
                    .disabled(!settings.values.linkedResize || !settings.values.multiWindowResize)
                LabeledContent(L10n.text("저장할 배치 이력")) {
                    HStack(spacing:8) {
                        Text(settings.values.undoHistoryLimit.formatted()).monospacedDigit()
                        Stepper(L10n.text("저장할 배치 이력"),value:b(\.undoHistoryLimit),in:1...50)
                            .labelsHidden()
                    }
                }
                Toggle(L10n.text("화면 가장자리로 드래그하여 배치"),isOn: b(\.snapping))
                Toggle(L10n.text("배치된 창을 끌어내면 원래 크기로 복원"),isOn: b(\.restoreOnDrag))
                Toggle(L10n.text("세로 화면에서는 3분할 / 6분할 방향 자동 전환"),isOn: b(\.portraitThirds))
                Toggle(L10n.text("메뉴 막대 아이콘 표시"),isOn: b(\.showMenuIcon))
                Text(L10n.text("아이콘을 숨긴 뒤 설정을 열려면 SplitBar 앱을 다시 실행하세요.")).font(.caption).foregroundStyle(.secondary)
                Toggle(L10n.text("로그인할 때 시작"),isOn: $loginEnabled).onChange(of: loginEnabled) { enabled in
                    do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { settings.message = L10n.text("로그인 시작 설정: {0}", String(describing:error.localizedDescription)) }
                    loginEnabled = SMAppService.mainApp.status == .enabled
                    if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            Section(L10n.text("균등 배치")) {
                Toggle(L10n.text("마지막 창을 선택하면 바로 배치"),isOn:b(\.groupAutoApplyEnabled))
                Picker(L10n.text("창 크기 제한 시"),selection:b(\.groupConstraintPolicy)) {
                    ForEach(GroupConstraintPolicy.allCases,id:\.self) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
            }
            Section(L10n.text("모양")) {
                slider(L10n.text("창 사이 간격"),value: b(\.gap),range: 0...40,suffix: "pt")
                slider(L10n.text("화면 바깥 여백"),value: b(\.margin),range: 0...80,suffix: "pt")
                slider(L10n.text("손잡이 굵기"),value: b(\.handleWidth),range: 8...30,suffix: "pt")
                slider(L10n.text("손잡이 길이"),value: b(\.handleHeight),range: 50...240,suffix: "pt")
                slider(L10n.text("미리보기 불투명도"),value: b(\.previewOpacity),range: 0.05...0.6,suffix: "",format: "%.2f")
                accentPicker
                Button(L10n.text("모양 기본값 복원")) { settings.values.resetAppearance() }
            }
            Button(L10n.text("연습용 창 두 개 열기"),action: demo)
        }.formStyle(.grouped)
    }
    private var accentPicker: some View {
        let current = Accent(rawValue:settings.values.accent) ?? .blue
        return LabeledContent(L10n.text("강조 색상")) {
            Button { showingAccents.toggle() } label: {
                HStack(spacing:7) {
                    swatch(current)
                    Text(current.title)
                    Image(systemName:"chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .accessibilityLabel(L10n.text("강조 색상"))
            .accessibilityValue(current.title)
            .popover(isPresented:$showingAccents, arrowEdge:.top) {
                LazyVGrid(columns:Array(repeating:GridItem(.fixed(104),spacing:4),count:3),spacing:4) {
                    ForEach(Accent.allCases,id:\.rawValue) { accent in
                        Button {
                            settings.values.accent = accent.rawValue
                            showingAccents = false
                        } label: {
                            HStack(spacing:6) {
                                swatch(accent)
                                Text(accent.title)
                                Spacer(minLength:0)
                                if accent == current {
                                    Image(systemName:"checkmark").font(.caption2.weight(.semibold))
                                }
                            }.padding(.horizontal,7).frame(height:30)
                                .background {
                                    if accent == current {
                                        RoundedRectangle(cornerRadius:6).fill(Color(nsColor:accent.color).opacity(0.17))
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(accent == current ? .isSelected : [])
                    }
                }.padding(10)
            }
        }
    }
    private func swatch(_ accent: Accent) -> some View {
        Circle().fill(Color(nsColor:accent.color)).frame(width:14,height:14)
            .overlay(Circle().strokeBorder(.primary.opacity(0.16),lineWidth:1))
            .accessibilityHidden(true)
    }
    var commands: [(String,String)] { WindowLayout.allCases.map { ($0.rawValue,$0.title) } + settings.values.customLayouts.map { ($0.id,$0.name) } }
    var shortcuts: some View {
        VStack(alignment: .leading) {
            Toggle(L10n.text("글로벌 단축키 사용"),isOn: b(\.shortcutsEnabled)).padding(.top,12)
            if !settings.shortcutConflicts.isEmpty {
                Text(L10n.text("다른 앱과 충돌: ") + settings.shortcutConflicts.joined(separator: ", ")).font(.caption).foregroundStyle(.orange).lineLimit(3)
            }
            List {
                ForEach(commands + GroupLayout.allCases.map { ($0.numberedCommand, $0.title) } + [(WindowManager.undoCommand,L10n.text("이전 배치 복원"))],id: \.0) { id,title in
                    HStack {
                        Text(title); Spacer()
                        Button(settings.values.shortcuts[id]?.label ?? L10n.text("지정…")) { recorderState(true); recording = id }.frame(width: 130)
                        Button { settings.values.shortcuts.removeValue(forKey: id) } label: { Image(systemName: "xmark.circle") }.buttonStyle(.borderless).help(L10n.text("단축키 해제"))
                    }
                }
            }
            Button(L10n.text("SplitBar 기본 단축키로 복원")) { settings.values.shortcuts = Shortcut.defaults }
        }.padding(12)
    }
    var triggers: some View {
        ScrollView {
            VStack(alignment: .leading,spacing: 14) {
                slider(L10n.text("가장자리 감지 폭"),value: b(\.edgeThreshold),range: 4...40,suffix: "pt")
                slider(L10n.text("배치 대기 시간"),value: b(\.snapDelay),range: 0...1,suffix: L10n.text("초"),format: "%.2f")
                Text(L10n.text("Control을 누른 채 드래그하면 스냅을 건너뜁니다. 아래쪽 가장자리를 따라 이동하면 1/3에서 2/3로 확장됩니다. 초광폭 화면은 최대 6칸을 이어 붙입니다.")).font(.caption).foregroundStyle(.secondary)
                ForEach(SnapZone.allCases,id: \.rawValue) { zone in
                    HStack {
                        Toggle(zoneName(zone),isOn: Binding(get: { !settings.values.disabledZones.contains(zone.rawValue) },set: { value in
                            settings.values.disabledZones.removeAll { $0 == zone.rawValue }; if !value { settings.values.disabledZones.append(zone.rawValue) }
                        })).frame(width: 180,alignment: .leading)
                        Picker(L10n.text("배치"),selection: Binding(get: { settings.values.zoneCommands[zone.rawValue] ?? zone.defaultLayout.rawValue },set: { settings.values.zoneCommands[zone.rawValue] = $0 })) {
                            ForEach(commands.filter { entry in WindowLayout(rawValue:entry.0)?.unitRect() != nil || settings.values.customLayouts.contains(where: { c in c.id == entry.0 }) },id: \.0) { Text($0.1).tag($0.0) }
                        }
                    }
                }
                Button(L10n.text("기본 감지 영역으로 복원")) { settings.values.zoneCommands = [:]; settings.values.disabledZones = [] }
                Divider()
                Toggle(L10n.text("초록 버튼에 마우스를 올리면 SplitBar 메뉴 표시"),isOn: b(\.greenButton))
                Text(L10n.text("초록 버튼의 기본 클릭은 유지됩니다. macOS 자체 메뉴와 겹치면 이 옵션을 끌 수 있습니다.")).font(.caption).foregroundStyle(.secondary)
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible()),GridItem(.flexible())],alignment: .leading) {
                    ForEach(commands,id: \.0) { id,title in
                        Toggle(title,isOn: Binding(get: { settings.values.greenCommands.contains(id) },set: { selected in
                            settings.values.greenCommands.removeAll { $0 == id }; if selected { settings.values.greenCommands.append(id) }
                        })).font(.caption)
                    }
                }
            }.padding(18)
        }
    }
    var custom: some View {
        VStack(alignment: .leading) {
            Text(L10n.text("화면의 사용 가능한 영역을 0–100%로 지정합니다. 메뉴, 단축키, 드래그 영역에서 사용할 수 있습니다.")).font(.callout).padding(.top,12)
            List(settings.values.customLayouts) { layout in
                HStack {
                    VStack(alignment: .leading) { Text(layout.name); Text(L10n.text("위치 {0}%, {1}% · 크기 {2}% × {3}%", String(describing:Int(layout.x)), String(describing:Int(layout.y)), String(describing:Int(layout.width)), String(describing:Int(layout.height)))).font(.caption).foregroundStyle(.secondary) }
                    Spacer(); Button(L10n.text("편집")) { customEditor = layout }
                    Button(L10n.text("삭제")) {
                        settings.values.customLayouts.removeAll { $0.id == layout.id }; settings.values.shortcuts.removeValue(forKey:layout.id)
                        settings.values.greenCommands.removeAll { $0 == layout.id }
                        settings.values.zoneCommands = settings.values.zoneCommands.filter { $0.value != layout.id }
                    }
                }
            }
            Button(L10n.text("배치 추가")) { customEditor = CustomLayout() }
        }.padding(12)
    }
    var ignored: some View {
        VStack(alignment: .leading) {
            Text(L10n.text("선택한 앱에는 배치, 손잡이, 드래그 스냅을 적용하지 않습니다.")).padding(.top,12)
            List {
                ForEach(settings.values.ignoredApps,id: \.self) { id in
                    HStack { Text(id); Spacer(); Button(L10n.text("제외 해제")) { settings.values.ignoredApps.removeAll { $0 == id } } }
                }
            }
            Button(L10n.text("앱 추가…")) {
                let panel = NSOpenPanel(); panel.allowedContentTypes = [.application]; panel.directoryURL = URL(fileURLWithPath:"/Applications")
                if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url:url)?.bundleIdentifier, !settings.values.ignoredApps.contains(id) { settings.values.ignoredApps.append(id) }
            }
        }.padding(12)
    }
    var sync: some View {
        Form {
            Section(L10n.text("업데이트")) {
                Toggle(L10n.text("자동으로 업데이트 확인"), isOn: Binding(
                    get: { autoChecks },
                    set: { updater.updater.automaticallyChecksForUpdates = $0 }
                ))
                .onReceive(updater.updater.publisher(for: \.automaticallyChecksForUpdates)) { autoChecks = $0 }
                Button(L10n.text("지금 업데이트 확인…")) { updater.checkForUpdates(nil) }
                    .disabled(!canCheck)
                }
            Section(L10n.text("설정 파일 동기화")) {
                Text(L10n.text("iCloud Drive의 폴더를 선택하면 macOS가 설정 파일을 다른 Mac에도 동기화합니다. 다른 Mac의 SplitBar에서도 같은 폴더를 선택하세요. 마지막으로 저장된 파일을 사용합니다."))
                Text(settings.syncFolder?.path ?? L10n.text("동기화 사용 안 함")).font(.caption).textSelection(.enabled)
                HStack {
                    Button(L10n.text("동기화 폴더 선택…")) { settings.chooseSyncFolder() }
                    Button(L10n.text("해제")) { UserDefaults.standard.removeObject(forKey:"syncFolder"); settings.objectWillChange.send() }
                }
                Text(L10n.text("로그인 시작과 권한은 Mac마다 설정합니다. iCloud 계정 연결이나 저장 공간은 macOS에서 관리됩니다.")).font(.caption).foregroundStyle(.secondary)
            }
            Section(L10n.text("사용 도움말")) {
                Text(L10n.text("1. 시스템 설정 → 개인정보 보호 및 보안 → 손쉬운 사용에서 SplitBar 허용\n2. 단축키나 메뉴로 창을 좌우 또는 상하로 배치\n3. 세로 손잡이는 좌우로, 가로 손잡이는 상하로 드래그. Option을 누르면 비율 스냅을 일시 해제\n4. 손잡이를 클릭한 뒤 위에 나타나는 화살표 버튼으로 두 창의 자리 바꾸기"))
                Button(L10n.text("손쉬운 사용 설정 열기")) { openAccessibility() }
                Button(L10n.text("설정 파일 보기")) { NSWorkspace.shared.activateFileViewerSelecting([settings.file]) }
            }
            Section("SplitBar \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                Text(SplitBarBrand.author)
                BugReportLink(accent:Color(nsColor:settings.color))
                Text(L10n.text("Swift · AppKit · Apple Silicon · macOS 13 이상\n창 배치와 설정은 Mac에서 처리합니다. 사용 기록을 수집하지 않습니다."))
                Text(L10n.text("전체 화면 / 최소화 / 고정 크기 창은 조절하지 않습니다. 앱이 허용하는 최소 크기까지만 줄어듭니다.")).font(.caption).foregroundStyle(.secondary)
            }
        }.formStyle(.grouped)
    }
    func slider(_ title: String,value: Binding<Double>,range: ClosedRange<Double>,suffix: String,format: String = "%.0f") -> some View {
        HStack { Text(title).frame(width: 145,alignment: .leading); Slider(value:value,in:range); Text(String(format:format,value.wrappedValue)+suffix).monospacedDigit().frame(width:65,alignment:.trailing) }
    }
    func zoneName(_ zone: SnapZone) -> String {
        switch zone { case .top: return L10n.text("위쪽"); case .left: return L10n.text("왼쪽"); case .right: return L10n.text("오른쪽"); case .topLeft: return L10n.text("왼쪽 위 모서리"); case .topRight: return L10n.text("오른쪽 위 모서리"); case .bottomLeft: return L10n.text("왼쪽 아래 모서리"); case .bottomRight: return L10n.text("오른쪽 아래 모서리"); case .bottomStart: return L10n.text("아래쪽 왼쪽 1/3"); case .bottomMiddle: return L10n.text("아래쪽 가운데 1/3"); case .bottomEnd: return L10n.text("아래쪽 오른쪽 1/3") }
    }
}

final class SettingsHostingView: NSHostingView<SettingsView> {
    override func layout() {
        super.layout()
        roundScrollers(in:self)
    }

    private func roundScrollers(in view: NSView) {
        if let scrollView = view as? NSScrollView, let scroller = scrollView.verticalScroller,
           scroller.scrollerStyle == .legacy, scroller.bounds.width > 0 {
            scroller.wantsLayer = true
            scroller.layer?.cornerRadius = scroller.bounds.width / 2
            scroller.layer?.masksToBounds = true
        }
        for child in view.subviews { roundScrollers(in:child) }
    }
}
func openAccessibility() { if let url = URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") { NSWorkspace.shared.open(url) } }
struct RecordingID: Identifiable { let id: String }
struct RecordSheet: View {
    let command: String
    let finish: (Shortcut?) -> Void
    @ViewState var candidate: Shortcut?
    @ViewState var note = L10n.text("Command, Control 또는 Option을 포함해 눌러 주세요.")
    var body: some View {
        VStack(spacing:20) {
            Text(L10n.text("단축키 변경")).font(.title2.bold())
            Text(candidate?.label ?? L10n.text("키 조합을 누르세요")).font(.largeTitle.monospaced()).frame(height:60)
            KeyCapture { event in
                let key = Shortcut.from(event)
                guard key.modifiers & UInt32(cmdKey | controlKey | optionKey) != 0 else { return }
                if command == WindowManager.undoCommand && key.isReservedForUndo {
                    candidate = nil
                    note = L10n.text("⌘Z 및 ⇧⌘Z는 다른 앱의 실행 취소와 다시 실행에 사용됩니다.")
                    return
                }
                candidate = key
                let conflicts = Settings.shared.values.shortcuts.filter { $0.key != command && $0.value == key }
                note = conflicts.isEmpty ? L10n.text("이 조합을 저장합니다.") : L10n.text("이미 다른 명령에 지정되어 있습니다. 다른 조합을 선택해 주세요.")
            }.frame(width:1,height:1)
            Text(note).font(.callout)
            HStack { Button(L10n.text("취소")) { finish(nil) }; Button(L10n.text("저장")) { finish(candidate) }.disabled(candidate == nil || Settings.shared.values.shortcuts.contains { $0.key != command && $0.value == candidate }) }
        }.padding(30).frame(width:480)
    }
}
final class CaptureView: NSView {
    var capture: ((NSEvent) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func viewDidMoveToWindow() { DispatchQueue.main.async { self.window?.makeFirstResponder(self) } }
    override func keyDown(with event: NSEvent) { capture?(event) }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { capture?(event); return true }
}
struct KeyCapture: NSViewRepresentable {
    var capture: (NSEvent) -> Void
    func makeNSView(context: Context) -> CaptureView { let v = CaptureView(); v.capture = capture; return v }
    func updateNSView(_ view: CaptureView,context: Context) { view.capture = capture }
}
struct CustomEditor: View {
    @ViewState var value: CustomLayout
    @ObservedObject private var settings = Settings.shared
    let finish: (CustomLayout?) -> Void
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(L10n.text("사용자 지정 배치")).font(.title2.bold())
            TextField(L10n.text("이름"),text:$value.name)
            HStack { field(L10n.text("왼쪽 %"),value:$value.x); field(L10n.text("위쪽 %"),value:$value.y) }
            HStack { field(L10n.text("너비 %"),value:$value.width); field(L10n.text("높이 %"),value:$value.height) }
            GeometryReader { proxy in
                ZStack(alignment:.topLeading) {
                    RoundedRectangle(cornerRadius:8).fill(.gray.opacity(0.15))
                    if value.isValid { RoundedRectangle(cornerRadius:4).fill(Color(nsColor:settings.color).opacity(0.5)).frame(width:proxy.size.width*value.width/100,height:proxy.size.height*value.height/100).offset(x:proxy.size.width*value.x/100,y:proxy.size.height*value.y/100) }
                }
            }.frame(height:160)
            if !value.isValid { Text(L10n.text("화면 밖으로 나가지 않도록 0–100% 범위로 입력하세요.")).foregroundStyle(.red) }
            HStack { Spacer(); Button(L10n.text("취소")) { finish(nil) }; Button(L10n.text("저장")) { finish(value) }.disabled(!value.isValid || value.name.trimmingCharacters(in:.whitespaces).isEmpty) }
        }.padding(24).frame(width:460)
    }
    func field(_ title:String,value:Binding<Double>) -> some View { VStack(alignment:.leading) { Text(title); TextField(title,value:value,format:.number).textFieldStyle(.roundedBorder) } }
}
