import CoreGraphics
#if !STANDALONE_TEST
import XCTest
@testable import TwinSnapCore
#else
import Foundation
class XCTestCase {}
var failures = 0
var assertions = 0
func XCTAssertTrue(_ value: Bool, _ message: String = "", file: StaticString = #file, line: UInt = #line) { assertions += 1; if !value { failures += 1; print("FAIL \(file):\(line) \(message)") } }
func XCTAssertFalse(_ value: Bool, _ message: String = "", file: StaticString = #file, line: UInt = #line) { XCTAssertTrue(!value,message,file:file,line:line) }
func XCTAssertEqual<T: Equatable>(_ a: T,_ b: T,_ message: String = "", file: StaticString = #file, line: UInt = #line) { XCTAssertTrue(a == b,"\(message) \(a) != \(b)",file:file,line:line) }
func XCTAssertGreaterThanOrEqual<T: Comparable>(_ a:T,_ b:T,file:StaticString = #file,line:UInt = #line) { XCTAssertTrue(a >= b,file:file,line:line) }
func XCTAssertNil<T>(_ a:T?,file:StaticString = #file,line:UInt = #line) { XCTAssertTrue(a == nil,file:file,line:line) }
#endif

final class GeometryTests: XCTestCase {
    let screen = CGRect(x:0,y:25,width:1512,height:920)
    func testGrowthAtDockAcceptsOnlyOnePointOfOuterTrim() {
        for axis in PairAxis.allCases {
            let before = [CGRect(x:30,y:0,width:787,height:1092),
                          CGRect(x:818,y:0,width:317,height:1092)].map(axis.oriented)
            let targets = [CGRect(x:30,y:0,width:707,height:1092),
                           CGRect(x:738,y:0,width:397,height:1092)].map(axis.oriented)
            for trim: CGFloat in [1,2] {
                var live = before
                let outcome = DividerStep.apply(previous:before,targets:targets,read:{ live[$0] },
                    size:{ i,size in
                        live[i].size = size
                        if i == 1 && size == targets[i].size {
                            var rect = axis.oriented(live[i])
                            rect.size.width -= trim
                            live[i] = axis.oriented(rect)
                        }
                    },move:{ live[$0].origin = $1 },settle:{})
                if trim == 1 {
                    XCTAssertEqual(outcome,.accepted(live))
                    XCTAssertEqual(axis.oriented(live[1]).width,396)
                    XCTAssertEqual(axis.oriented(live[1]).minX-axis.oriented(live[0]).maxX,1)
                } else {
                    XCTAssertEqual(live,before)
                    XCTAssertEqual(outcome,.blocked(1,.zero))
                }
            }
        }
    }

    func testGrowthAtLeadingEdgeReturnPathAndRejectDividerShiftOrOverlap() {
        for axis in PairAxis.allCases {
            let before = [CGRect(x:30,y:0,width:317,height:1092),
                          CGRect(x:348,y:0,width:787,height:1092)].map(axis.oriented)
            let expanded = [CGRect(x:30,y:0,width:397,height:1092),
                            CGRect(x:428,y:0,width:707,height:1092)].map(axis.oriented)
            // 1. Leading outer edge (e.g. left Dock / top menu bar) trims 1pt inward; divider stays put.
            var live = before
            let grow = DividerStep.apply(previous:before,targets:expanded,read:{ live[$0] },
                size:{ i,size in
                    live[i].size = size
                    if i == 0 && size == expanded[i].size {
                        var rect = axis.oriented(live[i])
                        rect.origin.x += 1
                        rect.size.width -= 1
                        live[i] = axis.oriented(rect)
                    }
                },move:{ live[$0].origin = $1 },settle:{})
            XCTAssertEqual(grow,.accepted(live))
            XCTAssertEqual(axis.oriented(live[0]).width,396)
            XCTAssertEqual(axis.oriented(live[1]).minX-axis.oriented(live[0]).maxX,1)
            XCTAssertFalse(live[0].intersects(live[1]))

            // 2. Return path back to the original split succeeds cleanly.
            let settled = live
            let back = DividerStep.apply(previous:settled,targets:before,read:{ live[$0] },
                size:{ live[$0].size = $1 },move:{ live[$0].origin = $1 },settle:{})
            XCTAssertEqual(back,.accepted(before))
            XCTAssertEqual(live,before)

            // 3. Displacing the divider edge or overlapping the neighbor is rejected.
            for shiftDivider in [false,true] {
                live = before
                let invalid = DividerStep.apply(previous:before,targets:expanded,read:{ live[$0] },
                    size:{ i,size in
                        live[i].size = size
                        if i == 0 && size == expanded[i].size {
                            var rect = axis.oriented(live[i])
                            if shiftDivider {
                                // Outer edge stays at 30, divider edge shifts to 426 (1pt trim on divider side).
                                rect.size.width -= 1
                            } else {
                                // Window overlaps neighbor at x=428.
                                rect.size.width += 2
                            }
                            live[i] = axis.oriented(rect)
                        }
                    },move:{ live[$0].origin = $1 },settle:{})
                XCTAssertEqual(invalid,.blocked(0,.zero))
                XCTAssertEqual(live,before)
            }
        }

        // 4. Rollback moves a shifted neighbor back before expanding its width against screen bounds.
        let pair = [CGRect(x:0,y:0,width:500,height:800),CGRect(x:502,y:0,width:500,height:800)]
        let next = [CGRect(x:0,y:0,width:620,height:800),CGRect(x:622,y:0,width:380,height:800)]
        var state = pair
        let rolledBack = DividerStep.apply(previous:pair,targets:next,read:{ state[$0] },
            size:{ i,size in if !(i == 0 && size.width > 500) { state[i].size = CGSize(width:min(size.width,1002-state[i].minX),height:size.height) } },
            move:{ state[$0].origin = $1 },settle:{})
        XCTAssertEqual(rolledBack,.blocked(0,.zero))
        XCTAssertEqual(state,pair)
    }

    func testDiagonalDragChecksTheIntermediateSizeBeforeAnyWrite() {
        for axis in PairAxis.allCases {
            func size(_ width: CGFloat,_ height: CGFloat) -> CGSize {
                axis.oriented(CGRect(x:0,y:0,width:width,height:height)).size
            }
            let floor = size(0,536), small = size(1326,511)
            XCTAssertTrue(DividerStep.requiresEdge(from:small,to:size(1240,599),floor:floor))
            XCTAssertTrue(DividerStep.requiresEdge(from:small,to:size(1400,511),floor:floor))
            XCTAssertFalse(DividerStep.requiresEdge(from:small,to:size(1326,600),floor:floor))
            XCTAssertFalse(DividerStep.requiresEdge(from:small,to:small,floor:floor))
            XCTAssertFalse(DividerStep.requiresEdge(from:size(1326,536),to:size(1240,599),floor:floor))
        }
    }

    func testDragAtMinimumNeverMovesTheRejectedWindowOrItsNeighbours() {
        for axis in PairAxis.allCases {
            let original = [CGRect(x:0,y:0,width:600,height:800),CGRect(x:602,y:0,width:500,height:800)].map(axis.oriented)
            let targets = [CGRect(x:0,y:0,width:720,height:800),CGRect(x:722,y:0,width:380,height:800)].map(axis.oriented)
            var writes = [Int]()
            let result = DividerStep.apply(previous:original,targets:targets,read:{ original[$0] },
                size:{ i,_ in writes.append(i) },move:{ _,_ in XCTAssertTrue(false,"No position changes at limit") },settle:{})
            XCTAssertEqual(result,.blocked(1,axis.oriented(CGRect(x:0,y:0,width:500,height:0)).size))
            XCTAssertEqual(writes,[1])
        }
    }

    func testJunctionRejectionRestoresLastSplitInsteadOfRetryingOneAxis() {
        let before = [CGRect(x:0,y:0,width:740,height:900),CGRect(x:742,y:0,width:600,height:400),
                      CGRect(x:742,y:402,width:600,height:498)]
        let target = [CGRect(x:0,y:0,width:820,height:900),CGRect(x:822,y:0,width:520,height:500),
                      CGRect(x:822,y:502,width:520,height:398)]
        var frames = before
        let result = DividerStep.apply(previous:before,targets:target,read:{ frames[$0] },size:{ i,size in
            frames[i].size = size
            if i == 2 { frames[i].size.height = max(size.height,460) }
        },move:{ _,_ in XCTAssertTrue(false,"No early moves") },settle:{})
        XCTAssertEqual(result,.blocked(2,CGSize(width:0,height:460)))
        XCTAssertEqual(frames,before)
    }

    func testDragDetectsFailedRollbackAndDelayedResponses() {
        let before = [CGRect(x:0,y:0,width:600,height:510),CGRect(x:602,y:0,width:600,height:510)]
        let target = [CGRect(x:0,y:0,width:640,height:510),CGRect(x:642,y:0,width:560,height:510)]
        var frames = before
        let failed = DividerStep.apply(previous:before,targets:target,read:{ frames[$0] },size:{ i,size in
            frames[i].size = CGSize(width:size.width,height:536)
        },move:{_,_ in XCTAssertTrue(false)},settle:{})
        XCTAssertEqual(failed,.needsRepair(1))
        XCTAssertEqual(frames[0],before[0])
        frames = before
        var pending = before
        let ok = DividerStep.apply(previous:before,targets:target,read:{ frames[$0] },
            size:{ pending[$0].size = $1 },move:{ pending[$0].origin = $1 },settle:{ frames = pending })
        XCTAssertEqual(ok,.accepted(target))
        XCTAssertEqual(frames,target)
        let adjacent = [target[0],target[1].offsetBy(dx:-2,dy:0)]
        frames = adjacent
        frames[0].size.width += 0.5
        XCTAssertFalse(DividerStep.matches(frames,adjacent))
    }

    func testDragSamplerDropsStalePositionsAndFlushesMouseUp() {
        var samples = DragSampler<Int>()
        samples.submit(1)
        XCTAssertEqual(samples.take(),1)
        samples.submit(2)
        samples.refresh()
        samples.refresh()
        samples.submit(3)
        XCTAssertNil(samples.take())
        samples.completed()
        XCTAssertEqual(samples.take(),3)
        samples.completed()
        samples.submit(4)
        XCTAssertNil(samples.take())
        XCTAssertEqual(samples.finish(cancel:false),4)
        XCTAssertNil(samples.take())
        samples.submit(5)
        XCTAssertEqual(samples.take(),5)
        samples.submit(6)
        XCTAssertNil(samples.finish(cancel:true))
        samples.refresh()
        XCTAssertNil(samples.take())
        samples.submit(7)
        XCTAssertEqual(samples.take(),7)
    }

    func testGroupLayoutsStopAtThreeWindows() {
        XCTAssertEqual(GroupLayout.allCases.map(\.windowCount),[2,3,3])
        XCTAssertNil(GroupLayout(rawValue:"equalQuadrants"))
    }

    func testTThirdsAndAutomaticFallbackRespectAppMinimums() {
        let area = CGRect(x:-1200,y:30,width:1800,height:1000)
        let slots = GroupLayout.tiledThirds.slotFrames(in:area,gap:2,margin:10)
        XCTAssertEqual(slots.count,3)
        XCTAssertEqual(slots[0].height,980)
        XCTAssertEqual(slots[1].minX,slots[2].minX)
        XCTAssertEqual(slots[1].maxY+2,slots[2].minY)
        let equal = GroupLayout.equalThirds.slotFrames(in:area,gap:2,margin:10)
        let minima = [0:CGSize(width:1000,height:650),1:CGSize(width:450,height:300),2:CGSize(width:450,height:300)]
        let fitting = GroupLayout.Fitting(targets:equal,gap:2,knownMinimums:minima)
        XCTAssertNil(GroupLayout.fitTargets(equal,minimumSizes:minima,gap:2))
        let fitted = fitting.targets!
        XCTAssertEqual(fitted.count,3)
        for i in fitted.indices {
            XCTAssertTrue(area.insetBy(dx:9,dy:9).contains(fitted[i]))
            XCTAssertTrue(fitted[i].width >= minima[i]!.width)
            XCTAssertTrue(fitted[i].height >= minima[i]!.height)
            for j in fitted.indices where j != i { XCTAssertFalse(fitted[i].intersects(fitted[j])) }
        }
        XCTAssertTrue(fitted[0].height > fitted[1].height)
        let impossible = Dictionary(uniqueKeysWithValues:(0..<3).map { ($0,CGSize(width:1500,height:800)) })
        XCTAssertNil(GroupLayout.Fitting(targets:equal,gap:2,knownMinimums:impossible).targets)
    }

    func testTThirdsTryFullWidthAndRejectImpossibleMinimums() {
        let area = CGRect(x:0,y:30,width:1800,height:1000)
        let slots = GroupLayout.tiledThirds.slotFrames(in:area,gap:2,margin:0)
        let minima = [0:CGSize(width:1300,height:300),1:CGSize(width:800,height:400),2:CGSize(width:800,height:400)]
        let fitted = GroupLayout.Fitting(targets:slots,gap:2,knownMinimums:minima).targets!
        XCTAssertEqual(fitted[0].width,area.width)
        XCTAssertEqual(fitted[1].minY,fitted[2].minY)
        XCTAssertTrue(fitted[0].maxY < fitted[1].minY)
        XCTAssertTrue(fitted[1].maxX < fitted[2].minX)
    }

    func testTFittingPreservesSelectedTopAndBottomWindows() {
        let area = CGRect(x:0,y:30,width:1800,height:1000)
        let slots = GroupLayout.tiledThirds.slotFrames(in:area,gap:2,margin:0)
        let shuffled = [slots[2],slots[0],slots[1]]
        let result = GroupLayout.Fitting(targets:shuffled,gap:2,
            knownMinimums:[1:CGSize(width:1000,height:300)]).targets!
        XCTAssertEqual(result[1].height,area.height)
        XCTAssertTrue(result[2].maxY < result[0].minY)
        XCTAssertEqual(result[0].minX,result[2].minX)
    }

    func testTallWindowsFallbackFromTToThreeColumns() {
        let area = CGRect(x:-1800,y:30,width:1800,height:1000)
        let requested = GroupLayout.tiledThirds.slotFrames(in:area,gap:6,margin:12)
        var fitting = GroupLayout.Fitting(targets:requested,gap:6,
                                          knownMinimums:[0:CGSize(width:550,height:610)])
        let tooTall = [1,2].map { index in
            GroupLayout.Mismatch(index:index,actual:CGRect(origin:requested[index].origin,
                                                           size:CGSize(width:550,height:610)))
        }
        let alternate = fitting.retry(after:tooTall,requested:requested)!
        XCTAssertFalse(GroupLayout.isTLayout(alternate))
        XCTAssertEqual(alternate.count,3)
        XCTAssertEqual(alternate.map(\.height),[976,976,976])
        XCTAssertEqual(alternate[0].maxX+6,alternate[1].minX)
        XCTAssertEqual(alternate[1].maxX+6,alternate[2].minX)
        XCTAssertEqual(alternate.reduce(CGRect.null) { $0.union($1) },area.insetBy(dx:12,dy:12))
        XCTAssertNil(fitting.retry(after:[],requested:alternate))
    }

    func testThreeColumnRejectionWithoutMinimumTriesTOnce() {
        let requested = GroupLayout.equalThirds.slotFrames(in:screen,gap:2,margin:0)
        var fitting = GroupLayout.Fitting(targets:requested,gap:2,knownMinimums:[:])
        let alternate = fitting.retry(after:[],requested:requested)!
        XCTAssertTrue(GroupLayout.isTLayout(alternate))
        XCTAssertNil(fitting.retry(after:[],requested:alternate))
    }

    func testContinuousDragReadsOnlyToConfirmNewFrames() {
        for axis in [PairAxis.sideBySide, .stacked] {
            let leading = axis.oriented(CGRect(x:0,y:0,width:500,height:700))
            let trailing = axis.oriented(CGRect(x:500,y:0,width:500,height:700))
            var frames = [leading, trailing]
            var limits = PairTransaction.Limits()
            var reads = [0, 0]
            let resized = PairTransaction.apply(outer:leading.union(trailing),divider:580,gap:0,
                leftMin:160,rightMin:160,axis:axis,limits:&limits,previous:(leading,trailing),
                read:{ index in reads[index] += 1; return frames[index] },
                write:{ index, target in frames[index] = target; return true })
            XCTAssertTrue(resized)
            XCTAssertEqual(reads, [1, 1])
            XCTAssertEqual(axis.oriented(frames[0]).width, 580)
            XCTAssertEqual(axis.oriented(frames[1]).width, 420)
        }
    }

    func testDelayedAXResizeDoesNotPoisonDragMinimum() {
        let outer = CGRect(x:0,y:0,width:1202,height:600)
        let a = CGRect(x:0,y:0,width:600,height:600)
        let b = CGRect(x:602,y:0,width:600,height:600)
        var windows = [a,b]
        var limits = PairTransaction.Limits()
        var accept = false
        let read: (Int) -> CGRect? = { windows[$0] }
        let write: (Int,CGRect) -> Bool = { index,frame in
            if accept { windows[index] = frame }
            return false  // Some AX setters report failure even when they apply the frame.
        }
        let shrink: (Int,CGSize) -> Void = { _,_ in } // Delayed size-only write.
        XCTAssertFalse(PairTransaction.apply(outer:outer,divider:480,gap:2,leftMin:160,rightMin:160,
                                             axis:.sideBySide,limits:&limits,read:read,write:write,shrink:shrink))
        XCTAssertEqual(limits.leading,0)
        XCTAssertEqual(windows,[a,b])
        accept = true
        XCTAssertTrue(PairTransaction.apply(outer:outer,divider:450,gap:2,leftMin:160,rightMin:160,
                                            axis:.sideBySide,limits:&limits,read:read,write:write,shrink:shrink))
        XCTAssertEqual(windows[0].width,449)
        XCTAssertEqual(windows[1].maxX,outer.maxX)
        XCTAssertEqual(limits.leading,0)
    }

    func testDividerToolbarAppearsAboveHandleOnNegativeDisplay() {
        let bounds = CGRect(x:-1200,y:24,width:1200,height:760)
        let center = CGRect(x:-620,y:370,width:24,height:60)
        let frame = Geometry.dividerToolbarFrame(around:center,in:bounds,size:CGSize(width:236,height:29))
        XCTAssertEqual(frame?.midX,center.midX)
        XCTAssertEqual(frame?.maxY,center.minY-5)
    }

    func testRotationEdgeGeometryOnBothAxesAndNegativeDisplays() {
        for axis in PairAxis.allCases {
            let bounds = axis.oriented(CGRect(x:-1000,y:-200,width:1000,height:800))
            for trailing in [false,true] {
                let target = axis.oriented(CGRect(x:trailing ? -450 : -1000,y:-200,width:450,height:800))
                let current = axis.oriented(CGRect(x:-1000,y:-200,width:520,height:800))
                guard let plan = EdgeResizePlan(axis:axis,trailing:trailing,current:current,target:target,bounds:bounds)
                else { XCTAssertTrue(false); continue }
                XCTAssertTrue(plan.anchor.contains(plan.edge))
                XCTAssertTrue(plan.path.allSatisfy { bounds.contains($0) })
                let steps = ([plan.edge]+plan.path).map { axis.oriented($0).x }
                XCTAssertEqual(steps,trailing ? steps.sorted() : steps.sorted(by:>))
                XCTAssertNil(EdgeResizePlan(axis:axis,trailing:trailing,current:target,target:target,bounds:bounds))
                XCTAssertNil(EdgeResizePlan(axis:axis,trailing:trailing,current:current,target:target,bounds:.zero))
            }
        }
    }

    func testRotationSettledSizesAndUnavailableEdges() {
        for axis in PairAxis.allCases {
            let targets = [CGRect(x:0,y:0,width:500,height:800),CGRect(x:500,y:0,width:500,height:800)].map(axis.oriented)
            let origins = [CGRect(x:0,y:0,width:1000,height:400),CGRect(x:0,y:400,width:1000,height:400)].map(axis.oriented)
            let plan = Rotation(axis:axis,targets:targets)
            for responsive in [-1,0,1] {
                var state = origins
                var pending = Set<Int>()
                func write(_ i:Int, _ target:CGRect) { state[i] = target; pending.insert(i) }
                let outcome = plan.commit(origins:origins,initial:targets,read:{ state[$0] },write:write,recover:write,wait:{
                    for i in pending {
                        var frame = axis.oriented(state[i])
                        frame.size.width = max(520,frame.width)
                        state[i] = axis.oriented(frame)
                    }
                    pending.removeAll()
                },edgeResize:{ i,target in
                    guard i == responsive else { return false }
                    state[i] = target
                    return true
                })
                if responsive < 0 {
                    let minimum = axis.oriented(CGRect(x:0,y:0,width:520,height:0)).size
                    XCTAssertEqual(outcome,.constrained([0:minimum,1:minimum]))
                }
                else {
                    XCTAssertEqual(outcome,.placed(state))
                    XCTAssertTrue(plan.accepts(state))
                }
            }
            let result = plan.commit(origins:origins,initial:targets,read:{ origins[$0] },
                write:{ _,_ in XCTAssertTrue(false) },recover:{ _,_ in XCTAssertTrue(false) },
                wait:{},edgeResize:{ _,_ in XCTAssertTrue(false); return false },cancelled:{ true })
            XCTAssertEqual(result,.rejected)
        }
    }

    func testRotationPartialEdgeUsesActualSizesAndLastRedraw() {
        for height in [CGFloat(1014),1084,1090,1107] {
            let originals = [CGRect(x:0,y:0,width:854,height:height),CGRect(x:856,y:0,width:854,height:height)]
            let half = floor((height-2)/2)
            let targets = [CGRect(x:0,y:0,width:1710,height:half),CGRect(x:0,y:half+2,width:1710,height:height-half-2)]
            let plan = Rotation(axis:.stacked,targets:targets)
            var state = originals
            var pending: CGRect?
            var ticks = 0
            func apply(_ i:Int,_ f:CGRect) {
                state[i] = f
                state[i].size.height = max(i == 0 ? 600 : 536,f.height)
            }
            let result = plan.commit(origins:originals,initial:targets,read:{ state[$0] },
                write:apply,recover:apply,wait:{
                    ticks += 1
                    if let pending, ticks == 2 { state[1] = pending }
                },edgeResize:{ i,f in
                    if i == 1 {
                        ticks = 0
                        let span = max(484,f.height)
                        pending = CGRect(x:0,y:height-span,width:1710,height:span)
                    }
                    return true
                })
            if height < 1088 {
                XCTAssertEqual(result,.constrained([0:CGSize(width:0,height:600),1:CGSize(width:0,height:536)]))
            } else {
                XCTAssertEqual(result,.placed(state))
                XCTAssertTrue(plan.accepts(state))
            }
        }
    }

    func testRotationReconfirmsChangedFloorBeforeUsingEdge() {
        let originals = [CGRect(x:0,y:0,width:600,height:1107),CGRect(x:602,y:0,width:600,height:1107)]
        let targets = [CGRect(x:0,y:0,width:1202,height:553),CGRect(x:0,y:555,width:1202,height:552)]
        let plan = Rotation(axis:.stacked,targets:targets)
        var state = originals
        var smallRequests = 0
        func apply(_ i: Int, _ target: CGRect) {
            state[i] = target
            if i == 0 { state[i].size.height = max(600,target.height) }
            else if target.height < 536 {
                smallRequests += 1
                state[i].size.height = smallRequests <= 2 ? 536 : 547
            }
        }
        let result = plan.commit(origins:originals,initial:targets,read:{ state[$0] },
            write:apply,recover:apply,wait:{},edgeResize:{ i,f in
                XCTAssertTrue(smallRequests >= 4)
                XCTAssertEqual(i,1)
                state[i] = f
                return true
            })
        XCTAssertEqual(result,.placed(state))
        XCTAssertTrue(plan.accepts(state))
        XCTAssertEqual(state[1].height,507)
        XCTAssertEqual(state[1].minY-state[0].maxY,0)
    }

    func testRotationRechecksTransient536BeforeDeclaringConflict() {
        let original = [CGRect(x:0,y:30,width:1193,height:1103),CGRect(x:1194,y:30,width:934,height:1103)]
        let targets = [CGRect(x:0,y:30,width:2128,height:619),CGRect(x:0,y:650,width:2128,height:483)]
        let plan = Rotation(axis:.stacked,targets:targets)
        for temporary in [true,false] {
            var state = original
            var attempts = 0
            var edgeCount = 0
            func apply(_ i: Int, _ target: CGRect) {
                state[i] = target
                if i == 0 { state[i].size.height = max(600,target.height) }
                else if target.height < 536 {
                    attempts += 1
                    if !temporary || attempts <= 2 { state[i].size.height = 536 }
                }
            }
            let result = plan.commit(origins:original,initial:targets,read:{ state[$0] },
                write:apply,recover:apply,wait:{},edgeResize:{ i,f in
                    guard i == 1 else { return false }
                    edgeCount += 1
                    state[i] = f
                    return true
                })
            XCTAssertEqual(result,.placed(state))
            XCTAssertTrue(plan.accepts(state))
            XCTAssertEqual(edgeCount,temporary ? 0 : 1)
            XCTAssertEqual(state[0].height,temporary ? 600 : 614)
            XCTAssertEqual(state[1].height,temporary ? 502 : 488)
        }
    }

    func testRotationAdaptsToClampsAndRejectsOverlapOnBothAxes() {
        for axis in PairAxis.allCases {
            let initial = [CGRect(x:-1000,y:30,width:495,height:1200),
                           CGRect(x:-495,y:30,width:495,height:1200)].map(axis.oriented)
            let original = [CGRect(x:-1000,y:30,width:1000,height:595),
                            CGRect(x:-1000,y:635,width:1000,height:595)].map(axis.oriented)
            let plan = Rotation(axis:axis,targets:initial)
            XCTAssertFalse(plan.accepts(original))
            for minima in [[720,250],[275,725],[720,300]] {
                var state = original
                func apply(_ i: Int, _ target: CGRect) {
                    var f = axis.oriented(target)
                    f.size.width = max(f.width,CGFloat(minima[i]))
                    state[i] = axis.oriented(f)
                }
                let result = plan.commit(origins:original,initial:initial,read:{ state[$0] },
                                         write:apply,recover:apply,wait:{})
                if minima.reduce(0,+) <= 1000 {
                    XCTAssertEqual(result,.placed(state))
                    XCTAssertTrue(plan.accepts(state))
                    XCTAssertTrue(axis.oriented(state[0]).maxX <= axis.oriented(state[1]).minX)
                } else if case .constrained(let limits) = result {
                    XCTAssertEqual(limits.count,2)
                } else { XCTAssertTrue(false,"Expected measured size limits") }
            }
        }
    }

    func testRotationHandlesMissingReadsDelayedPositionsAndUnresponsiveApps() {
        let original = [CGRect(x:0,y:0,width:600,height:900),CGRect(x:600,y:0,width:600,height:900)]
        let targets = [CGRect(x:0,y:0,width:1200,height:450),CGRect(x:0,y:450,width:1200,height:450)]
        let plan = Rotation(axis:.stacked,targets:targets)
        var state = original
        var waits = 0
        let result = plan.commit(origins:original,initial:targets,read:{ waits == 0 ? nil : state[$0] },
            write:{ _,_ in },recover:{ i,f in state[i] = f },wait:{ waits += 1 })
        XCTAssertEqual(result,.placed(targets))
        XCTAssertEqual(plan.commit(origins:original,initial:targets,read:{ original[$0] },
            write:{ _,_ in },recover:{ _,_ in },wait:{}),.rejected)
        let adjusted = [CGRect(x:0,y:0,width:1200,height:530),CGRect(x:0,y:530,width:1200,height:370)]
        XCTAssertEqual(plan.commit(origins:original,initial:targets,read:{ adjusted[$0] },
            write:{ _,_ in },recover:{ _,_ in },wait:{}),.placed(adjusted))
        XCTAssertNil(plan.fit([0:CGSize(width:0,height:710),1:CGSize(width:0,height:300)]))
        XCTAssertEqual(plan.fit([:]),targets)
    }

    func testRotationTriesEqualShareWhenAnAppRefusesTheSmallSlot() {
        let original = [CGRect(x:0,y:0,width:300,height:900),CGRect(x:300,y:0,width:900,height:900)]
        let targets = [CGRect(x:0,y:0,width:1200,height:225),CGRect(x:0,y:225,width:1200,height:675)]
        let plan = Rotation(axis:.stacked,targets:targets)
        var state = original
        func apply(_ i: Int, _ frame: CGRect) {
            if frame.height >= 400 { state[i] = frame }
        }
        let result = plan.commit(origins:original,initial:targets,read:{ state[$0] },
                                 write:apply,recover:apply,wait:{})
        XCTAssertEqual(result,.placed(state))
        XCTAssertEqual(state[0].height,450)
        XCTAssertTrue(plan.accepts(state))
    }

    func testRotationWaitsForDelayedFrameBeforeRollingBack() {
        let before = [CGRect(x:0,y:0,width:500,height:1000),CGRect(x:500,y:0,width:500,height:1000)]
        let targets = [CGRect(x:0,y:0,width:1000,height:500),CGRect(x:0,y:500,width:1000,height:500)]
        var frames = before
        var pending = before
        var writes = 0
        let transitions = zip(before,targets).map { FrameTransition(from:$0,to:$1) }
        let result = GroupLayout.commit(transitions,read:{ frames[$0] },
            write:{ index,target in pending[index] = target; writes += 1; return false },
            settle:{ frames = pending },recover:{ _,_ in XCTAssertTrue(false,"Settled frames should require no recovery") })
        XCTAssertEqual(result,.placed)
        XCTAssertEqual(writes,2)
        XCTAssertEqual(frames,targets)
    }

    func testRotatedPairFitsBothMinimumsInsideOriginalArea() {
        let before = [CGRect(x:0,y:0,width:500,height:1100),CGRect(x:500,y:0,width:500,height:1100)]
        let rotated = LinkedDivider.rotated(before[0],before[1],from:.sideBySide,minimums:(.zero,.zero))!
        var fitting = GroupLayout.Fitting(targets:[rotated.0,rotated.1],gap:0,knownMinimums:[:])
        XCTAssertTrue(fitting.learn(from:[.init(index:0,actual:CGRect(x:0,y:0,width:1000,height:720))],
                                   requested:[rotated.0,rotated.1]))
        let targets = fitting.targets!
        XCTAssertEqual(targets[0].height,720)
        XCTAssertEqual(targets[1].height,380)
        XCTAssertEqual(targets[0].union(targets[1]),before[0].union(before[1]))
        XCTAssertTrue(PairAxis.stacked.isAdjacent(targets[0],targets[1],maximumGap:1))
    }

    func testRotationFitsDisplayWhenOldTilesSlightlyExceedWorkArea() {
        let a = CGRect(x:0,y:22,width:590,height:782)
        let b = CGRect(x:598,y:24,width:600,height:780)
        let display = CGRect(x:0,y:24,width:1200,height:780)
        let rotated = LinkedDivider.rotated(a,b,from:.sideBySide,minimums:(.zero,.zero),within:display)
        if let result = rotated {
            XCTAssertTrue(display.contains(result.0.union(result.1)))
            XCTAssertEqual(result.1.minY-result.0.maxY,8)
        } else { XCTAssertTrue(false) }
    }

    func testSharedBoundaryDetectsTShapesAndRotations() {
        let frames = [CGRect(x:0,y:0,width:500,height:602),
                      CGRect(x:502,y:0,width:500,height:300),
                      CGRect(x:502,y:302,width:500,height:300)]
        for axis in PairAxis.allCases {
            let oriented = frames.map(axis.oriented)
            let groups = LinkedDivider.detect(in:oriented,axis:axis,maximumGap:16) { _,_,_,_ in true }
            XCTAssertEqual(groups.count,1)
            XCTAssertEqual(groups.first?.leading,[0])
            XCTAssertEqual(groups.first?.trailing,[1,2])
            XCTAssertEqual(groups.first?.cross,0...602)
            let reflected = frames.map { CGRect(x:1002-$0.maxX,y:602-$0.maxY,width:$0.width,height:$0.height) }.map(axis.oriented)
            let reverse = LinkedDivider.detect(in:reflected,axis:axis,maximumGap:16) { _,_,_,_ in true }
            XCTAssertEqual(reverse.first?.leading,[1,2])
            XCTAssertEqual(reverse.first?.trailing,[0])
        }
    }

    func testTBoundaryCentersWithinTheGapSharedByAllThreeWindows() {
        let frames = [CGRect(x:0,y:0,width:500,height:608),
                      CGRect(x:502,y:0,width:500,height:300),
                      CGRect(x:510,y:308,width:492,height:300)]
        let bounds = CGRect(x:0,y:0,width:1002,height:608)
        for axis in PairAxis.allCases {
            for mirrored in [false,true] {
                let tiles = frames.map { frame in
                    axis.oriented(mirrored
                        ? CGRect(x:bounds.maxX-frame.maxX,y:frame.minY,width:frame.width,height:frame.height)
                        : frame)
                }
                let group = LinkedDivider.detect(in:tiles,axis:axis,maximumGap:18) { _,_,_,_ in true }.first
                let coordinate: CGFloat = 501
                XCTAssertEqual(group?.position,coordinate)
                let point = group.flatMap {
                    LinkedDivider.intersection(axis:axis,position:$0.position,cross:$0.cross,
                                               otherPosition:304,otherCross:mirrored ? 0...492 : 510...1002,
                                               tolerance:14)
                }
                XCTAssertEqual(point,axis.oriented(CGPoint(x:coordinate,y:304)))
            }
        }
    }

    func testJunctionDiagnosisFactorsMissingTileAndAutoHideDot() {
        // 1. Omitting one of the three windows (AX window omission) prevents T-cluster detection.
        let three = [CGRect(x:0,y:30,width:1033,height:1104),
                     CGRect(x:1036,y:30,width:1092,height:787),
                     CGRect(x:1036,y:818,width:1092,height:317)]
        XCTAssertEqual(LinkedDivider.detect(in:three,axis:.sideBySide,maximumGap:16) { _,_,_,_ in true }.count,1)
        XCTAssertTrue(LinkedDivider.detect(in:Array(three.prefix(2)),axis:.sideBySide,maximumGap:16) { _,_,_,_ in true }.isEmpty)

        // 2. A 1x1 junction auto-hide boundary stays hidden 25pt away even when the seam is nearby.
        var visibility = DividerVisibility()
        let junctionDot = CGRect(x:1034.5,y:817.5,width:1,height:1)
        let pointerOnSeam = CGPoint(x:1034.5,y:790)
        XCTAssertFalse(visibility.visible(pointer:pointerOnSeam,boundary:junctionDot,now:1,presented:false,interacting:false))
        XCTAssertTrue(visibility.visible(pointer:CGPoint(x:1034.5,y:805),boundary:junctionDot,now:2,presented:false,interacting:false))

        // 3. Intersection coordinates remain valid even when a floating layer sits above the junction.
        let vertical = LinkedDivider.detect(in:three,axis:.sideBySide,maximumGap:16) { _,_,_,_ in true }.first!
        let point = LinkedDivider.intersection(axis:.sideBySide,position:vertical.position,cross:vertical.cross,
                                               otherPosition:817.5,otherCross:1036...2128,tolerance:12)
        XCTAssertEqual(point,CGPoint(x:1034.5,y:817.5))
        let floatingCover = CGRect(x:900,y:700,width:300,height:240)
        XCTAssertTrue(floatingCover.intersects(CGRect(x:point!.x-3,y:point!.y-3,width:6,height:6)))
    }

    func testGridBoundariesAlignAndMeetAtTheSamePoint() {
        let grid = [CGRect(x:0,y:0,width:500,height:300),CGRect(x:502,y:0,width:500,height:300),
                    CGRect(x:0,y:302,width:500,height:300),CGRect(x:502,y:302,width:500,height:300)]
        let vertical = LinkedDivider.detect(in:grid,axis:.sideBySide,maximumGap:16) { _,_,_,_ in true }
        let horizontal = LinkedDivider.detect(in:grid,axis:.stacked,maximumGap:16) { _,_,_,_ in true }
        XCTAssertEqual(vertical.count,1)
        XCTAssertEqual(horizontal.count,1)
        XCTAssertEqual(vertical.first?.leading,[0,2])
        XCTAssertEqual(horizontal.first?.trailing,[2,3])
        if let x = vertical.first, let y = horizontal.first {
            XCTAssertEqual(x.intersection(with:y,tolerance:4),CGPoint(x:501,y:301))
        }
        let occluded = LinkedDivider.detect(in:grid,axis:.sideBySide,maximumGap:16) { i,_,_,_ in i != 2 }
        XCTAssertTrue(occluded.isEmpty)
    }

    func testGridHasCenteredHandlesOnEveryArm() {
        let arms = LinkedDivider.handlePositions(in:0...802,junctions:[401],preferredLength:60) { _,_ in true }
        XCTAssertEqual(arms.map(\.center),[200.5,601.5])
        XCTAssertEqual(arms.map(\.length),[60,60])
        let branch = LinkedDivider.handlePositions(in:0...400,junctions:[401],preferredLength:60) { _,_ in true }
        XCTAssertEqual(branch.map(\.center),[200])
        let exposedOnly = LinkedDivider.handlePositions(in:0...802,junctions:[401],preferredLength:60) { center,_ in center > 401 }
        XCTAssertEqual(exposedOnly.map(\.center),[601.5])
    }

    func testSlightlyUnevenGridStillSharesItsBoundaries() {
        let frames = [CGRect(x:0,y:0,width:500,height:398),CGRect(x:502,y:0,width:500,height:400),
                      CGRect(x:0,y:402,width:505,height:400),CGRect(x:507,y:404,width:495,height:398)]
        for axis in PairAxis.allCases {
            let boundaries = LinkedDivider.detect(in:frames,axis:axis,maximumGap:16) { _,_,_,_ in true }
            XCTAssertEqual(boundaries.count,1)
            XCTAssertEqual(boundaries.first?.members,[0,1,2,3])
        }
    }

    func testUnrelatedInlineAndStaggeredBoundariesStaySeparate() {
        let line = (0..<3).map { CGRect(x:$0*402,y:0,width:400,height:300) }
        XCTAssertTrue(LinkedDivider.detect(in:line,axis:.sideBySide,maximumGap:16) { _,_,_,_ in true }.isEmpty)
        let staggered = [line[0],line[1],line[0].offsetBy(dx:20,dy:302),line[1].offsetBy(dx:20,dy:302)]
        XCTAssertTrue(LinkedDivider.detect(in:staggered,axis:.sideBySide,maximumGap:16) { _,_,_,_ in true }.isEmpty)
    }

    func testLinkedDeltaHonorsEveryMinimumAndPreservesOuterEdges() {
        let delta = LinkedDivider.delta(request:100,leading:[(500,160)],trailing:[(500,460),(500,200)])
        XCTAssertEqual(delta,40)
        let a = LinkedDivider.resized(CGRect(x:0,y:0,width:500,height:602),along:.sideBySide,by:40,leading:true)
        let b = LinkedDivider.resized(CGRect(x:502,y:0,width:500,height:300),along:.sideBySide,by:40,leading:false)
        XCTAssertEqual(a.minX,0)
        XCTAssertEqual(b.maxX,1002)
        XCTAssertEqual(b.minX-a.maxX,2)
        XCTAssertEqual(b.height,300)
        let p = LinkedDivider.percentage(a.width,b.width)
        XCTAssertEqual(p,54)
        XCTAssertEqual(p+LinkedDivider.percentage(b.width,a.width),100)
    }

    func testDirectionSwitchRetainsOrderAreaAndGap() {
        let left = CGRect(x:100,y:40,width:300,height:800)
        let right = CGRect(x:404,y:40,width:600,height:800)
        let minimums = (CGSize(width:200,height:350),CGSize(width:600,height:300))
        guard let stacked = LinkedDivider.rotated(left,right,from:.sideBySide,minimums:minimums) else {
            XCTAssertTrue(false,"Rotation should fit")
            return
        }
        XCTAssertEqual(stacked.0.union(stacked.1),left.union(right))
        XCTAssertEqual(stacked.0.height,350)
        XCTAssertEqual(stacked.1.minY-stacked.0.maxY,4)
        let impossible = LinkedDivider.rotated(left,right,from:.sideBySide,minimums:(CGSize(width:200,height:600),minimums.1))
        XCTAssertTrue(impossible == nil)
        if let roundTrip = LinkedDivider.rotated(stacked.0,stacked.1,from:.stacked,minimums:(.zero,.zero)) {
            XCTAssertEqual(roundTrip.0.minX,left.minX)
            XCTAssertEqual(roundTrip.1.maxX,right.maxX)
            XCTAssertEqual(roundTrip.1.minX-roundTrip.0.maxX,4)
        } else { XCTAssertTrue(false) }
    }

    func testRetargetedMotionMovesImmediatelyAndSettlesWithoutOvershoot() {
        let from = CGRect(x:100,y:30,width:900,height:600)
        let to = CGRect(x:300,y:70,width:600,height:400)
        let motion = FrameTransition(from:from,to:to,curve:.continuation)
        XCTAssertEqual(motion.frame(at:0),from)
        XCTAssertEqual(motion.frame(at:1),to)
        let samples = (0...10).map { motion.frame(at:Double($0)/10) }
        let steps = zip(samples,samples.dropFirst()).map { $1.minX - $0.minX }
        XCTAssertTrue(steps.allSatisfy { $0 > 0 })
        XCTAssertTrue(zip(steps,steps.dropFirst()).allSatisfy { $0 >= $1 })
    }
    func testFittedThirdsPreserveInputOrderGapAndOuterMargins() {
        let display = CGRect(x:-2336,y:29,width:2336,height:1202)
        let slots = GroupLayout.equalThirds.slotFrames(in:display,gap:2,margin:8)
        let targets = [slots[2],slots[0],slots[1]]
        let fitted = GroupLayout.fitTargets(targets,minimumSizes:[0:CGSize(width:850,height:0)],gap:2)!
        XCTAssertEqual(fitted[0].width,850)
        XCTAssertEqual(fitted[1].width,fitted[2].width)
        XCTAssertEqual(fitted[1].maxX + 2,fitted[2].minX)
        XCTAssertEqual(fitted[2].maxX + 2,fitted[0].minX)
        XCTAssertEqual(fitted[1].minX,display.minX + 8)
        XCTAssertEqual(fitted[0].maxX,display.maxX - 8)
        XCTAssertEqual(fitted.map(\.height),Array(repeating:display.height - 16,count:3))
    }


    func testOnlyLargerMeasuredDimensionsBecomeMinimums() {
        let target = CGRect(x:11,y:22,width:400,height:500)
        let mismatch = GroupLayout.Mismatch(index:0,actual:CGRect(x:45,y:90,width:620,height:400))
        XCTAssertEqual(mismatch.minimumSize(for:target),CGSize(width:620,height:0))
        let displaced = GroupLayout.Mismatch(index:0,actual:target.offsetBy(dx:100,dy:20))
        XCTAssertEqual(displaced.minimumSize(for:target),.zero)
    }

    func testFittingUsesKnownLimitsAndLearnsNewOnesWithoutReturningToEqualFrames() {
        let area = CGRect(x:0,y:25,width:1500,height:920)
        let equal = GroupLayout.equalThirds.slotFrames(in:area,gap:2,margin:0)
        var fitting = GroupLayout.Fitting(targets:equal,gap:2,knownMinimums:[0:CGSize(width:600,height:0)])
        let first = fitting.targets!
        XCTAssertTrue(first[0].width >= 600)
        let observed = CGRect(x:first[1].minX,y:first[1].minY,width:first[1].width+20,height:first[1].height)
        XCTAssertTrue(fitting.learn(from:[.init(index:1,actual:observed)],requested:first))
        let adjusted = fitting.targets!
        XCTAssertTrue(adjusted[0].width >= 600)
        XCTAssertTrue(adjusted[1].width >= observed.width)
        XCTAssertTrue(adjusted != equal)
        for i in adjusted.indices {
            XCTAssertTrue(area.insetBy(dx:-1,dy:-1).contains(adjusted[i]))
            for j in adjusted.indices where i != j { XCTAssertFalse(adjusted[i].intersects(adjusted[j])) }
        }
        XCTAssertEqual(fitting.restrictions.count,2)
    }

    func testDraggingPastLearnedMinimumDoesNotWriteEitherFrameAgain() {
        let outer = CGRect(x:0,y:0,width:1000,height:600)
        var frames = [CGRect(x:0,y:0,width:520,height:600),CGRect(x:522,y:0,width:478,height:600)]
        var limits = PairTransaction.Limits()
        var writes = 0
        let read: (Int) -> CGRect? = { frames[$0] }
        let write: (Int, CGRect) -> Bool = { index, target in writes += 1; frames[index] = target; return true }
        let shrink: (Int, CGSize) -> Void = { index, size in
            writes += 1
            frames[index].size.width = max(480,size.width)
        }
        XCTAssertTrue(PairTransaction.apply(outer:outer,divider:400,gap:2,leftMin:160,rightMin:160,axis:.sideBySide,
                                            limits:&limits,read:read,write:write,shrink:shrink))
        XCTAssertEqual(frames[0].width,480)
        XCTAssertEqual(limits.limitingWindow(for:400,in:outer,gap:2,axis:.sideBySide),0)
        let settled = frames
        let previousWrites = writes
        XCTAssertTrue(PairTransaction.apply(outer:outer,divider:350,gap:2,leftMin:160,rightMin:160,axis:.sideBySide,
                                            limits:&limits,read:read,write:write,shrink:shrink))
        XCTAssertEqual(frames,settled)
        XCTAssertEqual(writes,previousWrites)
    }


    func testGroupThirdsShareTheScreenFromLeftToRight() {
        let desktop = CGRect(x:-1500,y:30,width:1500,height:900)
        let left = CGRect(x:-1450,y:300,width:300,height:300)
        let middle = CGRect(x:-1000,y:50,width:390,height:400)
        let right = CGRect(x:-520,y:400,width:340,height:450)
        let slots = GroupLayout.equalThirds.slotFrames(in:desktop,gap:0,margin:0)
        XCTAssertEqual(slots.map(\.width),[500,500,500])
        XCTAssertEqual(slots.map(\.minX),[-1500,-1000,-500])
        XCTAssertEqual(GroupLayout.equalThirds.targets(for:[right,left,middle],in:desktop,gap:0,margin:0),
                       [slots[2],slots[0],slots[1]])
        XCTAssertNil(GroupLayout.equalThirds.targets(for:[right,left],in:desktop,gap:0,margin:0))
    }
    func testGroupSelectionKeepsOneWindowPerSlotDuringReassignment() {
        let left = UUID(), middle = UUID(), right = UUID()
        var selection = GroupSelection(layout:.equalThirds)
        selection.assign(left)
        XCTAssertEqual(selection.activeSlot,1)
        selection.assign(left)
        XCTAssertEqual(selection.slots,[nil,left,nil])
        XCTAssertFalse(selection.ready)
        selection.assign(middle)
        selection.assign(right)
        XCTAssertTrue(selection.ready)
        selection.activate(0)
        selection.assign(right)
        XCTAssertEqual(selection.slots,[right,left,middle])
    }
    func testGroupLayoutRequiresExactCountAndPreservesHorizontalOrder() {
        let left = CGRect(x: 200, y: 350, width: 280, height: 300)
        let right = CGRect(x: 800, y: 40, width: 400, height: 470)
        XCTAssertNil(GroupLayout.equalHalves.targets(for:[left],in:screen,gap:2,margin:0))
        XCTAssertNil(GroupLayout.equalThirds.targets(for:[right,left,right,left],in:screen,gap:2,margin:0))
        XCTAssertEqual(GroupLayout.equalHalves.targets(for:[right,left],in:screen,gap:2,margin:10), [
            Geometry.fit(unit:Layout.right.unitRect()!,in:screen,gap:2,margin:10),
            Geometry.fit(unit:Layout.left.unitRect()!,in:screen,gap:2,margin:10)
        ])
    }


    func testGroupCommitWaitsForDelayedFramesAndRetriesOnlyTheRemainingWindow() {
        let originals = [CGRect(x:40,y:80,width:410,height:300),CGRect(x:650,y:70,width:410,height:300)]
        let targets = GroupLayout.equalHalves.slotFrames(in:screen,gap:2,margin:0)
        let transitions = zip(originals,targets).map { FrameTransition(from:$0.0,to:$0.1) }
        var frames = originals
        var settled = 0
        var retries: [Int] = []
        let outcome = GroupLayout.commit(transitions,read:{ frames[$0] },write:{ _,_ in true },settle:{
            settled += 1
            frames[0] = targets[0]
        },recover:{ index,target in
            retries.append(index)
            frames[index] = target
        })
        XCTAssertEqual(outcome,.placed)
        XCTAssertEqual(retries,[1])
        XCTAssertEqual(settled,2)
        XCTAssertEqual(frames,targets)
    }
    func testScreenshotLayouts() {
        let expected: [(Layout,CGRect)] = [(.left,CGRect(x:0,y:25,width:756,height:920)),(.right,CGRect(x:756,y:25,width:756,height:920)),(.topLeft,CGRect(x:0,y:25,width:756,height:460)),(.bottomRight,CGRect(x:756,y:485,width:756,height:460)),(.leftThird,CGRect(x:0,y:25,width:504,height:920)),(.centerThird,CGRect(x:504,y:25,width:504,height:920)),(.rightThird,CGRect(x:1008,y:25,width:504,height:920)),(.centerTwoThirds,CGRect(x:252,y:25,width:1008,height:920)),(.maximize,screen)]
        for (layout,rect) in expected { XCTAssertEqual(Geometry.fit(unit:layout.unitRect()!,in:screen),rect,layout.rawValue) }
    }
    func testOddWidthHasNoSeams() {
        for width in 801...840 {
            let area = CGRect(x:-801,y:-900,width:width,height:900)
            let a = Geometry.fit(unit:Layout.leftThird.unitRect()!,in:area)
            let b = Geometry.fit(unit:Layout.centerThird.unitRect()!,in:area)
            let c = Geometry.fit(unit:Layout.rightThird.unitRect()!,in:area)
            XCTAssertEqual(a.maxX,b.minX); XCTAssertEqual(b.maxX,c.minX); XCTAssertEqual(c.maxX,area.maxX)
        }
    }
    func testCoordinateRoundTripAcrossDisplayArrangements() {
        for rect in [screen,CGRect(x:-1920,y:0,width:1920,height:1080),CGRect(x:0,y:1080,width:1920,height:1200),CGRect(x:200,y:-1800,width:1080,height:1920)] {
            XCTAssertEqual(Geometry.flip(Geometry.flip(rect,primaryHeight:982),primaryHeight:982),rect)
        }
    }
    func testAboveDisplayConversion() {
        XCTAssertEqual(Geometry.flip(CGRect(x:0,y:982,width:1920,height:1080),primaryHeight:982),CGRect(x:0,y:-1080,width:1920,height:1080))
    }
    func testGapsAndMargins() {
        let l = Geometry.fit(unit:Layout.left.unitRect()!,in:screen,gap:12,margin:20)
        let r = Geometry.fit(unit:Layout.right.unitRect()!,in:screen,gap:12,margin:20)
        XCTAssertEqual(r.minX-l.maxX,12); XCTAssertEqual(l.minX,20); XCTAssertEqual(r.maxX,screen.maxX-20)
    }
    func testPortraitThirdsRotateOnlyThirds() {
        XCTAssertEqual(Layout.leftThird.unitRect(portrait:true),Layout.topThird.unitRect())
        XCTAssertEqual(Layout.left.unitRect(portrait:true),Layout.left.unitRect())
        XCTAssertNil(Layout(rawValue:"sixth6"))
    }
    func testTransferPreservesRelativeLayout() {
        let from = CGRect(x:-1920,y:-400,width:1920,height:1080),to = CGRect(x:0,y:25,width:1512,height:920)
        let left = Geometry.fit(unit:Layout.left.unitRect()!,in:from)
        XCTAssertTrue(Geometry.approximately(Geometry.transfer(left,from:from,to:to),Geometry.fit(unit:Layout.left.unitRect()!,in:to)))
    }
    func testDisplayTransferKeepsWindowOnDestinationWhenResizeIsRejected() {
        let destination = CGRect(x:1200,y:25,width:800,height:700)
        let before = CGRect(x:480,y:25,width:720,height:550)
        let target = CGRect(x:1520,y:25,width:480,height:400)
        var actual = before
        var positions: [CGPoint] = []

        let result = DisplayTransfer.apply(target,from:before,in:destination,
            readFrame:{ actual },setFrame:{ requested in
                actual.origin = requested.origin
                return false
            },setPosition:{ origin in
                positions.append(origin)
                actual.origin = origin
                return true
            })

        XCTAssertEqual(result,CGRect(x:1280,y:25,width:720,height:550))
        XCTAssertEqual(positions,[CGPoint(x:1280,y:25)])
    }
    func testDisplayTransferSkipsUnnecessaryResize() {
        let destination = CGRect(x:-1200,y:25,width:1200,height:700)
        let before = CGRect(x:400,y:25,width:600,height:500)
        let target = before.offsetBy(dx:-1200,dy:0)
        var actual = before
        var resizeCount = 0

        let result = DisplayTransfer.apply(target,from:before,in:destination,
            readFrame:{ actual },setFrame:{ _ in
                resizeCount += 1
                return false
            },setPosition:{ origin in
                actual.origin = origin
                return true
            })

        XCTAssertEqual(result,target)
        XCTAssertEqual(resizeCount,0)
    }
    func testDisplayTransferLeavesAcceptedPositionAfterResizeError() {
        let destination = CGRect(x:0,y:-900,width:1200,height:900)
        let before = CGRect(x:100,y:100,width:700,height:500)
        let target = CGRect(x:100,y:-850,width:600,height:450)
        let accepted = CGRect(origin:target.origin,size:before.size)
        var positionWrites = 0

        let result = DisplayTransfer.apply(target,from:before,in:destination,
            readFrame:{ accepted },setFrame:{ _ in false },setPosition:{ _ in
                positionWrites += 1
                return false
            })

        XCTAssertEqual(result,accepted)
        XCTAssertEqual(positionWrites,0)
    }
    func testDisconnectedDisplayRestoreClamps() {
        let r = Geometry.clamp(CGRect(x:-4000,y:-2000,width:2200,height:1800),to:screen)
        XCTAssertEqual(r,screen)
    }
    func testZonesWithNegativeCoordinates() {
        let s = CGRect(x:-1920,y:-1080,width:1920,height:1080)
        XCTAssertEqual(SnapZone.hit(CGPoint(x:-1919,y:-1079),screen:s),.topLeft)
        XCTAssertEqual(SnapZone.hit(CGPoint(x:-1000,y:-1079),screen:s),.top)
        XCTAssertEqual(SnapZone.hit(CGPoint(x:-1800,y:-1),screen:s),.bottomStart)
        XCTAssertNil(SnapZone.hit(CGPoint(x:10,y:10),screen:s))
        XCTAssertNil(SnapZone.hit(CGPoint(x:-1000,y:-500),screen:s))
    }
    func testPortraitEdgeZones() {
        let s = CGRect(x:100,y:0,width:900,height:1600)
        XCTAssertEqual(SnapZone.hit(CGPoint(x:101,y:400),screen:s,portrait:true),.bottomStart)
        XCTAssertEqual(SnapZone.hit(CGPoint(x:101,y:800),screen:s,portrait:true),.bottomMiddle)
        XCTAssertEqual(SnapZone.hit(CGPoint(x:101,y:1300),screen:s,portrait:true),.bottomEnd)
    }
    func testPairRejectsUnalignedWindows() {
        let l = CGRect(x:0,y:0,width:500,height:800)
        XCTAssertTrue(Geometry.isPair(left:l,right:CGRect(x:500,y:0,width:500,height:800)))
        XCTAssertFalse(Geometry.isPair(left:l,right:CGRect(x:500,y:55,width:500,height:745)))
        XCTAssertFalse(Geometry.isPair(left:l,right:CGRect(x:450,y:0,width:500,height:800)))
        XCTAssertFalse(Geometry.isPair(left:l,right:CGRect(x:550,y:0,width:500,height:800)))
    }
    func testPairMinimaAndGapAcrossDragRange() {
        let outer = CGRect(x:-1000,y:-200,width:1500,height:900)
        for x in stride(from:-1400.0,through:1000.0,by:7) {
            let pair = Geometry.pairFrames(outer:outer,divider:x,gap:12,leftMin:240,rightMin:420)!
            XCTAssertGreaterThanOrEqual(pair.0.width,240); XCTAssertGreaterThanOrEqual(pair.1.width,420)
            XCTAssertEqual(pair.1.minX-pair.0.maxX,12); XCTAssertEqual(pair.0.minX,outer.minX); XCTAssertEqual(pair.1.maxX,outer.maxX)
        }
        XCTAssertNil(Geometry.pairFrames(outer:CGRect(x:0,y:0,width:600,height:800),divider:300,gap:0,leftMin:240,rightMin:420))
    }
    func testFractionalGapNeverViolatesMinimums() {
        let outer = CGRect(x:-1000,y:25,width:1511,height:900)
        for gap in [1.0, 3.5, 11.7] {
            for divider in [-4000.0, 4000.0] {
                let pair = Geometry.pairFrames(outer:outer,divider:divider,gap:gap,leftMin:240,rightMin:420)!
                XCTAssertGreaterThanOrEqual(pair.0.width,240)
                XCTAssertGreaterThanOrEqual(pair.1.width,420)
                XCTAssertTrue(abs((pair.1.minX-pair.0.maxX)-gap) < 0.001)
            }
        }
    }
    func testPairTransactionLearnsAppMinimum() {
        let outer = CGRect(x:0,y:0,width:1500,height:900)
        var frames = [CGRect(x:0,y:0,width:750,height:900),CGRect(x:750,y:0,width:750,height:900)]
        let ok = PairTransaction.apply(outer:outer,divider:1400,gap:0,leftMin:160,rightMin:160,read:{ frames[$0] },write:{ i,f in
            frames[i] = CGRect(x:f.minX,y:f.minY,width:max(i == 0 ? 240:420,f.width),height:f.height); return true
        })
        XCTAssertTrue(ok); XCTAssertEqual(frames[0].width,1080); XCTAssertEqual(frames[1].width,420)
        XCTAssertEqual(frames[0].maxX,frames[1].minX); XCTAssertEqual(frames[1].maxX,outer.maxX)
    }
    func testPairTransactionRollsBackWhenWriteFails() {
        let originals = [CGRect(x:0,y:0,width:750,height:900),CGRect(x:750,y:0,width:750,height:900)]
        var frames = originals
        let ok = PairTransaction.apply(outer:originals[0].union(originals[1]),divider:500,gap:0,leftMin:160,rightMin:160,read:{ frames[$0] },write:{ i,f in
            if i == 1 && f != originals[1] { return false }; frames[i] = f; return true
        })
        XCTAssertFalse(ok); XCTAssertEqual(frames,originals)
    }
    func testImpossibleAppMinimumRollsBackBothWindows() {
        let originals = [CGRect(x:0,y:0,width:500,height:900),CGRect(x:500,y:0,width:500,height:900)]
        var frames = originals
        let ok = PairTransaction.apply(outer:originals[0].union(originals[1]),divider:800,gap:0,leftMin:400,rightMin:160,read:{ frames[$0] },write:{ i,f in
            if f == originals[i] { frames[i] = f } else { frames[i] = CGRect(x:f.minX,y:f.minY,width:max(i == 1 ? 700:400,f.width),height:f.height) }; return true
        })
        XCTAssertFalse(ok); XCTAssertEqual(frames,originals)
    }
    func testClosedWindowDoesNotMoveOtherWindow() {
        var writes = 0
        XCTAssertFalse(PairTransaction.apply(outer:screen,divider:700,gap:0,leftMin:160,rightMin:160,read:{ $0 == 0 ? self.screen : nil },write:{ _,_ in writes += 1; return true }))
        XCTAssertEqual(writes,0)
    }
    func testThreeColumnsExposeBothNeighborPairs() {
        let left = CGRect(x:0,y:30,width:500,height:900)
        let center = left.offsetBy(dx:500,dy:0)
        let right = center.offsetBy(dx:500,dy:0)
        XCTAssertTrue(PairAxis.sideBySide.isAdjacent(left, center, maximumGap:12))
        XCTAssertTrue(PairAxis.sideBySide.isAdjacent(center, right, maximumGap:12))
        XCTAssertFalse(PairAxis.sideBySide.isAdjacent(left, right, maximumGap:12))
        XCTAssertFalse(PairAxis.stacked.isAdjacent(left,center,maximumGap:12))
    }

    func testSlightlyMisalignedQuadrantsKeepAllFourDividers() {
        let topLeft = CGRect(x:0,y:30,width:680,height:430)
        let topRight = CGRect(x:682,y:30,width:640,height:428)
        let bottomLeft = CGRect(x:0,y:474,width:690,height:420)
        let bottomRight = CGRect(x:690,y:462,width:630,height:431)
        let maximumGap = PairBoundary.maximumGap(configured:2)
        XCTAssertTrue(PairAxis.sideBySide.isAdjacent(topLeft,topRight,maximumGap:maximumGap))
        XCTAssertTrue(PairAxis.sideBySide.isAdjacent(bottomLeft,bottomRight,maximumGap:maximumGap))
        XCTAssertTrue(PairAxis.stacked.isAdjacent(topLeft,bottomLeft,maximumGap:maximumGap))
        XCTAssertTrue(PairAxis.stacked.isAdjacent(topRight,bottomRight,maximumGap:maximumGap))
        XCTAssertFalse(PairAxis.sideBySide.isAdjacent(topLeft,bottomRight,maximumGap:maximumGap))
        XCTAssertFalse(PairAxis.stacked.isAdjacent(topLeft,bottomRight,maximumGap:maximumGap))
        let tallLeft = topLeft.union(bottomLeft)
        XCTAssertFalse(PairAxis.sideBySide.isAdjacent(tallLeft,topRight,maximumGap:maximumGap))
    }

    func testSmallWindowOverlapKeepsProbesOnOppositeExposedSides() {
        let left = CGRect(x:0,y:0,width:610,height:500)
        let right = CGRect(x:600,y:10,width:600,height:489)
        guard let boundary = PairAxis.sideBySide.boundary(left,right,maximumGap:16) else {
            XCTAssertTrue(false,"Expected the slightly overlapping windows to share a boundary")
            return
        }
        let handle = boundary.handleCenter(length:60) { leftProbe, rightProbe in
            left.contains(leftProbe) && !right.contains(leftProbe) &&
                right.contains(rightProbe) && !left.contains(rightProbe)
        }
        XCTAssertEqual(handle,boundary.center)
    }

    func testCoveringWindowMovesHandleAwayFromObstructedMiddle() {
        let top = CGRect(x:0,y:0,width:700,height:400)
        let bottom = CGRect(x:0,y:402,width:700,height:390)
        guard let boundary = PairAxis.stacked.boundary(top,bottom,maximumGap:16) else {
            XCTAssertTrue(false,"Expected the stacked windows to share a boundary")
            return
        }
        let cover = CGRect(x:300,y:375,width:100,height:60)
        let handle = boundary.handleCenter(length:60) { !cover.contains($0) && !cover.contains($1) }
        XCTAssertTrue(handle.map { abs($0-boundary.center) > 80 } ?? false)
        XCTAssertNil(boundary.handleCenter(length:60) { _,_ in false })
    }

    func testStackedResizeLearnsMinimumHeightAndKeepsWidths() {
        let top = CGRect(x:-900,y:-600,width:780,height:390)
        let bottom = CGRect(x:-896,y:-200,width:776,height:410)
        var frames = [top, bottom]
        XCTAssertTrue(PairAxis.stacked.isAdjacent(top,bottom,maximumGap:12))
        XCTAssertFalse(PairAxis.sideBySide.isAdjacent(top,bottom,maximumGap:12))
        let changed = PairTransaction.apply(
            outer: top.union(bottom), divider: 100, gap: 10, leftMin: 160, rightMin: 160, axis: .stacked,
            read: { frames[$0] },
            write: { index, frame in
                frames[index] = CGRect(x:frame.minX,y:frame.minY,width:frame.width,height:max(index == 0 ? 200 : 290,frame.height))
                return true
            }
        )
        XCTAssertTrue(changed)
        XCTAssertEqual(frames[0], CGRect(x:-900,y:-600,width:780,height:510))
        XCTAssertEqual(frames[1], CGRect(x:-896,y:-80,width:776,height:290))
    }

    func testGroupCommitRejectsOnePointOverlap() {
        let slots = [CGRect(x:0,y:0,width:500,height:800),CGRect(x:500,y:0,width:500,height:800)]
        var frames = slots
        frames[0].size.width += 1
        let result = GroupLayout.commit(slots.map { FrameTransition(from:$0,to:$0) },
            read:{ frames[$0] },write:{ _,_ in false },restoreOnFailure:false)
        if case .placed = result { XCTAssertTrue(false,"One point overlap must be corrected") }
    }

    func testFlexibleSwapUsesProvenSizesWithoutResize() {
        for axis in PairAxis.allCases {
            let pair = [CGRect(x:-400,y:30,width:600,height:1200),
                        CGRect(x:202,y:30,width:505,height:1200)].map(axis.oriented)
            let swap = PairSwap(first:pair[0],second:pair[1],axis:axis)
            let moved = swap.positionOnlyTargets!
            XCTAssertEqual(moved.map(\.size),pair.map(\.size))
            XCTAssertEqual(axis.oriented(moved[1]).minX,-400)
            XCTAssertEqual(axis.oriented(moved[0]).minX,107)
            XCTAssertFalse(moved[0].intersects(moved[1]))
            let reverse = PairSwap(first:moved[1],second:moved[0],axis:axis)
            XCTAssertEqual(reverse.positionOnlyTargets!,[pair[1],pair[0]])
        }
    }

    func testFlexibleGroupUsesGapBeforeRejectingThreeWindows() {
        let slots = GroupLayout.equalThirds.slotFrames(in:CGRect(x:0,y:0,width:1500,height:800),gap:8,margin:0)
        let sizes = Dictionary(uniqueKeysWithValues:slots.indices.map { ($0,CGSize(width:500,height:300)) })
        let frames = GroupLayout.fitTargets(slots,minimumSizes:sizes,gap:8)
        XCTAssertEqual(frames?.map(\.width),[500,500,500])
    }

    func testFlexiblePairReusesUnchangedLimitAtTargetEdge() {
        for axis in PairAxis.allCases {
            let original = [CGRect(x:0,y:0,width:640,height:800),CGRect(x:400,y:0,width:600,height:800)].map(axis.oriented)
            let slots = [CGRect(x:0,y:0,width:499,height:800),CGRect(x:501,y:0,width:499,height:800)].map(axis.oriented)
            var state = original
            func apply(_ i: Int, _ target: CGRect) {
                var f = axis.oriented(target)
                if i == 0 { f.size.width = max(640,f.width) }
                state[i] = axis.oriented(f)
            }
            let plan = Rotation(axis:axis,targets:slots)
            let result = plan.commit(origins:original,initial:slots,read:{ state[$0] },write:apply,recover:apply,wait:{})
            XCTAssertEqual(result,.placed(state))
            XCTAssertTrue(plan.accepts(state))
            XCTAssertEqual(axis.oriented(state[1]).width,358)
        }
    }

    func testSwapKeepsNewOrderWhenDestinationIsBelowMinimum() {
        let original = [CGRect(x:30,y:30,width:280,height:600),CGRect(x:318,y:30,width:712,height:600)]
        for axis in PairAxis.allCases {
            let before = original.map(axis.oriented)
            var actual = before
            let swap = PairSwap(first:before[0],second:before[1],axis:axis)
            XCTAssertTrue(swap.commit(read:{ actual[$0] },write:{ index,frame in
                var oriented = axis.oriented(frame)
                if index == 1 { oriented.size.width = max(360,oriented.width) }
                actual[index] = axis.oriented(oriented)
                return true
            }))
            let left = axis.oriented(actual[1]), right = axis.oriented(actual[0])
            XCTAssertEqual(left.width,360)
            XCTAssertEqual(right.minX-left.maxX,8)
            XCTAssertEqual(left.minX,30)
            XCTAssertEqual(right.maxX,1030)
        }
    }

    func testSwapUnequalSlotsLeavesThirdWindowAlone() {
        let original = [
            CGRect(x:0,y:30,width:420,height:900),
            CGRect(x:428,y:30,width:690,height:900),
            CGRect(x:1126,y:30,width:420,height:900)
        ]
        var frames = original
        XCTAssertTrue(PairTransaction.swap(read:{ frames[$0] },write:{ frames[$0] = $1; return true }))
        XCTAssertEqual(frames, [original[1],original[0],original[2]])
    }

    func testDividerToolbarFitsVisibleEdgesWithoutBlockingTheHandle() {
        let screen = CGRect(x:-800,y:30,width:800,height:600)
        let size = CGSize(width:236,height:29)
        let bars = [CGRect(x:-400,y:35,width:24,height:100),CGRect(x:-800,y:30,width:100,height:24),
                    CGRect(x:-28,y:598,width:24,height:24),CGRect(x:-420,y:31,width:24,height:597)]
        for bar in bars {
            let placement = Geometry.dividerToolbarFrame(around:bar,in:screen,size:size)
            XCTAssertTrue(placement != nil)
            guard let frame = placement else { continue }
            XCTAssertTrue(screen.contains(frame))
            XCTAssertFalse(frame.intersects(bar))
            XCTAssertEqual(frame.size,size)
        }
        XCTAssertNil(Geometry.dividerToolbarFrame(around:screen,in:screen,size:size))
    }

    func testBalanceRestoresFiftyFiftyForBothSplitDirections() {
        for axis in PairAxis.allCases {
            let before = [
                CGRect(x:-1000,y:45,width:700,height:800),
                CGRect(x:-290,y:45,width:300,height:800),
                CGRect(x:20,y:45,width:300,height:800)
            ].map(axis.oriented)
            var frames = before
            XCTAssertTrue(PairTransaction.balance(axis:axis,maximumGap:16,
                read:{ frames[$0] },write:{ frames[$0] = $1; return true }))
            XCTAssertEqual(frames[0],axis.oriented(CGRect(x:-1000,y:45,width:500,height:800)))
            XCTAssertEqual(frames[1],axis.oriented(CGRect(x:-490,y:45,width:500,height:800)))
            XCTAssertEqual(frames[2],before[2])
        }
    }

    func testEvenSplitAcceptsOddPixelRounding() {
        for axis in PairAxis.allCases {
            let first = axis.oriented(CGRect(x:0,y:20,width:501,height:800))
            let second = axis.oriented(CGRect(x:503,y:20,width:500,height:800))
            let changed = axis.oriented(CGRect(x:503,y:20,width:320,height:800))
            XCTAssertTrue(axis.isEvenSplit(first,second))
            XCTAssertFalse(axis.isEvenSplit(first,changed))
        }
    }

    func testBalanceInterpolatesBothSizesAndKeepsTheGap() {
        let first = CGRect(x:0,y:30,width:700,height:800)
        let second = CGRect(x:702,y:30,width:300,height:800)
        guard let plan = PairBalance(first:first,second:second,axis:.sideBySide,maximumGap:16) else {
            XCTAssertTrue(false,"Expected a balance plan for adjacent windows")
            return
        }
        XCTAssertEqual(plan.first.frame(at:0.5),CGRect(x:0,y:30,width:600,height:800))
        XCTAssertEqual(plan.second.frame(at:0.5),CGRect(x:602,y:30,width:400,height:800))
        for t: CGFloat in [0,0.25,0.5,0.75,1] {
            let a = plan.first.frame(at:t), b = plan.second.frame(at:t)
            XCTAssertTrue(abs((b.minX-a.maxX)-2) < 0.001)
            XCTAssertEqual(a.minX,first.minX)
            XCTAssertEqual(b.maxX,second.maxX)
        }
        XCTAssertTrue(PairAxis.sideBySide.isEvenSplit(plan.first.to,plan.second.to))
    }

    func testRejectedAnimatedBalanceRestoresBothOriginalFrames() {
        let a = CGRect(x:0,y:30,width:700,height:800)
        let b = CGRect(x:702,y:30,width:300,height:800)
        guard let plan = PairBalance(first:a,second:b,axis:.sideBySide,maximumGap:16) else {
            XCTAssertTrue(false,"Expected a balance plan for adjacent windows")
            return
        }
        var frames = [plan.first.frame(at:0.5),plan.second.frame(at:0.5)]
        XCTAssertFalse(plan.commit(read:{ frames[$0] },write:{ i, frame in
            if i == 1 && frame == plan.second.to { return false }
            frames[i] = frame
            return true
        }))
        XCTAssertEqual(frames,[a,b])
    }

    func testBalanceRespectsAppMinimumWithoutChangingOuterEdges() {
        var frames = [CGRect(x:0,y:30,width:690,height:900),CGRect(x:692,y:30,width:310,height:900)]
        XCTAssertTrue(PairTransaction.balance(axis:.sideBySide,maximumGap:16,
            read:{ frames[$0] },write:{ i, frame in
                var actual = frame
                if i == 0 { actual.size.width = max(600,frame.width) }
                frames[i] = actual
                return true
            }))
        XCTAssertEqual(frames[0].width,600)
        XCTAssertEqual(frames[1].minX-frames[0].maxX,2)
        XCTAssertEqual(frames[1].maxX,1002)
    }

    func testSwapAnimationStartsAndEndsAtTheOriginalSlots() {
        let first = CGRect(x:-900,y:30,width:320,height:520)
        let second = CGRect(x:-570,y:30,width:560,height:520)
        let swap = PairSwap(first:first,second:second)
        XCTAssertEqual(swap.frames(at:0).0,first)
        XCTAssertEqual(swap.frames(at:0).1,second)
        XCTAssertEqual(swap.frames(at:1).0,second)
        XCTAssertEqual(swap.frames(at:1).1,first)
        XCTAssertEqual(swap.frames(at:0.5).0,CGRect(x:-735,y:30,width:440,height:520))
        XCTAssertTrue(swap.frames(at:0.25).0.minX < first.minX+(second.minX-first.minX)*0.25)
        // A larger fraction of the movement happens through the middle than under smoothstep.
        XCTAssertTrue(swap.frames(at:0.6).0.minX-swap.frames(at:0.4).0.minX > (second.minX-first.minX)*0.40)
    }

    func testPlacementInterpolatesPositionAndSizeWithoutOvershooting() {
        let before = CGRect(x:-950,y:40,width:410,height:620)
        let after = CGRect(x:-520,y:30,width:820,height:460)
        let placement = FrameTransition(from:before,to:after)
        XCTAssertEqual(placement.frame(at:-0.5),before)
        XCTAssertEqual(placement.frame(at:0.5),CGRect(x:-735,y:35,width:615,height:540))
        XCTAssertEqual(placement.frame(at:1.5),after)
        var previous = before
        for i in 1...120 {
            let next = placement.frame(at:Double(i)/120)
            XCTAssertTrue(next.minX >= previous.minX && next.width >= previous.width && next.height <= previous.height)
            previous = next
        }
    }

    func testDisplayFramesKeepSharedAndOuterEdgesAligned() {
        let cross = CGRect(x:-100.5,y:-200.5,width:200,height:400)
        XCTAssertEqual(FrameTransition(from:cross,to:cross).displayFrame(at:0.5).size,cross.size)
        for axis in PairAxis.allCases {
            let a = FrameTransition(from:axis.oriented(CGRect(x:-1300,y:30,width:751,height:800)),
                                    to:axis.oriented(CGRect(x:-1300,y:30,width:354,height:800)))
            let b = FrameTransition(from:axis.oriented(CGRect(x:-547,y:30,width:547,height:800)),
                                    to:axis.oriented(CGRect(x:-944,y:30,width:944,height:800)))
            for tick in 0...144 {
                let time = CGFloat(tick)/144
                let left = axis.oriented(a.displayFrame(at:time))
                let right = axis.oriented(b.displayFrame(at:time))
                XCTAssertEqual(right.minX-left.maxX,2)
                XCTAssertEqual(right.maxX,0)
            }
        }
    }

    func testQuickSwapAdvancesMonotonicallyWithoutLargeMidpointJump() {
        let before = CGRect(x:0,y:0,width:600,height:500)
        let move = FrameTransition(from:before,to:before.offsetBy(dx:1000,dy:0),curve:.quick)
        var last: CGFloat = 0
        for tick in 1...100 {
            let x = move.displayFrame(at:CGFloat(tick)/100).minX
            XCTAssertTrue(x >= last && x-last <= 22)
            last = x
        }
        XCTAssertEqual(last,1000)
    }

    func testQuickSwapHasStrongerMidpointAccelerationThanPlacement() {
        let before = CGRect(x:0,y:0,width:500,height:600)
        let after = before.offsetBy(dx:600,dy:0)
        let swap = FrameTransition(from:before,to:after,curve:.quick)
        let placement = FrameTransition(from:before,to:after,curve:.smooth)
        XCTAssertTrue(swap.frame(at:0.2).minX < placement.frame(at:0.2).minX)
        XCTAssertTrue(swap.frame(at:0.6).minX-swap.frame(at:0.4).minX >
                      placement.frame(at:0.6).minX-placement.frame(at:0.4).minX)
        XCTAssertEqual(swap.frame(at:1),after)
    }

    func testFailedAnimatedSwapRestoresOriginalRatherThanIntermediateSlots() {
        let first = CGRect(x:0,y:30,width:1000,height:300)
        let second = CGRect(x:0,y:332,width:1000,height:598)
        let swap = PairSwap(first:first,second:second)
        let halfway = swap.frames(at:0.5)
        var actual = [halfway.0,halfway.1]
        let success = swap.commit(read:{ actual[$0] },write:{ i, target in
            var constrained = target
            if i == 1 { constrained.size.height = max(450,target.height) }
            actual[i] = constrained
            return true
        })
        XCTAssertFalse(success)
        XCTAssertEqual(actual,[first,second])
    }

    func testSwapRestoresBothSlotsWhenAppCannotFit() {
        let original = [
            CGRect(x:0,y:30,width:1000,height:300),
            CGRect(x:0,y:330,width:1000,height:600)
        ]
        var frames = original
        let swapped = PairTransaction.swap(read:{ frames[$0] },write:{ index, slot in
            frames[index] = CGRect(x:slot.minX,y:slot.minY,width:slot.width,height:max(slot.height,index == 1 ? 450 : 250))
            return true
        })
        XCTAssertFalse(swapped)
        XCTAssertEqual(frames,original)
    }

}

extension GeometryTests {
    func testSmartSplitPartnerAndMinimum() {
        let area = CGRect(x:-1500,y:24,width:1500,height:900)
        let notes = CGRect(x:-300,y:24,width:300,height:900)
        let floating = CGRect(x:-990,y:100,width:500,height:400)
        func split(_ frames:[CGRect],_ focus:Int?) -> SmartSplit? {
            SmartSplit(frames:frames,focused:focus,screen:area,gap:0,margin:0)
        }
        let plan = split([notes,area,floating],1)
        XCTAssertEqual(plan?.indices,[1,0])
        XCTAssertEqual(plan?.targets,[CGRect(x:-1500,y:24,width:1200,height:900),notes])
        XCTAssertEqual(split([area,notes,floating],1)?.indices,[0,1])
        XCTAssertNil(split([notes,area,notes],1))
        XCTAssertNil(split([area,area,notes],2))
        XCTAssertNil(split([area,notes,floating],nil))
        XCTAssertNil(split([area],0))
        XCTAssertNil(split([area,floating],0))
        if let plan {
            let fit = GroupLayout.Fitting(targets:plan.targets,gap:0,knownMinimums:[1:CGSize(width:390,height:0)])
            XCTAssertEqual(fit.targets?.map(\.width),[1110,390])
            var live = GroupLayout.Fitting(targets:plan.targets,gap:0,knownMinimums:[:])
            let constrained = CGRect(x:-390,y:24,width:390,height:900)
            XCTAssertEqual(live.retry(after:[.init(index:1,actual:constrained)],requested:plan.targets),fit.targets)
        }
    }

    func testSmartSplitPreservesBothEdges() {
        for width in stride(from:160,through:1200,by:20) {
            for left in [true,false] {
                let w = CGFloat(width)
                let edge = CGRect(x:left ? 8 : screen.maxX-8-w,y:33,width:w,height:904)
                let plan = SmartSplit(frames:[screen,edge],focused:0,screen:screen,gap:6,margin:8)
                XCTAssertEqual(plan?.indices,left ? [1,0] : [0,1])
                guard let t = plan?.targets else { continue }
                XCTAssertEqual(t[left ? 0 : 1],edge)
                XCTAssertEqual(t[1].minX-t[0].maxX,6)
                XCTAssertEqual(t[0].union(t[1]),screen.insetBy(dx:8,dy:8))
            }
        }
    }

    func testAutoHideHysteresisAndInteractions() {
        for axis in PairAxis.allCases {
            var state = DividerVisibility()
            let seam = axis.oriented(CGRect(x:600,y:30,width:1,height:700))
            func visible(_ x:CGFloat,_ time:Double,_ shown:Bool,_ busy:Bool=false) -> Bool {
                state.visible(pointer:axis.oriented(CGPoint(x:x,y:50)),boundary:seam,now:time,presented:shown,interacting:busy)
            }
            XCTAssertFalse(visible(700,0,false))
            XCTAssertTrue(visible(619,1,false))
            XCTAssertTrue(visible(630,2,true))
            XCTAssertTrue(visible(700,2.2,true))
            XCTAssertFalse(visible(700,2.5,true))
            XCTAssertTrue(visible(900,4,true,true))
            XCTAssertTrue(visible(900,4.1,true))
            XCTAssertFalse(visible(900,5,true))
        }
    }
}

extension GeometryTests {
    func testSmartSplitRecognizesInsetWindowsButNotSmallPalettes() {
        let edge = CGRect(x:screen.maxX-360,y:screen.minY+50,width:360,height:screen.height-100)
        let palette = CGRect(x:0,y:screen.minY,width:240,height:180)
        let split = SmartSplit(frames:[edge,screen,palette],focused:1,screen:screen,gap:2,margin:0)
        XCTAssertEqual(split?.indices,[1,0])
        XCTAssertEqual(split?.targets.last?.width,360)
        XCTAssertNil(SmartSplit(frames:[palette,screen],focused:1,screen:screen,gap:2,margin:0))
    }
}

extension GeometryTests {
    func testTDragDetectsPerpendicularGrowthWithOffsetEdges() {
        for fixed in PairAxis.allCases {
            let base = [CGRect(x:30,y:0,width:1104,height:703),
                        CGRect(x:30,y:707,width:600,height:1416),
                        CGRect(x:631,y:704,width:503,height:1416)].map(fixed.oriented)
            var live = base
            for x: CGFloat in [631,598] {
                live[2] = fixed.oriented(CGRect(x:x,y:704,width:536,height:1416))
                XCTAssertEqual(DividerStep.expandedAxis(previous:base,live:live,index:2),fixed)
            }
            XCTAssertNil(DividerStep.expandedAxis(previous:base,live:base,index:2))
            XCTAssertNil(DividerStep.expandedAxis(previous:base,live:Array(live.prefix(2)),index:2))
            live[1].origin.x += 40
            XCTAssertNil(DividerStep.expandedAxis(previous:base,live:live,index:2))
            for delta: CGFloat in [80,-80] {
                let moving: PairAxis = fixed == .stacked ? .sideBySide : .stacked
                var frames = base.indices.map { LinkedDivider.resized(base[$0],along:moving,by:delta,leading:$0 == 0) }
                frames[2] = LinkedDivider.resized(frames[2],along:fixed,by:33,leading:true)
                let result = DividerStep.keeping(fixed,from:base,in:frames)
                XCTAssertEqual(fixed.oriented(result[2]).width,503)
                XCTAssertEqual(moving.oriented(result[2]).width,1416-delta)
                XCTAssertEqual(moving.oriented(result[0]).width,703+delta)
                XCTAssertFalse(result[0].intersects(result[2]))
                XCTAssertFalse(result[1].intersects(result[2]))
            }
        }
    }

    func testTDividerFitsExpandedTileWithoutMovingTheOtherAxis() {
        for axis in PairAxis.allCases {
            let before = [CGRect(x:0,y:0,width:900,height:600),CGRect(x:0,y:602,width:510,height:600),
                          CGRect(x:512,y:602,width:388,height:600)].map(axis.oriented)
            for index in [1,2] {
                var live = before
                var tile = axis.oriented(live[index])
                tile.size.width += 26
                live[index] = axis.oriented(tile)
                let plan = DividerStep.reconcileT(previous:before,live:live,expanded:index,along:axis)
                XCTAssertEqual(plan?.neighbor,3-index)
                XCTAssertEqual(plan?.frames[0],before[0])
                XCTAssertEqual(plan?.frames[index].size,live[index].size)
                if let f = plan?.frames {
                    XCTAssertEqual(f[1].union(f[2]),before[1].union(before[2]))
                    XCTAssertFalse(f[1].intersects(f[2]))
                    XCTAssertEqual(axis.oriented(f[2]).minX-axis.oriented(f[1]).maxX,2)
                }
                live[0].origin.x += 12
                XCTAssertNil(DividerStep.reconcileT(previous:before,live:live,expanded:index,along:axis))
            }
            var tooLarge = before
            tooLarge[1] = axis.oriented(CGRect(x:0,y:602,width:910,height:600))
            XCTAssertNil(DividerStep.reconcileT(previous:before,live:tooLarge,expanded:1,along:axis))
        }
    }

    func testJunctionCanHoldEitherCoordinate() {
        let old = [CGRect(x:10,y:30,width:500,height:310)]
        let next = [CGRect(x:70,y:90,width:440,height:250)]
        XCTAssertEqual(DividerStep.keeping(.stacked,from:old,in:next),[CGRect(x:70,y:30,width:440,height:310)])
        XCTAssertEqual(DividerStep.keeping(.sideBySide,from:old,in:next),[CGRect(x:10,y:90,width:500,height:250)])
    }
}

extension GeometryTests {
    func testSubpixelRoundingDoesNotPauseLiveResize() {
        let start = [CGRect(x:0,y:30,width:500,height:600),CGRect(x:502,y:30,width:600,height:600)]
        let targets = [CGRect(x:0,y:30,width:520,height:600),CGRect(x:522,y:30,width:580,height:600)]
        var actual = start
        var waits = 0
        let outcome = DividerStep.apply(previous:start,targets:targets,read:{ actual[$0] },
            size:{ i,size in actual[i].size = CGSize(width:size.width+0.5,height:size.height) },
            move:{ i,point in actual[i].origin = point },settle:{ waits += 1 })
        XCTAssertEqual(outcome,.accepted(actual))
        XCTAssertEqual(waits,0)
    }
}

extension GeometryTests {
    func testThreeTileRotationCanChangePartnersOnEitherSide() {
        for axis in PairAxis.allCases {
            let row = GroupLayout.equalThirds.slotFrames(in:screen,gap:4,margin:0).map(axis.oriented)
            for indices in [[0,1,2],[1,2,0]] {
                let frames = indices.map { row[$0] }
                let limits = [0,1].map { axis.oriented(CGRect(x:0,y:0,width:320,height:$0 == 0 ? 610 : 650)).size }
                let targets = GroupLayout.alternateRotation(frames:frames,from:axis,gap:4,minimums:[0:limits[0],1:limits[1]])
                XCTAssertTrue(targets != nil)
                guard let targets else { continue }
                XCTAssertTrue(GroupLayout.isTLayout(targets))
                XCTAssertEqual(targets.reduce(CGRect.null) { $0.union($1) },frames.reduce(CGRect.null) { $0.union($1) })
                XCTAssertEqual(axis.oriented(targets[1]).height,screen.height)
                let fit = GroupLayout.Fitting(targets:targets,gap:4,knownMinimums:[0:limits[0],1:limits[1]])
                XCTAssertTrue(fit.targets != nil)
                if let result = fit.targets {
                    XCTAssertTrue(GroupLayout.isTLayout(result))
                    XCTAssertGreaterThanOrEqual(axis.oriented(result[0]).height,610)
                    XCTAssertFalse(result[0].intersects(result[1]) || result[0].intersects(result[2]) || result[1].intersects(result[2]))
                }
                var floating = frames
                floating[2].origin.y += 50
                XCTAssertNil(GroupLayout.alternateRotation(frames:floating,from:axis,gap:4,minimums:[:]))
            }
        }
    }

    func testZeroGapOddWidthFittingAndRotationWideMiddleMinimum() {
        // 1. Odd display widths with gap=0 produce exact integer seams without 1pt overlap.
        for width in [CGFloat(1511),1512,1513] {
            let area = CGRect(x:0,y:30,width:width,height:920)
            let equal = GroupLayout.equalThirds.slotFrames(in:area,gap:0,margin:0)
            let fitted = GroupLayout.fitTargets(equal,minimumSizes:[0:CGSize(width:801,height:0)],gap:0)!
            XCTAssertEqual(fitted[0].minX,area.minX)
            XCTAssertEqual(fitted[0].maxX,fitted[1].minX)
            XCTAssertEqual(fitted[1].maxX,fitted[2].minX)
            XCTAssertEqual(fitted[2].maxX,area.maxX)
            XCTAssertTrue(fitted.allSatisfy { $0.width == $0.width.rounded() && $0.minX == $0.minX.rounded() })
            XCTAssertFalse(fitted[0].intersects(fitted[1]) || fitted[1].intersects(fitted[2]))
        }

        // 2. Rotating a 3-tile row preserves a wide middle window's minimum width without overlap.
        let row = [CGRect(x:0,y:30,width:400,height:900),
                   CGRect(x:404,y:30,width:600,height:900),
                   CGRect(x:1008,y:30,width:400,height:900)]
        let limits = [0:CGSize(width:300,height:400),1:CGSize(width:520,height:650)]
        let rotated = GroupLayout.alternateRotation(frames:row,from:.sideBySide,gap:4,minimums:limits)!
        XCTAssertTrue(GroupLayout.isTLayout(rotated))
        XCTAssertGreaterThanOrEqual(rotated[1].width,520)
        XCTAssertEqual(rotated[1].height,900)
        XCTAssertEqual(rotated.reduce(CGRect.null) { $0.union($1) },row.reduce(CGRect.null) { $0.union($1) })
        XCTAssertFalse(rotated[0].intersects(rotated[1]) || rotated[1].intersects(rotated[2]) || rotated[0].intersects(rotated[2]))
        let confirmed = GroupLayout.Fitting(targets:rotated,gap:4,knownMinimums:limits).targets!
        XCTAssertGreaterThanOrEqual(confirmed[1].width,520)
    }
}

extension GeometryTests {
    func testDecelerateCurveStartsFasterAndKeepsSharedEdgesAligned() {
        let a = FrameTransition(from:CGRect(x:0,y:30,width:700,height:800),
                                to:CGRect(x:0,y:30,width:500,height:800),curve:.decelerate)
        let b = FrameTransition(from:CGRect(x:702,y:30,width:300,height:800),
                                to:CGRect(x:502,y:30,width:500,height:800),curve:.decelerate)
        let smooth = FrameTransition(from:a.from,to:a.to,curve:.smooth)
        XCTAssertEqual(a.frame(at:0),a.from)
        XCTAssertEqual(a.frame(at:1),a.to)
        XCTAssertTrue(a.frame(at:0.15).width < smooth.frame(at:0.15).width)
        var lastWidth = a.from.width
        for tick in 0...144 {
            let t = CGFloat(tick)/144
            let left = a.displayFrame(at:t), right = b.displayFrame(at:t)
            XCTAssertTrue(left.width <= lastWidth)
            XCTAssertEqual(right.minX-left.maxX,2)
            XCTAssertEqual(right.maxX,1002)
            lastWidth = left.width
        }
    }

    func testMotionPacingLimitsResizeWritesAndKeepsPositionOnlyUncapped() {
        var positionOnly = MotionPacing(resizes:false)
        positionOnly.record(start:1.0,end:1.002)
        XCTAssertTrue(positionOnly.shouldWrite(at:1.0083))

        var resizing = MotionPacing(resizes:true)
        XCTAssertTrue(resizing.shouldWrite(at:1.0))
        resizing.record(start:1.0,end:1.002)
        XCTAssertFalse(resizing.shouldWrite(at:1.0083))
        XCTAssertTrue(resizing.shouldWrite(at:1.0167))

        resizing.record(start:1.2,end:1.202)
        XCTAssertFalse(resizing.shouldWrite(at:1.2 + 1.0/144))
        XCTAssertTrue(resizing.shouldWrite(at:1.2 + 2.0/144))

        resizing.record(start:2.0,end:2.013)
        XCTAssertFalse(resizing.shouldWrite(at:2.015))
        XCTAssertTrue(resizing.shouldWrite(at:2.018))
    }

    func testAnimatedBalanceLearnsMinimumAfterMidFlightClamp() {
        let first = CGRect(x:0,y:30,width:700,height:900)
        let second = CGRect(x:702,y:30,width:300,height:900)
        let plan = PairBalance(first:first,second:second,axis:.sideBySide,maximumGap:16)!
        var frames = [CGRect(x:0,y:30,width:600,height:900),CGRect(x:602,y:30,width:400,height:900)]
        XCTAssertTrue(plan.commit(read:{ frames[$0] },write:{ i,target in
            var actual = target
            if i == 0 { actual.size.width = max(600,target.width) }
            frames[i] = actual
            return true
        }))
        XCTAssertEqual(frames[0].width,600)
        XCTAssertEqual(frames[1].minX-frames[0].maxX,2)
    }
}

extension GeometryTests {
    func testMotionPacingDoesNotAddCooldownAfterBlockingResize() {
        for duration in [0.014,0.024,0.050] {
            var pacing = MotionPacing(resizes:true)
            pacing.record(start:0,end:duration)
            XCTAssertTrue(pacing.shouldWrite(at:duration))
        }
    }

    func testRotationSkipsWaitForPairAlreadyAtTarget() {
        for axis in PairAxis.allCases {
            let targets = [CGRect(x:0,y:0,width:500,height:700),
                           CGRect(x:502,y:0,width:500,height:700)].map(axis.oriented)
            let plan = Rotation(axis:axis,targets:targets)
            var writeCount = 0
            var waits = 0
            let result = plan.commit(origins:targets,initial:targets,read:{ targets[$0] },
                                     write:{ _,_ in writeCount += 1 },
                                     recover:{ _,_ in XCTAssertTrue(false) },wait:{ waits += 1 })
            XCTAssertEqual(result,.placed(targets))
            XCTAssertEqual(waits,0)
            XCTAssertEqual(writeCount,0)
        }
    }

    func testEdgeResizeAcceptsOnePointBeyondDisplayBoundary() {
        let area = CGRect(x:-900,y:0,width:900,height:700)
        for axis in PairAxis.allCases {
            let old = CGRect(x:-900,y:0,width:560,height:400)
            let target = CGRect(x:-901,y:0,width:500,height:400)
            XCTAssertTrue(EdgeResizePlan(axis:axis,trailing:false,current:axis.oriented(old),
                                        target:axis.oriented(target),bounds:axis.oriented(area)) != nil)
            XCTAssertNil(EdgeResizePlan(axis:axis,trailing:false,current:axis.oriented(old),
                                       target:axis.oriented(target.offsetBy(dx:-1,dy:0)),bounds:axis.oriented(area)))
        }
    }
}

extension GeometryTests {
    func testRotationAcceptsDiscreteCellInwardSnapWithoutOverlap() {
        let left = CGRect(x:0,y:0,width:1063,height:1105)
        let right = CGRect(x:1065,y:0,width:1063,height:1105)
        let upper = CGRect(x:0,y:0,width:2128,height:552)
        let lower = CGRect(x:0,y:554,width:2128,height:551)
        for (axis,targets,actual) in [
            (PairAxis.sideBySide,[left,right],[left,CGRect(x:1065,y:0,width:1065,height:1102)]),
            (.stacked,[upper,lower],[upper,CGRect(x:0,y:554,width:2129,height:547)])
        ] {
            let plan = Rotation(axis:axis,targets:targets)
            func result(_ frames: [CGRect]) -> Rotation.Outcome {
                plan.commit(origins:targets.reversed(),initial:targets,read:{ frames[$0] },
                            write:{ _,_ in },recover:{ _,_ in },wait:{})
            }
            XCTAssertEqual(result(actual),.placed(actual))
            var overlap = actual
            overlap[1] = overlap[1].offsetBy(dx:axis == .sideBySide ? -3 : 0,
                                             dy:axis == .stacked ? -3 : 0)
            XCTAssertEqual(result(overlap),.rejected)
            var unresponsive = actual
            unresponsive[1].size = axis == .sideBySide ? CGSize(width:1000,height:1102) :
                CGSize(width:2129,height:500)
            XCTAssertEqual(result(unresponsive),.rejected)
        }
    }

    func testGroupCommitAcceptsQuantizedInwardSnapForTLayout() {
        let targets = [CGRect(x:0,y:0,width:1063,height:1105),CGRect(x:1065,y:0,width:1063,height:552),
                       CGRect(x:1065,y:554,width:1063,height:551)]
        let transitions = targets.map { FrameTransition(from:.zero,to:$0) }
        var frames = targets
        frames[1].size = CGSize(width:1065,height:547)
        var recovered = false
        XCTAssertEqual(GroupLayout.commit(transitions,read:{ frames[$0] },write:{ _,_ in true },
                                          recover:{ _,_ in recovered = true }),.placed)
        XCTAssertTrue(recovered)
        frames[1].size.height = 555
        let result = GroupLayout.commit(transitions,read:{ frames[$0] },write:{ _,_ in true })
        if case .failed = result {} else { XCTAssertTrue(false) }
    }

    func testZeroGapQuantizedOvershootAdjustsNeighborWithoutOverlap() {
        let area = CGRect(x:0,y:0,width:1800,height:900)
        let targets = GroupLayout.equalThirds.slotFrames(in:area,gap:0,margin:0)
        var incoming = targets[0]
        incoming.size.width += 2
        var fitting = GroupLayout.Fitting(targets:targets,gap:0,knownMinimums:[:])
        guard let next = fitting.retry(after:[.init(index:0,actual:incoming)],requested:targets) else {
            XCTAssertTrue(false)
            return
        }
        XCTAssertEqual(next[0].width,602)
        XCTAssertEqual(next[1].width + next[2].width,1198)
        XCTAssertEqual(next[0].maxX,next[1].minX)
        XCTAssertEqual(next[1].maxX,next[2].minX)
        XCTAssertFalse(next[0].intersects(next[1]) || next[1].intersects(next[2]))
    }
}

extension GeometryTests {
    func testThreeWayFallbackUsesHorizontalRowsAndMarginRecovery() {
        let area = CGRect(x:0,y:0,width:1512,height:920)
        let gap: CGFloat = 2
        let targets = GroupLayout.equalThirds.slotFrames(in:area,gap:gap,margin:20)
        let minimums = Dictionary(uniqueKeysWithValues:targets.indices.map {
            ($0,CGSize(width:1200,height:300))
        })

        XCTAssertNil(GroupLayout.Fitting(targets:targets,gap:gap,knownMinimums:minimums).targets)
        let fitting = GroupLayout.Fitting(targets:targets,gap:gap,knownMinimums:minimums,workArea:area)
        guard let rows = fitting.targets, rows.count == 3 else {
            XCTAssertTrue(false,"Expected three horizontal rows after reclaiming the outer margin")
            return
        }

        let ordered = rows.sorted { $0.minY < $1.minY }
        XCTAssertEqual(ordered[0].minY,area.minY)
        XCTAssertEqual(ordered[2].maxY,area.maxY)
        for row in ordered {
            XCTAssertEqual(row.minX,area.minX)
            XCTAssertEqual(row.width,area.width)
            XCTAssertGreaterThanOrEqual(row.height,300)
            XCTAssertTrue(area.contains(row))
        }
        for (upper, lower) in zip(ordered,ordered.dropFirst()) {
            XCTAssertEqual(lower.minY-upper.maxY,gap)
            XCTAssertFalse(upper.intersects(lower))
        }
    }

    func testRotationRetriesSlowUnchangedFrameBeforeRejecting() {
        let original = [CGRect(x:0,y:0,width:500,height:802),
                        CGRect(x:502,y:0,width:500,height:802)]
        let targets = [CGRect(x:0,y:0,width:1002,height:400),
                       CGRect(x:0,y:402,width:1002,height:400)]
        let plan = Rotation(axis:.stacked,targets:targets)
        var live = original
        var pending = original
        var waits = 0
        var writes = [0,0]
        let outcome = plan.commit(origins:original,initial:targets,read:{ live[$0] },
                                  write:{ index, target in
                                      writes[index] += 1
                                      pending[index] = target
                                  },recover:{ _,_ in },wait:{
                                      waits += 1
                                      // Two unchanged attempts, each with a write and recovery wait.
                                      if waits == 5 { live = pending }
                                  })

        XCTAssertEqual(outcome,.placed(targets))
        XCTAssertEqual(writes,[3,3])
        XCTAssertEqual(waits,5)
    }
}


extension GeometryTests {
    func testRotationSpendsGapBeforeRejectingMeasuredMinimums() {
        for span in [CGFloat(1104),1103] {
            let targets = [CGRect(x:0,y:0,width:500,height:700),
                           CGRect(x:508,y:0,width:span-508,height:700)]
            let initial = [CGRect(x:0,y:0,width:span,height:350),
                           CGRect(x:0,y:350,width:span,height:350)]
            let minimums: [CGFloat] = [503,600]
            var actual = initial
            func apply(_ index: Int, _ target: CGRect) {
                actual[index] = target
                actual[index].size.width = max(target.width,minimums[index])
            }
            let plan = Rotation(axis:.sideBySide,targets:targets)
            let outcome = plan.commit(origins:initial,initial:targets,read:{ actual[$0] },
                                      write:apply,recover:apply,wait:{})
            XCTAssertEqual(outcome,.placed(actual))
            XCTAssertEqual(actual.map(\.width),minimums)
            XCTAssertEqual(actual[1].minX-actual[0].maxX,span-1103)
            XCTAssertFalse(actual[0].intersects(actual[1]))
        }
    }
}

extension GeometryTests {
    func testDividerStepAdaptiveSettleAndCrossAxisReflowInThreeWaySplit() {
        let previous = [CGRect(x:0,y:0,width:500,height:800),
                        CGRect(x:502,y:0,width:498,height:399),
                        CGRect(x:502,y:401,width:498,height:399)]
        let targets = [CGRect(x:0,y:0,width:450,height:800),
                       CGRect(x:452,y:0,width:548,height:399),
                       CGRect(x:452,y:401,width:548,height:399)]
        var live = previous
        var waits = 0
        var pending: CGSize?
        let settled = DividerStep.apply(previous:previous,targets:targets,read:{ live[$0] },
            size:{ i, size in
                if i == 0 { pending = size }
                else { live[i].size = size }
            },move:{ live[$0].origin = $1 },settle:{
                waits += 1
                if waits == 2, let pending {
                    live[0].size = pending
                    live[0].size.height -= 2
                }
            })
        var accepted = targets
        accepted[0].size.height -= 2
        XCTAssertEqual(settled,.accepted(accepted))
        XCTAssertEqual(waits,2)

        live = previous
        waits = 0
        var restoring = false
        var rollbackWaits = 0
        let blocked = DividerStep.apply(previous:previous,targets:targets,read:{ live[$0] },
            size:{ i, size in
                if i == 0 && size == previous[0].size {
                    restoring = true
                } else {
                    live[i].size = size
                    if i == 0 { live[i].size.width = 475 }
                }
            },move:{ live[$0].origin = $1 },settle:{
                if restoring {
                    rollbackWaits += 1
                    if rollbackWaits == 2 { live[0] = previous[0] }
                }
            })
        XCTAssertEqual(blocked,.blocked(0,CGSize(width:475,height:0)))
        XCTAssertEqual(rollbackWaits,2)
        XCTAssertEqual(live,previous)
    }

    func testDividerStepRejectsCrossAxisReflowWhenItCausesOverlap() {
        let previous = [CGRect(x:0,y:0,width:500,height:800),
                        CGRect(x:502,y:0,width:498,height:399),
                        CGRect(x:502,y:400,width:498,height:400)]
        let targets = [CGRect(x:0,y:0,width:450,height:800),
                       CGRect(x:452,y:0,width:548,height:399),
                       CGRect(x:452,y:400,width:548,height:400)]
        var live = previous
        let result = DividerStep.apply(previous:previous,targets:targets,read:{ live[$0] },
            size:{ i, size in
                live[i].size = size
                if i == 1 && size == targets[1].size { live[i].size.height += 2 }
            },move:{ live[$0].origin = $1 },settle:{})
        XCTAssertEqual(result,.blocked(1,.zero))
        XCTAssertEqual(live,previous)
    }
}

extension GeometryTests {
    func testGroupCommitRecoversWhenSlowWindowStillReportsOversizedFrame() {
        let area = CGRect(x:0,y:0,width:2128,height:900)
        let targets = GroupLayout.equalThirds.slotFrames(in:area,gap:2,margin:0)
        XCTAssertEqual(targets[0].width,708)
        let transitions = targets.map { FrameTransition(from:$0,to:$0) }
        var actual = targets
        actual[0].size.width = 800
        XCTAssertTrue(actual[0].intersects(actual[1]))

        var recoverCalls = 0
        var settleCalls = 0
        var pending: CGRect?
        let outcome = GroupLayout.commit(transitions,read:{ actual[$0] },write:{ _,_ in true },
                                         settle:{
                                             settleCalls += 1
                                             if let pending { actual[0] = pending }
                                         },recover:{ index, target in
                                             recoverCalls += 1
                                             XCTAssertEqual(index,0)
                                             XCTAssertEqual(settleCalls,1)
                                             pending = target
                                         },restoreOnFailure:false)

        XCTAssertEqual(outcome,.placed)
        XCTAssertEqual(recoverCalls,1)
        XCTAssertEqual(settleCalls,2)
        XCTAssertEqual(actual,targets)
    }
}

extension GeometryTests {
    func testAlternateRotationConvertsTLayoutToThreeColumnsWhenStackedPairCannotFitSideBySide() {
        let upper = CGRect(x:1024,y:0,width:1104,height:551)
        let lower = CGRect(x:1024,y:553,width:1104,height:551)
        let full = CGRect(x:0,y:0,width:1022,height:1104)
        let frames = [upper,lower,full]
        let widths: [CGFloat] = [375,800,600]
        let minimums = Dictionary(uniqueKeysWithValues:widths.enumerated().map {
            ($0.offset,CGSize(width:$0.element,height:0))
        })
        XCTAssertTrue(widths[0]+widths[1]+2 > upper.width)
        guard let targets = GroupLayout.alternateRotation(frames:frames,from:.stacked,gap:2,minimums:minimums),
              targets.count == 3 else {
            XCTAssertTrue(false,"Expected three columns")
            return
        }
        for (target, minimum) in zip(targets,widths) {
            XCTAssertGreaterThanOrEqual(target.width,minimum)
            XCTAssertEqual(target.minY,0)
            XCTAssertEqual(target.height,1104)
        }
        let ordered = [targets[2],targets[0],targets[1]]
        XCTAssertEqual(ordered[0].minX,0)
        XCTAssertEqual(ordered[2].maxX,2128)
        for (left, right) in zip(ordered,ordered.dropFirst()) {
            XCTAssertEqual(right.minX-left.maxX,2)
            XCTAssertFalse(left.intersects(right))
        }
    }
}

extension GeometryTests {
    func testRotationShrinksGapToOnePointAfterEdgeResizeLeavesOnePointSlack() {
        let original = [CGRect(x:0,y:0,width:662,height:1104),CGRect(x:664,y:0,width:662,height:1104)]
        let targets = [CGRect(x:0,y:0,width:1326,height:551),CGRect(x:0,y:553,width:1326,height:551)]
        let plan = Rotation(axis:.stacked,targets:targets)
        var actual = original
        func apply(_ index: Int, _ target: CGRect) {
            actual[index] = target
            actual[index].size.height = max(target.height,index == 0 ? 536 : 600)
        }
        var nativeTargets: [CGFloat] = []
        let outcome = plan.commit(origins:original,initial:targets,read:{ actual[$0] },
                                  write:apply,recover:apply,wait:{},edgeResize:{ index, target in
            nativeTargets.append(target.height)
            guard index == 0 else { return false }
            actual[index] = CGRect(x:target.minX,y:target.minY,width:target.width,height:503)
            return true
        })
        XCTAssertEqual(nativeTargets,[504])
        XCTAssertEqual(outcome,.placed(actual))
        XCTAssertEqual(actual.map(\.height),[503,600])
        XCTAssertEqual(actual[1].minY-actual[0].maxY,1)
        XCTAssertEqual(actual[1].maxY,1104)
        XCTAssertFalse(actual[0].intersects(actual[1]))
    }

    func testAlternateRotationPlacesTallestMinimumWindowAsFullHeightColumnInTLayout() {
        let discord = CGRect(x:0,y:30,width:800,height:1104)
        let gemini = CGRect(x:802,y:30,width:650,height:1104)
        let chatGPT = CGRect(x:1454,y:30,width:674,height:1104)
        let frames = [gemini,chatGPT,discord]
        let minimums = [0:CGSize(width:375,height:536),1:CGSize(width:480,height:600),
                        2:CGSize(width:800,height:535)]
        guard let targets = GroupLayout.alternateRotation(frames:frames,from:.sideBySide,gap:2,minimums:minimums) else {
            XCTAssertTrue(false,"Expected the original three windows to fit in a T")
            return
        }
        XCTAssertEqual(targets[1].height,1104)
        XCTAssertEqual(targets[2].minX,targets[0].minX)
        XCTAssertEqual(targets[0].minY-targets[2].maxY,2)
        for i in targets.indices {
            XCTAssertGreaterThanOrEqual(targets[i].width,minimums[i]!.width)
            XCTAssertGreaterThanOrEqual(targets[i].height,minimums[i]!.height)
            for j in targets.indices where j > i { XCTAssertFalse(targets[i].intersects(targets[j])) }
        }
        XCTAssertEqual(targets.reduce(CGRect.null) { $0.union($1) },CGRect(x:0,y:30,width:2128,height:1104))
    }
}

extension GeometryTests {
    func testAlternateRotationKeepsStackOnRequestedSideForRightAndLeftPairs() {
        let columns = GroupLayout.equalThirds.slotFrames(in:CGRect(x:0,y:0,width:2128,height:1104),gap:2,margin:0)
        for right in [false,true] {
            let order = right ? [1,2,0] : [0,1,2]
            guard let targets = GroupLayout.alternateRotation(frames:order.map { columns[$0] },
                from:.sideBySide,gap:2,minimums:[1:CGSize(width:480,height:600)]) else {
                XCTAssertTrue(false,"Expected three windows in a T")
                continue
            }
            XCTAssertEqual(targets[1].height,1104)
            for index in [0,2] {
                XCTAssertTrue(right ? targets[index].minX > targets[1].maxX : targets[index].maxX < targets[1].minX)
            }
            XCTAssertEqual(targets[0].minX,targets[2].minX)
            XCTAssertFalse(targets[0].intersects(targets[2]))
        }
    }

    func testRotationSkipsEdgeResizeWhenDeficitExceedsThreshold() {
        let original = [CGRect(x:0,y:0,width:600,height:1000),CGRect(x:602,y:0,width:600,height:1000)]
        let targets = [CGRect(x:0,y:0,width:1202,height:499),CGRect(x:0,y:501,width:1202,height:499)]
        let plan = Rotation(axis:.stacked,targets:targets)
        var actual = original
        func clamp(_ index: Int, _ frame: CGRect) {
            actual[index] = frame
            actual[index].size.height = max(600,frame.height)
        }
        var edgeCalls = 0
        let result = plan.commit(origins:original,initial:targets,read:{ actual[$0] },
                                 write:clamp,recover:clamp,wait:{},edgeResize:{ _,_ in
                                     edgeCalls += 1
                                     return false
                                 })
        XCTAssertEqual(edgeCalls,0)
        let minimum = CGSize(width:0,height:600)
        XCTAssertEqual(result,.constrained([0:minimum,1:minimum]))
    }
}

extension GeometryTests {
    func testDividerStepUsesEdgeRepairWhenUntouchedAxisSnapsBackDuringThreeSplitDrag() {
        let previous = [CGRect(x:0,y:0,width:800,height:1104),
                        CGRect(x:802,y:0,width:1326,height:504),
                        CGRect(x:802,y:504,width:1326,height:600)]
        let targets = [CGRect(x:0,y:0,width:1000,height:1104),
                       CGRect(x:1002,y:0,width:1126,height:504),
                       CGRect(x:1002,y:504,width:1126,height:600)]
        var live = previous
        var repaired: [Int] = []
        let result = DividerStep.apply(previous:previous,targets:targets,read:{ live[$0] },
            size:{ index, size in
                live[index].size = size
                if index == 1 { live[index].size.height = 536 }
            },move:{ live[$0].origin = $1 },settle:{},edgeRepair:{ index, target in
                repaired.append(index)
                XCTAssertEqual(target.height,504)
                live[index] = target
                return live[index]
            })
        XCTAssertEqual(repaired,[1])
        XCTAssertEqual(result,.accepted(targets))
        XCTAssertEqual(live,targets)
    }
}

extension GeometryTests {
    func testDividerChainShrinksTheFarWindowAfterTheMiddleReachesMinimum() {
        let row = [CGRect(x:0,y:0,width:400,height:700),
                   CGRect(x:402,y:0,width:300,height:700),
                   CGRect(x:704,y:0,width:400,height:700)]
        for axis in PairAxis.allCases {
            for reversed in [false,true] {
                let seam = reversed ? 1 : 0
                let direction: CGFloat = reversed ? -1 : 1
                let result = DividerStep.resizeChain(row.map(axis.oriented),axis:axis,seamAfter:seam,
                                                     delta:direction*250,minimums:[200,300,200])
                let actual = result.frames.map(axis.oriented)
                XCTAssertEqual(actual.map(\.width),reversed ? [200,300,600] : [600,300,200])
                XCTAssertEqual(result.limit,reversed ? 0 : 2)
                XCTAssertEqual(actual.first?.minX,row.first?.minX)
                XCTAssertEqual(actual.last?.maxX,row.last?.maxX)
                for (left,right) in zip(actual,actual.dropFirst()) {
                    XCTAssertEqual(right.minX-left.maxX,2)
                    XCTAssertFalse(left.intersects(right))
                }
            }
        }
    }
}
