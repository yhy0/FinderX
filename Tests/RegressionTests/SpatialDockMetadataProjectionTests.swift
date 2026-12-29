import AppKit
import CoreGraphics
import XCTest
@testable import FinderX

final class SpatialDockMetadataProjectionTests:XCTestCase {
    /// Exact pre-optimization projection: an independent reference, not
    /// another path through the production implementation.
    private func legacy(_ rows: NSArray, pids: Set<pid_t>) -> SpatialDockSpaceScope.WindowMetadata? {
        guard let rows = rows as? [[String:Any]] else { return nil }
        var result = SpatialDockSpaceScope.WindowMetadata()
        for row in rows {
            guard let pid=row[kCGWindowOwnerPID as String] as? pid_t,pids.contains(pid),
                  let id=row[kCGWindowNumber as String] as? CGWindowID,id != 0 else{continue}
            result.rawOwners[id]=pid
            guard row[kCGWindowLayer as String] as? Int==0,
                  let dict=row[kCGWindowBounds as String] as? [String:Any],
                  let bounds=CGRect(dictionaryRepresentation:dict as CFDictionary),
                  bounds.width>=64,bounds.height>=48,result.records[id]==nil else{continue}
            let w=SpatialDockWindow(id:id,pid:pid,bounds:bounds)
            result.records[id]=w
            result.ids[pid,default:[]].append(id)
            if row[kCGWindowIsOnscreen as String] as? Bool==true,
               (row[kCGWindowAlpha as String] as? Double ?? 1)>0.01 {result.visible[id]=w}
        }
        return result
    }

    private func same(_ a:SpatialDockSpaceScope.WindowMetadata, _ b:SpatialDockSpaceScope.WindowMetadata) -> Bool {
        a.ids == b.ids && a.rawOwners == b.rawOwners && a.records == b.records && a.visible == b.visible
    }

    func testLazyQuartzProjectionPreservesHiddenAuxiliaryDuplicateAndInvalidWindowEvidence() throws {
        func row(_ id:UInt32,_ pid:Int32,_ layer:Int,_ width:CGFloat,_ height:CGFloat,
                 _ visible:Bool,_ alpha:Double?) -> [String:Any] {
            var value:[String:Any] = [
                kCGWindowNumber as String: NSNumber(value:id),
                kCGWindowOwnerPID as String: NSNumber(value:pid),
                kCGWindowLayer as String: NSNumber(value:layer),
                kCGWindowBounds as String: CGRect(x:-500,y:30,width:width,height:height).dictionaryRepresentation as NSDictionary,
                kCGWindowIsOnscreen as String: NSNumber(value:visible),
                // Deliberately irrelevant metadata: production should never
                // materialize it for processes not in the regular inventory.
                "fixture.unused":String(repeating:"x",count:100)
            ]
            if let alpha {value[kCGWindowAlpha as String]=NSNumber(value:alpha)}
            return value
        }
        let values:[Any] = [
            row(1,42,0,500,300,true,1),
            row(2,42,0,500,300,false,1),
            row(3,42,0,500,300,true,0),
            row(4,42,3,500,300,true,1),
            row(5,42,0,20,20,true,1),
            row(6,43,0,500,300,true,nil),
            row(7,44,0,500,300,true,1),
            row(0,42,0,500,300,true,1),
            row(1,42,0,900,900,true,1), // first eligible record wins
            [kCGWindowNumber as String:8,kCGWindowOwnerPID as String:42,kCGWindowLayer as String:0],
            [kCGWindowNumber as String:9,kCGWindowLayer as String:0]
        ]
        let rows=values as NSArray
        let pids:Set<pid_t>=[42,43]
        let prior=try XCTUnwrap(legacy(rows,pids:pids))
        let current=try XCTUnwrap(SpatialDockSpaceScope.projectQuartzMetadata(rows:rows,regularPIDs:pids))
        XCTAssertTrue(same(current,prior))
        XCTAssertEqual(Set(current.rawOwners.keys),[1,2,3,4,5,6,8])
        XCTAssertEqual(Set(current.records.keys),[1,2,3,6])
        XCTAssertEqual(Set(current.visible.keys),[1,6])
        XCTAssertEqual(current.ids[42],[1,2,3])
        XCTAssertEqual(current.records[1]?.bounds.width,500)
        // Ordinary primary clicks need all process-owned layer-zero IDs
        // before considering an entire-process move. Reuse the very same
        // Quartz list, including tiny/unknown-geometry surfaces and hidden
        // windows; omit high-layer or unrelated PID records. The periodic
        // hot path doesn't allocate these sets.
        XCTAssertNil(current.layerZeroOwners)
        let click = try XCTUnwrap(SpatialDockSpaceScope.projectQuartzMetadata(rows:rows,regularPIDs:pids,
                                                                            collectLayerZeroOwnership:true))
        XCTAssertTrue(same(click,current))
        XCTAssertEqual(click.layerZeroOwners?[42],[1,2,3,5,8])
        XCTAssertEqual(click.layerZeroOwners?[43],[6])
        XCTAssertNil(click.layerZeroOwners?[44])
        XCTAssertNil(SpatialDockSpaceScope.projectQuartzMetadata(rows:(values+["invalid non-dictionary row"]) as NSArray,regularPIDs:pids),
                     "Incomplete inventory must never authorize app-only absence proof")
    }

    func testMetadataDiagnosticContainsOnlySubstageDurationsAndCounts() {
        let detail=SpatialDockSpaceScope.MetadataTiming(fetch:0.500,bridge:0.0001,projection:0.002,rows:3135,regularRows:231,standardRows:65)
        let timing=SpatialDockProbeTiming(generation:1,submitted:10,workerStarted:10,
                                          topology:0.005,metadata:0.502,membership:0.030,
                                          workerFinished:10.54,delivered:10.55,metadataDetail:detail)
        XCTAssertTrue(timing.stages.contains("metadataMs=502"))
        XCTAssertTrue(timing.stages.contains("metadataFetchMs=500"))
        XCTAssertTrue(timing.stages.contains("metadataProjectMs=2"))
        XCTAssertTrue(timing.stages.contains("metadataRows=3135 metadataRegularRows=231 metadataStandardRows=65"))
    }

    func testMembershipDiagnosticRecordsOnlyCountsWallAndCPU() {
        let detail=SpatialDockSpaceScope.MembershipDiagnostics()
        XCTAssertEqual(detail.measure(.activeForward){42},42)
        _=detail.measure(.activeForward){1}
        _=detail.measure(.unlistedReverse){true}
        let value=detail.timing
        XCTAssertEqual(value.samples[.activeForward]?.count,2)
        XCTAssertEqual(value.samples[.unlistedReverse]?.count,1)
        XCTAssertNil(value.samples[.runningApps])
        let timing=SpatialDockProbeTiming(generation:1,submitted:10,workerStarted:10,
            workerFinished:10.1,delivered:10.1,membershipDetail:value)
        XCTAssertTrue(timing.stages.contains("member_activeForward=2/"))
        XCTAssertTrue(timing.stages.contains("member_unlistedReverse=1/"))
        XCTAssertFalse(timing.stages.contains("member_runningApps"))
    }

    /// Actual user machine inventory read-only. No WindowServer mutation,
    /// input events, process launching, title/ID reporting or screen capture.
    @MainActor
    func testLiveReadOnlyMetadataReferenceParityAndStages() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_METADATA_STAGE_PERF"]=="1" else {
            throw XCTSkip("Opt-in read-only Quartz metadata stage measurement")
        }
        let pids=Set(NSWorkspace.shared.runningApplications.filter{!$0.isTerminated && $0.activationPolicy == .regular}.map(\.processIdentifier))
        // A single worker; no actual window/Space interaction.
        struct Result:Sendable {
            var fetch=[Double]();var reference=[Double]();var projection=[Double]();var bridge=[Double]()
            var mismatch=0;var invalid=0;var count=[Double]()
        }
        let result=await Task.detached(priority:.utility) { () -> Result in
            var result=Result()
            let prior: (NSArray,Set<pid_t>) -> SpatialDockSpaceScope.WindowMetadata? = { rows,pids in
                // The reference projection is exactly the old implementation.
                guard let raw = rows as? [[String:Any]] else{return nil}
                var r = SpatialDockSpaceScope.WindowMetadata()
                for row in raw {
                    guard let pid=row[kCGWindowOwnerPID as String] as? pid_t,pids.contains(pid),
                          let id=row[kCGWindowNumber as String] as? CGWindowID,id != 0 else{continue}
                    r.rawOwners[id]=pid
                    guard row[kCGWindowLayer as String] as? Int==0,
                          let dict=row[kCGWindowBounds as String] as? [String:Any],
                          let bounds=CGRect(dictionaryRepresentation:dict as CFDictionary),
                          bounds.width>=64,bounds.height>=48,r.records[id]==nil else{continue}
                    let w=SpatialDockWindow(id:id,pid:pid,bounds:bounds)
                    r.records[id]=w;r.ids[pid,default:[]].append(id)
                    if row[kCGWindowIsOnscreen as String] as? Bool==true,
                       (row[kCGWindowAlpha as String] as? Double ?? 1)>0.01 {r.visible[id]=w}
                }
                return r
            }
            for i in 0..<40 {
                autoreleasepool {
                    let t0=ProcessInfo.processInfo.systemUptime
                    guard let raw=CGWindowListCopyWindowInfo([.optionAll,.excludeDesktopElements],kCGNullWindowID) else {result.invalid+=1;return}
                    let t1=ProcessInfo.processInfo.systemUptime
                    let rows=raw as NSArray
                    let t2=ProcessInfo.processInfo.systemUptime
                    var a:SpatialDockSpaceScope.WindowMetadata?
                    var b:SpatialDockSpaceScope.WindowMetadata?
                    let s=ProcessInfo.processInfo.systemUptime
                    if i%2==0 {
                        a=prior(rows,pids)
                        let t=ProcessInfo.processInfo.systemUptime
                        b=SpatialDockSpaceScope.projectQuartzMetadata(rows:rows,regularPIDs:pids)
                        result.reference.append((t-s)*1000);result.projection.append((ProcessInfo.processInfo.systemUptime-t)*1000)
                    } else {
                        b=SpatialDockSpaceScope.projectQuartzMetadata(rows:rows,regularPIDs:pids)
                        let t=ProcessInfo.processInfo.systemUptime
                        a=prior(rows,pids)
                        result.projection.append((t-s)*1000);result.reference.append((ProcessInfo.processInfo.systemUptime-t)*1000)
                    }
                    guard let a,let b else {result.invalid+=1;return}
                    if a.ids != b.ids || a.rawOwners != b.rawOwners || a.records != b.records || a.visible != b.visible {result.mismatch+=1}
                    result.fetch.append((t1-t0)*1000);result.bridge.append((t2-t1)*1000);result.count.append(Double(rows.count))
                }
                try? await Task.sleep(nanoseconds:130_000_000)
            }
            return result
        }.value
        func stats(_ name:String,_ values:[Double]) {
            let sorted=values.sorted();guard let last=sorted.last else{return}
            func p(_ q:Double)->Double {sorted[max(0,Int(ceil(Double(sorted.count)*q))-1)]}
            print(String(format:"METADATA_STAGE %@ n=%d P50=%.3f P95=%.3f max=%.3f",name,sorted.count,p(0.5),p(0.95),last))
        }
        stats("quartz-fetch",result.fetch);stats("bridge",result.bridge);stats("old-projection",result.reference)
        stats("lazy-projection",result.projection);stats("rows",result.count)
        XCTAssertGreaterThan(result.fetch.count,0)
        XCTAssertEqual(result.mismatch,0)
        XCTAssertEqual(result.invalid,0)
        let timed=try XCTUnwrap(SpatialDockSpaceScope.windowMetadata(regularPIDs:pids,measureTiming:true))
        let detail=try XCTUnwrap(timed.timing)
        XCTAssertEqual(detail.regularRows,timed.rawOwners.count)
        XCTAssertEqual(detail.standardRows,timed.records.count)
    }
}
