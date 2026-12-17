import XCTest

@testable import orm

final class MemoryTests: XCTestCase {
  func lease(_ pid: Int32 = 1) -> Lease {
    Lease(owner: Identity(pid, 123), kind: .job, limit: 1, priority: 0, queued: 0, touched: 0)
  }

  func testLowMemoryEvenOnFirstSampleHoldsAgedJobAndHook() {
    var s = Scheduler()
    s.observe(Sample(time: 100, cpu: 12, spare: 0.3), processors: 8, memoryGiB: 8)
    s.jobs = [lease()]
    s.allocate(now: 101)
    XCTAssertEqual(s.reserved, 0)
    XCTAssertTrue(ResourcePolicy(s, now: 101).holding)
    for n in 1...3 {
      s.observe(Sample(time: 100 + Double(n * 3), cpu: 12, spare: 4), processors: 8, memoryGiB: 8)
      s.allocate(now: s.latest.time)
      XCTAssertEqual(s.reserved, n == 3 ? 1 : 0)
    }
  }

  func testGrowthMarginHalvesThenExpires() {
    let initial = MemoryOutlook(total: 3000, previous: nil, now: 3, growing: 0)
    let burst = MemoryOutlook(total: 3600, previous: initial, now: 6, growing: 1)
    XCTAssertEqual(burst.projectedMiB, 1200)
    let calm = MemoryOutlook(total: 3400, previous: burst, now: 9, growing: 0)
    XCTAssertEqual(calm.projectedMiB, 600)
    XCTAssertEqual(MemoryOutlook(total: 5000, previous: calm, now: 20, growing: 1).projectedMiB, 0)
    var s = Scheduler()
    s.samples = [Sample(time: 6)]
    s.memoryBudget = 1400
    s.outlook = burst
    s.jobs = [lease()]
    s.allocate(now: 100)
    XCTAssertEqual(s.remainingMiB, 200)
    XCTAssertEqual(s.waiting, 1)
    s.samples.append(Sample(time: 17))
    XCTAssertFalse(s.memoryHold)
    s.allocate(now: 101)
    XCTAssertEqual(s.reserved, 1)
  }

  func testShellBurstHoldsUntilSampleOrReturn() {
    var s = Scheduler()
    s.samples = [Sample(time: 8)]
    s.capacity = 8
    s.memoryBudget = 8192
    s.jobs = [lease(1), lease(2)]
    for i in s.jobs.indices { s.jobs[i].shellTask = true }
    s.allocate(now: 10)
    XCTAssertEqual(s.reserved, 1)
    s.sweep(now: 29, alive: { _ in true })
    XCTAssertEqual(s.jobs.count, 2)
    s.sweep(now: 30, alive: { $0.pid == 2 })
    s.allocate(now: 30)
    XCTAssertEqual(s.shellStarted, 2)
    XCTAssertEqual(s.reserved, 1)
    XCTAssertEqual(s.jobs.first?.owner.pid, 2)
  }

  func testGrowingWorkerIsDistinctFromItsSteadySibling() {
    var previous: Forest?
    var watcher = AgentWatch()
    var selector = WorkerSelection()
    var state = Scheduler()
    state.memoryRecovery = 3
    let root = Identity(80101, 1)
    let expanding = Identity(80102, 2)
    let steady = Identity(80103, 3)
    for tick in 0...2 {
      let now = Double(3 * tick)
      state.samples = [Sample(time: now, cpu: 40)]
      let ns = UInt64(tick) * 600_000_000
      let forest = Forest([
        TaskRow(key: root, parent: 1, name: "claude", ns: 0, rss: 100),
        TaskRow(
          key: expanding, parent: root.pid, name: "node", ns: ns, rss: 150 + 80 * Double(tick)),
        TaskRow(key: steady, parent: root.pid, name: "node", ns: ns, rss: 310),
      ])
      let report = watcher.sample(
        forest, previous: previous, now: now, marked: [], rules: WatchRules(),
        resolve: { _ in nil }, ports: { _ in [] })
      let lowered = selector.choose(
        forest, report: report, state: state, active: [], enabled: true, now: now)
      XCTAssertEqual(lowered, tick == 2 ? [expanding] : [])
      previous = forest
    }
  }

  func testIntermittentCPUDoesNotTrapWarningRecovery() {
    var s = Scheduler()
    s.observe(Sample(time: 0, cpu: 40, pressure: 4, spare: 1), processors: 12, memoryGiB: 48)
    for i in 1...12 {
      let sample = Sample(
        time: Double(3 * i), cpu: i % 4 == 1 ? 92 : 49, pressure: 2,
        spare: i % 2 == 0 ? 7.6 : 9.9, delta: 0)
      s.observe(sample, processors: 12, memoryGiB: 48)
      if i <= 3 { XCTAssertTrue(s.memoryHold) }
    }
    XCTAssertEqual(s.memoryRecovery, 0)
    XCTAssertEqual(s.admitGuard("build", now: 36, source: .claude).mode, "serial")
    XCTAssertTrue(s.admitGuard("build", now: 36.1, source: .claude).holding)
    for i in 13...16 {
      s.observe(
        Sample(time: Double(3 * i), cpu: 53, pressure: 2, spare: 8, delta: 56),
        processors: 12, memoryGiB: 48)
    }
    XCTAssertTrue(ResourcePolicy(s, now: 48).holding)
    XCTAssertEqual(s.memoryRecovery, 3)
  }
}
