import AppKit
import Carbon
import SwiftUI
import Sparkle
import ServiceManagement
import TwinSnapCore

// Explicit wrapper alias avoids the newer SDK State macro and supports the CLT-only toolchain.
typealias ViewState<Value> = SwiftUI.State<Value>

struct SettingsView: View {
    static let tabs = ["일반","조절 방식","단축키","드래그 / 초록 버튼","사용자 배치","앱별 설정","애니메이션","동기화 / 정보"]
    private static let tabIcons = ["gearshape","rectangle.split.2x1","command","cursorarrow","rectangle.split.3x1","square.stack","clock","info.circle"]
    private var accent: Color { Color(nsColor:settings.values.effectiveAccent(isDark:colorScheme == .dark).color) }
    @ObservedObject var settings = Settings.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var showingGuide = AppBuild.isDesignPreview && CommandLine.arguments.contains("--permission-guide")
    @ViewState private var tab = 0
    @ViewState private var showingAccents = false
    @ViewState private var appearanceDraft: [WritableKeyPath<Preferences,Double>:Double] = [:]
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
        HStack(spacing:0) {
            sidebar
            Divider()
            VStack(spacing:0) {
                header
                Divider()
                notices
                selectedPane
                    .scrollContentBackground(.hidden)
                    .id(tab)
                    .transition(.opacity)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                if !settings.message.isEmpty {
                    Text(settings.message).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
                        .padding(.horizontal,20).padding(.vertical,8)
                }
            }
        }
        .background(Color(nsColor:.textBackgroundColor))
        .frame(minWidth:750,minHeight:540)
        .font(.body)
        .buttonStyle(SettingsActionButtonStyle())
        .tint(accent)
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
        .sheet(isPresented:$showingGuide) {
            PermissionGuide { showingGuide = false }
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
    private var sidebarSelection: (background: Color, foreground: Color) {
        let effective = settings.values.effectiveAccent(isDark:colorScheme == .dark)
        if effective == .blue {
            // A deeper system-blue fill keeps the white label legible.
            return (Color(red:0.03,green:0.39,blue:0.82),.white)
        }
        return (accent,Color(nsColor:settings.values.accentForeground))
    }

    private var sidebarBrand: some View {
        HStack(spacing:8) {
            Image(nsImage:SplitBarBrand.inAppIcon(accent:settings.values.effectiveAccent(isDark:colorScheme == .dark).color))
                .resizable().scaledToFit().frame(width:34,height:34).accessibilityHidden(true)
            VStack(alignment:.leading,spacing:2) {
                Text("SplitBar").font(.system(size:14,weight:.semibold))
                Text(AppBuild.isDesignPreview ? L10n.text("디자인 미리보기") :
                    (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""))
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal,8).padding(.top,8).padding(.bottom,11)
    }

    private var sidebar: some View {
        VStack(alignment:.leading,spacing:1) {
            sidebarBrand
            ForEach(Self.tabs.indices,id:\.self) { index in
                let selected = tab == index
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration:0.16)) { tab = index }
                } label: {
                    HStack(spacing:8) {
                        Image(systemName:Self.tabIcons[index])
                            .font(.system(size:15,weight:.medium))
                            .frame(width:22,height:22)
                            .symbolRenderingMode(.monochrome)
                            .foregroundStyle(selected ? sidebarSelection.foreground : accent)
                            .accessibilityHidden(true)
                        Text(L10n.text(Self.tabs[index]))
                            .font(.system(size:13,weight:selected ? .semibold : .regular))
                            .foregroundStyle(selected ? sidebarSelection.foreground : Color.primary)
                            .lineLimit(1).minimumScaleFactor(0.82)
                        Spacer(minLength:0)
                    }
                    .padding(.horizontal,10).frame(height:33)
                    .background(selected ? sidebarSelection.background : Color.clear,in:RoundedRectangle(cornerRadius:8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal,10)
        .frame(width:196)
        .frame(maxHeight:.infinity)
        .background(Color(nsColor:.windowBackgroundColor))
        .accessibilityElement(children:.contain)
        .accessibilityLabel(L10n.text("설정"))
    }

    private var header: some View {
        HStack(spacing:10) {
            Text(L10n.text(Self.tabs[tab])).font(.system(size:15,weight:.semibold))
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Label(trusted ? L10n.text("권한 허용됨") : L10n.text("권한 필요"),
                  systemImage:trusted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(.callout)
                .foregroundStyle(trusted ? accent : Color.secondary)
                .symbolRenderingMode(.monochrome)
            Button { updater.checkForUpdates(nil) } label: { Image(systemName:"arrow.clockwise") }
                .buttonStyle(.borderless)
                .accessibilityLabel(L10n.text("지금 업데이트 확인…"))
                .help(L10n.text("지금 업데이트 확인…"))
                .disabled(!canCheck || AppBuild.isDesignPreview)
        }
        .padding(.horizontal,16).padding(.vertical,10)
    }

    @ViewBuilder private var notices: some View {
        if !trusted {
            HStack(alignment:.center,spacing:10) {
                Image(systemName:"lock.shield").foregroundStyle(.secondary)
                Text(Accessibility.permissionInstructions)
                    .font(.callout).frame(maxWidth:.infinity,alignment:.leading)
                    .fixedSize(horizontal:false,vertical:true)
                HStack(alignment:.center,spacing:8) {
                    Button(L10n.text("권한 설정")) { Accessibility.openSettings() }
                    Button(L10n.text("Finder에서 현재 앱 보기")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }
                }
                .fixedSize(horizontal:true,vertical:false)
            }
            .padding(.horizontal,20).padding(.vertical,9)
            Divider()
        }
        if settings.magnetRunning {
            HStack(spacing:8) {
                Label(L10n.text("Magnet이 실행 중입니다. 충돌을 막기 위해 SplitBar을 일시 정지했습니다."),systemImage:"pause.circle.fill")
                    .font(.callout)
                Spacer()
                Button(L10n.text("Magnet 종료 후 시작")) {
                    NSRunningApplication.runningApplications(withBundleIdentifier:"com.crowdcafe.windowmagnet").forEach { _ = $0.terminate() }
                }
            }
            .padding(.horizontal,20).padding(.vertical,9)
            Divider()
        }
    }

    @ViewBuilder private var selectedPane: some View {
        switch tab {
        case 0: general
        case 1: resizeMode
        case 2: shortcuts
        case 3: triggers
        case 4: custom
        case 5: ignored
        case 6: animations
        default: sync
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
    private var resizeMode: some View {
        Form {
            Section(L10n.text("창 크기 조절 방식")) {
                Text(L10n.text("분할 바를 드래그하거나 배치를 전환할 때 창이 반응하는 방식을 선택합니다."))
                    .foregroundStyle(.secondary)
                HStack(alignment:.top,spacing:12) {
                    ResizeModeCard(title:L10n.text("실시간 반영"),
                                   subtitle:L10n.text("드래그하는 동안 창 크기가 즉시 함께 변합니다."),
                                   badge:L10n.text("기본"),selected:!settings.values.dividerDragPreview,
                                   previewOnly:false,accent:accent) {
                        settings.values.dividerDragPreview = false
                    }
                    ResizeModeCard(title:L10n.text("가이드라인 미리보기"),
                                   subtitle:L10n.text("드래그 중에는 가이드라인만 부드럽게 움직이고, 놓을 때 한 번에 적용합니다."),
                                   badge:nil,selected:settings.values.dividerDragPreview,
                                   previewOnly:true,accent:accent) {
                        settings.values.dividerDragPreview = true
                    }
                }
                if !settings.values.linkedResize {
                    Text(L10n.text("일반 탭에서 '가운데 손잡이로 두 창 함께 조절'을 켜면 드래그 방식이 적용됩니다."))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }.formStyle(.grouped)
    }

    var general: some View {
        Form {
            Section {
                settingsPicker(L10n.text("앱 언어"),selection:b(\.appLanguage)) {
                    ForEach(AppLanguage.allCases,id:\.self) { Text($0.name).tag($0) }
                }
            }
            Section(L10n.text("창 조절")) {
                Toggle(L10n.text("가운데 손잡이로 두 창 함께 조절"),isOn: b(\.linkedResize))
                Toggle(L10n.text("모든 앱에서 분할 바 자동 숨김"),isOn:b(\.autoHideAll))
                    .disabled(!settings.values.linkedResize)
                Toggle(L10n.text("2분할 시 가장자리 창 너비 유지"),isOn:b(\.smartSplit))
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
            }
            Section(L10n.text("균등 배치")) {
                Toggle(L10n.text("마지막 창을 선택하면 바로 배치"),isOn:b(\.groupAutoApplyEnabled))
                settingsPicker(L10n.text("창 크기 제한 시"),selection:b(\.groupConstraintPolicy)) {
                    ForEach(GroupConstraintPolicy.allCases,id:\.self) { policy in
                        Text(policy.title).tag(policy)
                    }
                }
            }
            Section(L10n.text("모양")) {
                appearanceControls
            }
            Section {
                appearancePreview
            }
            Section(L10n.text("메뉴 막대 및 로그인")) {
                Toggle(L10n.text("메뉴 막대 아이콘 표시"),isOn: b(\.showMenuIcon))
                Text(L10n.text("아이콘을 숨긴 뒤 설정을 열려면 SplitBar 앱을 다시 실행하세요.")).font(.caption).foregroundStyle(.secondary)
                Toggle(L10n.text("로그인할 때 시작"),isOn: $loginEnabled)
                    .disabled(AppBuild.isDesignPreview).onChange(of: loginEnabled) { enabled in
                    do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { settings.message = L10n.text("로그인 시작 설정: {0}", String(describing:error.localizedDescription)) }
                    loginEnabled = SMAppService.mainApp.status == .enabled
                    if SMAppService.mainApp.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
                }
            }
            Button(L10n.text("연습용 창 두 개 열기"),action: demo)
        }.formStyle(.grouped)
    }
    private var appearancePreview: some View {
        var preview = settings.values
        for (key,value) in appearanceDraft { preview[keyPath:key] = value }
        return AppearancePreview(preferences:preview)
    }

    private var appearanceControls: some View {
        Group {
            appearanceSlider(L10n.text("손잡이 굵기"),key:\.handleWidth,range:8...30)
            appearanceSlider(L10n.text("손잡이 길이"),key:\.handleHeight,range:50...240)
            appearanceSlider(L10n.text("미리보기 불투명도"),key:\.previewOpacity,range:0.05...0.6,suffix:"",format:"%.2f",step:0.01)
            accentPicker
            settingsPicker(L10n.text("다크 모드 강조 색상"),selection:Binding(
                get:{ settings.values.darkAppearanceAccent ?? .keepSelected },
                set:{ settings.values.darkAppearanceAccent = $0 }
            )) {
                ForEach(DarkAppearanceAccent.allCases,id:\.self) { choice in
                    Text(choice.title).tag(choice)
                }
            }
            .fixedSize(horizontal:false,vertical:true)
            Button(L10n.text("모양 기본값 복원")) {
                appearanceDraft.removeAll()
                settings.values.resetAppearance()
            }
        }
    }

    private func appearanceSlider(_ title:String,key:WritableKeyPath<Preferences,Double>,
                                  range:ClosedRange<Double>,suffix:String = " pt",format:String = "%.0f",step:Double = 1) -> some View {
        let value = Binding(
            get:{ appearanceDraft[key] ?? settings.values[keyPath:key] },
            set:{ newValue in
                if appearanceDraft[key] != nil { appearanceDraft[key] = newValue }
                else { settings.values[keyPath:key] = newValue }
            }
        )
        return HStack(spacing:12) {
            Text(title).fixedSize(horizontal:false,vertical:true).frame(width:172,alignment:.leading)
            Slider(value:value,in:range,step:step,onEditingChanged:{ editing in
                if editing {
                    appearanceDraft[key] = settings.values[keyPath:key]
                } else if let updated = appearanceDraft.removeValue(forKey:key) {
                    settings.values[keyPath:key] = updated
                }
            }) { Text(title) }.labelsHidden()
            Text(String(format:format,value.wrappedValue) + suffix)
                .font(.body.monospacedDigit()).foregroundStyle(.secondary)
                .frame(width:65,alignment:.trailing)
        }
    }

    private func settingsPicker<Value: Hashable, Options: View>(
        _ title:String, selection:Binding<Value>, @ViewBuilder options:() -> Options
    ) -> some View {
        LabeledContent(title) {
            Picker(title,selection:selection,content:options)
                .labelsHidden()
                .font(.system(size:12))
                .controlSize(.regular)
        }
    }

    private var accentPicker: some View {
        let current = settings.values.selectedAccent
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
                LazyVGrid(columns:Array(repeating:GridItem(.fixed(123),spacing:4),count:3),spacing:4) {
                    ForEach(Accent.allCases,id:\.rawValue) { accent in
                        Button {
                            settings.values.accent = accent.rawValue
                            showingAccents = false
                        } label: {
                            HStack(spacing:6) {
                                swatch(accent)
                                Text(accent.title).font(.system(size:12))
                                Spacer(minLength:0)
                                if accent == current {
                                    Image(systemName:"checkmark").font(.caption2.weight(.semibold))
                                }
                            }.padding(.horizontal,7).frame(height:30).contentShape(Rectangle())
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
            .overlay(Circle().strokeBorder(.primary.opacity(0.40),lineWidth:1))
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
                Toggle(L10n.text("화면 가장자리로 드래그하여 배치"),isOn: b(\.snapping))
                Toggle(L10n.text("배치된 창을 끌어내면 원래 크기로 복원"),isOn: b(\.restoreOnDrag))
                Toggle(L10n.text("세로 화면에서는 3분할 방향 자동 전환"),isOn: b(\.portraitThirds))
                Divider()
                slider(L10n.text("가장자리 감지 폭"),value: b(\.edgeThreshold),range: 4...40,suffix: "pt")
                slider(L10n.text("배치 대기 시간"),value: b(\.snapDelay),range: 0...1,suffix: L10n.text("초"),format: "%.2f")
                Text(L10n.text("Control을 누른 채 드래그하면 스냅을 건너뜁니다. 아래쪽 가장자리를 따라 이동하면 1/3에서 2/3로 확장됩니다.")).font(.caption).foregroundStyle(.secondary)
                ForEach(SnapZone.allCases,id: \.rawValue) { zone in
                    HStack {
                        Toggle(zoneName(zone),isOn: Binding(get: { !settings.values.disabledZones.contains(zone.rawValue) },set: { value in
                            settings.values.disabledZones.removeAll { $0 == zone.rawValue }; if !value { settings.values.disabledZones.append(zone.rawValue) }
                        })).frame(width: 180,alignment: .leading)
                        settingsPicker(L10n.text("배치"),selection: Binding(get: { settings.values.zoneCommands[zone.rawValue] ?? zone.defaultLayout.rawValue },set: { settings.values.zoneCommands[zone.rawValue] = $0 })) {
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
        Form {
            Section(L10n.text("분할 바 자동 숨김")) {
                Text(L10n.text("선택한 앱과 맞닿은 분할 바는 경계에 포인터를 가까이 대면 나타납니다."))
                    .foregroundStyle(.secondary)
                if settings.values.autoHideAll {
                    Toggle(L10n.text("모든 앱에서 분할 바 자동 숨김"),isOn:b(\.autoHideAll))
                }
                appList(\.autoHideApps).disabled(settings.values.autoHideAll)
            }
            Section(L10n.text("무시할 앱")) {
                Text(L10n.text("선택한 앱에는 배치, 손잡이, 드래그 스냅을 적용하지 않습니다."))
                    .foregroundStyle(.secondary)
                appList(\.ignoredApps)
            }
        }.formStyle(.grouped)
    }

    @ViewBuilder private func appList(_ key: WritableKeyPath<Preferences,[String]>) -> some View {
        ForEach(settings.values[keyPath:key],id: \.self) { id in
            HStack {
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier:id)
                Text(url?.deletingPathExtension().lastPathComponent ?? id).help(id)
                Spacer()
                Button(L10n.text("삭제")) { settings.values[keyPath:key].removeAll { $0 == id } }
            }
        }
        Button(L10n.text("앱 추가…")) {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.application]
            panel.directoryURL = URL(fileURLWithPath:"/Applications")
            guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url:url)?.bundleIdentifier,
                  !settings.values[keyPath:key].contains(id) else { return }
            settings.values[keyPath:key].append(id)
        }
    }
    var sync: some View {
        Form {
            Section(L10n.text("업데이트")) {
                Toggle(L10n.text("자동으로 업데이트 확인"), isOn: Binding(
                    get: { autoChecks },
                    set: { updater.updater.automaticallyChecksForUpdates = $0 }
                ))
                .disabled(AppBuild.isDesignPreview)
                .onReceive(updater.updater.publisher(for: \.automaticallyChecksForUpdates)) { autoChecks = $0 }
                Button(L10n.text("지금 업데이트 확인…")) { updater.checkForUpdates(nil) }
                    .disabled(!canCheck || AppBuild.isDesignPreview)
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
                Text(L10n.text("1. 시스템 설정 → 개인정보 보호 및 보안 → {0}에서 SplitBar 허용\n2. 단축키나 메뉴로 창을 좌우 또는 상하로 배치\n3. 세로 손잡이는 좌우로, 가로 손잡이는 상하로 드래그. Option을 누르면 비율 스냅을 일시 해제\n4. 손잡이를 클릭한 뒤 위에 나타나는 화살표 버튼으로 두 창의 자리 바꾸기",Accessibility.permissionPaneName))
                Button(L10n.text("권한 설정")) { Accessibility.openSettings() }
                Button(L10n.text("권한 설정 안내")) { showingGuide = true }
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

private struct SettingsActionButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size:12,weight:.medium))
            .multilineTextAlignment(.center)
            .padding(.horizontal,10)
            .padding(.vertical,4)
            .frame(minHeight:26,alignment:.center)
            .background {
                RoundedRectangle(cornerRadius:6)
                    .fill(Color(nsColor:.controlBackgroundColor))
            }
            .overlay {
                RoundedRectangle(cornerRadius:6)
                    .strokeBorder(Color.primary.opacity(configuration.isPressed ? 0.28 : 0.15))
            }
            .overlay {
                if configuration.isPressed {
                    RoundedRectangle(cornerRadius:6).fill(Color.primary.opacity(0.08))
                }
            }
            .opacity(enabled ? 1 : 0.5)
            .contentShape(RoundedRectangle(cornerRadius:6))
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
        }.padding(30).frame(width:480).buttonStyle(SettingsActionButtonStyle())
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
        }.padding(24).frame(width:460).buttonStyle(SettingsActionButtonStyle())
    }
    func field(_ title:String,value:Binding<Double>) -> some View { VStack(alignment:.leading) { Text(title); TextField(title,value:value,format:.number).textFieldStyle(.roundedBorder) } }
}

private struct ResizeModeCard: View {
    let title: String
    let subtitle: String
    let badge: String?
    let selected: Bool
    let previewOnly: Bool
    let accent: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                ResizeModeDemoView(previewOnly: previewOnly, accent: accent)
                HStack(spacing: 6) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? accent : Color.secondary)
                    Text(title).font(.headline)
                    if let badge {
                        Text(badge)
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accent.opacity(0.15)))
                            .foregroundStyle(accent)
                    }
                    Spacer(minLength: 0)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.leading)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? accent.opacity(0.08) : Color.primary.opacity(0.03))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(selected ? accent : Color.primary.opacity(0.12), lineWidth: selected ? 1.8 : 1)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct ResizeModeDemoView: View {
    let previewOnly: Bool
    let accent: Color

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func ease(_ x: Double) -> Double {
        let c = min(1, max(0, x))
        return c * c * (3 - 2 * c)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: reduceMotion)) { context in
            let cycle = 3.2
            let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: cycle)
            let dragging = (t >= 0.4 && t < 1.3) || (t >= 2.0 && t < 2.9)

            let handleRatio: CGFloat = {
                if t < 0.4 { return 0.50 }
                if t < 1.3 { return CGFloat(0.50 + 0.18 * ease((t - 0.4) / 0.9)) }
                if t < 2.0 { return 0.68 }
                if t < 2.9 { return CGFloat(0.68 - 0.18 * ease((t - 2.0) / 0.9)) }
                return 0.50
            }()

            let windowRatio: CGFloat = {
                if !previewOnly { return handleRatio }
                if t < 1.35 { return 0.50 }
                if t < 2.95 { return 0.68 }
                return 0.50
            }()

            GeometryReader { geo in
                let gap: CGFloat = 6
                let usable = max(20, geo.size.width - gap)
                let leftW = usable * windowRatio
                let rightW = usable - leftW
                let guideLeftW = usable * handleRatio
                let guideRightW = usable - guideLeftW
                let handleX = guideLeftW + gap / 2

                ZStack(alignment: .leading) {
                    HStack(spacing: gap) {
                        miniWindow(width: leftW, tint: accent.opacity(0.20))
                        miniWindow(width: rightW, tint: Color.secondary.opacity(0.16))
                    }
                    .animation(previewOnly ? .easeOut(duration: 0.16) : nil, value: windowRatio)

                    if previewOnly && dragging {
                        HStack(spacing: gap) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(accent.opacity(0.14))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(accent, lineWidth: 1.5))
                                .frame(width: guideLeftW)
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(accent.opacity(0.14))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(accent, lineWidth: 1.5))
                                .frame(width: guideRightW)
                        }
                    }

                    Capsule()
                        .fill(dragging ? accent : Color.primary.opacity(0.55))
                        .frame(width: 4, height: 28)
                        .position(x: handleX, y: geo.size.height / 2)

                    if dragging {
                        let pct = Int((handleRatio * 100).rounded())
                        Text("\(pct):\(100 - pct)")
                            .font(.system(size: 9, weight: .semibold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(accent))
                            .position(x: handleX, y: 12)
                    }
                }
            }
            .frame(height: 84)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04)))
        }
    }

    private func miniWindow(width: CGFloat, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                Circle().fill(Color.secondary.opacity(0.35)).frame(width: 4, height: 4)
                Circle().fill(Color.secondary.opacity(0.35)).frame(width: 4, height: 4)
                Circle().fill(Color.secondary.opacity(0.35)).frame(width: 4, height: 4)
                Spacer(minLength: 0)
            }
            RoundedRectangle(cornerRadius: 2).fill(tint).frame(height: 8)
            RoundedRectangle(cornerRadius: 2).fill(Color.secondary.opacity(0.12)).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(6)
        .frame(width: max(12, width))
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
                .shadow(color: .black.opacity(0.08), radius: 2, y: 1)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color.primary.opacity(0.12), lineWidth: 0.75)
        )
    }
}
