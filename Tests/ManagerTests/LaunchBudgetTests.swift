import Telemetry
import XCTest

@testable import orm

final class LaunchBudgetTests: XCTestCase {
  func baseline(_ slots: Int = 2, _ budget: Double = 1536) -> Scheduler {
    var s = Scheduler()
    s.samples = [Sample(time: 10, cpu: 20, pressure: 1, spare: 8, disk: 30)]
    s.capacity = slots
    s.calm = 4
    s.memoryBudget = budget
    return s
  }
  func job(_ pid: Int32 = 87777) -> Lease {
    Lease(owner: Identity(pid, 1), kind: .job, limit: 1, priority: 0, queued: 10, touched: 10)
  }

  func testReadOnlyPressureUsesRealHostButNeverGrantsOrEditsLedger() {
    var s = baseline(1, 1024)
    let host = Identity(getpid())
    let owner = Identity(85551, 10)
    let item = Lease(
      owner: host, kind: .job, limit: 1, priority: 0, queued: 9, touched: 10,
      shellHost: true, granted: 1, started: 9, charge: 600)
    s.jobs = [item]
    func wait(_ now: Double = 10, hostID: UUID? = nil, parents: Set<Identity>? = nil) -> Bool? {
      s.shellPressure(
        host: hostID ?? item.id, owner: owner, lineage: parents ?? [owner, host], id: UUID(),
        now: now)
    }
    XCTAssertNil(wait(9))
    XCTAssertNil(wait(22))
    XCTAssertNil(wait(hostID: UUID()))
    XCTAssertNil(wait(parents: [owner]))
    XCTAssertEqual(wait(), false)
    s.memoryRecovery = 2
    XCTAssertEqual(wait(), true)
    s.memoryRecovery = 0
    s.streak = 2
    XCTAssertEqual(wait(), true)
    s.streak = 0
    s.memoryBudget = 500
    XCTAssertEqual(wait(), true)
    s.memoryBudget = 1024
    XCTAssertEqual(wait(), false)
    XCTAssertEqual(s.reserved, 1)
    XCTAssertEqual(s.jobs.count, 1)
    XCTAssertNil(s.jobs[0].shellChecks)
    XCTAssertFalse(s.jobs[0].detached)
    XCTAssertEqual(s.jobs[0].charge, 600)
    XCTAssertNil(s.shellStarted)
    XCTAssertNil(s.shellDelayed)
    s.jobs[0].orphan = true
    XCTAssertNil(wait())
    s.enabled = false
    XCTAssertEqual(wait(), false)
  }

  func testGuardAndCLISpendSameCapacityInEitherOrder() {
    for (capacity, budget) in [(1, 4096.0), (4, 1024.0)] {
      var s = baseline(capacity, budget)
      XCTAssertFalse(s.admitGuard("agent", now: 10, source: .codex).holding)
      XCTAssertEqual(s.guardMiB, 768)
      XCTAssertEqual(s.forecast(job(), now: 10.2).wouldGrant, 0)
      XCTAssertEqual(s.forecast(job(), now: 14.1).wouldGrant, 1)
      XCTAssertEqual(s.guardSlots, 1)
      s.jobs = [job()]
      s.allocate(now: 11)
      XCTAssertNil(s.jobs[0].started)
      s.allocate(now: 14)
      XCTAssertEqual(s.jobs[0].granted, 1)
      XCTAssertTrue(s.admitGuard("build", now: 14.1, source: .claude).holding)
      XCTAssertEqual(s.guardSlots, 0)
    }
  }

  func testConsumesOnlyMatchingShellApprovalAndRechecksPressure() {
    var s = baseline(1, 1024)
    var host = job()
    host.shellHost = true
    host.started = 10
    host.granted = 1
    host.charge = 600
    let child = Identity(87778, 5)
    host.children = [child]
    s.jobs = [host]
    XCTAssertTrue(s.admitGuard("build", now: 10.1, host: Identity(child.pid, 4)).holding)
    XCTAssertFalse(s.jobs[0].detached)
    XCTAssertFalse(s.admitGuard("build", now: 10.2, host: child).holding)
    XCTAssertEqual(s.reserved, 1)
    var other = job(87779)
    other.shellHost = true
    other.detached = true
    other.started = 10
    s.jobs.append(other)
    s.handOffShell(at: 1, now: 10.4)
    XCTAssertEqual(s.guardSlots, 1)
    s.handOffShell(at: 0, now: 10.5)
    XCTAssertEqual(s.guardSlots, 0)
    var shell = job(87780)
    shell.shellTask = true
    shell.minimumMiB = 768
    s.jobs.append(shell)
    s.memoryRecovery = 1
    s.allocate(now: 10.6)
    XCTAssertNil(s.jobs[2].started)
    s.memoryRecovery = 0
    s.allocate(now: 10.7)
    XCTAssertEqual(s.jobs[2].granted, 1)
  }

  func testNoDoubleSubtractionOrExpiredReservation() {
    var s = baseline()
    XCTAssertFalse(s.admitGuard("agent", now: 10).holding)
    XCTAssertEqual(s.remainingMiB, 768)
    XCTAssertFalse(s.admitGuard("agent", now: 10.1).holding)
    XCTAssertTrue(s.admitGuard("build", now: 10.2).holding)
    XCTAssertEqual(s.remainingMiB, 0)
    s.enabled = false
    s.allocate(now: 10.3)
    XCTAssertEqual(s.guardSlots, 0)
    s.enabled = true
    XCTAssertEqual(s.remainingMiB, 1536)
  }

  func testFailureCategoriesAndBoundedReceipt() throws {
    var receipt = PriorityReceipt()
    receipt.classify(EPERM, restoring: false)
    receipt.classify(EIO, restoring: true)
    receipt.classify(PRIORITY_PORTS_UNKNOWN, restoring: false)
    receipt.classify(PRIORITY_LISTENER, restoring: false)
    XCTAssertEqual(receipt.skipped, 1)
    XCTAssertEqual(receipt.issues, [.permission, .rollback, .portCheck])
    var stats = ReliefStats()
    stats.accountIssues(receipt)
    XCTAssertEqual(stats.failures, 3)
    XCTAssertEqual(stats.failureCounts?[PriorityIssue.permission.title], 1)
    receipt.active = Set((0..<8).map { Identity(Int32.max - Int32($0), UInt64.max) })
    receipt.issues = Array(repeating: .readback, count: 16)
    XCTAssertLessThanOrEqual(try JSONEncoder().encode(receipt).count, 512)
  }

  func testCachedClaudeBurstCannotBlockItsOwnStartOrSpendAnotherHostsSlot() {
    var s = baseline(3, 4096)
    s.samples = [Sample(time: 10, cpu: 49, pressure: 2, spare: 9.4, disk: 80)]
    let host = Identity(22, 70)
    for i in 0..<32 {
      let reply = s.admitGuard("build", now: 10 + Double(i) * 0.003, source: .claude, legacy: host)
      XCTAssertFalse(reply.holding)
    }
    XCTAssertEqual(s.guardSlots, 1)
    XCTAssertEqual(s.guardAllows, 1)
    XCTAssertEqual(s.guardHolds ?? 0, 0)
    XCTAssertTrue(s.admitGuard("build", now: 10.1, source: .claude, legacy: host).holding)
    XCTAssertTrue(
      s.admitGuard("build", now: 10.2, source: .claude, legacy: Identity(22, 71)).holding)
    XCTAssertTrue(s.admitGuard("build", now: 10.3, source: .codex, legacy: host).holding)
    XCTAssertTrue(s.admitGuard("agent", now: 10.4, source: .claude, legacy: host).holding)
    XCTAssertEqual(s.guardStarts, [10])
    XCTAssertFalse(s.admitGuard("build", now: 14, source: .claude, legacy: host).holding)
    XCTAssertEqual(s.guardSlots, 1)
    XCTAssertEqual(s.guardAllows, 2)
  }

  func testCachedClaudeDuplicateHoldsAreCountedOnceButEveryCallerGetsTheCurrentDecision() {
    var s = baseline(1, 4096)
    let host = Identity(43, 11)
    XCTAssertFalse(s.admitGuard("build", now: 10, source: .claude, legacy: host).holding)
    for i in 0..<32 {
      let reply = s.admitGuard(
        "build", now: 11.3 + Double(i) * 0.03, source: .claude,
        legacy: host, requested: 11.3 + Double(i) * 0.003)
      XCTAssertTrue(reply.holding)
      XCTAssertNotNil(reply.response)
    }
    XCTAssertEqual(s.guardHolds, 1)
    XCTAssertEqual(s.guardResults?["claude"]?.holds, 1)
    XCTAssertEqual(s.repeatedClaudeHolds, 31)
    XCTAssertEqual(s.decisions?.count, 2)
    XCTAssertEqual(s.guardStarts, [10])
    XCTAssertTrue(s.admitGuard("build", now: 12.4, source: .claude, legacy: host).holding)
    XCTAssertTrue(
      s.admitGuard("build", now: 12.41, source: .claude, legacy: Identity(43, 12)).holding)
    s.memoryRecovery = 2
    let change = s.admitGuard("build", now: 12.42, source: .claude, legacy: host)
    XCTAssertEqual(change.reason, s.holdReason)
    XCTAssertTrue(s.admitGuard("build", now: 12.43, source: .claude).holding)
    XCTAssertEqual(s.guardHolds, 5)
    s.memoryRecovery = 0
    XCTAssertFalse(s.admitGuard("build", now: 14, source: .claude, legacy: host).holding)
    s.expireGuards(now: 17)
    XCTAssertTrue(s.legacyClaudeHolds?.isEmpty == true)
  }

  func testOnlyCachedCallerCanShareWhilePressureStaysSafe() {
    var s = baseline(1, 4096)
    let caller = Identity(22, 70)
    XCTAssertFalse(s.admitGuard("build", now: 10, source: .claude, legacy: caller).holding)
    for other in [nil, Identity(22, 71), Identity(23, 70)] {
      XCTAssertTrue(s.admitGuard("build", now: 10.05, source: .claude, legacy: other).holding)
    }
    let fresh = s.admitGuard("build", now: 10.07, source: .claude)
    XCTAssertEqual(fresh.retrySeconds, 5)
    XCTAssertFalse(fresh.reason.contains("다른 AI"))
    s.memoryRecovery = 3
    let danger = s.admitGuard("build", now: 10.1, source: .claude, legacy: caller)
    XCTAssertTrue(danger.holding)
    XCTAssertEqual(danger.reason, s.holdReason)
    s.memoryRecovery = 0
    XCTAssertTrue(s.admitGuard("build", now: 10.41, source: .claude, legacy: caller).holding)
    XCTAssertFalse(
      s.admitGuard("build", now: 11, source: .claude, legacy: caller, requested: 10.06).holding)
    XCTAssertFalse(s.admitGuard("build", now: 14.1, source: .claude).holding)
    XCTAssertTrue(s.legacyClaudeStarts?.isEmpty == true)
    XCTAssertTrue(s.admitGuard("build", now: 14.2, source: .claude).holding)
  }
}
