import SwiftUI
import TwinSnapCore

struct BugReportLink: View {
    let accent: Color

    var body: some View {
        Link(destination:SplitBarBrand.bugReportURL) {
            Text(SplitBarBrand.bugReportLabel).foregroundStyle(accent)
        }
        .buttonStyle(.plain)
    }
}

struct AboutView: View {
    @ObservedObject private var settings = Settings.shared

    var body: some View {
        VStack(spacing:9) {
            Image(nsImage:SplitBarBrand.inAppIcon(accent:settings.color))
                .resizable().scaledToFit().frame(width:78,height:78).accessibilityHidden(true)
            Text("SplitBar").font(.title.bold())
            if let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String {
                Text(version).foregroundStyle(.secondary)
            }
            Text(SplitBarBrand.author).padding(.top,7)
            BugReportLink(accent:Color(nsColor:settings.color))
            Text(L10n.text("독립 네이티브 창 관리 앱\n가운데 경계를 드래그하여 두 창 동시 조절"))
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.top,6)
        }
        .padding(24)
        .frame(width:360)
        .fixedSize(horizontal:false,vertical:true)
    }
}
