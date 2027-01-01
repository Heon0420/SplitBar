import SwiftUI
import TwinSnapCore

struct PermissionGuide: View {
    let close: () -> Void
    @ViewState private var trusted = Accessibility.trusted

    private var steps: [String] {
        var items = [
            L10n.text("시스템 설정 → 개인정보 보호 및 보안 → {0} 순서로 이동하세요.",Accessibility.permissionPaneName),
            L10n.text("목록에서 ‘{0}’ 항목을 선택하세요. 보이지 않으면 + 버튼으로 현재 앱을 추가하세요.",Accessibility.currentAppName)
        ]
        if #available(macOS 27.3, *) {
            items.append(L10n.text("경고창에서 아래로 스크롤하며 각 항목을 읽고 동의하는 항목만 ‘확인’을 누르세요."))
            items.append(L10n.text("모든 항목에 동의할 때만 하단의 허용 버튼을 누르세요. 원하지 않으면 취소할 수 있습니다."))
        } else {
            items.append(L10n.text("표시되는 권한을 검토하고 동의하면 앱을 허용하세요."))
        }
        return items
    }

    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            HStack(spacing:12) {
                Image(systemName:"lock.shield.fill").font(.system(size:30)).foregroundStyle(.tint)
                Text(L10n.text("권한 설정 안내")).font(.title2.bold())
            }
            Text(L10n.text("SplitBar는 다른 앱의 창을 이동하고 크기를 조절하기 위해 제어 권한이 필요합니다. 이 권한으로 다른 앱과 데이터에도 접근할 수 있으니 신뢰하는 앱에만 허용하세요."))
                .foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            VStack(alignment:.leading,spacing:14) {
                ForEach(Array(steps.enumerated()),id:\.offset) { number, step in
                    HStack(alignment:.top,spacing:10) {
                        Text(String(number+1)).font(.callout.bold()).frame(width:20,height:20)
                            .background(.quaternary,in:Circle()).accessibilityHidden(true)
                        Text(step).fixedSize(horizontal:false,vertical:true)
                    }
                }
            }
            .padding(16).frame(maxWidth:.infinity,alignment:.leading)
            .background(Color(nsColor:.controlBackgroundColor),in:RoundedRectangle(cornerRadius:12))
            HStack {
                if trusted {
                    Label(L10n.text("권한 허용됨"),systemImage:"checkmark.circle.fill")
                        .symbolRenderingMode(.multicolor)
                } else {
                    Button(L10n.text("Finder에서 현재 앱 보기")) {
                        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                    }.buttonStyle(.link)
                }
                Spacer()
                Button(L10n.text("닫기"),action:close).keyboardShortcut(.cancelAction)
                if !trusted {
                    Button(L10n.text("권한 설정")) { Accessibility.openSettings() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .font(.body).buttonStyle(.bordered).padding(24).frame(width:490)
        .fixedSize(horizontal:false,vertical:true)
        .onReceive(Timer.publish(every:1,on:.main,in:.common).autoconnect()) { _ in
            trusted = Accessibility.trusted
        }
    }
}
