import XCTest

@testable import orm

final class LiveReliefTests: XCTestCase {
  func testRetryDoesNotHideOtherWorkersOrBlockRollback() {
    let worker = Identity(801, 7)
    let other = Identity(802, 8)
    var retry = PriorityRetry()
    var receipt = PriorityReceipt(active: [other], issues: [.permission])
    retry.record(requested: [worker, other], previous: [], receipt: receipt, now: 0)
    XCTAssertFalse(retry.permits(worker, now: 29))
    XCTAssertTrue(retry.permits(Identity(801, 8), now: 1))
    XCTAssertTrue(retry.permits(other, now: 1))
    XCTAssertTrue(retry.permits(worker, now: 30))
    retry.record(requested: [worker], previous: [], receipt: receipt, now: 30)
    XCTAssertFalse(retry.permits(worker, now: 89))
    XCTAssertTrue(retry.permits(worker, now: 90))
    receipt.active = [worker]
    retry.record(requested: [worker], previous: [], receipt: receipt, now: 90)
    XCTAssertEqual(retry.waiting(now: 90), 0)
    retry.record(
      requested: [worker], previous: [worker], receipt: PriorityReceipt(issues: [.rollback]),
      now: 91)
    XCTAssertTrue(retry.permits(worker, now: 92))
    retry.record(
      requested: [other], previous: [], receipt: PriorityReceipt(issues: [.channel]), now: 93)
    XCTAssertTrue(retry.permits(other, now: 94))
    retry.record(
      requested: [worker], previous: [], receipt: PriorityReceipt(issues: [.portCheck]), now: 95)
    XCTAssertEqual(retry.waiting(now: 96), 1)
    retry.prune(Forest([]))
    XCTAssertEqual(retry.waiting(now: 96), 0)
  }

  func testBusyWorkersOutsideTopEightCanStillBeSelected() {
    let parent = TaskRow(key: Identity(901, 1), parent: 1, name: "codex", ns: 0, rss: 20)
    var rows = [parent]
    for i in 1...9 {
      rows.append(
        TaskRow(key: Identity(901 + Int32(i), 1), parent: 901, name: "rustc", ns: 0, rss: 20))
    }
    let previous = Forest(rows)
    for i in 1...9 { rows[i].ns = UInt64(3_000_000_000 - i * 10_000_000) }
    var observer = AgentWatch()
    _ = observer.sample(
      previous, previous: nil, now: 0, marked: [], rules: WatchRules(), resolve: { _ in nil },
      ports: { _ in [] })
    let forest = Forest(rows)
    let report = observer.sample(
      forest, previous: previous, now: 3, marked: [], rules: WatchRules(), resolve: { _ in nil },
      ports: { _ in [] })
    var state = Scheduler()
    state.samples = [Sample(time: 3, cpu: 99)]
    state.critical = 2
    var selector = WorkerSelection()
    let selected = selector.choose(
      forest, report: report, state: state, active: [], enabled: true, now: 3
    ) { $0 != rows[1].key }
    XCTAssertEqual(selected, Set(rows.dropFirst(2).map(\.key)))
  }

  func testPlateauAfterPressureOnBusyMac() {
    var state = Scheduler()
    func tick(_ cpu: Double, pressure: Int = 2, swap: Double = 0) {
      state.observe(
        Sample(time: state.latest.time + 3, cpu: cpu, pressure: pressure, spare: 9, delta: swap),
        processors: 14, memoryGiB: 48)
    }
    tick(99, pressure: 4)
    tick(98, pressure: 4)
    XCTAssertEqual(state.capacity, 0)
    for x in [76, 67, 66, 55, 62, 49, 60, 75, 56, 57, 59, 57] { tick(Double(x)) }
    XCTAssertGreaterThan(state.capacity, 0)
    for _ in 0..<5 { tick(71) }
    XCTAssertEqual(state.capacity, 1)
    tick(76, swap: 40)
    tick(75, swap: 24)
    tick(80, swap: 28)
    XCTAssertEqual(state.capacity, 0)
  }

  func testGuardAdmissionBudgetAndRelease() {
    var state = Scheduler()
    state.samples = [Sample(time: 10, cpu: 50, spare: 8)]
    state.capacity = 5
    state.memoryBudget = 1024
    state.calm = 4
    XCTAssertFalse(state.admitGuard("build", now: 10).holding)
    XCTAssertTrue(state.admitGuard("agent", now: 11).holding)
    XCTAssertFalse(state.admitGuard("agent", now: 14.1).holding)
    XCTAssertEqual(state.guardHolds, 1)
    XCTAssertEqual(state.guardAllows, 2)
    state.enabled = false
    XCTAssertEqual(state.admitGuard("agent", now: 14.2).mode, "off")
    XCTAssertEqual(state.guardAllows, 2)
  }

  func testGoPackageOnlyUnderGoAndVersionedPythonUnderShell() {
    func row(_ pid: Int32, _ parent: Int32, _ name: String) -> TaskRow {
      TaskRow(key: Identity(pid, UInt64(pid)), parent: parent, name: name, ns: 0, rss: 10)
    }
    var rows = [
      row(81001, 1, "codex"), row(81002, 81001, "zsh"), row(81003, 81002, "go"),
      row(81004, 81003, "example.test"), row(81005, 81002, "example.test"),
      row(81006, 81002, "python3.12"), row(81007, 81002, "python3.other"),
    ]
    var previous: Forest?
    var observer = AgentWatch()
    var selector = WorkerSelection()
    var s = Scheduler()
    s.streak = 2
    for tick in 0...2 {
      let now = Double(tick * 3)
      s.samples = [Sample(time: now, cpu: 97)]
      for i in 3..<rows.count { rows[i].ns = UInt64(tick) * 2_600_000_000 }
      let forest = Forest(rows)
      let report = observer.sample(
        forest, previous: previous, now: now, marked: [],
        rules: WatchRules(), resolve: { _ in nil }, ports: { _ in [] })
      let result = selector.choose(
        forest, report: report, state: s, active: [], enabled: true, now: now)
      XCTAssertEqual(result, tick == 2 ? [rows[3].key, rows[5].key] : [])
      previous = forest
    }
  }

  func testOnlyConfirmedAttachedBusyWorkersAreEligible() throws {
    func row(_ id: Int32, _ parent: Int32, _ name: String) -> TaskRow {
      TaskRow(key: Identity(id, UInt64(id)), parent: parent, name: name, ns: 0, rss: 180)
    }
    var tasks = [
      row(80001, 1, "claude"), row(80002, 80001, "node"), row(80003, 80001, "zsh"),
      row(80004, 80003, "swift-frontend"),
      row(80005, 80003, "node"), row(80006, 1, "rustc"), row(80007, 80003, "unknown"),
      row(80008, 80003, "rustc"),
      row(80009, 80001, "node"), row(80010, 80009, "node"), row(80011, 80001, "node"),
    ]
    let old = Forest(tasks)
    var observer = AgentWatch()
    var selector = WorkerSelection()
    var state = Scheduler()
    func snapshot(_ time: Double, active: Set<Identity> = [], enabled: Bool = true) -> Set<Identity>
    {
      state.samples = [Sample(time: time, cpu: 95)]
      let forest = Forest(tasks)
      let report = observer.sample(
        forest, previous: old, now: time, marked: [], rules: WatchRules(), resolve: { _ in nil },
        ports: { $0.pid == 80005 ? [3000] : [] })
      return selector.choose(
        forest, report: report, state: state, active: active, enabled: enabled, now: time)
    }
    state.streak = 2
    XCTAssertTrue(snapshot(1).isEmpty)
    for i in tasks.indices where i != 10 { tasks[i].ns = 2_500_000_000 }
    tasks[7].parent = 1
    XCTAssertTrue(snapshot(4).isEmpty)
    let lowered = snapshot(7)
    XCTAssertEqual(lowered, [tasks[1].key, tasks[3].key])
    state.streak = 0
    state.calm = 2
    XCTAssertEqual(snapshot(10, active: lowered), lowered)
    state.calm = 3
    let one = snapshot(13, active: lowered)
    XCTAssertEqual(one.count, 1)
    XCTAssertTrue(snapshot(16, active: one).isEmpty)
    XCTAssertTrue(snapshot(19, active: lowered, enabled: false).isEmpty)
    state.enabled = false
    XCTAssertTrue(snapshot(22, active: lowered).isEmpty)
  }
}
