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
    func testDiagonalDragChecksTheIntermediateSizeBeforeAnyWrite() {
        for axis in PairAxis.allCases {
            func size(_ width: CGFloat,_ height: CGFloat) -> CGSize {
                axis.oriented(CGRect(x:0,y:0,width:width,height:height)).size
            }
            let floor = size(0,536), small = size(1326,511)
            XCTAssertTrue(DividerStep.requiresEdge(from:small,to:size(1240,599),floor:floor))
            XCTAssertTrue(DividerStep.requiresEdge(from:small,to:size(1400,511),floor:floor))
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

    func testClickActionsSurroundDividerAndFitAtCorner() {
        let bounds = CGRect(x:-1200,y:24,width:1200,height:760)
        let center = CGRect(x:-620,y:370,width:24,height:60)
        let cards = Geometry.dividerActionFrames(around:center,in:bounds,size:28,gap:7).compactMap { $0 }
        XCTAssertEqual(cards.count,4)
        if cards.count == 4 {
            XCTAssertTrue(cards[0].maxY < center.minY)
            XCTAssertTrue(cards[1].minY > center.maxY)
            XCTAssertTrue(cards[2].maxX < center.minX)
            XCTAssertTrue(cards[3].minX > center.maxX)
        }
        let corner = CGRect(x:-1200,y:24,width:24,height:60)
        let fitted = Geometry.dividerActionFrames(around:corner,in:bounds,size:28,gap:7).compactMap { $0 }
        XCTAssertEqual(fitted.count,4)
        XCTAssertTrue(fitted.allSatisfy { bounds.contains($0) && !$0.intersects(corner) })
        for i in fitted.indices {
            XCTAssertTrue(fitted.indices.filter { $0 != i }.allSatisfy { !fitted[$0].intersects(fitted[i]) })
        }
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
                        frame.size.width = max(550,frame.width)
                        state[i] = axis.oriented(frame)
                    }
                    pending.removeAll()
                },edgeResize:{ i,target in
                    guard i == responsive else { return false }
                    state[i] = target
                    return true
                })
                if responsive < 0 { XCTAssertEqual(outcome,.rejected) }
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
        for height in [CGFloat(1014),1084,1107] {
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
            if height < 1084 {
                XCTAssertEqual(result,.constrained([0:CGSize(width:0,height:600),1:CGSize(width:0,height:484)]))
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
        XCTAssertEqual(state[1].height,505)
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
            XCTAssertEqual(state[0].height,temporary ? 600 : 619)
            XCTAssertEqual(state[1].height,temporary ? 502 : 483)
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
        XCTAssertEqual(Layout.sixth6.unitRect(portrait:true)?.maxY,1)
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

    func testFourActionsFitNearTopEdgeInBothOrientations() {
        let screen = CGRect(x:-800,y:30,width:800,height:600)
        for bar in [CGRect(x:-400,y:35,width:24,height:100), CGRect(x:-450,y:35,width:100,height:24)] {
            let buttons = Geometry.dividerActionFrames(around:bar,in:screen,size:28,gap:7).compactMap { $0 }
            XCTAssertEqual(buttons.count,4)
            XCTAssertTrue(buttons.allSatisfy { screen.contains($0) && !$0.intersects(bar) })
            for (index,button) in buttons.enumerated() {
                XCTAssertTrue(buttons.dropFirst(index+1).allSatisfy { !$0.intersects(button) })
            }
        }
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
