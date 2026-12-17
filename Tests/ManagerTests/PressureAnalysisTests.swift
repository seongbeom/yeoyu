import XCTest

@testable import orm

final class PressureAnalysisTests: XCTestCase {
  func tree(_ pid: Int32 = 4000, gain: Double, count: Int = 41) -> AgentTree {
    let identity = Identity(pid, 7)
    var tree = AgentTree(id: identity, name: "Synthetic", members: [identity])
    for i in 0..<count {
      var point = LoadPoint([], time: Double(i * 3))
      point.memory = 400 + Double(i) * gain
      point.cpu = 15
      tree.history.append(point)
    }
    return tree
  }

  func testRecordedSwapChurnStopsFirstJobThenWaitsForThreeStableReadings() {
    var scheduler = Scheduler()
    func observe(_ cpu: Double, _ pressure: Int, _ spare: Double, _ delta: Double) {
      scheduler.observe(
        Sample(
          time: scheduler.latest.time + 3, cpu: cpu, pressure: pressure,
          spare: spare, swap: 42, delta: delta), processors: 14, memoryGiB: 48)
    }
    observe(96, 2, 6.4, 310)
    XCTAssertTrue(scheduler.memoryHold)
    XCTAssertTrue(ResourcePolicy(scheduler, now: 3).holding)
    observe(98, 2, 6.5, -107)
    XCTAssertTrue(scheduler.pressureHistory?.swapActive == true)
    observe(97, 2, 6.7, 195)
    XCTAssertEqual(scheduler.pressureHistory?.swap.count, 1)
    observe(95, 1, 15, -3)
    XCTAssertEqual(scheduler.memoryRecovery, 3)
    for _ in 1...2 {
      observe(45, 1, 17, 0)
      XCTAssertTrue(scheduler.memoryHold)
    }
    observe(45, 1, 17, 0)
    XCTAssertFalse(scheduler.memoryHold)
    observe(45, 1, 17, 0)
    observe(45, 1, 17, 0)
    observe(83, 2, 6, 120)
    XCTAssertEqual(scheduler.pressureHistory?.swap.count, 2)
  }

  func testSlowGrowthWithoutFastBurstAndNoSingleSpikeLeak() throws {
    var scheduler = Scheduler()
    scheduler.samples = [Sample(time: 120)]
    scheduler.memoryBudget = 540
    let growing = tree(gain: 12)
    let report = WatchReport(trees: [growing])
    scheduler.observeTrees(report, now: 120)
    XCTAssertEqual(growing.growingRate, 4)
    XCTAssertEqual(scheduler.growthReserve, 60)
    XCTAssertTrue(scheduler.memoryHold)
    XCTAssertEqual(scheduler.pressureHistory?.leaks.count, 1)
    var abrupt = tree(gain: 0)
    abrupt.history[40].memory = 8700
    XCTAssertFalse(abrupt.possibleLeak)
    XCTAssertNil(abrupt.growingRate)
    var broken = growing
    broken.history.removeSubrange(34...38)
    XCTAssertNil(broken.growingRate)
    let encoded = try JSONEncoder().encode(scheduler.pressureHistory)
    XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("Synthetic"))
  }

  func testQueueAgingAndPerSessionBudget() throws {
    var s = Scheduler()
    s.samples = [Sample(time: 120, cpu: 25)]
    s.calm = 4
    s.capacity = 5
    s.memoryBudget = 8192
    let bg = tree(gain: 0)
    let focus = tree(4001, gain: 0)
    let budgets = [
      SessionBudget(bg, tier: .background, now: 120), SessionBudget(focus, tier: .focus, now: 120),
    ]
    s.budgets = budgets
    func job(_ root: Identity, queued: Double = 120) -> Lease {
      Lease(
        owner: Identity(4002, 8), kind: .job, limit: 1, priority: 0, queued: queued, touched: 120,
        budgetRoot: root, shellTask: true)
    }
    s.jobs = [job(bg.id), job(focus.id)]
    XCTAssertEqual(s.queue(now: 120), [1, 0])
    s.jobs[0] = job(bg.id, queued: 70)
    XCTAssertEqual(s.queue(now: 120), [0, 1])
    s.jobs = [job(bg.id), job(bg.id)]
    s.allocate(now: 120)
    XCTAssertEqual(s.reserved, 1)
    XCTAssertTrue(s.jobs[1].reason.contains("백그라운드"))
    s.jobs = [job(bg.id)]
    s.budgets = [SessionBudget(tree(gain: 5000), tier: .background, now: 120)]
    XCTAssertTrue(s.admitGuard("build", now: 120, host: bg.id).holding)
    XCTAssertFalse(ResourcePolicy(s, now: 120, root: Identity(bg.id.pid, 8)).holding)
    s.allocate(now: 120)
    XCTAssertEqual(s.waiting, 1)
    XCTAssertNil(s.budget(bg.id, now: 130))
    s.enabled = false
    s.allocate(now: 121)
    XCTAssertEqual(s.reserved, 1)
  }

  func testProjectPersistsOnlyByDirectoryIdentityAndSessionOverrides() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    var t = tree(gain: 0)
    t.project = root.path
    let key = try XCTUnwrap(SessionPreferences.token(t.project))
    XCTAssertFalse(key.contains(root.lastPathComponent))
    var settings = SessionPreferences(projects: [key: .focus])
    XCTAssertEqual(settings.tier(t), .focus)
    settings.overrides[t.id] = .background
    XCTAssertEqual(settings.tier(t), .background)
    t = tree(4545, gain: 0)
    t.project = root.path
    XCTAssertEqual(settings.tier(t), .focus)
    let other = root.appendingPathComponent("other")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
    t.project = other.path
    XCTAssertEqual(settings.tier(t), .normal)
  }

  func testProjectNarrowHookForFutureSessionsAndRollback() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    for tool in [AgentTool.codex, .agy, .claude] {
      let target = try XCTUnwrap(ConnectionTarget(tool, project: root.path))
      _ = try target.apply(enable: true, allShells: false)
      let next = try XCTUnwrap(ConnectionTarget(tool, project: root.path))
      XCTAssertTrue(next.existing)
      let body = try String(contentsOf: next.file, encoding: .utf8)
      XCTAssertTrue(body.contains("</dev/null"))
      XCTAssertEqual(body.contains("Bash"), tool == .claude)
      XCTAssertFalse(body.contains("run_command"))
      _ = try next.apply(enable: false)
      XCTAssertFalse(FileManager.default.fileExists(atPath: next.file.path))
    }
  }

  func testOverBudgetWorkerNeedsTwoReadingsAndStillExcludesServers() throws {
    let tree = tree(gain: 5000)
    let id = Identity(4401, 8)
    let root = TaskRow(key: tree.id, parent: 1, name: "claude", ns: 0, rss: 500)
    let row = TaskRow(key: id, parent: tree.id.pid, name: "rustc", ns: 0, rss: 130)
    var live = tree
    live.members.append(id)
    var usage = LoadPoint([], time: 120)
    usage.cpu = 22
    let report = WatchReport(trees: [live], processes: [id: usage], ports: [id: []])
    var state = Scheduler()
    state.samples = [Sample(time: 120, cpu: 25)]
    state.calm = 5
    var selector = WorkerSelection()
    let forest = Forest([root, row])
    func selected(_ observation: WatchReport) -> Set<Identity> {
      selector.choose(
        forest, report: observation, state: state, active: [], enabled: true, now: 120)
    }
    var first = live
    first.history = [live.current]
    state.budgets = [SessionBudget(first, tier: .background, now: 120)]
    XCTAssertEqual(selected(report), [])
    state.budgets = [SessionBudget(live, tier: .background, now: 120)]
    XCTAssertEqual(selected(report), [id])
    var server = report
    server.ports[id] = [8080]
    XCTAssertEqual(selected(server), [])
    state.budgets = [SessionBudget(live, tier: .focus, now: 120)]
    XCTAssertEqual(selected(report), [])
  }

  func testTwelveHoursOfPressureDoNotGrowHistoryWithoutBound() throws {
    var s = Scheduler()
    for i in 0..<14400 {
      let hot = i % 300 < 5
      let sample = Sample(
        time: Double(i * 3), cpu: hot ? 99 : 25, pressure: hot ? 2 : 1, spare: hot ? 1 : 9, swap: 8,
        delta: hot ? 85 : 0)
      s.observe(sample, processors: 8, memoryGiB: 16)
      s.allocate(now: sample.time)
    }
    XCTAssertEqual(s.pressureHistory?.swap.count, 48)
    XCTAssertEqual(s.pressureHistory?.overload.count, 48)
    XCTAssertFalse(s.memoryHold)
    XCTAssertLessThanOrEqual(s.samples.count, 60)
    XCTAssertLessThanOrEqual(s.transitions?.count ?? 0, 24)
    XCTAssertLessThanOrEqual(s.decisions?.count ?? 0, 48)
    XCTAssertLessThan(try JSONEncoder().encode(s).count, 131072)
  }
}
