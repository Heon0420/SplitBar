import AppKit
import SwiftUI
import QuartzCore
import TwinSnapCore

struct GroupWindowOption: Identifiable {
    let id: UUID
    let application: String
    let title: String
    let icon: NSImage
}

private final class GroupSelectionPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

final class GroupPlacementUI: NSObject, NSWindowDelegate {
    private var panel: NSPanel?
    private var dismissal: DispatchWorkItem?
    private(set) var choosing: GroupLayout?

    func choose(_ layout: GroupLayout, options: [GroupWindowOption], on display: Display, message: String? = nil, apply: @escaping ([UUID]) -> Void) {
        dismiss(animated:false)
        let bounds = Geometry.flip(display.visible, primaryHeight:Display.primaryHeight)
        let headerAndFooter: CGFloat = layout == .tiledThirds ? 270 : 207
        let desiredHeight = headerAndFooter + CGFloat(min(options.count,8))*43
        let size = CGSize(width:min(500,bounds.width-24), height:min(548,desiredHeight,bounds.height-24))
        let frame = CGRect(x:bounds.midX-size.width/2,y:bounds.midY-size.height/2,width:size.width,height:size.height)
        let panel = GroupSelectionPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],
                                        backing:.buffered,defer:false)
        panel.onCancel = { [weak self] in self?.dismiss() }
        let content = GroupPicker(layout:layout,options:options,accent:Color(nsColor:Settings.shared.color),
                                  autoApply:message == nil && Settings.shared.values.groupAutoApplyEnabled,
                                  message:message,
                                  cancel:{ [weak self] in self?.dismiss() },
                                  apply:{ [weak self] ids in self?.dismiss(); apply(ids) })
        self.panel = panel
        choosing = layout
        configure(panel, content:content)
        panel.delegate = self
        panel.makeKeyAndOrderFront(nil)
        reveal(panel)
    }

    func notice(_ message: String, detail: String? = nil, on display: Display, avoiding junctions: [CGRect] = []) {
        dismiss(animated:false)
        let bounds = Geometry.flip(display.visible, primaryHeight:Display.primaryHeight)
        let width = min(detail == nil ? 510 : 560,bounds.width-24)
        let hostingView = NSHostingView(rootView:GroupNotice(message:message,detail:detail).frame(width:width))
        let height = hostingView.fittingSize.height
        let top = CGRect(x:bounds.midX-width/2,y:max(bounds.minY,bounds.maxY-height-20),width:width,height:height)
        let bottom = CGRect(x:top.minX,y:min(top.minY,bounds.minY+20),width:width,height:height)
        let frame = junctions.contains(where:{ top.insetBy(dx:-12,dy:-12).intersects($0) }) ? bottom : top
        let panel = PassivePanel(rect:frame)
        panel.ignoresMouseEvents = true
        panel.hasShadow = false
        panel.contentView = hostingView
        panel.alphaValue = Settings.shared.values.motion.isEnabled ? 0 : 1
        self.panel = panel
        panel.orderFrontRegardless()
        reveal(panel)
        NSAccessibility.post(element:panel, notification:.announcementRequested,
                             userInfo:[.announcement:[message,detail].compactMap { $0 }.joined(separator:"\n"),
                                       .priority:NSAccessibilityPriorityLevel.medium.rawValue])
        let dismissal = DispatchWorkItem { [weak self] in self?.dismiss() }
        self.dismissal = dismissal
        DispatchQueue.main.asyncAfter(deadline:.now()+(detail == nil ? 2.4 : 5),execute:dismissal)
    }

    private func configure<Content: View>(_ panel: NSPanel, content: Content) {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.level = .floating
        panel.collectionBehavior = [.moveToActiveSpace,.transient,.ignoresCycle]
        let surface = NSVisualEffectView()
        surface.material = .popover
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 18
        surface.layer?.masksToBounds = true
        surface.layer?.borderColor = NSColor.separatorColor.cgColor
        surface.layer?.borderWidth = 1
        let host = NSHostingView(rootView:content)
        host.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo:surface.leadingAnchor),
            host.trailingAnchor.constraint(equalTo:surface.trailingAnchor),
            host.topAnchor.constraint(equalTo:surface.topAnchor),
            host.bottomAnchor.constraint(equalTo:surface.bottomAnchor)
        ])
        panel.contentView = surface
        panel.alphaValue = Settings.shared.values.motion.isEnabled ? 0 : 1
    }

    private func reveal(_ panel: NSPanel) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Settings.shared.values.motion.isEnabled ? 0.16 : 0
            context.timingFunction = CAMediaTimingFunction(name:.easeOut)
            panel.animator().alphaValue = 1
        }
    }

    func dismiss(animated: Bool = true) {
        dismissal?.cancel()
        dismissal = nil
        guard let panel else { return }
        self.panel = nil
        choosing = nil
        panel.delegate = nil
        panel.ignoresMouseEvents = true
        guard animated, Settings.shared.values.motion.isEnabled else { panel.close(); return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.11
            panel.animator().alphaValue = 0
        }, completionHandler:{ panel.close() })
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSPanel, window === panel else { return }
        dismiss()
    }
}

private struct GroupNotice: View {
    let message: String
    let detail: String?

    var body: some View {
        let label = VStack(spacing:6) {
            Label(message,systemImage:"rectangle.split.2x1")
                .font(.system(size:16,weight:.semibold))
            if let detail {
                Text(detail).font(.system(size:14,weight:.medium)).foregroundStyle(.secondary)
            }
        }
            .multilineTextAlignment(.center)
            .fixedSize(horizontal:false,vertical:true)
            .padding(.horizontal,22)
            .padding(.vertical,14)
            .frame(maxWidth:.infinity,minHeight:56)
        Group {
            if #available(macOS 26, *) {
                label.glassEffect(.regular,in:Capsule())
            } else {
                label.background(.regularMaterial,in:Capsule())
                    .shadow(color:.black.opacity(0.18),radius:8,y:3)
            }
        }
        .padding(10)
    }
}

private struct GroupPicker: View {
    let layout: GroupLayout
    let options: [GroupWindowOption]
    let accent: Color
    let autoApply: Bool
    let message: String?
    let cancel: () -> Void
    let apply: ([UUID]) -> Void
    @ViewState private var selection: GroupSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(layout: GroupLayout, options: [GroupWindowOption], accent: Color, autoApply: Bool, message: String?,
         cancel: @escaping () -> Void, apply: @escaping ([UUID]) -> Void) {
        self.layout = layout
        self.options = options
        self.accent = accent
        self.autoApply = autoApply
        self.message = message
        self.cancel = cancel
        self.apply = apply
        _selection = ViewState(initialValue:GroupSelection(layout:layout))
    }

    var body: some View {
        let columns = layout.windowCount
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:12) {
                Image(systemName:layout == .equalHalves ? "rectangle.split.2x1" : "rectangle.split.3x1")
                    .font(.title3.weight(.semibold)).foregroundStyle(accent)
                    .frame(width:42,height:42)
                    .background(accent.opacity(0.13),in:RoundedRectangle(cornerRadius:12))
                VStack(alignment:.leading,spacing:3) {
                    Text(layout.title).font(.title3.weight(.semibold))
                    Text(message ?? (autoApply ? L10n.text("마지막 창을 선택하면 바로 배치됩니다.") : L10n.text("칸을 선택하고 그 위치에 놓을 창을 지정하세요.")))
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            if layout == .tiledThirds {
                HStack(spacing:8) {
                    slot(0)
                    VStack(spacing:8) { slot(1); slot(2) }
                }.frame(height:118)
            } else {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:8),count:columns),spacing:8) {
                ForEach(selection.slots.indices,id:\.self) { index in
                    slot(index)
                }
            }
            }
            Divider()
            ScrollView {
                LazyVStack(spacing:3) {
                    ForEach(options) { option in
                        Button { select(option.id) } label: { row(option) }
                            .buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Text(L10n.text("{0} / {1}개 선택", String(describing:selection.slots.compactMap { $0 }.count), String(describing:selection.slots.count))).font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.text("취소"),action:cancel).keyboardShortcut(.cancelAction)
                if !autoApply {
                    Button(L10n.text("배치")) { apply(selection.slots.compactMap { $0 }) }
                        .buttonStyle(.borderedProminent).tint(accent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!selection.ready)
                }
            }
        }
        .padding(20)
        .accentColor(accent)
        .tint(accent)
    }

    private func slot(_ index: Int) -> some View {
        let option = options.first { $0.id == selection.slots[index] }
        let isActive = index == selection.activeSlot
        return Button { selection.activate(index) } label: {
            VStack(spacing:4) {
                Text(layout.slotNames[index]).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing:5) {
                    if let option {
                        Image(nsImage:option.icon).resizable().frame(width:15,height:15)
                        Text(option.application)
                    } else {
                        Image(systemName:"plus")
                        Text(L10n.text("창 선택"))
                    }
                }
                .font(.callout.weight(.medium)).lineLimit(1)
            }
            .padding(.horizontal,6)
            .frame(maxWidth:.infinity,minHeight:55,maxHeight:layout == .tiledThirds ? .infinity : nil)
            .background(accent.opacity(isActive ? 0.16 : 0.05),in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(
                isActive ? accent.opacity(0.85) : Color.primary.opacity(0.10),lineWidth:1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(layout.slotNames[index]) · \(option?.title ?? L10n.text("창 선택"))")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private func row(_ option: GroupWindowOption) -> some View {
        let assigned = selection.slots.firstIndex(of:option.id)
        return HStack(spacing:10) {
            Image(nsImage:option.icon).resizable().frame(width:27,height:27)
            VStack(alignment:.leading,spacing:2) {
                Text(option.title).font(.callout.weight(.medium)).lineLimit(1)
                if option.title != option.application {
                    Text(option.application).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength:8)
            if let assigned {
                Label(layout.slotNames[assigned],systemImage:"checkmark.circle.fill")
                    .font(.caption.weight(.medium)).foregroundStyle(accent)
            }
        }
        .padding(.horizontal,8).padding(.vertical,5)
        .background(accent.opacity(assigned == nil ? 0 : 0.08),in:RoundedRectangle(cornerRadius:8))
        .contentShape(Rectangle())
        .help(option.title)
    }

    private func select(_ id: UUID) {
        let animation: Animation? = reduceMotion || !Settings.shared.values.motion.isEnabled ? nil : .easeOut(duration:0.14)
        withAnimation(animation) { selection.assign(id) }
        if autoApply, selection.ready { apply(selection.slots.compactMap { $0 }) }
    }
}
