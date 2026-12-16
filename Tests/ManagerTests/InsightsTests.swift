import SwiftUI
import XCTest

@testable import orm

final class InsightsTests: XCTestCase {
  func job(_ kind: Kind = .batch, floor: Int? = nil) -> Lease {
    Lease(
      owner: Identity(123, 234), kind: kind, limit: 4, priority: 0,
      queued: 10, touched: 10, minimumMiB: floor)
  }

  func testPlanMatchesAllocatorAndLeavesNoTrace() throws {
    var s = Scheduler()
    s.capacity = 6
    s.memoryBudget = 4200
    s.jobs = [job(.io)]
    s.jobs[0].limit = 1
    let request = job(floor: 1300)
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    let before = try encoder.encode(s)
    let f = s.forecast(request, now: 13)
    XCTAssertEqual(try encoder.encode(s), before)
    XCTAssertEqual(f.wouldGrant, 2)
    XCTAssertEqual(f.estimateMiB, 1300)
    XCTAssertTrue(f.minimumApplied)
    s.jobs.append(request)
    s.allocate(now: 13)
    XCTAssertEqual(s.jobs.last?.granted, f.wouldGrant)
    XCTAssertEqual(s.jobs.last?.charge, 2600)
    s.memoryBudget = 0
    s.allocate(now: 14)
    XCTAssertEqual(s.jobs.last?.suggested, 0)
    XCTAssertEqual(s.jobs.last?.granted, 2)
  }

  func testExplicitMemoryCannotAgeThroughOrBlockSmallerJobs() throws {
    var s = Scheduler()
    s.memoryBudget = 1024
    s.jobs = [job(floor: 4096), job(.job)]
    s.allocate(now: 45)
    XCTAssertEqual(s.jobs[0].granted, 0)
    XCTAssertTrue(s.jobs[0].reason.contains("4096"))
    XCTAssertEqual(s.jobs[1].granted, 1)
    XCTAssertEqual(s.forecast(job(), now: 46).queuePosition, 2)
    XCTAssertThrowsError(try Options(["--memory-mib", "0"]))
    XCTAssertThrowsError(try Options(["--memory-mib", "1048577"]))
    XCTAssertEqual(try Options(["--memory-mib", "9000"]).lease(.job, count: 1).minimumMiB, 9000)
    s.enabled = false
    XCTAssertEqual(s.forecast(job(floor: 4096), now: 46).wouldGrant, 1)
  }

  func testBoundedUpperPercentileAndIndependentBatchPeaks() {
    var s = Scheduler()
    var j = job()
    j.started = 10
    j.granted = 3
    j.peak = 1300
    j.batchPeakSum = 3000
    s.jobs = [j]
    s.finish(j.id, now: 11)
    XCTAssertEqual(s.history["batch"]?.recentMiB, [1000])
    XCTAssertTrue(s.decisions?.last?.detail.contains("1300") == true)
    for peak in [1300.0, 1100, 2200, 2000, 100, 100, 100, 100] {
      j.peak = peak
      j.granted = 1
      j.batchPeakSum = nil
      s.jobs = [j]
      s.finish(j.id, now: 12)
    }
    XCTAssertEqual(s.history["batch"]?.recentMiB?.count, 8)
    XCTAssertEqual(s.unit(.batch), 2300, accuracy: 0.01)
    XCTAssertEqual(s.unit(.job), 512 * 1.15, accuracy: 0.01)
  }

  func testStableCapacityDoesNotClaimRecoveryOrAnotherCut() {
    var state = Scheduler()
    func sample(_ pressure: Int) {
      state.observe(
        Sample(time: state.latest.time + 3, cpu: 20, pressure: pressure, delta: 0), processors: 12)
    }
    sample(1)
    XCTAssertEqual(state.reason, "초기 배정")
    sample(2)
    sample(2)
    XCTAssertTrue(state.reason.contains("빠른 감축"))
    sample(2)
    XCTAssertTrue(state.reason.contains("제한 배정"))
    sample(1)
    XCTAssertTrue(state.reason.contains("1/3"))
    sample(1)
    XCTAssertTrue(state.reason.contains("2/3"))
    sample(1)
    XCTAssertTrue(state.reason.contains("단계적 회복"))
  }

  func testRecoveryStatusAndAnonymousTrace() throws {
    var s = Scheduler()
    func sample(_ pressure: Int) {
      s.observe(
        Sample(time: s.latest.time + 3, cpu: 20, pressure: pressure, delta: 0), processors: 12)
    }
    for _ in 0..<12 {
      sample(4)
      sample(4)
      XCTAssertEqual(s.capacity, 0)
      sample(1)
      XCTAssertTrue(s.reason.contains("1/3"))
      sample(1)
      XCTAssertTrue(s.reason.contains("2/3"))
      sample(1)
      XCTAssertEqual(s.capacity, 1)
    }
    s.jobs = [job()]
    let session = UUID()
    s.jobs[0].session = session
    s.reason = "/Users/private-fixture"
    s.record(s.reason)
    let report = ResourceReport(s)
    XCTAssertEqual(report.transitions.count, 24)
    XCTAssertEqual(report.transitions.last?.from, 0)
    XCTAssertEqual(report.transitions.last?.to, 1)
    let body = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
    for token in [
      "pid", "session", "reason", "detail", "private-fixture", session.uuidString,
      s.jobs[0].id.uuidString,
    ] {
      XCTAssertFalse(body.contains(token))
    }
  }

  func testLegacyPredictionAndActiveLeaseWithoutNewFields() throws {
    var state = Scheduler()
    state.jobs = [job()]
    state.history["batch"] = History(peak: 900, seconds: 11)
    let bytes = try JSONEncoder().encode(state)
    let decoded = try JSONDecoder().decode(Scheduler.self, from: bytes)
    XCTAssertNil(decoded.transitions)
    XCTAssertNil(decoded.jobs[0].minimumMiB)
    XCTAssertNil(decoded.history["batch"]?.recentMiB)
    XCTAssertEqual(decoded.unit(.batch), 1035, accuracy: 0.01)
  }

  @MainActor
  func testMenuSummaryFitsNativeMenuWithoutRegisteringStatusItem() throws {
    _ = NSApplication.shared
    let monitor = Monitor(Broker(), useOrca: false)
    monitor.scheduler.observe(Sample(time: 3, cpu: 99, pressure: 4, heat: 3), processors: 8)
    monitor.scheduler.observe(Sample(time: 6, cpu: 99, pressure: 4, heat: 3), processors: 8)
    XCTAssertEqual(monitor.scheduler.capacity, 0)
    let menu = NSMenu()
    let summary = NSMenuItem()
    let view = NSHostingView(rootView: MenuSummary(m: monitor))
    view.frame.size = view.fittingSize
    summary.view = view
    menu.addItem(summary)
    XCTAssertEqual(menu.items.count, 1)
    XCTAssertEqual(view.frame.size.width, 360)
    XCTAssertEqual(view.frame.size.height, 180)
    let icon = try XCTUnwrap(AppController.menuIcon)
    XCTAssertTrue(icon.isTemplate)
    XCTAssertLessThanOrEqual(icon.size.height, 22)
  }

  func testChildCPURequiresMatchingBirth() {
    var row = TaskRow(key: Identity(111, 100), parent: 1, name: "node", ns: 10, rss: 100)
    let old = Forest([row])
    row.ns += 1_000_000_000
    XCTAssertEqual(row.cpu(since: old, interval: 2), 50)
    row.key = Identity(111, 101)
    XCTAssertNil(row.cpu(since: old, interval: 2))
  }
}
