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
        var segments: [Segment] = []
        var junctions: [Junction] = []
        for entries in windowsByDisplay.values {
            let bounds = boundaries(entries.sorted { $0.window.id.uuidString < $1.window.id.uuidString })
            var intersections: [String:[CGFloat]] = [:]
            if settings.multiWindowResize {
                let vertical = bounds.filter { $0.link.axis == .sideBySide }
                let horizontal = bounds.filter { $0.link.axis == .stacked }
                for x in vertical {
                    for y in horizontal where x.pairOffset == nil || y.pairOffset == nil {
                        guard let point = x.link.intersection(with:y.link,tolerance:maximumGap/2+4) else { continue }
                        if settings.junctionVisible, Set((x.link.windows+y.link.windows).map(\.id)).count <= 3,
                           !Self.junctionIsCovered(at:point,by:visibleWindows,participants:x.link.windows+y.link.windows) {
                            junctions.append(Junction(key:x.key+"|"+y.key,vertical:x.link,horizontal:y.link,point:point))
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
                let arms = LinkedDivider.handlePositions(in:link.cross,junctions:cuts,preferredLength:settings.handleHeight) {
                    exposed(link,cross:$0,length:$1)
                }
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
        return (segments,junctions)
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
                ? LinkedDivider.detect(in:rects,axis:axis,maximumGap:maximumGap) { i,j,a,b in
                    isExposed(entries[i].window,at:a) && isExposed(entries[j].window,at:b)
                } : []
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
                          let center = boundary.handleCenter(length:boundary.handleLength(preferred:settings.handleHeight),
                                                            exposed:{ isExposed(first.window,at:$0) && isExposed(second.window,at:$1) }) else { continue }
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

    static func junctionIsCovered(at point: CGPoint, by windows: [VisibleWindow], participants: [ManagedWindow]) -> Bool {
        let ids = Set(participants.compactMap(\.windowServerID))
        guard let lowestTile = windows.lastIndex(where:{ ids.contains($0.id) }) else { return false }
        // A window behind the tiles can show through the gap but cannot cover the handle.
        let dot = CGRect(x:point.x-3,y:point.y-3,width:6,height:6)
        return windows[..<lowestTile].contains { !ids.contains($0.id) && $0.rect.intersects(dot) }
    }

    func isExposed(_ window: ManagedWindow, at point: CGPoint, fallback: CGRect? = nil) -> Bool {
        guard let top = visibleWindows.first(where:{ $0.rect.contains(point) }),
              top.pid == window.pid else { return false }
        if top.id == window.windowServerID { return true }
        return (frames[window.id] ?? fallback).map { Geometry.approximately(top.rect,$0,tolerance:5) } ?? false
    }

    private func exposed(_ link: DividerLink, cross: CGFloat, length: CGFloat) -> Bool {
        [cross,cross-length/2+2,cross+length/2-2].allSatisfy { cross in
            [(true,link.leading),(false,link.trailing)].allSatisfy { isLeading, side in
                side.contains { window in
                    guard let frame = frames[window.id] else { return false }
                    let rect = link.axis.oriented(frame)
                    guard rect.minY <= cross, cross < rect.maxY else { return false }
                    let x = isLeading ? rect.maxX-10 : rect.minX+10
                    return isExposed(window,at:link.axis.oriented(CGPoint(x:x,y:cross)))
                }
            }
        }
    }

    static func key(_ link: DividerLink) -> String {
        link.axis.rawValue + link.leading.map { $0.id.uuidString }.sorted().joined()
            + ":" + link.trailing.map { $0.id.uuidString }.sorted().joined()
    }
}
