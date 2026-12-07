import AppKit
import TwinSnapCore

final class InstallerCleanup {
    private struct Candidate {
        let volume: URL
        let image: URL
        let identifier: NSObject
    }

    private let executable: URL
    private let stamp: String
    private let workspace = NSWorkspace.shared
    private let worker = DispatchQueue(label:"dev.splitbar.installer",qos:.utility)
    private var observers: [NSObjectProtocol] = []
    private var pending: Candidate?
    private var scan = 0

    init?(bundle: Bundle = .main) {
        let applications = FileManager.default.urls(for:.applicationDirectory,in:[.localDomainMask,.userDomainMask])
            .map { $0.resolvingSymlinksInPath().path }
        let destination = bundle.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath().path
        guard applications.contains(destination), let executable = bundle.executableURL,
              let id = bundle.bundleIdentifier, let build = bundle.object(forInfoDictionaryKey:"CFBundleVersion") as? String else { return nil }
        self.executable = executable
        stamp = "\(id):\(build)\n"
    }

    func start() {
        let center = workspace.notificationCenter
        observers.append(center.addObserver(forName:NSWorkspace.didMountNotification,object:nil,queue:.main) { [weak self] notice in
            guard let volume = notice.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
                  volume.lastPathComponent.hasPrefix("SplitBar"),
                  Self.installerStamp(in:volume) != nil else { return }
            self?.discover()
        })
        observers.append(center.addObserver(forName:NSWorkspace.didUnmountNotification,object:nil,queue:.main) { [weak self] notice in
            guard let self, let candidate = self.pending,
                  let volume = notice.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL,
                  candidate.volume.path == volume.path else { return }
            self.scan += 1
            self.pending = nil
            self.confirmCleanup(candidate)
        })
        discover()
    }

    deinit {
        for observer in observers { workspace.notificationCenter.removeObserver(observer) }
    }

    private func discover() {
        scan += 1
        let generation = scan
        let executable = executable, stamp = stamp
        worker.async { [weak self] in
            let candidate = Self.findInstaller(executable:executable,stamp:stamp)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scan == generation else { return }
                self.pending = candidate
            }
        }
    }

    private static func findInstaller(executable: URL, stamp: String) -> Candidate? {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath:"/usr/bin/hdiutil")
        process.arguments = ["info","-plist"]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let plist = try? PropertyListSerialization.propertyList(from:data,format:nil) as? [String: Any],
              let images = plist["images"] as? [[String: Any]] else { return nil }
        let matches: [Candidate] = images.compactMap { image in
            guard let entries = image["system-entities"] as? [[String: Any]],
                  let path = image["image-path"] as? String else { return nil }
            let source = URL(fileURLWithPath:path)
            guard source.pathExtension.lowercased() == "dmg",
                  let volume = entries.compactMap({ $0["mount-point"] as? String })
                      .map({ URL(fileURLWithPath:$0) }).first(where:{ volume in
                          guard volume.lastPathComponent.hasPrefix("SplitBar") else { return false }
                          guard installerStamp(in:volume) == stamp else { return false }
                          let embedded = volume.appendingPathComponent("SplitBar.app/Contents/MacOS/SplitBar")
                          return FileManager.default.contentsEqual(atPath:embedded.path,andPath:executable.path)
                      }),
                  let identifier = fileIdentifier(source) else { return nil }
            return Candidate(volume:volume,image:source,identifier:identifier)
        }
        return matches.count == 1 ? matches.first : nil
    }

    private static func installerStamp(in volume: URL) -> String? {
        let marker = volume.appendingPathComponent("SplitBar.app/Contents/Resources/InstallerStamp")
        let legacyMarker = volume.appendingPathComponent(".splitbar-installer")
        return (try? String(contentsOf:marker,encoding:.utf8))
            ?? (try? String(contentsOf:legacyMarker,encoding:.utf8))
    }

    private static func fileIdentifier(_ url: URL) -> NSObject? {
        let current = URL(fileURLWithPath:url.path)
        guard let values = try? current.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileResourceIdentifierKey]),
              values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
        return values.fileResourceIdentifier as? NSObject
    }

    private func confirmCleanup(_ candidate: Candidate) {
        guard Self.fileIdentifier(candidate.image)?.isEqual(candidate.identifier) == true else { return }
        let alert = NSAlert()
        alert.messageText = L10n.text("설치 파일을 휴지통으로 이동할까요?")
        alert.informativeText = candidate.image.path
        alert.addButton(withTitle:L10n.text("파일 유지"))
        alert.addButton(withTitle:L10n.text("휴지통으로 이동"))
        NSApp.activate(ignoringOtherApps:true)
        guard alert.runModal() == .alertSecondButtonReturn,
              Self.fileIdentifier(candidate.image)?.isEqual(candidate.identifier) == true else { return }
        do {
            try FileManager.default.trashItem(at:candidate.image,resultingItemURL:nil)
        } catch {
            NSAlert(error:error).runModal()
        }
    }
}
