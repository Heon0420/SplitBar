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

    func testFittedQuadrantsUseSharedBoundariesAndRejectInfeasibleSizes() {
        let display = CGRect(x:0,y:24,width:1440,height:1000)
        let targets = GroupLayout.equalQuadrants.slotFrames(in:display,gap:2,margin:0)
        let minima = [0:CGSize(width:800,height:620), 3:CGSize(width:500,height:350)]
        let fitted = GroupLayout.fitTargets(targets,minimumSizes:minima,gap:2)!
        XCTAssertEqual(fitted.map(\.width),[800,638,800,638])
        XCTAssertEqual(fitted.map(\.height),[620,620,378,378])
        XCTAssertEqual(fitted[0].maxY + 2,fitted[2].minY)
        XCTAssertEqual(fitted[1].minX,fitted[3].minX)
        XCTAssertEqual(fitted[3].maxY,display.maxY)
        XCTAssertNil(GroupLayout.fitTargets(targets,minimumSizes:[0:minima[0]!,3:CGSize(width:700,height:400)],gap:2))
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
        XCTAssertEqual(first[0].width,600)
        XCTAssertTrue(fitting.learn(from:[.init(index:1,actual:CGRect(x:602,y:25,width:470,height:920))],requested:first))
        let adjusted = fitting.targets!
        XCTAssertEqual(adjusted.map(\.width),[600,470,426])
        XCTAssertEqual(adjusted[2].maxX,area.maxX)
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

    func testReducedGroupUsesOnlySurvivingSlotsInReadingOrder() {
        let quadrants = GroupLayout.equalQuadrants.slotFrames(in:screen,gap:2,margin:0)
        let shuffled = [quadrants[3],quadrants[1],quadrants[0],quadrants[2]]
        let thirds = GroupLayout.reducedLayout(targets:shuffled,excluding:[1])
        XCTAssertEqual(thirds?.layout,.equalThirds)
        XCTAssertEqual(thirds?.indices,[2,3,0])
        let halves = GroupLayout.reducedLayout(targets:shuffled,excluding:[0,1])
        XCTAssertEqual(halves?.layout,.equalHalves)
        XCTAssertEqual(halves?.indices,[2,3])
        XCTAssertNil(GroupLayout.reducedLayout(targets:shuffled,excluding:[1,2,3]))
        XCTAssertNil(GroupLayout.reducedLayout(targets:shuffled,excluding:[]))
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
        XCTAssertNil(GroupLayout.equalQuadrants.targets(for:[right,left,right],in:screen,gap:2,margin:0))
        XCTAssertEqual(GroupLayout.equalHalves.targets(for:[right,left],in:screen,gap:2,margin:10), [
            Geometry.fit(unit:Layout.right.unitRect()!,in:screen,gap:2,margin:10),
            Geometry.fit(unit:Layout.left.unitRect()!,in:screen,gap:2,margin:10)
        ])
    }
    func testGroupLayoutUsesFourQuadrantsWithGapOnAnOffsetDisplay() {
        let screen = CGRect(x:-1513,y:-900,width:1513,height:901)
        let positions = [CGPoint(x:-700,y:-330),CGPoint(x:-1400,y:-850),CGPoint(x:-1350,y:-380),CGPoint(x:-720,y:-800)]
        let frames = positions.map { CGRect(origin:$0,size:CGSize(width:300,height:200)) }
        let expected: [Layout] = [.bottomRight,.topLeft,.bottomLeft,.topRight]
        XCTAssertEqual(GroupLayout.equalQuadrants.targets(for:frames,in:screen,gap:3,margin:10),
                       expected.map { Geometry.fit(unit:$0.unitRect()!,in:screen,gap:3,margin:10) })
    }
    func testGroupLayoutRollsBackEveryWindowIfAnAppClampsItsSize() {
        let originals = (0..<4).map { CGRect(x:$0*85,y:45,width:420,height:310) }
        let targets = GroupLayout.equalQuadrants.targets(for:originals,in:screen,gap:2,margin:0)!
        let transitions = zip(originals,targets).map { FrameTransition(from:$0.0,to:$0.1) }
        var frames = originals
        let failure = GroupLayout.commit(transitions,read:{ frames[$0] },write:{ index,frame in
            frames[index] = frame
            if index == 2 && frame == targets[index] { frames[index].size.height += 80 }
            if index == 0 && frame == targets[index] { frames[index].size.width += 60 }
            return true
        })
        if case .failed(let windows) = failure {
            XCTAssertEqual(windows.map(\.index),[0,2])
            XCTAssertEqual(windows.map(\.actual),[
                CGRect(origin:targets[0].origin,size:CGSize(width:targets[0].width+60,height:targets[0].height)),
                CGRect(origin:targets[2].origin,size:CGSize(width:targets[2].width,height:targets[2].height+80))
            ])
        } else { XCTAssertTrue(false,"Expected the constrained windows to be identified") }
        XCTAssertEqual(frames, originals)
        XCTAssertEqual(GroupLayout.commit(transitions,read:{ frames[$0] },write:{ frames[$0] = $1; return false }),.placed)
        XCTAssertEqual(frames, targets)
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

    func testBothButtonsStaySeparateFromDividerInBothOrientations() {
        let screen = CGRect(x:-800,y:30,width:800,height:600)
        for bar in [CGRect(x:-400,y:190,width:24,height:100), CGRect(x:-450,y:190,width:100,height:24)] {
            let buttons = Geometry.dividerButtons(around:bar,in:screen,size:28,gap:7)
            XCTAssertEqual(buttons.swap?.midX,bar.midX)
            XCTAssertEqual(buttons.balance?.midX,bar.midX)
            XCTAssertEqual(buttons.swap?.maxY,bar.minY-7)
            XCTAssertEqual(buttons.balance?.minY,bar.maxY+7)
            XCTAssertFalse(buttons.swap?.intersects(bar) ?? true)
            XCTAssertFalse(buttons.balance?.intersects(bar) ?? true)
        }
    }

    func testButtonsUseAvailableSideWithoutOverlappingAtScreenTop() {
        let screen = CGRect(x:-800,y:30,width:800,height:600)
        let bar = CGRect(x:-800,y:34,width:15,height:100)
        let buttons = Geometry.dividerButtons(around:bar,in:screen,size:28,gap:7)
        XCTAssertEqual(buttons.swap?.minX,screen.minX)
        XCTAssertEqual(buttons.swap?.minY,bar.maxY+7)
        XCTAssertEqual(buttons.balance?.minX,screen.minX+35)
        XCTAssertEqual(buttons.balance?.minY,bar.maxY+7)
        let smallScreen = CGRect(x:-800,y:30,width:800,height:110)
        let unavailable = Geometry.dividerButtons(around:bar,in:smallScreen,size:28,gap:7)
        XCTAssertNil(unavailable.swap)
        XCTAssertNil(unavailable.balance)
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

    func testEvenSplitHidesBalanceButtonIncludingOddPixelRounding() {
        let screen = CGRect(x:0,y:0,width:1600,height:900)
        let bar = CGRect(x:495,y:190,width:24,height:100)
        for axis in PairAxis.allCases {
            let first = axis.oriented(CGRect(x:0,y:20,width:501,height:800))
            let second = axis.oriented(CGRect(x:503,y:20,width:500,height:800))
            let changed = axis.oriented(CGRect(x:503,y:20,width:320,height:800))
            XCTAssertTrue(axis.isEvenSplit(first,second))
            XCTAssertFalse(axis.isEvenSplit(first,changed))
            let positions = Geometry.dividerButtons(around:bar,in:screen,size:28,gap:7,
                                                    showsBalance:!axis.isEvenSplit(first,second))
            XCTAssertTrue(positions.swap != nil)
            XCTAssertNil(positions.balance)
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
