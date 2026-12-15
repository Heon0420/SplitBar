import AppKit
import QuartzCore

/// One refresh source for gestures and timed transitions. Only used on the main thread.
final class MotionClock: NSObject {
    private var stopClock: (() -> Void)?
    private var lastDisplayTick: CFTimeInterval = 0
    private let tick: () -> Void

    init(screen: NSScreen?, tick: @escaping () -> Void) {
        self.tick = tick
        super.init()
        let screenRate = screen?.maximumFramesPerSecond ?? 0
        let rate = screenRate > 0 ? screenRate : 60
        if #available(macOS 14.0, *), let screen {
            let link = screen.displayLink(target:self,selector:#selector(displayTick(_:)))
            let maximum = Float(rate)
            link.preferredFrameRateRange = CAFrameRateRange(minimum:min(60,maximum),maximum:maximum,preferred:maximum)
            lastDisplayTick = CACurrentMediaTime()
            link.add(to:.main,forMode:.common)
            let backup = Timer(timeInterval:1/60.0,repeats:true) { [weak self] _ in
                guard let self, CACurrentMediaTime()-self.lastDisplayTick > 0.07 else { return }
                self.tick()
            }
            RunLoop.main.add(backup,forMode:.common)
            stopClock = { link.invalidate(); backup.invalidate() }
        } else {
            let timer = Timer(timeInterval:1/Double(rate),repeats:true) { [weak self] _ in self?.tick() }
            RunLoop.main.add(timer,forMode:.common)
            stopClock = { timer.invalidate() }
        }
    }

    @objc private func displayTick(_ sender: AnyObject) {
        lastDisplayTick = CACurrentMediaTime()
        tick()
    }

    func stop() {
        stopClock?()
        stopClock = nil
    }
}
