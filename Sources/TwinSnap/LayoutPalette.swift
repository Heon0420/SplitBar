import SwiftUI
import TwinSnapCore

struct LayoutPalette: View {
    enum Action {
        case layout(String)
        case undo, expand, restoreExpansion
        case permission, settings, ignore, linked, pause, practice, help, about, updates, hideMenuIcon, quit
    }

    private enum Category: String, CaseIterable, Identifiable {
        case edges = "모서리", thirds = "3등분"
        var id: Self { self }

        var layouts: [WindowLayout] {
            switch self {
            case .edges: return [.left,.right,.top,.bottom,.topLeft,.topRight,.bottomLeft,.bottomRight]
            case .thirds: return [.leftThird,.centerThird,.rightThird,.topThird,.middleThird,.bottomThird,
                                  .leftTwoThirds,.centerTwoThirds,.rightTwoThirds]
            }
        }
    }

    let preferences: Preferences
    let trusted: Bool
    let paused: Bool
    let appName: String?
    let appIgnored: Bool
    let canUndo: Bool
    let canExpand: Bool
    let canRestoreExpansion: Bool
    let canCheckUpdates: Bool
    let resize: () -> Void
    let perform: (Action) -> Void
    @ViewState private var category = Category.edges
    private var accent: Color { Color(nsColor:preferences.accentColor) }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var showWindowTools = false

    var body: some View {
        VStack(alignment:.leading,spacing:7) {
            HStack(alignment:.center,spacing:8) {
                HStack(alignment:.center,spacing:5) {
                    Circle().fill(paused ? Color.orange : trusted ? Color.green : Color.secondary)
                        .frame(width:5,height:5).accessibilityHidden(true)
                    Text(L10n.text(paused ? "일시 정지됨" : trusted ? "실행 중" : "권한 필요"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength:0)
                controls
            }
            .padding(.horizontal,7)
            .frame(minHeight:23)
            if !trusted {
                menuRow(L10n.text("권한 설정"),"lock.shield",action:.permission)
            }
            HStack(spacing:4) {
                ForEach(GroupLayout.allCases,id:\.self) { group in
                    tile(title:group == .tiledThirds ? L10n.text("T자 배치") : L10n.text("{0}분할", String(describing:group.windowCount)),
                         id:group.numberedCommand,regions:group.unitRects,group:true)
                }
            }
            Divider()
            menuRow(L10n.text("이전 배치 복원"),"arrow.uturn.backward",action:.undo)
                .disabled(!trusted || !canUndo)
            menuRow(L10n.text(paused ? "다시 시작" : "일시 정지"),paused ? "play" : "pause",action:.pause)
            menuRow(L10n.text("설정"),"gearshape",shortcut:"⌘,",action:.settings)
            menuRow(L10n.text("지금 업데이트 확인…"),"arrow.clockwise",action:.updates)
                .disabled(!canCheckUpdates)
            Divider()
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration:0.16)) { showWindowTools.toggle() }
                resize()
            } label: {
                HStack {
                    Label(L10n.text("현재 창 배치"),systemImage:"macwindow").font(.system(size:12))
                    Spacer()
                    Image(systemName:showWindowTools ? "chevron.up" : "chevron.down").font(.caption2)
                }
                .padding(.horizontal,7).frame(height:25).contentShape(Rectangle())
            }
            .buttonStyle(PaletteTileStyle())
            if showWindowTools { windowTools }
        }
        .padding(9)
        .fixedSize(horizontal:false,vertical:true)
        .frame(width:324)
        .background(Color(nsColor:.windowBackgroundColor))
        .tint(accent)
    }

    private func menuRow(_ title: String, _ icon: String, shortcut: String? = nil, action: Action) -> some View {
        Button { perform(action) } label: {
            HStack(spacing:8) {
                Image(systemName:icon).foregroundStyle(.secondary).frame(width:15)
                Text(title).font(.system(size:12))
                Spacer()
                if let shortcut { Text(shortcut).foregroundStyle(.secondary) }
            }
            .padding(.horizontal,7).frame(height:25).contentShape(Rectangle())
        }
        .buttonStyle(PaletteTileStyle())
    }

    private var windowTools: some View {
        VStack(alignment:.leading,spacing:7) {
            VStack(alignment:.leading,spacing:8) {
                HStack(spacing:4) {
                    ForEach(Category.allCases) { item in
                        let active = category == item
                        Button { category = item } label: {
                            Text(L10n.text(item.rawValue)).font(.system(size:12,weight:.medium))
                                .lineLimit(1).minimumScaleFactor(0.85)
                                .frame(maxWidth:.infinity,minHeight:24)
                                .foregroundStyle(Color.primary)
                                .background(active ? Color.primary.opacity(0.10) : Color.clear,in:RoundedRectangle(cornerRadius:6))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(active ? .isSelected : [])
                    }
                }
                .padding(3)
                .background(Color.primary.opacity(0.055),in:RoundedRectangle(cornerRadius:8))
                .accessibilityElement(children:.contain)
                .accessibilityLabel(L10n.text("배치 종류"))
                let columns = category == .thirds ? 5 : 4
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:columns),spacing:6) {
                    ForEach(category.layouts) { layout in
                        if let unit = layout.unitRect() {
                            tile(title:layout.title,id:layout.rawValue,regions:[unit])
                        }
                    }
                }
            }
            .disabled(!trusted || paused)
            Divider()
            HStack(spacing:6) {
                windowTool(.maximize,"arrow.up.left.and.arrow.down.right")
                windowTool(.center,"scope")
                windowTool(.restore,"arrow.uturn.backward")
            }
            .disabled(!trusted || paused)
        }
    }

    private var controls: some View {
        Menu {
            Button(preferences.linkedResize ? L10n.text("경계 손잡이 끄기") : L10n.text("경계 손잡이 켜기")) { perform(.linked) }
            if let appName {
                Button(appIgnored ? L10n.text("{0} 다시 포함", String(describing:appName)) : L10n.text("{0} 배치에서 제외", String(describing:appName))) { perform(.ignore) }
            }
            Divider()
            Menu(L10n.text("다른 디스플레이로 보내기")) {
                Button(WindowLayout.previousDisplay.title) { perform(.layout(WindowLayout.previousDisplay.rawValue)) }
                Button(WindowLayout.nextDisplay.title) { perform(.layout(WindowLayout.nextDisplay.rawValue)) }
            }.disabled(!trusted || paused)
            if !preferences.customLayouts.isEmpty {
                Menu(L10n.text("내 배치")) {
                    ForEach(preferences.customLayouts) { layout in
                        Button(layout.name) { perform(.layout(layout.id)) }
                    }
                }.disabled(!trusted || paused)
            }
            if canExpand {
                Button(L10n.text("선택한 창 임시 확장")) { perform(.expand) }
            }
            if canRestoreExpansion {
                Button(L10n.text("임시 확장 복원")) { perform(.restoreExpansion) }
            }
            Divider()
            Button(L10n.text("연습 창 열기")) { perform(.practice) }
            Button(L10n.text("도움말")) { perform(.help) }
            Button(L10n.text("SplitBar 정보")) { perform(.about) }
            Divider()
            Button(L10n.text("메뉴 막대 아이콘 숨기기")) { perform(.hideMenuIcon) }
            Button(L10n.text("SplitBar 종료")) { perform(.quit) }
        } label: { Image(systemName:"ellipsis.circle").accessibilityLabel(L10n.text("앱 관리")) }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func tile(title: String, id: String, regions: [CGRect], group: Bool = false) -> some View {
        Button { perform(.layout(id)) } label: {
            VStack(alignment:.center,spacing:4) {
                Canvas { context, size in
                    let bounds = CGRect(origin:.zero,size:size).insetBy(dx:1,dy:1)
                    let outline = RoundedRectangle(cornerRadius:5).path(in:bounds)
                    if !group { context.stroke(outline,with:.color(.secondary.opacity(0.5)),lineWidth:1) }
                    for region in regions {
                        let rect = CGRect(x:bounds.minX+region.minX*bounds.width,
                                          y:bounds.minY+region.minY*bounds.height,
                                          width:region.width*bounds.width,height:region.height*bounds.height).insetBy(dx:1.8,dy:1.8)
                        let shape = RoundedRectangle(cornerRadius:3).path(in:rect)
                        if group {
                            context.stroke(shape,with:.color(.primary),lineWidth:1)
                        } else {
                            context.fill(shape,with:.color(accent.opacity(0.55)))
                        }
                    }
                }.frame(width:40,height:25,alignment:.center)
                    .accessibilityHidden(true)
                Text(title).font(.system(size:11,weight:.medium))
                    .multilineTextAlignment(.center)
                    .lineLimit(group ? 1 : 2).minimumScaleFactor(0.85)
                    .padding(.horizontal,4)
                    .frame(maxWidth:.infinity,alignment:.center)
                    .frame(height:group ? 17 : 26,alignment:.center)
                if !group { shortcutLabel(for:id) }
            }
            .frame(maxWidth:.infinity,alignment:.center)
            .frame(height:group ? 54 : 72,alignment:.center)
        }
        .buttonStyle(PaletteTileStyle())
        .disabled(!trusted || paused)
        .help(preferences.shortcuts[id].map { title + "  " + $0.label } ?? title)
    }

    private func windowTool(_ layout: WindowLayout, _ symbol: String) -> some View {
        Button { perform(.layout(layout.rawValue)) } label: {
            VStack(spacing:3) {
                Label(layout.title,systemImage:symbol)
                    .font(.system(size:12,weight:.medium)).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.85).frame(height:28)
                shortcutLabel(for:layout.rawValue)
            }
            .frame(maxWidth:.infinity)
        }
        .buttonStyle(.borderless)
        .help(preferences.shortcuts[layout.rawValue]?.label ?? layout.title)
    }

    private func shortcutLabel(for id: String) -> some View {
        Text(preferences.shortcuts[id]?.label ?? "")
            .font(.system(size:11)).foregroundStyle(Color.secondary).lineLimit(1).minimumScaleFactor(0.85)
            .frame(height:13)
    }


}

private struct PaletteTileStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        PaletteButton(label:configuration.label,enabled:enabled,pressed:configuration.isPressed)
    }
}

private struct PaletteButton<Content: View>: View {
    let label: Content
    let enabled: Bool
    let pressed: Bool
    @ViewState private var hovered = false

    var body: some View {
        label
            .foregroundStyle(Color.primary.opacity(enabled ? 1 : 0.43))
            .background(Color.primary.opacity(pressed ? 0.12 : hovered && enabled ? 0.065 : 0),
                        in:RoundedRectangle(cornerRadius:6))
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
    }
}
