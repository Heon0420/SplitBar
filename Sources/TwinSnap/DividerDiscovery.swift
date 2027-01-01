import AppKit
import TwinSnapCore

/// Discovery uses one WindowServer snapshot. AppKit panels are updated separately.
struct DividerDiscovery {
    struct Entry {
        let window: ManagedWindow
        let frame: CGRect
        let displayID: CGDirectDisplayID
    }

    struct Segment {
        let key: String
        let link: DividerLink
        let center: CGFloat
        let length: CGFloat
        let pairOffset: CGFloat?
    }

    struct Junction {
        let key: String
        let vertical: DividerLink
        let horizontal: DividerLink
        let point: CGPoint
    }

    enum BlockerKind: Equatable {
        case ownWindow
        case floatingWindow
        case interleavedWindow
    }

    struct BlockedJunction {
        let vertical: DividerLink
        let horizontal: DividerLink
        let point: CGPoint
        let blocker: VisibleWindow
        let kind: BlockerKind
    }

    struct Diagnosis {
        let segments: [Segment]
        let junctions: [Junction]
        let blockedJunctions: [BlockedJunction]
        let autoHiddenJunctionKeys: Set<String>
        let unmatchedWindows: [VisibleWindow]
    }

    private struct Boundary {
        let key: String
        let link: DividerLink
        let center: CGFloat
        let pairOffset: CGFloat?
    }

    let settings: Preferences
    let visibleWindows: [VisibleWindow]
    let frames: [UUID:CGRect]
    private let windowsByDisplay: [CGDirectDisplayID:[Entry]]
    private let maximumGap: CGFloat

    init(entries: [Entry], settings: Preferences, visibleWindows: [VisibleWindow]) {
        self.settings = settings
        self.visibleWindows = visibleWindows
        frames = Dictionary(uniqueKeysWithValues:entries.map { ($0.window.id,$0.frame) })
        windowsByDisplay = Dictionary(grouping:entries,by:\.displayID)
        maximumGap = PairBoundary.maximumGap(configured:settings.gap)
    }

    func detect() -> (segments: [Segment], junctions: [Junction]) {
        let diagnostics = CommandLine.arguments.contains("--diagnose-dividers")
        let result = diagnose(collectDetails:diagnostics)
        if diagnostics {
            let blockers = result.blockedJunctions.map { "\($0.kind) pid=\($0.blocker.pid) layer=\($0.blocker.layer)" }
            NSLog("SplitBar divider diagnostics: junctions=%d, blockers=%@, autoHideEligible=%d, unmatchedWindows=%d",
                  result.junctions.count-result.blockedJunctions.count,blockers.joined(separator:", "),result.autoHiddenJunctionKeys.count,
                  result.unmatchedWindows.count)
        }
        return (result.segments,result.junctions)
    }

    private func diagnose(collectDetails: Bool) -> Diagnosis {
        var segments: [Segment] = []
        var junctions: [Junction] = []
        var blockedJunctions: [BlockedJunction] = []
        var autoHiddenJunctionKeys = Set<String>()
        for entries in windowsByDisplay.values {
            let ordered = entries.sorted { $0.window.id.uuidString < $1.window.id.uuidString }
            let bounds = boundaries(ordered)
            var intersections: [String:[CGFloat]] = [:]
            if settings.multiWindowResize {
                let vertical = bounds.filter { $0.link.axis == .sideBySide }
                let horizontal = bounds.filter { $0.link.axis == .stacked }
                for x in vertical {
                    for y in horizontal where x.pairOffset == nil || y.pairOffset == nil {
                        guard let point = x.link.intersection(with:y.link,tolerance:maximumGap/2+4) else { continue }
                        let participants = x.link.windows + y.link.windows
                        if settings.junctionVisible, Set(participants.map(\.id)).count <= 3 {
                            let key = x.key + "|" + y.key
                            junctions.append(Junction(key:key,vertical:x.link,horizontal:y.link,point:point))
                            if collectDetails {
                                if let blocker = Self.coveringWindow(at:point,by:visibleWindows,participants:participants) {
                                    let kind: BlockerKind = blocker.pid == getpid()
                                        ? .ownWindow
                                        : (blocker.layer > 0 ? .floatingWindow : .interleavedWindow)
                                    blockedJunctions.append(BlockedJunction(
                                        vertical:x.link,horizontal:y.link,point:point,blocker:blocker,kind:kind
                                    ))
                                } else if settings.autoHideAll ||
                                    participants.contains(where: { settings.autoHideApps.contains($0.bundleID) }) {
                                    autoHiddenJunctionKeys.insert(key)
                                }
                            }
                        }
                        intersections[x.key,default:[]].append(point.y)
                        intersections[y.key,default:[]].append(point.x)
                    }
                }
            }
            for boundary in bounds {
                let link = boundary.link
                let cuts = intersections[boundary.key,default:[]]
                if let offset = boundary.pairOffset, cuts.isEmpty {
                    segments.append(Segment(key:boundary.key,link:link,center:boundary.center,length:0,pairOffset:offset))
                    continue
                }
                let arms = LinkedDivider.handlePositions(in:link.cross,junctions:cuts,preferredLength:settings.handleHeight) { _,_ in true }
                for (index,arm) in arms.enumerated() {
                    if boundary.pairOffset == nil, let local = localSegment(on:link,at:arm.center,length:arm.length) {
                        segments.append(local)
                        continue
                    }
                    // Staggered rows can meet in the middle of a tile. A two-window
                    // resize there would leave an overlap. Its junctions own that edge.
                    if link.leading.count > 1 && link.trailing.count > 1 { continue }
                    let key = arms.count == 1 ? boundary.key : boundary.key+"#"+String(index)
                    let pairOffset = boundary.pairOffset.map { _ in arm.center-(link.cross.lowerBound+link.cross.upperBound)/2 }
                    segments.append(Segment(key:key,link:link,center:arm.center,length:arm.length,pairOffset:pairOffset))
                }
            }
        }
        let matchedIDs: Set<CGWindowID> = collectDetails
            ? Set(windowsByDisplay.values.flatMap { $0.compactMap(\.window.windowServerID) })
            : []
        let unmatchedWindows = collectDetails ? visibleWindows.filter { item in
            item.layer == 0 && item.pid != getpid() && !matchedIDs.contains(item.id)
        } : []
        return Diagnosis(
            segments:segments,junctions:junctions,blockedJunctions:blockedJunctions,
            autoHiddenJunctionKeys:autoHiddenJunctionKeys,unmatchedWindows:unmatchedWindows
        )
    }

    /// An aligned pair owns its complete edge. A T with one spanning window
    /// still needs the shared link so that resizing does not overlap its neighbor.
    private func localSegment(on link: DividerLink, at center: CGFloat, length: CGFloat) -> Segment? {
        func crossesHandle(_ window: ManagedWindow) -> Bool {
            guard let frame = frames[window.id] else { return false }
            let rect = link.axis.oriented(frame)
            return rect.minY <= center && center < rect.maxY
        }
        guard let first = link.leading.first(where:crossesHandle),
              let second = link.trailing.first(where:crossesHandle),
              let a = frames[first.id], let b = frames[second.id],
              let edge = link.axis.boundary(a,b,maximumGap:maximumGap) else { return nil }
        let cross = (edge.center-edge.extent/2)...(edge.center+edge.extent/2)
        let position = (link.axis.oriented(a).maxX+link.axis.oriented(b).minX)/2
        let pair = DividerLink(axis:link.axis,leading:[first],trailing:[second],position:position,cross:cross)
        return Segment(key:Self.key(pair),link:pair,center:center,length:length,pairOffset:center-edge.center)
    }

    private func boundaries(_ entries: [Entry]) -> [Boundary] {
        let rects = entries.map(\.frame)
        var result: [Boundary] = []
        for axis in PairAxis.allCases {
            let connected = settings.multiWindowResize
                ? LinkedDivider.detect(in:rects,axis:axis,maximumGap:maximumGap) { _,_,_,_ in true } : []
            var groupedEdges = Set<Int>()
            for boundary in connected {
                let link = DividerLink(axis:axis,leading:boundary.leading.map { entries[$0].window },
                                       trailing:boundary.trailing.map { entries[$0].window },
                                       position:boundary.position,cross:boundary.cross)
                result.append(Boundary(key:Self.key(link),link:link,center:(link.cross.lowerBound+link.cross.upperBound)/2,pairOffset:nil))
                for i in boundary.leading {
                    for j in boundary.trailing { groupedEdges.insert(i*entries.count+j) }
                }
            }
            for (i,first) in entries.enumerated() {
                for (j,second) in entries.enumerated() where i != j && !groupedEdges.contains(i*entries.count+j) {
                    guard let boundary = axis.boundary(first.frame,second.frame,maximumGap:maximumGap),
                          boundary.handleLength(preferred:settings.handleHeight) > 0 else { continue }
                    let center = boundary.center
                    let a = axis.oriented(first.frame), b = axis.oriented(second.frame)
                    let cross = (boundary.center-boundary.extent/2)...(boundary.center+boundary.extent/2)
                    let link = DividerLink(axis:axis,leading:[first.window],trailing:[second.window],
                                           position:(a.maxX+b.minX)/2,cross:cross)
                    result.append(Boundary(key:Self.key(link),link:link,center:center,pairOffset:center-boundary.center))
                }
            }
        }
        return result
    }

    static func coveringWindow(at point: CGPoint, by windows: [VisibleWindow], participants: [ManagedWindow]) -> VisibleWindow? {
        coveringWindow(in:CGRect(x:point.x-3,y:point.y-3,width:6,height:6),by:windows,participants:participants)
    }

    static func coveringWindow(in rect: CGRect, by windows: [VisibleWindow], participants: [ManagedWindow]) -> VisibleWindow? {
        let ids = Set(participants.compactMap(\.windowServerID))
        guard let lowestTile = windows.lastIndex(where:{ ids.contains($0.id) }) else { return nil }
        // A window behind the tiles can show through the gap but cannot cover the handle.
        return windows[..<lowestTile].first { !ids.contains($0.id) && $0.rect.intersects(rect) }
    }

    func isExposed(_ window: ManagedWindow, at point: CGPoint, fallback: CGRect? = nil) -> Bool {
        guard let top = visibleWindows.first(where:{ $0.rect.contains(point) }),
              top.pid == window.pid else { return false }
        if top.id == window.windowServerID { return true }
        return (frames[window.id] ?? fallback).map { Geometry.approximately(top.rect,$0,tolerance:5) } ?? false
    }

    static func key(_ link: DividerLink) -> String {
        link.axis.rawValue + link.leading.map { $0.id.uuidString }.sorted().joined()
            + ":" + link.trailing.map { $0.id.uuidString }.sorted().joined()
    }
}
