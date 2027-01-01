import CoreGraphics

/// A rotation owns the original pair's footprint. Preserve the requested ratio
/// unless constrained, and spend the gap before giving up on the split.
public struct Rotation {
    private static let inwardSnapTolerance: CGFloat = 24
    public enum Outcome: Equatable {
        case placed([CGRect])
        case constrained([Int:CGSize])
        case rejected
    }
    public let axis: PairAxis
    public var bounds: CGRect { axis.oriented(area) }
    private let area: CGRect
    private let gap: CGFloat
    private let preferred: CGFloat

    public init(axis: PairAxis, targets: [CGRect]) {
        self.axis = axis
        let a = axis.oriented(targets[0]), b = axis.oriented(targets[1])
        area = a.union(b)
        gap = max(0,b.minX-a.maxX)
        preferred = a.width
    }

    public func fit(_ limits: [Int:CGSize]) -> [CGRect]? {
        let sizes = (0..<2).map { axis.oriented(CGRect(origin:.zero,size:limits[$0] ?? .zero)) }
        guard sizes.allSatisfy({ $0.height <= area.height }) else { return nil }
        let a = max(1,sizes[0].width.rounded(.up)), b = max(1,sizes[1].width.rounded(.up))
        guard a+b <= area.width else { return nil }
        let spacing = min(gap,max(0,(area.width-a-b).rounded(.down)))
        let width = min(max(preferred.rounded(),a),area.width-spacing-b)
        let edge = area.minX+width+spacing
        return [CGRect(x:area.minX,y:area.minY,width:width,height:area.height),
                CGRect(x:edge,y:area.minY,width:area.maxX-edge,height:area.height)].map(axis.oriented)
    }

    public func accepts(_ frames: [CGRect]) -> Bool {
        fitsFootprint(frames,inward:Self.inwardSnapTolerance)
    }

    private func fitsFootprint(_ frames: [CGRect], inward: CGFloat) -> Bool {
        guard frames.count == 2 else { return false }
        let a = axis.oriented(frames[0]), b = axis.oriented(frames[1])
        let space = b.minX-a.maxX
        return space >= 0 && space <= gap+inward &&
            abs(a.minX-area.minX) <= 2 && (-2...inward).contains(area.maxX-b.maxX) &&
            [a,b].allSatisfy {
                $0.width > 0 && $0.height > 0 && abs($0.minY-area.minY) <= 2 &&
                    (-2...inward).contains(area.maxY-$0.maxY)
            }
    }

    private func matches(_ frames: [CGRect], targets: [CGRect]) -> Bool {
        fitsFootprint(frames,inward:2) &&
            zip(frames,targets).allSatisfy { Geometry.approximately($0,$1,tolerance:2) }
    }

    private static func fitsCrossSpan(_ actual: CGFloat, requested: CGFloat) -> Bool {
        actual > 0 && (-2...inwardSnapTolerance).contains(requested-actual)
    }

    private func minimumSize(for span: CGFloat) -> CGSize {
        axis.oriented(CGRect(x:0,y:0,width:span,height:0)).size
    }

    /// Only learn from a stable clamp across independent size requests.
    /// An unchanged original frame may mean the app ignored both requests.
    private func measuredLimits(_ limits: [Int:CGSize], origins: [CGRect], targets: [CGRect],
                                prior: [CGRect], actual: [CGRect]) -> [Int:CGSize] {
        var next = limits
        for i in targets.indices {
            let observed = axis.oriented(actual[i]), old = axis.oriented(prior[i])
            let wanted = axis.oriented(targets[i]), start = axis.oriented(origins[i])
            guard Self.fitsCrossSpan(observed.height,requested:wanted.height),
                  Self.fitsCrossSpan(old.height,requested:wanted.height),
                  abs(observed.width-old.width) <= 1 else { continue }
            if let previous = limits[i], observed.width+0.5 < axis.oriented(CGRect(origin:.zero,size:previous)).width {
                next.removeValue(forKey:i)
            }
            guard observed.width > wanted.width+0.5,
                  observed.width < start.width-1 || abs(observed.height-start.height) > 1 ||
                  abs(observed.minX-wanted.minX) <= 2 || abs(observed.maxX-wanted.maxX) <= 2 else { continue }
            next[i] = minimumSize(for:observed.width)
        }
        return next
    }

    /// Some apps reject a small slot without reporting a measurable limit.
    private func retryTargets(initial: [CGRect], actual: [CGRect]) -> [CGRect] {
        let targets = fit([:]) ?? initial
        let half = ((area.width-gap)/2).rounded(.down)
        for i in targets.indices {
            let width = axis.oriented(targets[i]).width
            if width < half, axis.oriented(actual[i]).width > width+2 {
                return fit([i:minimumSize(for:half)]) ?? targets
            }
        }
        return targets
    }

    /// Re-test each apparent floor independently, even if the sum appears impossible.
    /// Never use live input until both ordinary attempts have been exhausted.
    private func resolveConflict(_ limits: [Int:CGSize], origins: [CGRect], read: (Int) -> CGRect?,
                                 write: (Int,CGRect) -> Void, wait: () -> Void,
                                 edgeResize: ((Int,CGRect) -> Bool)?, cancelled: () -> Bool) -> Outcome {
        var spans = (0..<2).map { axis.oriented(CGRect(origin:.zero,size:limits[$0] ?? .zero)).width }
        guard spans.allSatisfy({ $0 > 0 }) else { return .rejected }
        func slot(_ index: Int, length: CGFloat) -> CGRect {
            axis.oriented(CGRect(x:index == 0 ? area.minX : area.maxX-length,y:area.minY,
                                 width:length,height:area.height))
        }
        let order = spans.indices.sorted { spans[$0] < spans[$1] }
        var confirmed = Set<Int>()
        var reduced = Set<Int>()
        for native in [false,true] {
            if native && (edgeResize == nil || confirmed.count != 2) { break }
            for i in order {
                guard !cancelled() else { return .rejected }
                let other = 1-i
                let available = area.width-spans[other]
                guard available > 0 else { return .rejected }
                let width = available-min(gap,max(0,available-1))
                if native {
                    // Keep the requested ratio when possible, but reserve no gap
                    // before finding the first window's actual native size.
                    let preferredSpan = i == 0 ? preferred : area.width-gap-preferred
                    let preferredLength = reduced.contains(other) ? width : min(available,max(1,preferredSpan))
                    let currentSpan = read(i).map { axis.oriented($0).width } ?? spans[i]
                    guard currentSpan-available <= 48 else { continue }
                    let target = slot(i,length:max(preferredLength,currentSpan-48))
                    if edgeResize?(i,target) != true {
                        guard let frame = read(i) else {
                            confirmed.remove(i)
                            continue
                        }
                        let actual = axis.oriented(frame)
                        let requested = axis.oriented(target)
                        let original = axis.oriented(origins[i])
                        let movedAlongAxis = abs(actual.minX-original.minX) > 2 ||
                            abs(actual.width-original.width) > 2
                        let anchored = abs(actual.minY-requested.minY) <= 2 &&
                            (abs(actual.minX-requested.minX) <= 2 || abs(actual.maxX-requested.maxX) <= 2)
                        guard Self.fitsCrossSpan(actual.height,requested:area.height),
                              actual.width > requested.width+2,
                              movedAlongAxis || (anchored && abs(actual.width-spans[i]) <= 0.5)
                        else {
                            confirmed.remove(i)
                            continue
                        }
                        if actual.width <= available { reduced.insert(i) }
                    }
                } else {
                    write(i,slot(i,length:width))
                }
                wait()
                guard !cancelled(), let frame = read(i) else { return .rejected }
                var measured = axis.oriented(frame)
                // A redraw can change the apparent floor after the width changes.
                // Confirm the new value independently before trying a live edge.
                if !native, measured.width > available, abs(measured.width-spans[i]) > 0.5 {
                    guard !cancelled() else { return .rejected }
                    write(i,slot(i,length:width))
                    wait()
                    guard !cancelled(), let updated = read(i) else { return .rejected }
                    let settled = axis.oriented(updated)
                    if abs(settled.width-measured.width) <= 0.5 { spans[i] = settled.width }
                    measured = settled
                }
                guard Self.fitsCrossSpan(measured.height,requested:area.height) else { return .rejected }
                if native {
                    // A live drag may stop between the AX floor and the request.
                    // Wait for the final redraw before using its size for the partner.
                    wait()
                    guard !cancelled(), let final = read(i) else { return .rejected }
                    let settled = axis.oriented(final)
                    guard Self.fitsCrossSpan(settled.height,requested:area.height) else { return .rejected }
                    if settled.width > available && abs(settled.width-measured.width) > 0.5 {
                        wait()
                        guard !cancelled(), let check = read(i),
                              Geometry.approximately(check,final,tolerance:0.5) else { return .rejected }
                    }
                    if settled.width < spans[i] { reduced.insert(i) }
                    spans[i] = settled.width
                    measured = settled
                }
                if measured.width > available {
                    if abs(measured.width-spans[i]) <= 0.5 { confirmed.insert(i) }
                    else { confirmed.remove(i) }
                    continue
                }
                confirmed.remove(i)
                guard measured.width > 0 else { return .rejected }
                let space = min(gap,max(0,(available-measured.width).rounded(.down)))
                let partner = slot(other,length:area.width-measured.width-space)
                let current = [0,1].compactMap(read)
                if fitsFootprint(current,inward:2) { return .placed(current) }
                write(other,partner)
                wait()
                guard !cancelled() else { return .rejected }
                let frames = [0,1].compactMap(read)
                if accepts(frames) { return .placed(frames) }
            }
        }
        guard confirmed.count == 2, spans[0]+spans[1] > area.width else { return .rejected }
        return .constrained([0:minimumSize(for:spans[0]),1:minimumSize(for:spans[1])])
    }

    /// AX can return the requested size immediately and replace it on the next
    /// redraw. Always verify the settled pair before committing undo metadata.
    public func commit(origins: [CGRect], initial: [CGRect], read: (Int) -> CGRect?,
                       write: (Int,CGRect) -> Void, recover: (Int,CGRect) -> Void,
                       wait: () -> Void, edgeResize: ((Int,CGRect) -> Bool)? = nil,
                       cancelled: () -> Bool = { false }) -> Outcome {
        guard origins.count == 2, initial.count == 2 else { return .rejected }
        var targets = initial
        var limits: [Int:CGSize] = [:]
        func sample() -> [CGRect] { [0,1].compactMap(read) }

        for attempt in 0..<4 {
            guard !cancelled() else { return .rejected }
            var wrote = false
            for i in targets.indices {
                if let frame = read(i), Geometry.approximately(frame,targets[i],tolerance:0.49) { continue }
                write(i,targets[i])
                wrote = true
            }
            if attempt == 0, !wrote {
                let current = sample()
                if !cancelled(), matches(current,targets:targets) { return .placed(current) }
            }
            wait()
            guard !cancelled() else { return .rejected }
            let prior = sample()
            if matches(prior,targets:targets) { return .placed(prior) }
            for i in targets.indices where prior.count != 2 || !Geometry.approximately(prior[i],targets[i],tolerance:0.49) {
                recover(i,targets[i])
            }
            wait()
            guard !cancelled() else { return .rejected }
            let actual = sample()
            if accepts(actual) { return .placed(actual) }
            guard prior.count == 2, actual.count == 2 else {
                if attempt < 2 { continue }
                return .rejected
            }

            let next = measuredLimits(limits,origins:origins,targets:targets,prior:prior,actual:actual)
            if next != limits {
                limits = next
                guard let fitted = fit(limits) else {
                    return resolveConflict(limits,origins:origins,read:read,write:write,wait:wait,edgeResize:edgeResize,cancelled:cancelled)
                }
                targets = fitted
            } else if attempt == 0 {
                targets = retryTargets(initial:initial,actual:actual)
            } else if attempt >= 2 && prior == actual { return .rejected }
        }
        return .rejected
    }
}
