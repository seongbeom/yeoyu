import XCTest

@testable import orm

final class ProtectionEvidenceTests: XCTestCase {
  func row(_ pid: Int32, _ parent: Int32, _ name: String, _ mib: Double, _ cpu: UInt64 = 0)
    -> TaskRow
  {
    TaskRow(key: Identity(pid, UInt64(pid)), parent: parent, name: name, ns: cpu, rss: mib)
  }

  func testGrowingAgentIsProtectedEvenWhenAnEqualAmountIsFreed() {
    var tracker = AgentWatch()
    var control = Scheduler()
    var previous: Forest?
    for step in 0...1 {
      let now = 30 + Double(step * 3)
      let forest = Forest([
        row(80001, 1, "codex", step == 0 ? 900 : 200),
        row(80002, 1, "claude", step == 0 ? 200 : 900),
      ])
      let report = tracker.sample(
        forest, previous: previous, now: now, marked: [],
        rules: WatchRules(), resolve: { _ in nil }, ports: { _ in [] })
      control.observe(Sample(time: now, cpu: 34, spare: 3), processors: 8, memoryGiB: 16)
      control.observeTrees(report, now: now)
      previous = forest
    }
    XCTAssertEqual(control.outlook?.agentsMiB, 1100)
    XCTAssertEqual(control.outlook?.growing, 1)
    XCTAssertEqual(control.growthReserve, 1400, accuracy: 0.01)
    XCTAssertTrue(control.burstRisk)
    XCTAssertEqual(control.memoryRecovery, 3)
    XCTAssertTrue(control.admitGuard("build", now: 33).holding)
    for i in 1...3 {
      control.observe(
        Sample(time: 33 + Double(i * 3), cpu: 32, spare: 8), processors: 8, memoryGiB: 16)
      XCTAssertEqual(control.memoryHold, i < 3)
    }
  }

  func testPoolAndAdditionalBuildToolsOnlyUnderConfirmedAgents() {
    var tracker = AgentWatch()
    var previous: Forest?
    var policy = WorkerSelection()
    var control = Scheduler()
    control.streak = 2
    for step in 0...2 {
      let tick = UInt64(step) * 840_000_000
      let now = Double(3 * step)
      let forest = Forest([
        row(80301, 1, "agy", 180), row(80302, 80301, "node", 130),
        row(80303, 80302, "node", 160, tick), row(80304, 80302, "node", 160, tick),
        row(80305, 1, "codex", 120), row(80306, 80305, "rustdoc", 180, tick),
        row(80307, 80305, "zig", 180, tick), row(80308, 80305, "eslint", 170, tick * 3),
        row(80309, 1, "zig", 190, tick * 3),
      ])
      let report = tracker.sample(
        forest, previous: previous, now: now, marked: [], rules: WatchRules(),
        resolve: { _ in nil }, ports: { $0.pid == 80308 ? [8000] : [] })
      control.samples = [Sample(time: now, cpu: 92)]
      let picked = policy.choose(
        forest, report: report, state: control, active: [], enabled: true, now: now)
      XCTAssertEqual(policy.sessions.count, 2)
      XCTAssertEqual(policy.eligible.count, 4)
      XCTAssertEqual(Set(picked.map(\.pid)), step == 2 ? [80303, 80304, 80306, 80307] : [])
      previous = forest
    }
  }

  func testFastExpandingWorkerDoesNotWaitForSecondHotInterval() {
    var tracker = AgentWatch()
    var control = Scheduler()
    var selector = WorkerSelection()
    var old: Forest?
    for step in 0...1 {
      let now = Double(3 * step)
      let forest = Forest([
        row(80500, 1, "claude", 500),
        row(80501, 80500, "node", 160 + Double(step) * 450, UInt64(step) * 600_000_000),
      ])
      let report = tracker.sample(
        forest, previous: old, now: now, marked: [], rules: WatchRules(), resolve: { _ in nil },
        ports: { _ in [] })
      control.samples = [Sample(time: now, cpu: 32)]
      control.memoryBudget = 1200
      control.observeTrees(report, now: now)
      let picked = selector.choose(
        forest, report: report, state: control, active: [], enabled: true, now: now)
      XCTAssertEqual(picked.map(\.pid), step == 1 ? [80501] : [])
      old = forest
    }
  }

  func testDecisionClockKeepsWorkersAcrossBrokerRefreshButRejectsStaleData() {
    let controller = LiveRelief()
    var tracker = AgentWatch()
    var s = Scheduler()
    let forest = Forest([row(80701, 1, "codex", 90), row(80702, 80701, "rustc", 150)])
    let report = tracker.sample(
      forest, previous: nil, now: 30, marked: [], rules: WatchRules(),
      resolve: { _ in nil }, ports: { _ in [] })
    s.samples = [Sample(time: 30.024, cpu: 15)]
    func eligible(_ measured: Double, _ now: Double) -> Int? {
      controller.step(
        forest, report: report, state: s, enabled: true, measuredAt: measured, now: now
      ).eligibleWorkers
    }
    XCTAssertEqual(eligible(30, 30.04), 1)
    XCTAssertEqual(eligible(30, 30.02), 0)
    XCTAssertEqual(eligible(30, 40.01), 0)
    XCTAssertEqual(eligible(41, 41.1), 0)
  }

  func testEvidenceOnlyCountsGrantedRequestsOnce() throws {
    var s = Scheduler()
    s.samples = [Sample(time: 1)]
    s.capacity = 0
    s.jobs = [
      Lease(owner: Identity(90001, 1), kind: .batch, limit: 6, priority: 0, queued: 0, touched: 0)
    ]
    s.allocate(now: 1)
    XCTAssertNil(s.intervention)
    s.capacity = 2
    s.memoryBudget = 8192
    s.allocate(now: 3)
    s.allocate(now: 6)
    let actual = try XCTUnwrap(s.intervention)
    XCTAssertEqual(actual.delayed, 1)
    XCTAssertEqual(actual.waitSeconds, 3)
    XCTAssertEqual(actual.reduced, 1)
    XCTAssertEqual(actual.requested, 6)
    XCTAssertEqual(actual.granted, 2)
    s.enabled = false
    s.jobs.removeAll()
    s.jobs = [
      Lease(owner: Identity(90002, 1), kind: .batch, limit: 6, priority: 0, queued: 0, touched: 0)
    ]
    s.allocate(now: 9)
    XCTAssertEqual(s.intervention?.delayed, 1)
  }
}
