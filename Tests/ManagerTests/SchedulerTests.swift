import XCTest

@testable import orm

final class SchedulerTests: XCTestCase {
  func job(_ kind: Kind = .job, priority: Int = 0, time: Double = 0) -> Lease {
    Lease(
      owner: Identity(10, 100), kind: kind, limit: 8, priority: priority, queued: time,
      touched: time)
  }
  func tick(
    _ s: inout Scheduler, cpu: Double = 25, pressure: Int = 1, delta: Double = 0, heat: Int = 0
  ) {
    s.observe(
      Sample(
        time: s.latest.time + 3, cpu: cpu, pressure: pressure, swap: 25, delta: delta, heat: heat),
      processors: 14)
  }
  func testSpikeThenOverloadAndGradualRecovery() {
    var s = Scheduler()
    for _ in 0..<10 { tick(&s) }
    let healthy = s.capacity
    XCTAssertGreaterThan(healthy, 4)
    tick(&s, cpu: 100, pressure: 4, delta: 20)
    XCTAssertEqual(s.capacity, healthy)
    tick(&s)
    XCTAssertGreaterThan(s.capacity, 0)
    tick(&s, pressure: 4)
    tick(&s, pressure: 4)
    XCTAssertEqual(s.capacity, 0)
    s.jobs = [job()]
    s.allocate(now: 1000)
    XCTAssertEqual(s.waiting, 1)
    tick(&s)
    tick(&s)
    XCTAssertEqual(s.capacity, 0)
    tick(&s)
    XCTAssertEqual(s.capacity, 1)
    tick(&s)
    XCTAssertEqual(s.capacity, 2)
  }
  func testExternalCPUAndWarningPlateau() {
    var s = Scheduler()
    for _ in 0..<7 { tick(&s) }
    tick(&s, cpu: 94)
    tick(&s, cpu: 94)
    XCTAssertLessThanOrEqual(s.capacity, 4)
    for _ in 0..<10 { tick(&s, pressure: 2) }
    XCTAssertEqual(s.capacity, 3)
    for _ in 0..<4 { tick(&s, pressure: 2, delta: 18) }
    XCTAssertEqual(s.capacity, 0)
  }
  func testHistoricalSwapAloneAndDiskDoNotBlockCPU() {
    var s = Scheduler()
    for _ in 0..<6 { tick(&s, delta: 40) }
    XCTAssertGreaterThan(s.capacity, 2)
    s.samples[s.samples.count - 1].disk = 0.2
    s.jobs = [job(.io), job()]
    s.allocate(now: 1)
    XCTAssertEqual(s.jobs[0].granted, 0)
    XCTAssertGreaterThan(s.jobs[1].granted, 0)
  }
  func testPriorityAndAging() {
    var s = Scheduler()
    s.memoryBudget = 5120
    s.jobs = [job(priority: -2), job(priority: 2, time: 90)]
    s.allocate(now: 91)
    XCTAssertEqual(s.jobs[0].granted, 1)
    s.jobs = [job(priority: -2), job(priority: 2)]
    s.allocate(now: 2)
    XCTAssertEqual(s.jobs[1].granted, 1)
  }
  func testReservationHistoryAndFixedLease() {
    var s = Scheduler()
    s.capacity = 8
    s.memoryBudget = 3000
    s.jobs = [job(.playwright), job(.playwright)]
    s.allocate(now: 1)
    XCTAssertEqual(s.reserved, 2)
    s.capacity = 0
    s.allocate(now: 5)
    XCTAssertEqual(s.reserved, 2)
    XCTAssertEqual(s.jobs[0].suggested, 0)
    let first = s.jobs[0].id
    let predicted = s.unit(.playwright)
    s.jobs[0].peak = 5000
    s.finish(first, now: 15)
    XCTAssertGreaterThan(s.unit(.playwright), predicted)
    XCTAssertEqual(s.history["playwright"]?.seconds, 14)
  }
  func testTTLAndLongServerAndOrphan() {
    var s = Scheduler()
    s.memoryBudget = 2048
    s.jobs = [job()]
    s.allocate(now: 0)
    s.sweep(now: 20) { _ in true }
    XCTAssertEqual(s.jobs.count, 0)
    s.jobs = [job()]
    s.allocate(now: 0)
    s.jobs[0].touched = 905
    s.sweep(now: 906) { _ in true }
    XCTAssertEqual(s.reserved, 0)
    XCTAssertTrue(s.jobs[0].detached)
    s.jobs = [job()]
    s.allocate(now: 0)
    s.jobs[0].children = [Identity(11, 105)]
    s.sweep(now: 1) { $0.pid == 11 }
    XCTAssertEqual(s.reserved, 1)
    XCTAssertTrue(s.jobs[0].orphan)
    s.sweep(now: 2) { _ in false }
    XCTAssertTrue(s.jobs.isEmpty)
  }
  func testPIDReuseNestedRootsAndUncertainGroups() {
    func row(_ pid: Int32, _ parent: Int32, _ born: UInt64, _ name: String) -> TaskRow {
      TaskRow(key: Identity(pid, born), parent: parent, name: name, ns: 100, rss: 10)
    }
    let tree = Forest([
      row(1, 0, 4, "Orca"), row(2, 1, 5, "codex"), row(3, 2, 6, "node"), row(4, 3, 7, "other"),
      row(5, 2, 3, "unidentified"), row(6, 1, 5, "claude"),
    ])
    let old = Forest([row(5, 2, 2, "unidentified")])
    let groups = tree.groups(
      roots: [Identity(3, 6): "test", Identity(5, 2): "reused"], previous: old, interval: 3)
    XCTAssertEqual(groups.count, 5)
    XCTAssertEqual(groups.reduce(0) { $0 + $1.count }, 6)
    XCTAssertEqual(groups.first { $0.name == "test" }?.count, 2)
    XCTAssertEqual(groups.first { $0.id.pid == 5 }?.name, "미확인")
    XCTAssertNil(groups.first { $0.id.pid == 5 }?.cpu)
  }
  func testOptInSessionAndCooldown() {
    var s = Scheduler()
    let target = UUID()
    s.jobs = [job()]
    tick(&s, heat: 3)
    tick(&s, heat: 3)
    XCTAssertFalse(s.warn(target, now: 10))
    s.jobs[0].session = target
    XCTAssertTrue(s.warn(target, now: 10))
    XCTAssertFalse(s.warn(target, now: 100))
    XCTAssertFalse(s.warn(UUID(), now: 300))
    XCTAssertTrue(s.warn(target, now: 311))
  }
  func testDistinctTerminalsNeedExplicitID() {
    let a = Identity(23, 20)
    let b = Identity(42, 20)
    let groups = [
      Group(id: a, name: "node", count: 1, rss: 42, cpu: 22),
      Group(id: b, name: "node", count: 1, rss: 30, cpu: 3),
    ]
    var first = job()
    var second = job()
    first.children = [a]
    second.children = [b]
    XCTAssertEqual(mergeSessions(groups, jobs: [first, second]).count, 2)
    first.session = UUID()
    second.session = UUID()
    XCTAssertEqual(mergeSessions(groups, jobs: [first, second]).count, 2)
    second.session = first.session
    let result = mergeSessions(groups, jobs: [first, second])
    XCTAssertEqual(result.count, 1)
    XCTAssertEqual(result.first?.cpu, 25)
    XCTAssertEqual(result.first?.rss, 72)
  }
  func testUnmanagedAndManualOff() {
    var s = Scheduler()
    s.enabled = false
    s.capacity = 0
    s.jobs = [job(), job(.playwright)]
    s.allocate(now: 1)
    XCTAssertEqual(s.waiting, 0)
    XCTAssertEqual(s.reserved, 2)
  }
}
