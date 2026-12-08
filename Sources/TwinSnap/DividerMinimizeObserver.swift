import AppKit
import ApplicationServices

/// Listen only to windows that currently participate in visible dividers.
final class DividerMinimizeObserver {
    private struct Subscription {
        let observer: AXObserver
        var windows: [UUID:ManagedWindow]
    }

    private var apps: [pid_t:Subscription] = [:]
    var changed: ((AXUIElement, Bool) -> Void)?

    func update(_ linked: [ManagedWindow]) {
        let grouped = Dictionary(grouping:linked,by:\.pid)
        for pid in Array(apps.keys) where grouped[pid] == nil { remove(pid) }
        for (pid, windows) in grouped {
            if apps[pid] == nil {
                var token: AXObserver?
                let status = AXObserverCreate(pid,{ _, element, event, context in
                    guard let context else { return }
                    let owner = Unmanaged<DividerMinimizeObserver>.fromOpaque(context).takeUnretainedValue()
                    owner.changed?(element,event as String == kAXWindowMiniaturizedNotification)
                },&token)
                guard status == .success, let token else { continue }
                CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(token),.commonModes)
                apps[pid] = Subscription(observer:token,windows:[:])
            }
            guard var subscription = apps[pid] else { continue }
            let desired = Dictionary(windows.map { ($0.id,$0) },uniquingKeysWith:{ a,_ in a })
            for (id, window) in subscription.windows where desired[id] == nil {
                unregister(window,from:subscription.observer)
            }
            let context = Unmanaged.passUnretained(self).toOpaque()
            for (id, window) in desired where subscription.windows[id] == nil {
                AXObserverAddNotification(subscription.observer,window.element,kAXWindowMiniaturizedNotification as CFString,context)
                AXObserverAddNotification(subscription.observer,window.element,kAXWindowDeminiaturizedNotification as CFString,context)
            }
            subscription.windows = desired
            apps[pid] = subscription
        }
    }

    private func unregister(_ window: ManagedWindow, from observer: AXObserver) {
        AXObserverRemoveNotification(observer,window.element,kAXWindowMiniaturizedNotification as CFString)
        AXObserverRemoveNotification(observer,window.element,kAXWindowDeminiaturizedNotification as CFString)
    }

    private func remove(_ pid: pid_t) {
        guard let subscription = apps.removeValue(forKey:pid) else { return }
        CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(subscription.observer),.commonModes)
    }

    deinit { for pid in Array(apps.keys) { remove(pid) } }
}
