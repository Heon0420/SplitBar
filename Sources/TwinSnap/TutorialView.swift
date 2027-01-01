import SwiftUI
import TwinSnapCore

struct TutorialView: View {
    @ObservedObject private var settings = Settings.shared
    @ViewState private var trusted = Accessibility.trusted
    @ViewState private var showingGuide = !Accessibility.trusted
    private var accent: Color { Color(nsColor:settings.color) }
    let openPermissions: () -> Void
    let confirm: () -> Void

    private var groupShortcuts: String {
        guard settings.values.shortcutsEnabled else { return "" }
        return GroupLayout.allCases.compactMap { settings.values.shortcuts[$0.numberedCommand]?.label }
            .joined(separator:"   ")
    }

    var body: some View {
        VStack(alignment:.leading,spacing:22) {
            HStack(spacing:12) {
                Image(nsImage:SplitBarBrand.inAppIcon(accent:settings.color)).resizable().scaledToFit()
                    .frame(width:54,height:54).accessibilityHidden(true)
                Text(L10n.text("SplitBar 시작하기")).font(.title.bold())
            }
            VStack(alignment:.leading,spacing:16) {
                step("lock.shield", L10n.text("창 제어 허용"),
                     Accessibility.permissionInstructions) {
                    if trusted {
                        Label(L10n.text("권한 허용됨"),systemImage:"checkmark")
                            .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    } else {
                        Button(L10n.text("권한 설정"),action:openPermissions)
                    }
                }
                step("rectangle.split.3x1", L10n.text("창 나누기"),
                     L10n.text("메뉴 막대의 SplitBar 아이콘을 눌러 2·3분할을 선택하세요.")) {
                    if !groupShortcuts.isEmpty {
                        Text(groupShortcuts).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
                step("arrow.left.and.right", L10n.text("나란한 창 조절하기"),
                     L10n.text("바를 드래그해 두 창의 크기를 조절하세요. 바를 누르면 자리 교환 메뉴가 열립니다.")) {
                    EmptyView()
                }
            }
            Divider()
            HStack {
                Spacer()
                Button(action:confirm) {
                    Text(L10n.text("확인")).foregroundStyle(Color(nsColor:settings.values.accentForeground))
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
            }
        }
        .padding(24)
        .frame(width:460)
        .fixedSize(horizontal:false,vertical:true)
        .background(Color(nsColor:.windowBackgroundColor))
        .accentColor(accent)
        .tint(accent)
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in
            trusted = Accessibility.trusted
        }
        .sheet(isPresented:$showingGuide) {
            PermissionGuide {
                trusted = Accessibility.trusted
                showingGuide = false
            }
        }
        .onChange(of:settings.message) { _ in trusted = Accessibility.trusted }
    }

    private func step<Detail: View>(_ symbol: String, _ title: String, _ description: String,
                                    @ViewBuilder detail: () -> Detail) -> some View {
        HStack(alignment:.top,spacing:12) {
            Image(systemName:symbol).font(.system(size:17,weight:.medium))
                .foregroundStyle(.primary).frame(width:36,height:36)
                .background(accent.opacity(0.16),in:RoundedRectangle(cornerRadius:9))
                .accessibilityHidden(true)
            VStack(alignment:.leading,spacing:5) {
                Text(title).font(.headline)
                Text(description).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal:false,vertical:true)
                detail()
            }
        }
    }
}
