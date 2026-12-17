import AppKit
import TwinSnapCore

enum AppBuild {
    static let isDesignPreview = Bundle.main.object(forInfoDictionaryKey:"SplitBarDesignPreview") as? Bool ?? false
}

let app = NSApplication.shared
if CommandLine.arguments.contains("--diagnose") {
    let data: [String:Any] = ["accessibilityTrusted":Accessibility.trusted,"bundle":Bundle.main.bundleIdentifier ?? "unbundled","displays":Display.all.map { ["name":$0.name,"frame":NSStringFromRect($0.frame),"visible":NSStringFromRect($0.visible)] },"macOS":ProcessInfo.processInfo.operatingSystemVersionString]
    if let json = try? JSONSerialization.data(withJSONObject:data,options:[.prettyPrinted,.sortedKeys]), let text = String(data:json,encoding:.utf8) { print(text) }
} else if CommandLine.arguments.contains("--demo") {
    L10n.language = Settings.shared.values.appLanguage
    let delegate = DemoDelegate(); app.delegate = delegate; withExtendedLifetime(delegate) { app.run() }
} else {
    if !CommandLine.arguments.contains("--integration-test"), let id = Bundle.main.bundleIdentifier,
       let other = NSRunningApplication.runningApplications(withBundleIdentifier:id).first(where: { $0.processIdentifier != getpid() }) {
        other.activate(options:.activateIgnoringOtherApps)
        NSWorkspace.shared.open(Bundle.main.bundleURL)
    } else {
        let delegate = AppDelegate(); app.delegate = delegate; withExtendedLifetime(delegate) { app.run() }
    }
}
