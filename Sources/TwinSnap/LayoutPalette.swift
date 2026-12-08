import SwiftUI
import TwinSnapCore

struct LayoutPalette: View {
    enum Action {
        case layout(String), span(start: Int, count: Int)
        case undo, expand, restoreExpansion
        case permission, settings, ignore, linked, pause, practice, help, about, updates, quit
    }

    private enum Category: String, CaseIterable, Identifiable {
        case edges = "모서리", thirds = "3등분", sixths = "6등분"
        var id: Self { self }

        var layouts: [WindowLayout] {
            switch self {
            case .edges: return [.left,.right,.top,.bottom,.topLeft,.topRight,.bottomLeft,.bottomRight]
            case .thirds: return [.leftThird,.centerThird,.rightThird,.topThird,.middleThird,.bottomThird,
                                  .leftTwoThirds,.centerTwoThirds,.rightTwoThirds]
            case .sixths: return [.sixth1,.sixth2,.sixth3,.sixth4,.sixth5,.sixth6]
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
    let perform: (Action) -> Void
    @ViewState private var category = Category.edges
    private var accent: Color { Color(nsColor:preferences.accentColor) }

    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:10) {
                Image(nsImage:SplitBarBrand.inAppIcon(accent:preferences.accentColor))
                    .resizable().scaledToFit().frame(width:38,height:38).accessibilityHidden(true)
                VStack(alignment:.leading,spacing:2) {
                    Text("SplitBar").font(.system(size:18,weight:.semibold))
                    if paused { Text(L10n.text("일시 정지됨")).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Button { perform(.updates) } label: { Image(systemName:"arrow.triangle.2.circlepath") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L10n.text("지금 업데이트 확인…")).help(L10n.text("지금 업데이트 확인…"))
                    .disabled(!canCheckUpdates)
                Button { perform(.settings) } label: { Image(systemName:"gearshape") }
                    .buttonStyle(.borderless).accessibilityLabel(L10n.text("설정")).help(L10n.text("설정"))
                controls
            }
            if !trusted {
                Button(L10n.text("손쉬운 사용 권한 설정")) { perform(.permission) }.buttonStyle(.borderedProminent)
            }
            VStack(alignment:.leading,spacing:7) {
                Text(L10n.text("여러 창 나누기")).font(.callout.weight(.semibold))
                HStack(spacing:6) {
                    ForEach(GroupLayout.allCases,id:\.self) { group in
                        tile(title:group == .tiledThirds ? group.title : L10n.text("{0}분할", String(describing:group.windowCount)),id:group.numberedCommand,
                             regions:group.unitRects,group:true)
                    }
                }
            }
            .padding(10)
            .background(accent.opacity(0.08),in:RoundedRectangle(cornerRadius:12))

            VStack(alignment:.leading,spacing:8) {
                Text(L10n.text("현재 창 배치")).font(.callout.weight(.semibold))
                HStack(spacing:4) {
                    ForEach(Category.allCases) { item in
                        let active = category == item
                        Button { category = item } label: {
                            Text(L10n.text(item.rawValue)).font(.system(size:12,weight:.medium))
                                .lineLimit(1).minimumScaleFactor(0.85)
                                .frame(maxWidth:.infinity,minHeight:24)
                                .foregroundStyle(active ? Color(nsColor:preferences.accentForeground) : Color.primary)
                                .background(active ? accent : Color.clear,in:RoundedRectangle(cornerRadius:6))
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
                    if category == .sixths { spanMenu }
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
        .padding(15)
        .fixedSize(horizontal:false,vertical:true)
        .frame(width:400)
        .background(Color(nsColor:.windowBackgroundColor))
        .accentColor(accent)
        .tint(accent)
    }

    private var spanMenu: some View {
        Menu {
            ForEach(2...5,id:\.self) { count in
                Menu(L10n.text("{0}칸", String(count))) {
                    ForEach(0...(6-count),id:\.self) { start in
                        Button(L10n.text("{0}–{1}번 구역", String(start+1), String(start+count))) {
                            perform(.span(start:start,count:count))
                        }
                    }
                }
            }
        } label: {
            Image(systemName:"rectangle.connected.to.line.below")
                .frame(maxWidth:.infinity,minHeight:76)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .background(Color.primary.opacity(0.06),in:RoundedRectangle(cornerRadius:9))
        .accessibilityLabel(L10n.text("연속 구역 배치"))
        .help(L10n.text("연속 구역 배치"))
    }

    private var controls: some View {
        Menu {
            Button(paused ? L10n.text("다시 시작") : L10n.text("일시 정지")) { perform(.pause) }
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
            Button(L10n.text("이전 배치 복원")) { perform(.undo) }.disabled(!trusted || !canUndo)
            if canExpand {
                Button(L10n.text("선택한 창 임시 확장")) { perform(.expand) }
            }
            if canRestoreExpansion {
                Button(L10n.text("임시 확장 복원")) { perform(.restoreExpansion) }
            }
            Divider()
            Button(L10n.text("연습 창 열기")) { perform(.practice) }
            Button(L10n.text("도움말")) { perform(.help) }
            Button(L10n.text("지금 업데이트 확인…")) { perform(.updates) }.disabled(!canCheckUpdates)
            Button(L10n.text("SplitBar 정보")) { perform(.about) }
            Divider()
            Button(L10n.text("SplitBar 종료")) { perform(.quit) }
        } label: { Image(systemName:"ellipsis.circle").accessibilityLabel(L10n.text("앱 관리")) }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func tile(title: String, id: String, regions: [CGRect], group: Bool = false) -> some View {
        Button { perform(.layout(id)) } label: {
            VStack(spacing:4) {
                Canvas { context, size in
                    let bounds = CGRect(origin:.zero,size:size).insetBy(dx:1,dy:1)
                    let outline = RoundedRectangle(cornerRadius:5).path(in:bounds)
                    context.stroke(outline,with:.color(.secondary.opacity(0.5)),lineWidth:1)
                    for region in regions {
                        let rect = CGRect(x:bounds.minX+region.minX*bounds.width,
                                          y:bounds.minY+region.minY*bounds.height,
                                          width:region.width*bounds.width,height:region.height*bounds.height).insetBy(dx:1.8,dy:1.8)
                        let shape = RoundedRectangle(cornerRadius:3).path(in:rect)
                        context.fill(shape,with:.color(accent.opacity(group ? 0.74 : 0.55)))
                    }
                }.frame(width:40,height:25)
                Text(title).font(.system(size:12,weight:.medium))
                    .multilineTextAlignment(.center).lineLimit(group ? 1 : 2).minimumScaleFactor(0.85)
                    .padding(.horizontal,3).frame(height:group ? 15 : 28)
                shortcutLabel(for:id)
            }
            .frame(maxWidth:.infinity)
            .frame(height:group ? 68 : 76)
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

    private func grid(columns: Int, rows: Int) -> [CGRect] {
        (0..<(columns*rows)).map {
            CGRect(x:Double($0%columns)/Double(columns),y:Double($0/columns)/Double(rows),
                   width:1/Double(columns),height:1/Double(rows))
        }
    }
}

private struct PaletteTileStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Color.primary.opacity(enabled ? 1 : 0.45))
            .background(Color.primary.opacity(configuration.isPressed ? 0.15 : 0.06),
                        in:RoundedRectangle(cornerRadius:9))
            .contentShape(RoundedRectangle(cornerRadius:9))
    }
}
